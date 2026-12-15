import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'protocol/jumpay_crypto.dart';
import 'security/local_vault.dart';
import 'transport/multi_transport_router.dart';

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
      home: const BootGateScreen(),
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
        final via = await _router!.sendPacketMultiTransport(
          packet: pkt,
          serverUrl: _profile['server_url'] as String,
        );
        if (via != 'QUEUED_OFFLINE') {
          pkt['delivered_via'] = via;
          pkt['status'] = 'SENT';
          changed = true;
        }
      }
    }
    if (changed) {
      await _vault.saveOutbox(_outbox);
      if (mounted) setState(() => _statusBanner = 'Queued offline payment synced!');
    }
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

  Future<void> _importContactUri(String rawUri) async {
    try {
      final rec = await JumpayCryptoEngine.parseOfflineContactCard(rawUri.trim());
      await _vault.saveContact(rec);
      final updated = await _vault.loadContacts();
      if (mounted) {
        setState(() {
          _contacts = updated;
          _statusBanner = 'Added verified offline contact: ${rec['account_name']}';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Contact verified & added: ${rec['account_name']}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Invalid QR/URI: $e')));
      }
    }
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
                    if (raw != null && raw.startsWith('jumpay://contact/')) {
                      Navigator.pop(ctx);
                      _importContactUri(raw);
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_crypto == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('JUMPAY V6.4'),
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
    final amountCtrl = TextEditingController(text: '0.10');
    final memoCtrl = TextEditingController();
    Map<String, dynamic>? selectedPeer = _contacts.isNotEmpty ? _contacts.first : null;

    return StatefulBuilder(
      builder: (ctx, setLocal) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Select Recipient (LAN / BLE Discovered or Scanned QR Contact):'),
          const SizedBox(height: 8),
          DropdownButtonFormField<Map<String, dynamic>>(
            value: selectedPeer,
            items: _contacts
                .map((c) => DropdownMenuItem(
                      value: c,
                      child: Text('${c['account_name']} (${c['lan_ip'] != null ? 'Wi-Fi/LAN' : 'BLE/QR'})'),
                    ))
                .toList(),
            onChanged: (v) => setLocal(() => selectedPeer = v),
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (tBTC)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: memoCtrl,
            decoration: const InputDecoration(labelText: 'Memo (Optional)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            icon: const Icon(Icons.bolt),
            label: const Text('Authorize & Send (HTTPS / Wi-Fi / BLE)'),
            onPressed: selectedPeer == null
                ? null
                : () async {
                    await _vault.authenticateBiometric();
                    final amtStr = amountCtrl.text.trim();
                    final pkt = await _crypto!.createSignedTransferPacket(
                      recipient: selectedPeer!,
                      amount: amtStr,
                      memo: memoCtrl.text.trim(),
                    );
                    final via = await _router!.sendPacketMultiTransport(
                      packet: pkt,
                      serverUrl: _profile['server_url'] as String,
                      peerLanIp: selectedPeer!['lan_ip'] as String?,
                    );
                    pkt['delivered_via'] = via;
                    pkt['amount_display'] = amtStr;
                    pkt['recipient_name'] = selectedPeer!['account_name'];
                    _outbox.add(pkt);
                    await _vault.saveOutbox(_outbox);

                    final amt = double.tryParse(amtStr) ?? 0;
                    final newBal = ((_profile['balance'] as double? ?? 0) - amt)
                        .clamp(0.0, 999999.0)
                        .toDouble();
                    await _vault.updateProfile(balance: newBal);
                    final updatedProfile = await _vault.loadProfile();

                    if (mounted) {
                      setState(() {
                        _profile = updatedProfile;
                        _statusBanner = 'Sent $amtStr tBTC via $via';
                      });
                    }
                  },
          ),
        ],
      ),
    );
  }

  Widget _buildOfflineShareTab() {
    final importCtrl = TextEditingController();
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
          controller: importCtrl,
          decoration: const InputDecoration(hintText: 'jumpay://contact/...', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          icon: const Icon(Icons.person_add),
          label: const Text('Verify & Add Contact'),
          onPressed: () {
            _importContactUri(importCtrl.text);
            importCtrl.clear();
          },
        ),
      ],
    );
  }

  Widget _buildSettingsTab() {
    final emailCtrl = TextEditingController(text: _profile['email'] as String? ?? '');
    final serverCtrl = TextEditingController(text: _profile['server_url'] as String? ?? '');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: emailCtrl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email Address', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: serverCtrl,
          decoration: const InputDecoration(labelText: 'Server HTTPS URL', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: () async {
            await _vault.updateProfile(email: emailCtrl.text, serverUrl: serverCtrl.text);
            final updated = await _vault.loadProfile();
            await _registerOnServerIfOnline(updated, _crypto!);
            setState(() {
              _profile = updated;
              _statusBanner = 'Email & Server URL saved permanently!';
            });
          },
          child: const Text('Save Settings'),
        ),
      ],
    );
  }
}
