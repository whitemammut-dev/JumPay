import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

class JumpayCryptoEngine {
  final SimpleKeyPair signingKeyPair;
  final SimpleKeyPair envelopeKeyPair;
  final String signPubHex;
  final String envelopePubHex;
  final String deviceId;
  final String address;

  JumpayCryptoEngine._({
    required this.signingKeyPair,
    required this.envelopeKeyPair,
    required this.signPubHex,
    required this.envelopePubHex,
    required this.deviceId,
    required this.address,
  });

  static String _toHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _fromHex(String hex) {
    final clean = hex.trim();
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Future<JumpayCryptoEngine> fromSeedHex(String seedHex) async {
    final seedBytes = _fromHex(seedHex);
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

    final signSeedKey = await hkdf.deriveKey(
      secretKey: SecretKey(seedBytes),
      nonce: utf8.encode('JUMPAY-v1-hkdf-salt'),
      info: utf8.encode('JUMPAY-v1-sign'),
    );
    final envSeedKey = await hkdf.deriveKey(
      secretKey: SecretKey(seedBytes),
      nonce: utf8.encode('JUMPAY-v1-hkdf-salt'),
      info: utf8.encode('JUMPAY-v1-env'),
    );

    final ed25519 = Ed25519();
    final x25519 = X25519();

    final signKp = await ed25519.newKeyPairFromSeed(await signSeedKey.extractBytes());
    final envKp = await x25519.newKeyPairFromSeed(await envSeedKey.extractBytes());

    final signPub = await signKp.extractPublicKey();
    final envPub = await envKp.extractPublicKey();

    final sha256 = Sha256();
    final devDigest = await sha256.hash([
      ...utf8.encode('JUMPAY-v1-device'),
      ...signPub.bytes,
      ...envPub.bytes,
      ...utf8.encode('android'),
    ]);
    final addrDigest = await sha256.hash([
      ...utf8.encode('JUMPAY-v1-wallet'),
      ...signPub.bytes,
    ]);

    return JumpayCryptoEngine._(
      signingKeyPair: signKp,
      envelopeKeyPair: envKp,
      signPubHex: _toHex(signPub.bytes),
      envelopePubHex: _toHex(envPub.bytes),
      deviceId: _toHex(devDigest.bytes).substring(0, 32),
      address: 'tjp1${_toHex(addrDigest.bytes).substring(0, 38)}',
    );
  }

  Future<String> buildOfflineContactCard(String accountName, {String email = ''}) async {
    final ed25519 = Ed25519();
    final unsigned = <String, dynamic>{
      'p': 'JUMPAY',
      'v': 6,
      'n': accountName,
      if (email.isNotEmpty) 'em': email,
      'os': 'android',
      'id': deviceId,
      'addr': address,
      'spk': signPubHex,
      'epk': envelopePubHex,
    };
    final canonical = jsonEncode(unsigned);
    final sig = await ed25519.sign(
      [...utf8.encode('JUMPAY-v6-offline-contact'), ...utf8.encode(canonical)],
      keyPair: signingKeyPair,
    );
    unsigned['sig'] = _toHex(sig.bytes);
    final b64 = base64Url.encode(utf8.encode(jsonEncode(unsigned))).replaceAll('=', '');
    return 'jumpay://contact/$b64';
  }

  static Future<Map<String, dynamic>> parseOfflineContactCard(String uri) async {
    const prefix = 'jumpay://contact/';
    if (!uri.startsWith(prefix)) {
      throw const FormatException('Invalid JUMPAY contact URI');
    }
    var b64 = uri.substring(prefix.length);
    while (b64.length % 4 != 0) {
      b64 += '=';
    }
    final decoded = jsonDecode(utf8.decode(base64Url.decode(b64))) as Map<String, dynamic>;
    if (decoded['p'] != 'JUMPAY') {
      throw const FormatException('Not a JUMPAY contact card');
    }
    final sigHex = decoded['sig'] as String;
    final spkHex = decoded['spk'] as String;
    final unsigned = Map<String, dynamic>.from(decoded)..remove('sig');
    final ed25519 = Ed25519();
    final ok = await ed25519.verify(
      [...utf8.encode('JUMPAY-v6-offline-contact'), ...utf8.encode(jsonEncode(unsigned))],
      signature: Signature(_fromHex(sigHex), publicKey: SimplePublicKey(_fromHex(spkHex), type: KeyPairType.ed25519)),
    );
    if (!ok) {
      throw StateError('Invalid Ed25519 signature on contact card');
    }
    return {
      'device_id': decoded['id'],
      'account_name': decoded['n'] ?? 'Offline Peer',
      'email': decoded['em'] ?? '',
      'platform': decoded['os'] ?? 'android',
      'address': decoded['addr'],
      'sign_pub_hex': spkHex,
      'envelope_pub_hex': decoded['epk'],
    };
  }

  /// Creates an end-to-end encrypted & signed payment packet (ChaCha20-Poly1305 + Ed25519).
  Future<Map<String, dynamic>> createSignedTransferPacket({
    required Map<String, dynamic> recipient,
    required String amount,
    required String memo,
  }) async {
    final rng = Random.secure();
    final txId = _toHex(List<int>.generate(16, (_) => rng.nextInt(256)));
    final timestamp = DateTime.now().toUtc().toIso8601String();

    final innerPayload = <String, dynamic>{
      'protocol': 'JUMPAY',
      'version': 6,
      'tx_id': txId,
      'origin_device_id': deviceId,
      'origin_address': address,
      'origin_sign_pub_hex': signPubHex,
      'recipient_device_id': recipient['device_id'],
      'recipient_address': recipient['address'],
      'recipient_name': recipient['account_name'],
      'amount': amount,
      'asset': 'tBTC',
      'memo': memo,
      'created_at': timestamp,
    };

    final ed25519 = Ed25519();
    final sig = await ed25519.sign(
      [...utf8.encode('JUMPAY-v1-txid'), ...utf8.encode(jsonEncode(innerPayload))],
      keyPair: signingKeyPair,
    );
    innerPayload['signature_hex'] = _toHex(sig.bytes);

    final x25519 = X25519();
    final sharedSecret = await x25519.sharedSecretKey(
      keyPair: envelopeKeyPair,
      remotePublicKey: SimplePublicKey(
        _fromHex(recipient['envelope_pub_hex'] as String),
        type: KeyPairType.x25519,
      ),
    );
    final cipher = Chacha20.poly1305Aead();
    final nonce = List<int>.generate(12, (_) => rng.nextInt(256));
    final secretBox = await cipher.encrypt(
      utf8.encode(jsonEncode(innerPayload)),
      secretKey: sharedSecret,
      nonce: nonce,
      aad: utf8.encode('JUMPAY-v1-aad'),
    );

    return {
      'type': 'JUMPAY_SEALED_TX',
      'tx_id': txId,
      'sender_epk': envelopePubHex,
      'recipient_device_id': recipient['device_id'],
      'packet_hex': _toHex(secretBox.concatenation()),
      'status': 'QUEUED',
    };
  }

  /// Decrypts and verifies an incoming sealed ChaCha20-Poly1305 + Ed25519 payment packet.
  Future<Map<String, dynamic>> decryptAndVerifyIncomingPacket(Map<String, dynamic> wireEnvelope) async {
    final senderEpkHex = wireEnvelope['sender_epk'] as String;
    final boxBytes = _fromHex(wireEnvelope['packet_hex'] as String);

    final x25519 = X25519();
    final sharedSecret = await x25519.sharedSecretKey(
      keyPair: envelopeKeyPair,
      remotePublicKey: SimplePublicKey(_fromHex(senderEpkHex), type: KeyPairType.x25519),
    );

    final cipher = Chacha20.poly1305Aead();
    final secretBox = SecretBox.fromConcatenation(boxBytes, nonceLength: 12, macLength: 16);
    final clearBytes = await cipher.decrypt(
      secretBox,
      secretKey: sharedSecret,
      aad: utf8.encode('JUMPAY-v1-aad'),
    );

    final payload = jsonDecode(utf8.decode(clearBytes)) as Map<String, dynamic>;
    if (payload['recipient_device_id'] != deviceId) {
      throw StateError('Packet is addressed to a different device');
    }

    final sigHex = payload['signature_hex'] as String;
    final originSpkHex = payload['origin_sign_pub_hex'] as String;
    final unsigned = Map<String, dynamic>.from(payload)..remove('signature_hex');

    final ed25519 = Ed25519();
    final ok = await ed25519.verify(
      [...utf8.encode('JUMPAY-v1-txid'), ...utf8.encode(jsonEncode(unsigned))],
      signature: Signature(_fromHex(sigHex), publicKey: SimplePublicKey(_fromHex(originSpkHex), type: KeyPairType.ed25519)),
    );
    if (!ok) {
      throw StateError('Invalid sender Ed25519 signature on payment');
    }
    return payload;
  }
}
