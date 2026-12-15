import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'protocol/jumpay_crypto.dart';

class WebTwoPhoneSimulator extends StatefulWidget {
  const WebTwoPhoneSimulator({super.key});

  @override
  State<WebTwoPhoneSimulator> createState() => _WebTwoPhoneSimulatorState();
}

class _WebTwoPhoneSimulatorState extends State<WebTwoPhoneSimulator> {
  final List<TextEditingController> _recipientControllers = [
    TextEditingController(),
    TextEditingController(),
  ];
  final List<TextEditingController> _amountControllers = [
    TextEditingController(text: '0.10'),
    TextEditingController(text: '0.10'),
  ];
  final List<TextEditingController> _memoControllers = [
    TextEditingController(),
    TextEditingController(),
  ];
  final List<Map<String, dynamic>?> _selectedRecipients = [null, null];
  List<_DemoPhone> _phones = [];
  bool _online = true;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _createDemoPhones();
  }

  Future<void> _createDemoPhones() async {
    try {
      final aliceCrypto = await JumpayCryptoEngine.fromSeedHex(_seed(1));
      final bobCrypto = await JumpayCryptoEngine.fromSeedHex(_seed(2));
      final aliceUri = await aliceCrypto.buildOfflineContactCard('Demo Alice', email: 'alice@example.test');
      final bobUri = await bobCrypto.buildOfflineContactCard('Demo Bob', email: 'bob@example.test');
      final alicePeer = await JumpayCryptoEngine.parseOfflineContactCard(bobUri);
      final bobPeer = await JumpayCryptoEngine.parseOfflineContactCard(aliceUri);
      if (!mounted) return;
      setState(() {
        _phones = [
          _DemoPhone(name: 'Demo Alice', crypto: aliceCrypto, contactUri: aliceUri, contacts: [alicePeer]),
          _DemoPhone(name: 'Demo Bob', crypto: bobCrypto, contactUri: bobUri, contacts: [bobPeer]),
        ];
        _selectedRecipients[0] = alicePeer;
        _selectedRecipients[1] = bobPeer;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _error = error.toString(); _loading = false; });
    }
  }

  String _seed(int byte) => List<String>.filled(32, byte.toRadixString(16).padLeft(2, '0')).join();

  String _contactKey(Map<String, dynamic> contact) =>
      (contact['device_id'] ?? contact['address'] ?? '').toString();

  Future<void> _resolve(int index) async {
    final phone = _phones[index];
    final input = _recipientControllers[index].text.trim();
    if (input.isEmpty) return;
    try {
      if (input.startsWith('jumpay://pay?')) {
        final request = Uri.parse(input);
        _amountControllers[index].text = request.queryParameters['amount'] ?? _amountControllers[index].text;
        _memoControllers[index].text = request.queryParameters['memo'] ?? '';
        final contactUri = request.queryParameters['uri'];
        final address = request.queryParameters['to'];
        var target = address ?? '';
        if (contactUri?.startsWith('jumpay://contact/') == true) {
          final contact = await JumpayCryptoEngine.parseOfflineContactCard(contactUri!);
          if (address != null &&
              contact['address']?.toString().toLowerCase() != address.toLowerCase()) {
            throw const FormatException('Payment address does not match its signed contact card.');
          }
          target = contactUri;
        }
        if (target.isNotEmpty) {
          _recipientControllers[index].text = target;
          await _resolveValue(index, target);
        }
        return;
      }
      await _resolveValue(index, input);
    } catch (error) {
      _showMessage('Could not resolve this entry: $error');
    }
  }

  Future<void> _resolveValue(int index, String input) async {
    final phone = _phones[index];
    Map<String, dynamic>? contact;
    if (input.startsWith('jumpay://contact/')) {
      contact = await JumpayCryptoEngine.parseOfflineContactCard(input);
    } else {
      final value = input.toLowerCase();
      for (final saved in phone.contacts) {
        if (['account_name', 'email', 'address', 'device_id']
            .any((key) => saved[key]?.toString().toLowerCase() == value)) {
          contact = saved;
          break;
        }
      }
      if (contact == null) {
        for (final other in _phones) {
          final card = await JumpayCryptoEngine.parseOfflineContactCard(other.contactUri);
          if (['account_name', 'email', 'address', 'device_id']
              .any((key) => card[key]?.toString().toLowerCase() == value)) {
            contact = card;
            break;
          }
        }
      }
      if (contact == null && value.startsWith('tjp1')) {
        contact = {
          'device_id': 'pending-$value',
          'account_name': 'Pending Offline Address',
          'email': '',
          'address': input,
          'sign_pub_hex': '',
          'envelope_pub_hex': '',
        };
      }
    }
    if (contact == null) {
      _showMessage('No local or simulated server contact matched "$input".');
      return;
    }
    final exists = phone.contacts.any((saved) =>
        _contactKey(saved) == _contactKey(contact!) ||
        saved['address']?.toString().toLowerCase() == contact!['address']?.toString().toLowerCase());
    if (!exists) phone.contacts.add(contact);
    setState(() {
      _selectedRecipients[index] = contact;
      _recipientControllers[index].text = contact!['address']?.toString() ?? input;
    });
  }

  String _paymentRequest(int index) {
    final phone = _phones[index];
    return Uri(
      scheme: 'jumpay',
      host: 'pay',
      queryParameters: {
        'to': phone.crypto.address,
        'amount': _amountControllers[index].text.trim(),
        'memo': _memoControllers[index].text.trim(),
        'uri': phone.contactUri,
      },
    ).toString();
  }

  Future<void> _send(int index) async {
    final phone = _phones[index];
    final recipient = _selectedRecipients[index];
    final amountText = _amountControllers[index].text.trim();
    final amount = double.tryParse(amountText);
    if (recipient == null || amount == null || !amount.isFinite || amount <= 0) {
      _showMessage('Choose a recipient and enter a valid amount greater than zero.');
      return;
    }
    if (amount > phone.balance) {
      _showMessage('${phone.name} has insufficient demo balance.');
      return;
    }
    final targetAddress = recipient['address']?.toString().toLowerCase();
    final target = _phones.where((item) => item.crypto.address.toLowerCase() == targetAddress);
    if (!_online || target.isEmpty) {
      phone.outbox.add({
        'recipient_address': recipient['address'],
        'recipient_name': recipient['account_name'] ?? 'Pending Offline Address',
        'amount_display': amountText,
        'memo': _memoControllers[index].text.trim(),
        'delivered_via': 'QUEUED_OFFLINE',
      });
      phone.balance -= amount;
      setState(() {});
      _showMessage('Payment queued in ${phone.name}’s offline outbox.');
      return;
    }
    await _deliver(phone, target.first, recipient, amountText, amount, index);
  }

  Future<void> _deliver(
    _DemoPhone sender,
    _DemoPhone receiver,
    Map<String, dynamic> recipient,
    String amountText,
    double amount,
    int senderIndex,
  ) async {
    final packet = await sender.crypto.createSignedTransferPacket(
      recipient: recipient,
      amount: amountText,
      memo: _memoControllers[senderIndex].text.trim(),
    );
    final verified = await receiver.crypto.decryptAndVerifyIncomingPacket(packet);
    if (verified['recipient_device_id'] != receiver.crypto.deviceId) {
      throw StateError('The simulated recipient did not match the signed payment.');
    }
    sender.balance -= amount;
    receiver.balance += amount;
    sender.outbox.add({
      'recipient_name': receiver.name,
      'amount_display': amountText,
      'delivered_via': 'Simulated mesh/server (verified)',
    });
    setState(() {});
  }

  Future<void> _flushOutbox(int index) async {
    final sender = _phones[index];
    for (final item in sender.outbox) {
      if (item['delivered_via'] != 'QUEUED_OFFLINE') continue;
      final address = item['recipient_address']?.toString().toLowerCase();
      final targetIndex = _phones.indexWhere((phone) => phone.crypto.address.toLowerCase() == address);
      if (targetIndex < 0) continue;
      final receiver = _phones[targetIndex];
      final contact = await JumpayCryptoEngine.parseOfflineContactCard(receiver.contactUri);
      final amount = double.tryParse(item['amount_display'].toString());
      if (amount == null) continue;
      final packet = await sender.crypto.createSignedTransferPacket(
        recipient: contact,
        amount: item['amount_display'].toString(),
        memo: item['memo']?.toString() ?? '',
      );
      final verified = await receiver.crypto.decryptAndVerifyIncomingPacket(packet);
      if (verified['recipient_device_id'] != receiver.crypto.deviceId) continue;
      receiver.balance += amount;
      item['delivered_via'] = 'Simulated mesh/server (verified)';
      item['recipient_name'] = receiver.name;
    }
    setState(() {});
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    _showMessage('Copied. Paste it into the other demo phone to exchange.');
  }

  @override
  void dispose() {
    for (final controller in [..._recipientControllers, ..._amountControllers, ..._memoControllers]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null) return Scaffold(body: Center(child: Text('Simulator failed: $_error')));
    return Scaffold(
      appBar: AppBar(
        title: const Text('JUMPAY V6.5 — Two-Phone Web Simulator'),
        actions: [
          const Text('Online'),
          Switch(
            value: _online,
            onChanged: (value) => setState(() => _online = value),
          ),
          const SizedBox(width: 8),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(32),
          child: Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'In-memory demo mesh/server • No real funds or network connections',
              style: TextStyle(color: Colors.white70),
            ),
          ),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final phoneWidth = (constraints.maxWidth - 36) / 2;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: List.generate(2, (index) {
                final phone = _phones[index];
                return SizedBox(
                  width: phoneWidth.clamp(340.0, 620.0).toDouble(),
                  child: Card(
                    margin: const EdgeInsets.all(8),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _buildPhone(phone, index),
                    ),
                  ),
                );
              }),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPhone(_DemoPhone phone, int index) {
    final request = _paymentRequest(index);
    final selected = _selectedRecipients[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(phone.name, style: Theme.of(context).textTheme.headlineSmall),
        Text('Balance: ${phone.balance.toStringAsFixed(4)} tBTC'),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: phone.contacts.any((item) => _contactKey(item) == _contactKey(selected ?? {}))
              ? _contactKey(selected!)
              : null,
          items: phone.contacts.map((contact) => DropdownMenuItem(
            value: _contactKey(contact),
            child: Text(contact['account_name']?.toString() ?? 'Contact'),
          )).toList(),
          onChanged: (key) {
            final matches = phone.contacts.where((item) => _contactKey(item) == key);
            if (matches.isNotEmpty) setState(() => _selectedRecipients[index] = matches.first);
          },
          decoration: const InputDecoration(labelText: 'Saved / discovered peers'),
        ),
        TextField(
          controller: _recipientControllers[index],
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Enter Name, Email, Address (tjp1...), Device ID, or jumpay://contact/...',
          ),
          onSubmitted: (_) => _resolve(index),
        ),
        Row(
          children: [
            Expanded(child: ElevatedButton.icon(
              onPressed: () => _resolve(index),
              icon: const Icon(Icons.person_search),
              label: const Text('Add / Resolve'),
            )),
            IconButton(
              tooltip: 'Paste',
              icon: const Icon(Icons.content_paste),
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (data?.text != null) {
                  _recipientControllers[index].text = data!.text!.trim();
                  await _resolve(index);
                }
              },
            ),
          ],
        ),
        if (selected != null)
          ListTile(
            dense: true,
            title: Text(selected['account_name']?.toString() ?? 'Selected contact'),
            subtitle: SelectableText(selected['address']?.toString() ?? ''),
          ),
        TextField(
          controller: _amountControllers[index],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Amount (tBTC)'),
        ),
        TextField(
          controller: _memoControllers[index],
          decoration: const InputDecoration(labelText: 'Memo'),
        ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: () => _send(index),
          icon: const Icon(Icons.bolt),
          label: Text(_online ? 'Send instantly via demo bus' : 'Queue payment offline'),
        ),
        if (_online)
          TextButton.icon(
            onPressed: () => _flushOutbox(index),
            icon: const Icon(Icons.sync),
            label: const Text('Retry queued payments'),
          ),
        const Divider(),
        Wrap(
          alignment: WrapAlignment.spaceAround,
          runSpacing: 12,
          children: [
            _qrCard('Contact card', phone.contactUri, 145),
            _qrCard('Payment request', request, 145),
          ],
        ),
        OutlinedButton.icon(
          onPressed: () => _copy(phone.contactUri),
          icon: const Icon(Icons.copy),
          label: const Text('Copy contact URI to other phone'),
        ),
        OutlinedButton.icon(
          onPressed: () => _copy(request),
          icon: const Icon(Icons.request_quote),
          label: const Text('Copy payment request to other phone'),
        ),
        const Divider(),
        Text('Outbox (${phone.outbox.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
        for (final tx in phone.outbox.reversed)
          ListTile(
            dense: true,
            leading: Icon(
              tx['delivered_via'] == 'QUEUED_OFFLINE' ? Icons.schedule : Icons.check_circle,
            ),
            title: Text('${tx['amount_display']} tBTC → ${tx['recipient_name'] ?? 'Pending recipient'}'),
            subtitle: Text(tx['delivered_via']?.toString() ?? ''),
          ),
      ],
    );
  }

  Widget _qrCard(String title, String value, double size) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.all(8),
            color: Colors.white,
            child: QrImageView(
              data: value,
              version: QrVersions.auto,
              size: size,
              backgroundColor: Colors.white,
            ),
          ),
        ],
      );
}

class _DemoPhone {
  _DemoPhone({
    required this.name,
    required this.crypto,
    required this.contactUri,
    required this.contacts,
  });

  final String name;
  final JumpayCryptoEngine crypto;
  final String contactUri;
  final List<Map<String, dynamic>> contacts;
  final List<Map<String, dynamic>> outbox = [];
  double balance = 1;
}
