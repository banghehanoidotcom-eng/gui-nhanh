import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'constants.dart';
import 'http_util.dart';
import 'models.dart';
import 'platform_bridge.dart';
import 'utils.dart';

/// Tìm thiết bị trong mạng LAN:
/// 1. Multicast UDP 224.0.0.167:53317 (giống LocalSend).
/// 2. Dự phòng: quét các IP cùng dải mạng qua HTTP POST /register.
class DiscoveryService {
  DiscoveryService({required this.myInfo, required this.onDevice});

  final DeviceInfo Function() myInfo;
  final void Function(String ip, DeviceInfo info) onDevice;

  final HttpClient _client = createHttpClient(connectTimeout: const Duration(seconds: 2));
  RawDatagramSocket? _socket;
  bool _scanning = false;

  String? error;
  bool get scanning => _scanning;

  Future<void> start() async {
    await PlatformBridge.acquireMulticastLock();
    final port = myInfo().port;
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true);
      final group = InternetAddress(kMulticastGroup);
      var joined = false;
      try {
        final ifaces = await NetworkInterface.list(
          includeLoopback: false,
          type: InternetAddressType.IPv4,
        );
        for (final iface in ifaces) {
          try {
            socket.joinMulticast(group, iface);
            joined = true;
          } catch (_) {}
        }
      } catch (_) {}
      if (!joined) {
        try {
          socket.joinMulticast(group);
        } catch (_) {}
      }
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram != null) _onDatagram(datagram);
        },
        onError: (Object _) {},
      );
      _socket = socket;
      error = null;
    } catch (e) {
      error = 'Không mở được cổng UDP $port: $e';
    }
  }

  void _onDatagram(Datagram dg) {
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(utf8.decode(dg.data));
      if (decoded is! Map<String, dynamic>) return;
      json = decoded;
    } catch (_) {
      return;
    }
    final info = DeviceInfo.fromJson(json);
    if (info.fingerprint.isEmpty || info.fingerprint == myInfo().fingerprint) return;
    final ip = dg.address.address;
    onDevice(ip, info);
    final wantsAnswer = json['announce'] == true || json['announcement'] == true;
    if (wantsAnswer) unawaited(_answer(ip, info));
  }

  /// Trả lời một thiết bị vừa thông báo: ưu tiên HTTP /register, dự phòng UDP.
  Future<void> _answer(String ip, DeviceInfo peer) async {
    try {
      final res = await registerWith(ip, peer.port, peer.protocol);
      if (res != null) return;
    } catch (_) {}
    await sendAnnouncement(announce: false);
  }

  /// Gửi thông tin của mình tới /register của [ip]; trả về thông tin thiết bị đó.
  Future<DeviceInfo?> registerWith(
    String ip,
    int port,
    String protocol, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final uri = Uri(scheme: protocol, host: ip, port: port, path: '$kApiBase/register');
    final res = await postJson(_client, uri, myInfo().toJson(), timeout: timeout);
    if (res.statusCode != 200) return null;
    final j = res.json;
    if (j == null) return null;
    return DeviceInfo.fromJson(j, fallbackPort: port, fallbackProtocol: protocol)
        .copyWith(port: port, protocol: protocol);
  }

  /// Phát gói thông báo multicast trên từng card mạng.
  Future<void> sendAnnouncement({bool announce = true}) async {
    final info = myInfo();
    final payload = utf8.encode(jsonEncode(info.toJson(announce: announce)));
    final group = InternetAddress(kMulticastGroup);
    var sent = false;
    try {
      final ifaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          if (addr.type != InternetAddressType.IPv4) continue;
          if (addr.address.startsWith('169.254.')) continue;
          RawDatagramSocket? s;
          try {
            s = await RawDatagramSocket.bind(addr, 0);
            try {
              s.setRawOption(RawSocketOption(
                RawSocketOption.levelIPv4,
                RawSocketOption.IPv4MulticastInterface,
                addr.rawAddress,
              ));
            } catch (_) {}
            if (s.send(payload, group, info.port) > 0) sent = true;
          } catch (_) {
            // bỏ qua card mạng lỗi
          } finally {
            s?.close();
          }
        }
      }
    } catch (_) {}
    if (!sent) {
      try {
        _socket?.send(payload, group, info.port);
      } catch (_) {}
    }
  }

  /// Thông báo vài lần liên tiếp (gói UDP có thể bị rơi).
  Future<void> announceBurst() async {
    for (final delay in const [0, 600, 2000]) {
      if (delay > 0) await Future<void>.delayed(Duration(milliseconds: delay));
      await sendAnnouncement();
    }
  }

  /// Quét toàn bộ dải /24 của từng card mạng (dự phòng khi multicast bị chặn).
  Future<void> scan({void Function()? onStateChanged}) async {
    if (_scanning) return;
    _scanning = true;
    onStateChanged?.call();
    try {
      final ips = await localIPv4Addresses();
      final targets = <String>{};
      for (final ip in ips.take(4)) {
        final parts = ip.split('.');
        if (parts.length != 4) continue;
        final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
        for (var i = 1; i < 255; i++) {
          final t = '$prefix.$i';
          if (!ips.contains(t)) targets.add(t);
        }
      }
      final port = myInfo().port;
      await runPool<String>(targets.toList(), 64, (ip) => probe(ip, port: port));
    } finally {
      _scanning = false;
      onStateChanged?.call();
    }
  }

  /// Kiểm tra một IP có đang chạy Gửi Nhanh / LocalSend không.
  Future<bool> probe(
    String ip, {
    int port = kDefaultPort,
    Duration connectTimeout = const Duration(milliseconds: 900),
  }) async {
    try {
      final socket = await Socket.connect(ip, port, timeout: connectTimeout);
      socket.destroy();
    } catch (_) {
      return false;
    }
    for (final proto in const ['http', 'https']) {
      try {
        final info = await registerWith(ip, port, proto);
        if (info == null) continue;
        if (info.fingerprint == myInfo().fingerprint) return false;
        onDevice(ip, info);
        return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> dispose() async {
    _socket?.close();
    _socket = null;
    _client.close(force: true);
    await PlatformBridge.releaseMulticastLock();
  }
}
