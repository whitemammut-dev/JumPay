import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:universal_ble/universal_ble.dart';

/// Multi-Transport Engine with BLE MTU Chunking, Runtime Permissions & Auto-Outbox Sync.
class MultiTransportRouter {
  static const String jumpayServiceUuid = '4a554d50-4159-4001-8000-000000006a01';
  static const String jumpayPacketCharUuid = '4a554d50-4159-4001-8000-000000006a02';
  static const int lanDiscoveryPort = 48767;
  static const int bleChunkPayloadSize = 160; // Safe below Android default 185/247 MTU

  final void Function(Map<String, dynamic> incomingPacket, String viaTransport) onPacketReceived;
  RawDatagramSocket? _udpSocket;
  ServerSocket? _tcpServer;
  Timer? _beaconTimer;

  // Reassembly buffer for chunked BLE writes: senderId -> {total, chunks}
  final Map<String, Map<int, String>> _bleReassembly = {};

  MultiTransportRouter({required this.onPacketReceived});

  Future<void> requestRuntimePermissions() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.bluetoothAdvertise,
      Permission.locationWhenInUse,
      Permission.camera,
    ].request();
  }

  Future<void> startOfflineListeners(String myDeviceId, String myContactUri) async {
    await requestRuntimePermissions();
    await _startLanListeners(myDeviceId, myContactUri);
    await _startBlePeripheral();
  }

  Future<void> _startLanListeners(String myDeviceId, String myContactUri) async {
    try {
      _tcpServer = await ServerSocket.bind(InternetAddress.anyIPv4, lanDiscoveryPort, shared: true);
      _tcpServer!.listen((Socket client) {
        final buffer = StringBuffer();
        client.cast<List<int>>().transform(utf8.decoder).listen(
          buffer.write,
          onDone: () {
            try {
              final msg = jsonDecode(buffer.toString()) as Map<String, dynamic>;
              onPacketReceived(msg, 'Wi-Fi / Hotspot Direct TCP');
            } catch (_) {}
            client.close();
          },
        );
      });

      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, lanDiscoveryPort, reuseAddress: true);
      _udpSocket!.broadcastEnabled = true;
      _udpSocket!.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final dg = _udpSocket!.receive();
          if (dg != null) {
            try {
              final decoded = jsonDecode(utf8.decode(dg.data)) as Map<String, dynamic>;
              if (decoded['type'] == 'JUMPAY_PEER_BEACON' && decoded['device_id'] != myDeviceId) {
                decoded['ip'] = dg.address.address;
                onPacketReceived(decoded, 'Wi-Fi / LAN Discovery');
              }
            } catch (_) {}
          }
        }
      });

      _beaconTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        final beacon = utf8.encode(jsonEncode({
          'type': 'JUMPAY_PEER_BEACON',
          'device_id': myDeviceId,
          'contact_uri': myContactUri,
        }));
        _udpSocket?.send(beacon, InternetAddress('255.255.255.255'), lanDiscoveryPort);
      });
    } catch (_) {}
  }

  Future<void> _startBlePeripheral() async {
    try {
      final capabilities = await UniversalBlePeripheral.getCapabilities();
      if (!capabilities.supportsPeripheralMode) return;

      UniversalBlePeripheral.setWriteRequestHandlers(
        (deviceId, characteristicId, offset, value) {
          try {
            if (value == null) return null;
            final frame = jsonDecode(utf8.decode(value)) as Map<String, dynamic>;
            final msgId = frame['m'] as String;
            final idx = frame['i'] as int;
            final total = frame['t'] as int;
            final chunk = frame['d'] as String;

            final bucket = _bleReassembly.putIfAbsent(msgId, () => {});
            bucket[idx] = chunk;

            if (bucket.length == total) {
              final fullJson = List.generate(total, (i) => bucket[i] ?? '').join();
              _bleReassembly.remove(msgId);
              final decoded = jsonDecode(fullJson) as Map<String, dynamic>;
              onPacketReceived(decoded, 'Bluetooth Low Energy (BLE Mesh)');
            }
          } catch (_) {}
          return PeripheralWriteRequestResult(
            value: value,
            offset: offset,
            status: 0,
          );
        },
      );

      await UniversalBlePeripheral.addService(
        BlePeripheralService(
          uuid: jumpayServiceUuid,
          characteristics: [
            BlePeripheralCharacteristic(
              uuid: jumpayPacketCharUuid,
              properties: [
                CharacteristicProperty.read,
                CharacteristicProperty.write,
                CharacteristicProperty.writeWithoutResponse,
                CharacteristicProperty.notify,
              ],
              permissions: [
                PeripheralAttributePermission.readable,
                PeripheralAttributePermission.writeable,
              ],
            ),
          ],
        ),
      );

      await UniversalBlePeripheral.startAdvertising(
        services: [jumpayServiceUuid],
        platformConfig: PeripheralPlatformConfig(
          android: PeripheralAndroidOptions(addManufacturerDataInScanResponse: true),
        ),
      );
    } catch (_) {}
  }

  Future<String> sendPacketMultiTransport({
    required Map<String, dynamic> packet,
    required String serverUrl,
    String? peerLanIp,
  }) async {
    // 1. Online Server (/v2/submit)
    if (serverUrl.isNotEmpty) {
      try {
        final resp = await http
            .post(
              Uri.parse('$serverUrl/v2/submit'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'packet_hex': packet['packet_hex']}),
            )
            .timeout(const Duration(seconds: 4));
        if (resp.statusCode == 200) {
          return 'Internet Server (HTTPS)';
        }
      } catch (_) {}
    }

    // 2. Direct Wi-Fi / Hotspot LAN TCP
    if (peerLanIp != null && peerLanIp.isNotEmpty) {
      try {
        final socket = await Socket.connect(peerLanIp, lanDiscoveryPort, timeout: const Duration(seconds: 3));
        socket.write(jsonEncode(packet));
        await socket.flush();
        await socket.close();
        return 'Wi-Fi / Hotspot Direct TCP';
      } catch (_) {}
    }

    // 3. Bluetooth Low Energy (BLE) with MTU Chunking
    try {
      final state = await UniversalBle.getBluetoothAvailabilityState();
      if (state == AvailabilityState.poweredOn) {
        final completer = Completer<String?>();
        final sub = UniversalBle.scanStream.listen((BleDevice device) {
          if (device.services.any((s) => s.toLowerCase() == jumpayServiceUuid)) {
            if (!completer.isCompleted) completer.complete(device.deviceId);
          }
        });
        await UniversalBle.startScan(scanFilter: ScanFilter(withServices: [jumpayServiceUuid]));
        final targetBleId = await completer.future.timeout(const Duration(seconds: 5), onTimeout: () => null);
        await UniversalBle.stopScan();
        await sub.cancel();

        if (targetBleId != null) {
          await UniversalBle.connect(targetBleId);
          await UniversalBle.discoverServices(targetBleId);

          final fullPayload = jsonEncode(packet);
          final msgId = (packet['tx_id'] as String).substring(0, 8);
          final totalChunks = (fullPayload.length / bleChunkPayloadSize).ceil();

          for (var i = 0; i < totalChunks; i++) {
            final start = i * bleChunkPayloadSize;
            final end = (start + bleChunkPayloadSize).clamp(0, fullPayload.length);
            final frame = jsonEncode({
              'm': msgId,
              'i': i,
              't': totalChunks,
              'd': fullPayload.substring(start, end),
            });
            await UniversalBle.writeValue(
              targetBleId,
              jumpayServiceUuid,
              jumpayPacketCharUuid,
              Uint8List.fromList(utf8.encode(frame)),
              BleOutputProperty.withResponse,
            );
          }
          await UniversalBle.disconnect(targetBleId);
          return 'Bluetooth Low Energy (BLE Chunked)';
        }
      }
    } catch (_) {}

    return 'QUEUED_OFFLINE';
  }

  void dispose() {
    _beaconTimer?.cancel();
    _udpSocket?.close();
    _tcpServer?.close();
  }
}
