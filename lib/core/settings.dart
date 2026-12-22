import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'constants.dart';
import 'utils.dart';

/// Cài đặt được lưu thành settings.json trong thư mục dữ liệu của ứng dụng.
class Settings {
  Settings._({
    required File file,
    required this.alias,
    required this.fingerprint,
    required this.customSaveDir,
    required this.autoAccept,
    required this.saveMediaToGallery,
    required this.pin,
    required this.port,
  }) : _file = file;

  final File _file;
  String alias;
  final String fingerprint;
  String? customSaveDir;
  bool autoAccept;

  /// Android: đưa ảnh/video nhận được vào Thư viện (album GuiNhanh).
  bool saveMediaToGallery;
  String pin;
  int port;

  static Future<Settings> load() async {
    Directory dir;
    try {
      dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
    } catch (_) {
      dir = Directory.systemTemp;
    }
    final file = File(joinPath(dir.path, 'settings.json'));
    var j = <String, dynamic>{};
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) j = decoded;
      }
    } catch (_) {}

    String? readString(String key) {
      final v = j[key];
      return (v is String && v.trim().isNotEmpty) ? v : null;
    }

    final port = j['port'];
    final settings = Settings._(
      file: file,
      alias: readString('alias') ?? randomAlias(),
      fingerprint: readString('fingerprint') ?? randomId(32),
      customSaveDir: readString('saveDir'),
      autoAccept: j['autoAccept'] == true,
      saveMediaToGallery: j['saveMediaToGallery'] != false,
      pin: readString('pin') ?? '',
      port: (port is int && port > 0 && port < 65536) ? port : kDefaultPort,
    );
    await settings.save();
    return settings;
  }

  Future<void> save() async {
    try {
      await _file.writeAsString(jsonEncode(<String, dynamic>{
        'alias': alias,
        'fingerprint': fingerprint,
        'saveDir': customSaveDir,
        'autoAccept': autoAccept,
        'saveMediaToGallery': saveMediaToGallery,
        'pin': pin,
        'port': port,
      }));
    } catch (_) {}
  }
}

Future<bool> _canWrite(String dir) async {
  try {
    await Directory(dir).create(recursive: true);
    final probe = File(joinPath(dir, '.gn_${randomId(6)}'));
    await probe.writeAsString('ok');
    await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}

/// Thư mục lưu mặc định:
/// - Android: bộ nhớ trong/Download/GuiNhanh (dự phòng: thư mục riêng của app)
/// - Windows: Downloads\GuiNhanh
Future<String> resolveDefaultSaveDir() async {
  if (Platform.isAndroid) {
    const publicDir = '/storage/emulated/0/Download/GuiNhanh';
    if (await _canWrite(publicDir)) return publicDir;
    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final p = joinPath(ext.path, 'GuiNhanh');
        if (await _canWrite(p)) return p;
      }
    } catch (_) {}
    final docs = await getApplicationDocumentsDirectory();
    return joinPath(docs.path, 'GuiNhanh');
  }
  Directory? downloads;
  try {
    downloads = await getDownloadsDirectory();
  } catch (_) {}
  final base = downloads?.path ??
      joinPath(Platform.environment['USERPROFILE'] ?? Directory.current.path, 'Downloads');
  return joinPath(base, 'GuiNhanh');
}
