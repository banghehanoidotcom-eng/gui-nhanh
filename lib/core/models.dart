import 'constants.dart';
import 'utils.dart';

enum DeviceType { mobile, desktop, web, headless, server }

DeviceType deviceTypeFrom(Object? value) {
  switch (value) {
    case 'mobile':
      return DeviceType.mobile;
    case 'web':
      return DeviceType.web;
    case 'headless':
      return DeviceType.headless;
    case 'server':
      return DeviceType.server;
    default:
      return DeviceType.desktop;
  }
}

String? _str(Object? v) => v is String ? v : null;

int? _int(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

/// Thông tin một thiết bị theo giao thức LocalSend v2.
class DeviceInfo {
  const DeviceInfo({
    required this.alias,
    required this.version,
    required this.deviceModel,
    required this.deviceType,
    required this.fingerprint,
    required this.port,
    required this.protocol,
    required this.download,
  });

  final String alias;
  final String version;
  final String? deviceModel;
  final DeviceType deviceType;
  final String fingerprint;
  final int port;

  /// "http" hoặc "https".
  final String protocol;
  final bool download;

  factory DeviceInfo.fromJson(
    Map<String, dynamic> j, {
    int fallbackPort = kDefaultPort,
    String fallbackProtocol = 'https',
  }) {
    final proto = _str(j['protocol']);
    return DeviceInfo(
      alias: _str(j['alias']) ?? 'Thiết bị lạ',
      version: _str(j['version']) ?? '2.0',
      deviceModel: _str(j['deviceModel']),
      deviceType: deviceTypeFrom(j['deviceType']),
      fingerprint: _str(j['fingerprint']) ?? '',
      port: _int(j['port']) ?? fallbackPort,
      protocol: proto == 'http' ? 'http' : (proto == 'https' ? 'https' : fallbackProtocol),
      download: j['download'] == true,
    );
  }

  /// Dùng cho multicast, /register (gửi đi) và trường "info" của prepare-upload.
  Map<String, dynamic> toJson({bool? announce}) => <String, dynamic>{
        'alias': alias,
        'version': version,
        'deviceModel': deviceModel,
        'deviceType': deviceType.name,
        'fingerprint': fingerprint,
        'port': port,
        'protocol': protocol,
        'download': download,
        if (announce != null) 'announce': announce,
        if (announce != null) 'announcement': announce,
      };

  /// Dùng cho phản hồi /register và /info.
  Map<String, dynamic> toInfoJson() => <String, dynamic>{
        'alias': alias,
        'version': version,
        'deviceModel': deviceModel,
        'deviceType': deviceType.name,
        'fingerprint': fingerprint,
        'download': download,
      };

  DeviceInfo copyWith({String? alias, int? port, String? protocol}) => DeviceInfo(
        alias: alias ?? this.alias,
        version: version,
        deviceModel: deviceModel,
        deviceType: deviceType,
        fingerprint: fingerprint,
        port: port ?? this.port,
        protocol: protocol ?? this.protocol,
        download: download,
      );
}

/// Thiết bị đã tìm thấy trong mạng.
class Device {
  Device({required this.ip, required this.info}) : lastSeen = DateTime.now();

  String ip;
  DeviceInfo info;
  DateTime lastSeen;

  String get key => info.fingerprint.isNotEmpty ? info.fingerprint : ip;
}

/// Mô tả một tệp trong yêu cầu prepare-upload.
class FileDto {
  const FileDto({
    required this.id,
    required this.fileName,
    required this.size,
    required this.fileType,
    this.sha256,
    this.preview,
  });

  final String id;
  final String fileName;
  final int size;
  final String fileType;
  final String? sha256;
  final String? preview;

  /// LocalSend gửi tin nhắn văn bản dưới dạng 1 "tệp" text/plain có preview.
  bool get isTextMessage => (fileType == 'text/plain' || fileType == 'text') && preview != null;

  factory FileDto.fromJson(Map<String, dynamic> j, {String? id}) => FileDto(
        id: id ?? _str(j['id']) ?? randomId(8),
        fileName: _str(j['fileName']) ?? 'tep',
        size: _int(j['size']) ?? 0,
        fileType: _str(j['fileType']) ?? 'application/octet-stream',
        sha256: _str(j['sha256']),
        preview: _str(j['preview']),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'fileName': fileName,
        'size': size,
        'fileType': fileType,
        'sha256': sha256,
        'preview': preview,
      };
}

enum FileStatus { queued, transferring, done, failed, skipped }

/// Một mục trong lịch sử nhận.
class HistoryEntry {
  HistoryEntry({
    required this.fileName,
    required this.size,
    required this.from,
    required this.time,
    this.path,
    this.text,
  });

  final String fileName;
  final int size;
  final String from;
  final DateTime time;
  final String? path;
  final String? text;

  bool get isText => text != null;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fileName': fileName,
        'size': size,
        'from': from,
        'time': time.toIso8601String(),
        'path': path,
        'text': text,
      };

  static HistoryEntry? fromJson(Object? o) {
    if (o is! Map) return null;
    final time = DateTime.tryParse('${o['time']}');
    final name = o['fileName'];
    if (time == null || name is! String) return null;
    return HistoryEntry(
      fileName: name,
      size: _int(o['size']) ?? 0,
      from: _str(o['from']) ?? '',
      time: time,
      path: _str(o['path']),
      text: _str(o['text']),
    );
  }
}
