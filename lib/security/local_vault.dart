import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalVault {
  static const _kPinHash = 'jumpay_v6_pin_hash';
  static const _kPinSalt = 'jumpay_v6_pin_salt';
  static const _kSeedHex = 'jumpay_v6_seed_hex';
  static const _kAccountName = 'jumpay_v6_account_name';
  static const _kEmail = 'jumpay_v6_email';
  static const _kServerUrl = 'jumpay_v6_server_url';
  static const _kBalance = 'jumpay_v6_cached_balance';
  static const _kOutbox = 'jumpay_v6_encrypted_outbox';
  static const _kContacts = 'jumpay_v6_offline_contacts';
  static const _kProcessedTxIds = 'jumpay_v6_processed_txids';

  final LocalAuthentication _localAuth = LocalAuthentication();

  Future<bool> hasConfiguredWallet() async {
    final prefs = await SharedPreferences.getInstance();
    final hash = prefs.getString(_kPinHash);
    final seed = prefs.getString(_kSeedHex);
    return hash != null && hash.isNotEmpty && seed != null && seed.length == 64;
  }

  Future<String> _derivePinHash(String pin, Uint8List salt) async {
    final argon2 = Argon2id(
      parallelism: 1,
      memory: 8192,
      iterations: 2,
      hashLength: 32,
    );
    final secretKey = await argon2.deriveKeyFromPassword(
      password: pin,
      nonce: salt,
    );
    final bytes = await secretKey.extractBytes();
    return base64Encode(bytes);
  }

  Future<void> createAndPersistWallet({
    required String pin,
    required String accountName,
    String? email,
    String serverUrl = 'https://jumpay.example.com',
  }) async {
    if (pin.trim().length < 4) {
      throw ArgumentError('PIN must be at least 4 digits');
    }
    final prefs = await SharedPreferences.getInstance();
    final rng = Random.secure();

    final salt = Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
    var seedHex = prefs.getString(_kSeedHex);
    if (seedHex == null || seedHex.length != 64) {
      final seedBytes = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
      seedHex = seedBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    }

    final pinHash = await _derivePinHash(pin.trim(), salt);

    await prefs.setString(_kPinSalt, base64Encode(salt));
    await prefs.setString(_kPinHash, pinHash);
    await prefs.setString(_kSeedHex, seedHex);
    await prefs.setString(_kAccountName, accountName.trim());
    if (email != null && email.trim().isNotEmpty) {
      await prefs.setString(_kEmail, email.trim());
    }
    await prefs.setString(_kServerUrl, serverUrl.trim());
    if (!prefs.containsKey(_kBalance)) {
      await prefs.setDouble(_kBalance, 1.00);
    }
  }

  Future<bool> verifyPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final savedHash = prefs.getString(_kPinHash);
    final savedSaltB64 = prefs.getString(_kPinSalt);
    if (savedHash == null || savedSaltB64 == null) return false;
    final salt = base64Decode(savedSaltB64);
    final candidateHash = await _derivePinHash(pin.trim(), salt);
    return candidateHash == savedHash;
  }

  Future<bool> authenticateBiometric() async {
    try {
      final canCheck = await _localAuth.canCheckBiometrics;
      final isSupported = await _localAuth.isDeviceSupported();
      if (!canCheck || !isSupported) return false;

      return await _localAuth.authenticate(
        localizedReason: 'Confirm identity to authorize JUMPAY',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
    } on PlatformException {
      return false;
    }
  }

  Future<Map<String, dynamic>> loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'account_name': prefs.getString(_kAccountName) ?? 'User',
      'email': prefs.getString(_kEmail) ?? '',
      'server_url': prefs.getString(_kServerUrl) ?? 'http://10.0.2.2:8767',
      'seed_hex': prefs.getString(_kSeedHex) ?? '',
      'balance': prefs.getDouble(_kBalance) ?? 1.00,
    };
  }

  Future<void> updateProfile({String? email, String? serverUrl, double? balance}) async {
    final prefs = await SharedPreferences.getInstance();
    if (email != null) await prefs.setString(_kEmail, email.trim());
    if (serverUrl != null) await prefs.setString(_kServerUrl, serverUrl.trim());
    if (balance != null) await prefs.setDouble(_kBalance, balance);
  }

  Future<void> importRecoverySeed(String seedHex) async {
    final normalized = seedHex.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(normalized)) {
      throw const FormatException('Recovery seed must be exactly 64 hexadecimal characters.');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_kPinHash)) {
      throw StateError('Set up a wallet PIN before importing a recovery seed.');
    }
    await prefs.setString(_kSeedHex, normalized);
  }

  /// Replay-protection ledger: returns true if tx_id is new and marks it as processed.
  Future<bool> claimIncomingTxId(String txId) async {
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getStringList(_kProcessedTxIds) ?? [];
    if (seen.contains(txId)) return false;
    seen.add(txId);
    if (seen.length > 5000) {
      seen.removeRange(0, seen.length - 5000);
    }
    await prefs.setStringList(_kProcessedTxIds, seen);
    return true;
  }

  Future<List<Map<String, dynamic>>> loadOutbox() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kOutbox);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>();
  }

  Future<void> saveOutbox(List<Map<String, dynamic>> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kOutbox, jsonEncode(items));
  }

  Future<List<Map<String, dynamic>>> loadContacts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kContacts);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>();
  }

  Future<void> saveContact(Map<String, dynamic> contact) async {
    final contacts = await loadContacts();
    final deviceId = contact['device_id']?.toString();
    final address = contact['address']?.toString().toLowerCase();
    final existingIndex = contacts.indexWhere((saved) {
      final savedDeviceId = saved['device_id']?.toString();
      final savedAddress = saved['address']?.toString().toLowerCase();
      return (deviceId != null && deviceId.isNotEmpty && savedDeviceId == deviceId) ||
          (address != null && address.isNotEmpty && savedAddress == address);
    });
    if (existingIndex == -1) {
      contacts.add(Map<String, dynamic>.from(contact));
    } else {
      contacts[existingIndex] = {...contacts[existingIndex], ...contact};
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kContacts, jsonEncode(contacts));
  }

  Future<void> deleteContact(Map<String, dynamic> contact) async {
    final contacts = await loadContacts();
    final deviceId = contact['device_id']?.toString();
    final address = contact['address']?.toString().toLowerCase();
    contacts.removeWhere((saved) {
      final savedDeviceId = saved['device_id']?.toString();
      final savedAddress = saved['address']?.toString().toLowerCase();
      return (deviceId != null && deviceId.isNotEmpty && savedDeviceId == deviceId) ||
          (address != null && address.isNotEmpty && savedAddress == address);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kContacts, jsonEncode(contacts));
  }
}
