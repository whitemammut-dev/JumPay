class LanTransport {
  LanTransport({required this.onPacketReceived});

  final void Function(Map<String, dynamic> packet, String transport)
      onPacketReceived;

  Future<void> start(String deviceId, String contactUri) async {}

  Future<bool> send(Map<String, dynamic> packet, String peerIp) async => false;

  void dispose() {}
}
