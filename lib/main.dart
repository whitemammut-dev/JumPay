import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'protocol/jumpay_crypto.dart';
import 'security/local_vault.dart';
import 'transport/multi_transport_router.dart';
import 'web_two_phone_simulator.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const JumpayApp());
}

class JumpayApp extends StatelessWidget {
  const JumpayApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'JUMPAY',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFF5B841),
          secondary: Color(0xFF38BDF8),
          surface: Color(0xFF151A24),
        ),
      ),
      home: kIsWeb ? const WebTwoPhoneSimulator() : const BootGateScreen(),
    );
  }
}

class BootGateScreen extends StatefulWidget {
  const BootGateScreen({super.key});

  @override
  State<BootGateScreen> createState() => _BootGateScreenState();
}

class _BootGateScreenState extends State<BootGateScreen> {
  final LocalVault _vault = LocalVault();
  bool? _hasWallet;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final exists = await _vault.hasConfiguredWallet();
    if (mounted) setState(() => _hasWallet = exists);
  }

  @override
  Widget build(BuildContext context) {
    if (_hasWallet == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return _hasWallet! ? const UnlockScreen() : const SetupWalletScreen();
  }
}

class SetupWalletScreen extends StatefulWidget {
  const SetupWalletScreen({super.key});

  @override
  State<SetupWalletScreen> createState() => _SetupWalletScreenState();
}

class _SetupWalletScreenState extends State<SetupWalletScreen> {
  final _vault = LocalVault();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _serverCtrl = TextEditingController(text: 'https://jumpay.example.com');
  final _pinCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  Future<void> _completeSetup() async {
    if (_nameCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter your account name.');
      return;
    }
    if (_pinCtrl.text.trim().length < 4) {
      setState(() => _error = 'PIN must be at least 4 digits.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _vault.createAndPersistWallet(
        pin: _pinCtrl.text,
        accountName: _nameCtrl.text,
        email: _emailCtrl.text,
        serverUrl: _serverCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const HomeDashboardScreen()),
      );
    } catch (e) {
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create JUMPAY Wallet')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Your keys and PIN are encrypted locally with Argon2id + Ed25519. Biometric templates never leave your device.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(labelText: 'Account Name *', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email Address (Optional)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _serverCtrl,
            decoration: const InputDecoration(labelText: 'Server HTTPS URL', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pinCtrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Local Security PIN (min 4 digits) *', border: OutlineInputBorder()),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ],
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: _saving ? null : _completeSetup,
            style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
            child: Text(_saving ? 'Generating Keys...' : 'Save PIN & Open Wallet'),
          ),
        ],
      ),
    );
  }
}

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key});

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final _vault = LocalVault();
  final _pinCtrl = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _tryBiometric();
  }

  Future<void> _tryBiometric() async {
    final ok = await _vault.authenticateBiometric();
    if (ok && mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const HomeDashboardScreen()),
      );
    }
  }

  Future<void> _unlockWithPin() async {
    final ok = await _vault.verifyPin(_pinCtrl.text);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const HomeDashboardScreen()),
      );
    } else {
      setState(() => _error = 'Incorrect PIN. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Unlock JUMPAY')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.lock_outline, size: 64, color: Color(0xFFF5B841)),
            const SizedBox(height: 20),
            TextField(
              controller: _pinCtrl,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Enter Local PIN', border: OutlineInputBorder()),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(onPressed: _unlockWithPin, child: const Text('Unlock with PIN')),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: _tryBiometric,
              icon: const Icon(Icons.fingerprint),
              label: const Text('Use Fingerprint / Face ID'),
            ),
          ],
        ),
      ),
    );
  }
}

class HomeDashboardScreen extends StatefulWidget {
  const HomeDashboardScreen({super.key});

  @override
  State<HomeDashboardScreen> createState() => _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends State<HomeDashboardScreen> {
  final _vault = LocalVault();
  JumpayCryptoEngine? _crypto;
  MultiTransportRouter? _router;
  Map<String, dynamic> _profile = {};
  List<Map<String, dynamic>> _contacts = [];
  List<Map<String, dynamic>> _outbox = [];
  String _myContactUri = '';
  String _statusBanner = 'Starting multi-transport listeners...';
  int _tabIndex = 0;
  final _recipientCtrl = TextEditingController();
  final _amountCtrl = TextEditingController(text: '0.10');
  final _memoCtrl = TextEditingController();
  final _importCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _serverCtrl = TextEditingController();
  String? _selectedDeviceId;
  Map<String, dynamic>? _selectedRecipient;
  bool _resolvingRecipient = false;
  bool _sendingPayment = false;
  Timer? _outboxRetryTimer;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    final profile = await _vault.loadProfile();
    final crypto = await JumpayCryptoEngine.fromSeedHex(profile['seed_hex'] as String);
    final contactUri = await crypto.buildOfflineContactCard(
      profile['account_name'] as String,
      email: profile['email'] as String,
    );
    final contacts = await _vault.loadContacts();
    final outbox = await _vault.loadOutbox();
    _emailCtrl.text = profile['email'] as String? ?? '';
    _serverCtrl.text = profile['server_url'] as String? ?? '';

    final router = MultiTransportRouter(
      onPacketReceived: (msg, via) async {
        if (msg['type'] == 'JUMPAY_PEER_BEACON') {
          try {
            final parsed = await JumpayCryptoEngine.parseOfflineContactCard(msg['contact_uri'] as String);
            parsed['lan_ip'] = msg['ip'];
            await _vault.saveContact(parsed);
            final updated = await _vault.loadContacts();
            if (mounted) {
              setState(() {
                _contacts = updated;
                _statusBanner = 'Peer discovered: ${parsed['account_name']} ($via)';
              });
            }
          } catch (_) {}
        } else if (msg['type'] == 'JUMPAY_SEALED_TX') {
          try {
            final verifiedPayload = await crypto.decryptAndVerifyIncomingPacket(msg);
            final txId = verifiedPayload['tx_id'] as String;
            final isNew = await _vault.claimIncomingTxId(txId);
            if (!isNew) return; // Replay protection

            final amt = double.tryParse(verifiedPayload['amount'].toString()) ?? 0;
            final currentBal = (_profile['balance'] as double? ?? 0) + amt;
            await _vault.updateProfile(balance: currentBal);
            final newProf = await _vault.loadProfile();
            if (mounted) {
              setState(() {
                _profile = newProf;
                _statusBanner = 'Verified +$amt tBTC received via $via!';
              });
            }
          } catch (e) {
            if (mounted) {
              setState(() => _statusBanner = 'Rejected invalid/tampered packet: $e');
            }
          }
        }
      },
    );

    await router.startOfflineListeners(crypto.deviceId, contactUri);
    await _registerOnServerIfOnline(profile, crypto);

    // Background worker: auto-flush queued offline transactions every 15s
    _outboxRetryTimer = Timer.periodic(const Duration(seconds: 15), (_) => _retryPendingOutbox());

    if (mounted) {
      setState(() {
        _profile = profile;
        _crypto = crypto;
        _router = router;
        _myContactUri = contactUri;
        _contacts = contacts;
        if (contacts.isNotEmpty) {
          _selectedRecipient = contacts.first;
          _selectedDeviceId = _contactKey(contacts.first);
        }
        _outbox = outbox;
        _statusBanner = 'Ready: HTTPS + Wi-Fi/LAN P2P + BLE Mesh + QR';
      });
    }
  }

  Future<void> _retryPendingOutbox() async {
    if (_router == null) return;
    var changed = false;
    for (final pkt in _outbox) {
      if (pkt['delivered_via'] == 'QUEUED_OFFLINE') {
        Map<String, dynamic> packetToSend = pkt;
        if (pkt['type'] == 'JUMPAY_PENDING_ADDRESS_TX') {
          final address = pkt['recipient_address']?.toString().toLowerCase();
          final recipient = _contacts.cast<Map<String, dynamic>?>().firstWhere(
                (contact) =>
                    contact?['address']?.toString().toLowerCase() == address &&
                    (contact?['envelope_pub_hex']?.toString().isNotEmpty ?? false),
                orElse: () => null,
              );
          if (recipient == null) continue;
          final sealed = await _crypto!.createSignedTransferPacket(
            recipient: recipient,
            amount: pkt['amount_display'].toString(),
            memo: pkt['memo']?.toString() ?? '',
          );
          sealed
            ..['recipient_name'] = recipient['account_name']
            ..['amount_display'] = pkt['amount_display']
            ..['recipient_address'] = recipient['address'];
          packetToSend = sealed;
        }
        final via = await _router!.sendPacketMultiTransport(
          packet: packetToSend,
          serverUrl: _profile['server_url'] as String,
        );
        if (via != 'QUEUED_OFFLINE') {
          pkt
            ..clear()
            ..addAll(packetToSend)
            ..['delivered_via'] = via
            ..['status'] = 'SENT';
          changed = true;
        }
      }
    }
    if (changed) {
      await _vault.saveOutbox(_outbox);
      if (mounted) setState(() => _statusBanner = 'Queued offline payment synced!');
    }
  }

  String _contactKey(Map<String, dynamic> contact) =>
        (contact['device_id'] ?? contact['address'] ?? '').toString();

  Map<String, dynamic>? _findLocalContact(String query) {
      final normalized = query.trim().toLowerCase();
      for (final contact in _contacts) {
        for (final key in ['account_name', 'email', 'address', 'device_id']) {
          if (contact[key]?.toString().toLowerCase().contains(normalized) ?? false) {
            return contact;
          }
      }
    }
      return null;
    }

  Map<String, dynamic> _normalizeServerContact(Map<String, dynamic> record) {
      return {
        ...record,
        'account_name': record['account_name'] ?? record['name'] ?? record['display_name'] ?? 'JUMPAY peer',
        'email': record['email'] ?? '',
        'address': record['address'] ?? record['wallet_address'] ?? '',
        'device_id': record['device_id'] ?? record['id'] ?? '',
        'sign_pub_hex': record['sign_pub_hex'] ?? record['sign_public_key'] ?? '',
        'envelope_pub_hex': record['envelope_pub_hex'] ?? record['envelope_public_key'] ?? '',
      };
    }

  bool _contactMatches(Map<String, dynamic> contact, String query) {
      final normalized = query.trim().toLowerCase();
      return ['account_name', 'email', 'address', 'device_id'].any(
        (key) => contact[key]?.toString().toLowerCase().contains(normalized) ?? false,
      );
    }

  List<Map<String, dynamic>> _deviceRecords(dynamic response) {
      dynamic records = response;
      if (response is Map) {
        records = response['devices'] ?? response['results'] ?? response['data'] ?? response['items'];
      }
      if (records is! List) return [];
      return records.whereType<Map>().map((record) => _normalizeServerContact(
        Map<String, dynamic>.from(record),
      )).toList();
    }

  Future<List<Map<String, dynamic>>?> _fetchServerDevices(String serverUrl) async {
      final baseUrl = serverUrl.replaceFirst(RegExp(r'/+$'), '');
      for (final path in ['/v2/devices', '/v1/devices']) {
        try {
          final response = await http.get(Uri.parse('$baseUrl$path'))
              .timeout(const Duration(seconds: 5));
          if (response.statusCode >= 200 && response.statusCode < 300) {
            return _deviceRecords(jsonDecode(response.body));
          }
        } catch (_) {}
      }
      return null;
    }

    void _selectRecipient(Map<String, dynamic> contact) {
      setState(() {
        _selectedRecipient = contact;
        _selectedDeviceId = _contactKey(contact);
        _recipientCtrl.text = contact['address']?.toString() ?? '';
      });
    }

    Future<void> _resolveRecipient([String? rawValue]) async {
      final query = (rawValue ?? _recipientCtrl.text).trim();
      if (query.isEmpty) return;
      setState(() => _resolvingRecipient = true);
      try {
        if (query.startsWith('jumpay://contact/')) {
          final contact = await JumpayCryptoEngine.parseOfflineContactCard(query);
          await _vault.saveContact(contact);
          final updated = await _vault.loadContacts();
          final saved = updated.firstWhere((item) => _contactKey(item) == _contactKey(contact));
          if (mounted) {
            setState(() {
              _contacts = updated;
              _selectedRecipient = saved;
              _selectedDeviceId = _contactKey(saved);
              _recipientCtrl.text = saved['address']?.toString() ?? '';
              _statusBanner = 'Verified contact added: ${saved['account_name']}';
            });
          }
          return;
      }

        final local = _findLocalContact(query);
        if (local != null) {
          _selectRecipient(local);
          return;
        }

        final serverUrl = (_profile['server_url'] as String? ?? '').trim();
        final devices = serverUrl.isEmpty ? null : await _fetchServerDevices(serverUrl);
        final matches = devices?.where((contact) => _contactMatches(contact, query)).toList() ?? [];
        final remote = matches.isEmpty ? null : matches.first;
        if (remote != null) {
          await _vault.saveContact(remote);
          final updated = await _vault.loadContacts();
          final saved = updated.firstWhere((item) => _contactKey(item) == _contactKey(remote));
          if (mounted) {
            setState(() {
              _contacts = updated;
              _selectedRecipient = saved;
              _selectedDeviceId = _contactKey(saved);
              _recipientCtrl.text = saved['address']?.toString() ?? '';
              _statusBanner = 'Server contact saved for offline use: ${saved['account_name']}';
            });
        }
          return;
        }

        if (query.toLowerCase().startsWith('tjp1') && devices == null) {
          final pending = <String, dynamic>{
            'device_id': 'pending-${query.toLowerCase()}',
            'account_name': 'Pending Offline Address',
            'email': '',
            'address': query,
            'sign_pub_hex': '',
            'envelope_pub_hex': '',
            'transport_status': 'Address only; recipient keys are not available offline.',
          };
          await _vault.saveContact(pending);
          final updated = await _vault.loadContacts();
          if (mounted) {
            setState(() {
              _contacts = updated;
              _selectedRecipient = pending;
              _selectedDeviceId = _contactKey(pending);
              _statusBanner = 'Offline address saved; payments will queue until contact keys are available.';
            });
          }
          return;
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(devices == null
                ? 'Could not reach the configured server. Check the address or try again online.'
                : 'No contact matched "$query".')),
          );
      }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not resolve recipient: $error')),
          );
        }
      } finally {
        if (mounted) setState(() => _resolvingRecipient = false);
      }
    }

  String _paymentRequestUri() => Uri(
          scheme: 'jumpay',
          host: 'pay',
          queryParameters: {
            'to': _crypto!.address,
            'amount': _amountCtrl.text.trim(),
            'memo': _memoCtrl.text.trim(),
            'uri': _myContactUri,
          },
        ).toString();

  Future<void> _showPaymentRequestQr() async {
      final requestUri = _paymentRequestUri();
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Payment Request QR'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrImageView(
                data: requestUri,
                version: QrVersions.auto,
                size: 220,
                backgroundColor: Colors.white,
              ),
              const SizedBox(height: 12),
              SelectableText(requestUri, style: const TextStyle(fontSize: 11)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: requestUri));
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Copy request'),
            ),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        ),
      );
    }

  Future<void> _handleScannedUri(String raw) async {
      if (raw.startsWith('jumpay://contact/')) {
        await _resolveRecipient(raw);
        return;
      }
      final request = Uri.tryParse(raw);
      if (request == null || request.scheme != 'jumpay' || request.host != 'pay') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('This is not a JUMPAY contact or payment request.')),
          );
        }
        return;
      }
      final contactUri = request.queryParameters['uri'];
      final address = request.queryParameters['to'];
      if (contactUri != null && contactUri.startsWith('jumpay://contact/')) {
        final contact = await JumpayCryptoEngine.parseOfflineContactCard(contactUri);
        if (address != null &&
            contact['address']?.toString().toLowerCase() != address.toLowerCase()) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Payment request address does not match its signed contact card.')),
          );
          return;
        }
        await _resolveRecipient(contactUri);
      } else if (address != null) {
        await _resolveRecipient(address);
      }
      if (mounted) {
        setState(() {
          _amountCtrl.text = request.queryParameters['amount'] ?? _amountCtrl.text;
          _memoCtrl.text = request.queryParameters['memo'] ?? '';
          _tabIndex = 1;
        });
      }
    }

  Future<void> _showContactDetails(Map<String, dynamic> contact) async {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(contact['account_name']?.toString() ?? 'Saved contact'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _detailRow('Address', contact['address']),
                _detailRow('Device ID', contact['device_id']),
                _detailRow('Ed25519 Sign Public Key', contact['sign_pub_hex']),
                _detailRow('X25519 Envelope Public Key', contact['envelope_pub_hex']),
                _detailRow(
                  'Transport status',
                  contact['transport_status'] ??
                      (contact['lan_ip'] != null ? 'Wi-Fi / LAN: ${contact['lan_ip']}' : 'Saved QR / server contact'),
                ),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
        ),
      );
    }

  Widget _detailRow(String label, dynamic value) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
              SelectableText(value?.toString().isNotEmpty == true ? value.toString() : 'Not available'),
            ],
          ),
        );

  Future<void> _deleteContact(Map<String, dynamic> contact) async {
      await _vault.deleteContact(contact);
      final updated = await _vault.loadContacts();
      if (!mounted) return;
      setState(() {
        _contacts = updated;
        if (_contactKey(_selectedRecipient ?? {}) == _contactKey(contact)) {
          _selectedRecipient = null;
          _selectedDeviceId = null;
        }
      });
    }

  Widget _savedContactsSection() {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Saved Contacts (${_contacts.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
              if (_contacts.isEmpty)
                const ListTile(title: Text('No contacts saved yet. Scan a contact QR or resolve one by name.'))
              else
                ..._contacts.map((contact) => ListTile(
                      onTap: () => _showContactDetails(contact),
                      leading: const Icon(Icons.person_outline),
                      title: Text(contact['account_name']?.toString() ?? 'Contact'),
                      subtitle: Text(contact['address']?.toString() ?? contact['device_id']?.toString() ?? ''),
                      trailing: Wrap(
                        spacing: 0,
                        children: [
                          IconButton(
                            tooltip: 'Select for payment',
                            icon: const Icon(Icons.send),
                            onPressed: () {
                              _selectRecipient(contact);
                              setState(() => _tabIndex = 1);
                            },
                          ),
                          IconButton(
                            tooltip: 'Copy address',
                            icon: const Icon(Icons.copy),
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: contact['address']?.toString() ?? ''));
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Contact address copied.')),
                                );
                              }
                            },
                          ),
                          IconButton(
                            tooltip: 'Delete contact',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _deleteContact(contact),
                          ),
                        ],
                      ),
                    )),
            ],
          ),
        ),
      );
    }

  Future<void> _openRecoveryDialog() async {
      final pinCtrl = TextEditingController();
      final seedCtrl = TextEditingController();
      var authorized = false;
      String? error;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Backup / Restore Recovery Seed'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Authenticate with your wallet PIN or device biometrics before viewing or importing a recovery seed.'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pinCtrl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Wallet PIN', border: OutlineInputBorder()),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!, style: const TextStyle(color: Colors.redAccent)),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () async {
                          final valid = await _vault.verifyPin(pinCtrl.text);
                          setDialogState(() {
                            authorized = valid;
                            error = valid ? null : 'Incorrect PIN.';
                          });
                        },
                        child: const Text('Verify PIN'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final valid = await _vault.authenticateBiometric();
                          setDialogState(() {
                            authorized = valid;
                            error = valid ? null : 'Biometric authentication was not successful.';
                          });
                        },
                        icon: const Icon(Icons.fingerprint),
                        label: const Text('Biometrics'),
                      ),
                    ],
                  ),
                  if (authorized) ...[
                    const Divider(height: 24),
                    const Align(alignment: Alignment.centerLeft, child: Text('Current recovery seed')),
                    SelectableText(_profile['seed_hex'] as String? ?? ''),
                    TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: _profile['seed_hex'] as String? ?? ''));
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Recovery seed copied. Store it securely.')),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy seed'),
                    ),
                    TextField(
                      controller: seedCtrl,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Import an existing 64-character hex seed',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () async {
                        try {
                          await _vault.importRecoverySeed(seedCtrl.text);
                          _outboxRetryTimer?.cancel();
                          _router?.dispose();
                          if (dialogContext.mounted) Navigator.pop(dialogContext);
                          await _boot();
                        } catch (e) {
                          setDialogState(() => error = e.toString());
                        }
                      },
                      child: const Text('Import seed and restore wallet'),
                    ),
                  ],
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
          ),
        ),
      );
      pinCtrl.dispose();
      seedCtrl.dispose();
    }

  Future<void> _registerOnServerIfOnline(Map<String, dynamic> profile, JumpayCryptoEngine crypto) async {
    final serverUrl = profile['server_url'] as String;
    if (serverUrl.isEmpty) return;
    try {
      await http
          .post(
            Uri.parse('$serverUrl/v1/register'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'account_name': profile['account_name'],
              'email': profile['email'],
              'platform': 'android',
              'device_id': crypto.deviceId,
              'sign_pub_hex': crypto.signPubHex,
              'envelope_pub_hex': crypto.envelopePubHex,
              'id_hashes': {},
            }),
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  void _openQrScannerModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.72,
        child: Column(
          children: [
            AppBar(
              title: const Text('Scan JUMPAY QR Code'),
              leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
            ),
            Expanded(
              child: MobileScanner(
                onDetect: (BarcodeCapture capture) {
                  for (final barcode in capture.barcodes) {
                    final raw = barcode.rawValue;
                    if (raw != null &&
                        (raw.startsWith('jumpay://contact/') || raw.startsWith('jumpay://pay?'))) {
                      Navigator.pop(ctx);
                      _handleScannedUri(raw);
                      break;
                    }
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _outboxRetryTimer?.cancel();
    _router?.dispose();
    _recipientCtrl.dispose();
    _amountCtrl.dispose();
    _memoCtrl.dispose();
    _importCtrl.dispose();
    _emailCtrl.dispose();
    _serverCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_crypto == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('JUMPAY V6.5'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(24),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(_statusBanner, style: const TextStyle(fontSize: 12, color: Color(0xFF38BDF8))),
          ),
        ),
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _buildWalletTab(),
          _buildSendTab(),
          _buildOfflineShareTab(),
          _buildSettingsTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.account_balance_wallet), label: 'Wallet'),
          NavigationDestination(icon: Icon(Icons.send), label: 'Send'),
          NavigationDestination(icon: Icon(Icons.qr_code_2), label: 'Offline QR'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }

  Widget _buildWalletTab() {
    final bal = (_profile['balance'] as double? ?? 0).toStringAsFixed(4);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_profile['account_name'] ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                if ((_profile['email'] as String? ?? '').isNotEmpty)
                  Text(_profile['email'], style: const TextStyle(color: Colors.white60)),
                const SizedBox(height: 16),
                Text('$bal tBTC', style: const TextStyle(fontSize: 32, color: Color(0xFFF5B841), fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                SelectableText('Address: ${_crypto!.address}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _savedContactsSection(),
        const SizedBox(height: 16),
        Text('Outbox / Transaction Log (${_outbox.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        ..._outbox.reversed.map((tx) => ListTile(
              leading: Icon(
                tx['delivered_via'] == 'QUEUED_OFFLINE' ? Icons.schedule : Icons.check_circle,
                color: const Color(0xFFF5B841),
              ),
              title: Text('${tx['amount_display']} tBTC -> ${tx['recipient_name']}'),
              subtitle: Text('Transport: ${tx['delivered_via']}'),
            )),
      ],
    );
  }

  Widget _buildSendTab() {
    if (_selectedRecipient == null && _contacts.isNotEmpty) {
      _selectedRecipient = _contacts.first;
      _selectedDeviceId = _contactKey(_selectedRecipient!);
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Select a discovered peer or saved QR contact:'),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: _contacts.any((contact) => _contactKey(contact) == _selectedDeviceId)
              ? _selectedDeviceId
              : null,
          items: _contacts.map((contact) {
            final key = _contactKey(contact);
            return DropdownMenuItem(
              value: key,
              child: Text('${contact['account_name'] ?? 'Contact'} (${contact['lan_ip'] != null ? 'Wi-Fi/LAN' : 'Saved'})'),
            );
          }).toList(),
          onChanged: (key) {
            final match = _contacts.where((contact) => _contactKey(contact) == key);
            if (match.isNotEmpty) _selectRecipient(match.first);
          },
          decoration: const InputDecoration(labelText: 'Saved / discovered contacts', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _recipientCtrl,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Enter Name, Email, Address (tjp1...), Device ID, or jumpay://contact/...',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _resolveRecipient(),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _resolvingRecipient ? null : () => _resolveRecipient(),
                icon: _resolvingRecipient
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.person_search),
                label: const Text('Add / Resolve'),
              ),
            ),
            IconButton(
              tooltip: 'Paste',
              icon: const Icon(Icons.content_paste),
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (data?.text != null) {
                  _recipientCtrl.text = data!.text!.trim();
                  await _resolveRecipient();
                }
              },
            ),
          ],
        ),
        if (_selectedRecipient != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified_user, color: Color(0xFF38BDF8)),
            title: Text(_selectedRecipient!['account_name']?.toString() ?? 'Recipient'),
            subtitle: Text(_selectedRecipient!['address']?.toString() ?? 'Address not available'),
            onTap: () => _showContactDetails(_selectedRecipient!),
          ),
        const SizedBox(height: 8),
        TextField(
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Amount (tBTC)', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _memoCtrl,
          decoration: const InputDecoration(labelText: 'Memo (Optional)', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _showPaymentRequestQr,
          icon: const Icon(Icons.qr_code_2),
          label: const Text('Generate Payment Request QR'),
        ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          icon: const Icon(Icons.bolt),
          label: Text(_sendingPayment ? 'Sending...' : 'Authorize & Send (HTTPS / Wi-Fi / BLE)'),
          onPressed: _selectedRecipient == null || _sendingPayment ? null : _sendPayment,
        ),
      ],
    );
  }

  Future<void> _sendPayment() async {
    final recipient = _selectedRecipient!;
    final amountText = _amountCtrl.text.trim();
    final amount = double.tryParse(amountText);
    if (amount == null || !amount.isFinite || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid payment amount greater than zero.')),
      );
      return;
    }
    final balance = (_profile['balance'] as num?)?.toDouble() ?? 0;
    if (amount > balance) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Insufficient wallet balance.')),
      );
      return;
    }

    setState(() => _sendingPayment = true);
    try {
      Map<String, dynamic> packet;
      final hasRecipientKeys =
          (recipient['envelope_pub_hex']?.toString().isNotEmpty ?? false) &&
          (recipient['sign_pub_hex']?.toString().isNotEmpty ?? false) &&
          (recipient['device_id']?.toString().isNotEmpty ?? false);
      if (hasRecipientKeys) {
        packet = await _crypto!.createSignedTransferPacket(
          recipient: recipient,
          amount: amountText,
          memo: _memoCtrl.text.trim(),
        );
      } else {
        packet = {
          'type': 'JUMPAY_PENDING_ADDRESS_TX',
          'tx_id': 'pending-${DateTime.now().microsecondsSinceEpoch}',
          'recipient_address': recipient['address'],
          'recipient_device_id': recipient['device_id'],
          'recipient_name': recipient['account_name'] ?? 'Pending Offline Address',
          'amount_display': amountText,
          'memo': _memoCtrl.text.trim(),
          'status': 'QUEUED',
        };
      }

      final via = hasRecipientKeys
          ? await _router!.sendPacketMultiTransport(
              packet: packet,
              serverUrl: _profile['server_url'] as String? ?? '',
              peerLanIp: recipient['lan_ip'] as String?,
            )
          : 'QUEUED_OFFLINE';
      packet
        ..['delivered_via'] = via
        ..['amount_display'] = amountText
        ..['recipient_name'] = recipient['account_name'] ?? 'Pending Offline Address'
        ..['recipient_address'] = recipient['address']
        ..['memo'] = _memoCtrl.text.trim();
      _outbox.add(packet);
      await _vault.saveOutbox(_outbox);
      await _vault.updateProfile(balance: balance - amount);
      final updatedProfile = await _vault.loadProfile();
      if (mounted) {
        setState(() {
          _profile = updatedProfile;
          _statusBanner = via == 'QUEUED_OFFLINE'
              ? 'Payment queued offline for ${recipient['account_name']}.'
              : 'Sent $amountText tBTC via $via';
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Payment could not be prepared: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingPayment = false);
    }
  }

  Widget _buildOfflineShareTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('My Offline Contact QR Code (Scan with another JUMPAY phone):', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Center(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: QrImageView(
              data: _myContactUri,
              version: QrVersions.auto,
              size: 210.0,
              backgroundColor: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scan Peer QR'),
                onPressed: _openQrScannerModal,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _showPaymentRequestQr,
                icon: const Icon(Icons.request_quote),
                label: const Text('Generate Payment Request QR'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.copy),
                label: const Text('Copy URI'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _myContactUri));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Contact URI copied!')));
                },
              ),
            ),
          ],
        ),
        const Divider(height: 32),
        const Text('Or Paste Offline Contact URI Manually:', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        TextField(
          controller: _importCtrl,
          decoration: const InputDecoration(
            hintText: 'jumpay://contact/... or jumpay://pay?...',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          icon: const Icon(Icons.person_add),
          label: const Text('Verify & Add Contact'),
          onPressed: () {
            _handleScannedUri(_importCtrl.text.trim());
            _importCtrl.clear();
          },
        ),
        const Divider(height: 32),
        _savedContactsSection(),
      ],
    );
  }

  Widget _buildSettingsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _emailCtrl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email Address', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _serverCtrl,
          decoration: const InputDecoration(labelText: 'Server HTTPS URL', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: () async {
            await _vault.updateProfile(email: _emailCtrl.text, serverUrl: _serverCtrl.text);
            final updated = await _vault.loadProfile();
            await _registerOnServerIfOnline(updated, _crypto!);
            setState(() {
              _profile = updated;
              _statusBanner = 'Email & Server URL saved permanently!';
            });
          },
          child: const Text('Save Settings'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _openRecoveryDialog,
          icon: const Icon(Icons.key),
          label: const Text('Backup / Export or Import Recovery Seed'),
        ),
      ],
    );
  }
}
