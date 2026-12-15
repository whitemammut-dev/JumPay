import 'dart:async';
import 'dart:convert';
import 'dart:io';

class LanTransport {
  LanTransport({required this.onPacketReceived});

  static const int _port = 48767;

  final void Function(Map<String, dynamic> packet, String transport)
      onPacketReceived;
  RawDatagramSocket? _udpSocket;
  ServerSocket? _tcpServer;
  Timer? _beaconTimer;

  Future<void> start(String deviceId, String contactUri) async {
    try {
      _tcpServer = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        _port,
        shared: true,
      );
      _tcpServer!.listen((Socket client) {
        final buffer = StringBuffer();
        client.cast<List<int>>().transform(utf8.decoder).listen(
          buffer.write,
          onDone: () {
            try {
              final packet =
                  jsonDecode(buffer.toString()) as Map<String, dynamic>;
              onPacketReceived(packet, 'Wi-Fi / Hotspot Direct TCP');
            } catch (_) {}
            client.close();
          },
        );
      });

      _udpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        _port,
        reuseAddress: true,
      );
      _udpSocket!.broadcastEnabled = true;
      _udpSocket!.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = _udpSocket!.receive();
        if (datagram == null) return;
        try {
          final packet =
              jsonDecode(utf8.decode(datagram.data)) as Map<String, dynamic>;
          if (packet['type'] == 'JUMPAY_PEER_BEACON' &&
              packet['device_id'] != deviceId) {
            packet['ip'] = datagram.address.address;
            onPacketReceived(packet, 'Wi-Fi / LAN Discovery');
          }
        } catch (_) {}
      });

      _beaconTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        final beacon = utf8.encode(jsonEncode({
          'type': 'JUMPAY_PEER_BEACON',
          'device_id': deviceId,
          'contact_uri': contactUri,
        }));
        _udpSocket?.send(
          beacon,
          InternetAddress('255.255.255.255'),
          _port,
        );
      });
    } catch (_) {}
  }

  Future<bool> send(Map<String, dynamic> packet, String peerIp) async {
    final socket = await Socket.connect(
      peerIp,
      _port,
      timeout: const Duration(seconds: 3),
    );
    socket.write(jsonEncode(packet));
    await socket.flush();
    await socket.close();
    return true;
  }

  void dispose() {
    _beaconTimer?.cancel();
    _udpSocket?.close();
    _tcpServer?.close();
  }
}
