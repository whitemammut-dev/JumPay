import 'lan_transport_stub.dart'
    if (dart.library.io) 'lan_transport_io.dart' as implementation;

typedef LanPacketCallback = void Function(
  Map<String, dynamic> packet,
  String transport,
);

class LanTransport {
  LanTransport({required LanPacketCallback onPacketReceived})
      : _implementation = implementation.LanTransport(
          onPacketReceived: onPacketReceived,
        );

  final implementation.LanTransport _implementation;

  Future<void> start(String deviceId, String contactUri) =>
      _implementation.start(deviceId, contactUri);

  Future<bool> send(Map<String, dynamic> packet, String peerIp) =>
      _implementation.send(packet, peerIp);

  void dispose() => _implementation.dispose();
}
