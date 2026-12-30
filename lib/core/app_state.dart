import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../ui/dialogs.dart';
import '../ui/receive_progress_page.dart';
import 'constants.dart';
import 'discovery.dart';
import 'models.dart';
import 'platform_bridge.dart';
import 'receive_server.dart';
import 'sender.dart';
import 'settings.dart';
import 'utils.dart';

/// Trạng thái chung của ứng dụng (một thể hiện duy nhất).
class AppState extends ChangeNotifier {
  AppState._();

  static final AppState instance = AppState._();

  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();

  static const int tabReceive = 0;
  static const int tabSend = 1;
  static const int tabSettings = 2;

  /// Tab đang mở trên màn hình chính.
  final ValueNotifier<int> tabIndex = ValueNotifier<int>(tabReceive);

  late Settings settings;
  late String saveDir;
  late final DiscoveryService discovery;
  late final ReceiveServer server;

  final Map<String, Device> _devices = <String, Device>{};
  final List<SendItem> selection = <SendItem>[];
  final List<HistoryEntry> history = <HistoryEntry>[];
  List<String> localIps = <String>[];
  SendSession? currentSend;

  File? _historyFile;
  Future<void> _historyWrite = Future<void>.value();

  bool get scanning => discovery.scanning;

  List<Device> get devices {
    final list = _devices.values.toList();
    list.sort((a, b) => a.info.alias.toLowerCase().compareTo(b.info.alias.toLowerCase()));
    return list;
  }

  DeviceInfo get myInfo => DeviceInfo(
        alias: settings.alias,
        version: kProtocolVersion,
        deviceModel: Platform.isAndroid
            ? 'Android'
            : Platform.isWindows
                ? 'Windows'
                : Platform.isMacOS
                    ? 'macOS'
                    : Platform.operatingSystem,
        deviceType: (Platform.isAndroid || Platform.isIOS) ? DeviceType.mobile : DeviceType.desktop,
        fingerprint: settings.fingerprint,
        port: settings.port,
        protocol: 'http',
        download: false,
      );

  // ---------------------------------------------------------------------------
  // Khởi động

  Future<void> init() async {
    settings = await Settings.load();
    discovery = DiscoveryService(myInfo: () => myInfo, onDevice: _onDevice);
    server = ReceiveServer(
      myInfo: () => myInfo,
      saveDir: () => saveDir,
      autoAccept: () => settings.autoAccept,
      pin: () => settings.pin,
      onDevice: _onDevice,
      onIncoming: _showIncoming,
      onSessionStarted: _openReceivePage,
      onText: _onText,
      onFileSaved: _onFileSaved,
      finalizeFile: _finalizeReceivedFile,
    );

    if (Platform.isAndroid && settings.customSaveDir == null) {
      // Chỉ hiện hộp thoại xin quyền trên Android 10 trở xuống; không chờ quá lâu.
      await PlatformBridge.ensureStoragePermission()
          .timeout(const Duration(seconds: 90), onTimeout: () => false);
    }
    try {
      saveDir = settings.customSaveDir ?? await resolveDefaultSaveDir();
    } catch (_) {
      saveDir = joinPath(Directory.systemTemp.path, 'GuiNhanh');
    }

    await _loadHistory();
    server.addListener(_syncKeepAlive);
    await server.start();
    await discovery.start();
    localIps = await localIPv4Addresses();
    notifyListeners();
    unawaited(_initialDiscovery());
  }

  Future<void> _initialDiscovery() async {
    await discovery.announceBurst();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (_devices.isEmpty) await scan();
  }

  // ---------------------------------------------------------------------------
  // Thiết bị

  void _onDevice(String ip, DeviceInfo info) {
    if (info.fingerprint.isNotEmpty && info.fingerprint == settings.fingerprint) return;
    final key = info.fingerprint.isNotEmpty ? info.fingerprint : ip;
    final existing = _devices[key];
    if (existing != null) {
      existing.ip = ip;
      existing.info = info;
      existing.lastSeen = DateTime.now();
    } else {
      _devices[key] = Device(ip: ip, info: info);
    }
    notifyListeners();
  }

  Future<void> refreshDevices() async {
    _devices.clear();
    localIps = await localIPv4Addresses();
    notifyListeners();
    unawaited(discovery.announceBurst());
    await scan();
  }

  Future<void> scan() => discovery.scan(onStateChanged: notifyListeners);

  /// Thêm thiết bị bằng địa chỉ IP, ví dụ "192.168.1.20" hoặc "192.168.1.20:53317".
  Future<bool> addDeviceByIp(String input) async {
    var host = input.trim();
    var port = kDefaultPort;
    final colon = host.lastIndexOf(':');
    if (colon > 0) {
      port = int.tryParse(host.substring(colon + 1)) ?? kDefaultPort;
      host = host.substring(0, colon);
    }
    if (InternetAddress.tryParse(host) == null) return false;
    return discovery.probe(host, port: port, connectTimeout: const Duration(seconds: 3));
  }

  // ---------------------------------------------------------------------------
  // Chọn nội dung để gửi

  Future<void> pickFiles({bool media = false}) async {
    final picked = await FilePicker.pickFiles(type: media ? FileType.media : FileType.any);
    var added = 0;
    for (final pf in picked) {
      final item = await _itemFromPlatformFile(pf);
      if (item != null) {
        selection.add(item);
        added++;
      }
    }
    if (added > 0) notifyListeners();
  }

  Future<SendItem?> _itemFromPlatformFile(PlatformFile pf) async {
    final path = pf.path;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        return SendItem.file(file, size: await file.length(), name: pf.name);
      }
    }
    int? size;
    try {
      size = await pf.length();
    } catch (_) {}
    if (size != null) {
      return SendItem(
        name: pf.name,
        size: size,
        mime: mimeFromName(pf.name),
        open: () => pf.readAsByteStream(),
      );
    }
    final bytes = await pf.readAsBytes();
    return SendItem(
      name: pf.name,
      size: bytes.length,
      mime: mimeFromName(pf.name),
      open: () => Stream<List<int>>.value(bytes),
    );
  }

  /// Chọn cả thư mục (Windows). Giữ nguyên cấu trúc thư mục con khi gửi.
  Future<void> pickFolder() async {
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Chọn thư mục để gửi');
    if (dir == null) return;
    final items = await _itemsFromDirectory(dir);
    if (items.isEmpty) {
      toast('Thư mục trống.');
      return;
    }
    selection.addAll(items);
    notifyListeners();
  }

  /// Mọi tệp trong [dir] (kể cả thư mục con), tên dạng "TenThuMuc/con/tep.jpg".
  Future<List<SendItem>> _itemsFromDirectory(String dir) async {
    final root = Directory(dir);
    final rootName = baseName(dir).replaceAll(':', '');
    final items = <SendItem>[];
    await for (final entity in root.list(recursive: true, followLinks: false).handleError((Object _) {})) {
      if (entity is! File) continue;
      var rel = entity.path.substring(root.path.length).replaceAll('\\', '/');
      while (rel.startsWith('/')) {
        rel = rel.substring(1);
      }
      if (rel.isEmpty) continue;
      try {
        final size = await entity.length();
        items.add(SendItem.file(entity, size: size, name: rootName.isEmpty ? rel : '$rootName/$rel'));
      } catch (_) {}
    }
    return items;
  }

  void addText(String text) {
    if (text.trim().isEmpty) return;
    selection.add(SendItem.text(text));
    notifyListeners();
  }

  void removeItem(SendItem item) {
    selection.remove(item);
    notifyListeners();
  }

  void clearSelection() {
    selection.clear();
    // Android: file_picker có thể chép tệp vào bộ nhớ đệm; dọn khi không còn lượt gửi nào.
    if (Platform.isAndroid && !(currentSend?.isActive ?? false)) {
      try {
        unawaited(FilePicker.clearTemporaryFiles().catchError((Object _) {}));
      } catch (_) {}
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Nội dung từ bên ngoài: "Chia sẻ" (Android) và kéo thả từ File Explorer (Windows)

  /// Gọi một lần sau khi giao diện đã hiện. [launchArgs]: đường dẫn tệp truyền vào khi
  /// mở app (Windows: menu "Gửi tới" lúc app chưa chạy).
  Future<void> startShareListener([List<String> launchArgs = const <String>[]]) async {
    PlatformBridge.listenForDrops(_onDropped);
    PlatformBridge.listenForShares(
      onShare: _onShared,
      onPreparing: (count) => toast('Đang chuẩn bị $count tệp được chia sẻ…'),
    );
    final initial = await PlatformBridge.getInitialShare();
    if (initial != null && !initial.isEmpty) _onShared(initial);
    final opened = await PlatformBridge.getInitialFiles();
    final paths = <String>[...launchArgs, ...opened]
        .where((p) => p.isNotEmpty && FileSystemEntity.typeSync(p) != FileSystemEntityType.notFound)
        .toList();
    if (paths.isNotEmpty) await _onDropped(paths);
  }

  void _onShared(SharedPayload payload) {
    final items = <SendItem>[];
    for (final f in payload.files) {
      final file = File(f.path);
      if (!file.existsSync()) continue;
      final size = f.size > 0 ? f.size : file.lengthSync();
      items.add(SendItem.file(file, size: size, name: f.name));
    }
    final text = payload.text;
    if (payload.files.isEmpty && text != null && text.trim().isNotEmpty) {
      items.add(SendItem.text(text));
    }
    _addExternalItems(items);
  }

  Future<void> _onDropped(List<String> paths) async {
    final items = <SendItem>[];
    for (final path in paths) {
      try {
        if (await FileSystemEntity.isDirectory(path)) {
          items.addAll(await _itemsFromDirectory(path));
        } else {
          final file = File(path);
          if (await file.exists()) items.add(SendItem.file(file, size: await file.length()));
        }
      } catch (_) {}
    }
    _addExternalItems(items);
  }

  void _addExternalItems(List<SendItem> items) {
    if (items.isEmpty) {
      toast('Không đọc được nội dung (hoặc thư mục trống).');
      return;
    }
    selection.addAll(items);

    // Về màn hình chính, tab Gửi (trừ khi đang có lượt truyền dở hoặc hộp thoại nhận tệp).
    final busy = (currentSend?.isActive ?? false) ||
        (server.session?.isActive ?? false) ||
        server.pending != null;
    if (!busy) navigatorKey.currentState?.popUntil((route) => route.isFirst);
    tabIndex.value = tabSend;
    notifyListeners();

    final n = items.length;
    toast(n == 1 ? 'Đã thêm 1 mục. Bấm vào thiết bị để gửi.' : 'Đã thêm $n mục. Bấm vào thiết bị để gửi.');
    if (_devices.isEmpty && !scanning) unawaited(refreshDevices());
  }

  SendSession? startSend(Device target) {
    if (selection.isEmpty) return null;
    final s = SendSession(target: target, items: List<SendItem>.of(selection), myInfo: myInfo);
    currentSend = s;
    s.addListener(_syncKeepAlive);
    unawaited(s.start());
    _syncKeepAlive();
    return s;
  }

  // ---------------------------------------------------------------------------
  // Android: không để việc tắt màn hình làm ngừng truyền tệp

  bool _keepAliveOn = false;
  DateTime _keepAliveShownAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Đang có lượt gửi hoặc nhận dở.
  bool get transferActive => (currentSend?.isActive ?? false) || (server.session?.isActive ?? false);

  /// Gọi mỗi khi tiến trình gửi/nhận thay đổi: bật, cập nhật (tối đa 1 lần/giây) hoặc tắt
  /// dịch vụ nền + wake lock + Wi-Fi lock bên Android.
  void _syncKeepAlive() {
    if (!Platform.isAndroid) return;
    if (!transferActive) {
      if (_keepAliveOn) {
        debugPrint('GuiNhanh: hết lượt truyền -> tắt giữ chạy nền');
        _keepAliveOn = false;
        unawaited(PlatformBridge.stopTransferKeepAlive());
      }
      return;
    }
    final now = DateTime.now();
    if (_keepAliveOn && now.difference(_keepAliveShownAt).inMilliseconds < 1000) return;
    if (!_keepAliveOn) debugPrint('GuiNhanh: bắt đầu truyền -> bật giữ chạy nền');
    _keepAliveOn = true;
    _keepAliveShownAt = now;

    final r = server.session;
    if (r != null && r.isActive) {
      final total = r.totalBytes;
      final done = r.receivedBytes;
      final speed = r.speed.bytesPerSecond;
      unawaited(PlatformBridge.showTransferKeepAlive(
        title: 'Đang nhận từ ${r.sender.alias}',
        text: '${r.doneCount}/${r.files.length} tệp · ${formatBytes(done)} / ${formatBytes(total)}'
            '${speed > 0 ? ' · ${formatBytes(speed)}/s' : ''}',
        percent: total > 0 ? (done * 100 ~/ total) : -1,
      ));
      return;
    }
    final s = currentSend;
    if (s == null) return;
    final waiting = s.state != SendState.sending;
    final total = s.totalBytes;
    final done = s.sentBytes;
    final speed = s.speed.bytesPerSecond;
    unawaited(PlatformBridge.showTransferKeepAlive(
      title: 'Đang gửi tới ${s.target.info.alias}',
      text: waiting
          ? 'Đang chờ bên nhận đồng ý…'
          : '${s.doneCount}/${s.files.length} tệp · ${formatBytes(done)} / ${formatBytes(total)}'
              '${speed > 0 ? ' · ${formatBytes(speed)}/s' : ''}',
      percent: (waiting || total <= 0) ? -1 : (done * 100 ~/ total),
      upload: true,
    ));
  }

  // ---------------------------------------------------------------------------
  // Nhận

  BuildContext? get _dialogContext => navigatorKey.currentState?.overlay?.context;

  void _showIncoming(IncomingRequest request) {
    final ctx = _dialogContext;
    if (ctx == null) {
      request.decide(false);
      return;
    }
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (_) => IncomingRequestDialog(request: request),
    ).then((_) => request.decide(false)));
  }

  void _openReceivePage(ReceiveSession session) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    unawaited(nav.push(MaterialPageRoute<void>(
      builder: (_) => ReceiveProgressPage(server: server, session: session),
    )));
  }

  void _onText(DeviceInfo sender, String text) {
    _addHistory(HistoryEntry(
      fileName: 'Tin nhắn',
      size: utf8.encode(text).length,
      from: sender.alias,
      time: DateTime.now(),
      text: text,
    ));
    final ctx = _dialogContext;
    if (ctx == null) return;
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(showDialog<void>(
      context: ctx,
      builder: (_) => TextMessageDialog(from: sender.alias, text: text),
    ));
  }

  /// Android: ảnh và video nhận được tự vào Thư viện (nếu bật trong Cài đặt).
  Future<String> _finalizeReceivedFile(String path, FileDto dto) async {
    if (!Platform.isAndroid || !settings.saveMediaToGallery) return path;
    final mime = mimeFromName(path);
    if (!mime.startsWith('image/') && !mime.startsWith('video/')) return path;
    return PlatformBridge.moveToGallery(path, mime);
  }

  void _onFileSaved(ReceiveSession session, ReceiveFile file) {
    _addHistory(HistoryEntry(
      fileName: baseName(file.savedPath ?? file.dto.fileName),
      size: file.dto.size,
      from: session.sender.alias,
      time: DateTime.now(),
      path: file.savedPath,
    ));
  }

  // ---------------------------------------------------------------------------
  // Lịch sử

  Future<void> _loadHistory() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File(joinPath(dir.path, 'history.json'));
      _historyFile = f;
      if (await f.exists()) {
        final decoded = jsonDecode(await f.readAsString());
        if (decoded is List) {
          for (final e in decoded) {
            final h = HistoryEntry.fromJson(e);
            if (h != null) history.add(h);
          }
        }
      }
    } catch (_) {}
  }

  void _addHistory(HistoryEntry entry) {
    history.insert(0, entry);
    if (history.length > 200) history.removeRange(200, history.length);
    notifyListeners();
    _saveHistory();
  }

  void clearHistory() {
    history.clear();
    notifyListeners();
    _saveHistory();
  }

  void _saveHistory() {
    final f = _historyFile;
    if (f == null) return;
    final data = jsonEncode(history.map((e) => e.toJson()).toList());
    _historyWrite = _historyWrite.then((_) => f.writeAsString(data)).catchError((Object _) => f);
  }

  Future<void> openHistoryEntry(HistoryEntry entry) async {
    final ctx = _dialogContext;
    if (entry.isText) {
      if (ctx != null) {
        await showDialog<void>(
          context: ctx,
          builder: (_) => TextMessageDialog(from: entry.from, text: entry.text ?? ''),
        );
      }
      return;
    }
    await openReceivedFile(entry.path);
  }

  Future<void> openReceivedFile(String? path) async {
    if (path == null || !await File(path).exists()) {
      toast('Không tìm thấy tệp (có thể đã bị xoá hoặc di chuyển).');
      return;
    }
    try {
      await PlatformBridge.openFile(path);
    } catch (e) {
      toast('Không mở được tệp: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Cài đặt

  Future<void> setAlias(String alias) async {
    final v = alias.trim();
    if (v.isEmpty) return;
    settings.alias = v;
    await settings.save();
    notifyListeners();
    unawaited(discovery.announceBurst());
  }

  Future<void> setAutoAccept(bool value) async {
    settings.autoAccept = value;
    await settings.save();
    notifyListeners();
  }

  Future<void> setSaveMediaToGallery(bool value) async {
    settings.saveMediaToGallery = value;
    await settings.save();
    notifyListeners();
  }

  Future<void> setPin(String pin) async {
    settings.pin = pin.trim();
    await settings.save();
    notifyListeners();
  }

  Future<void> setSaveDir(String? dir) async {
    settings.customSaveDir = dir;
    saveDir = dir ?? await resolveDefaultSaveDir();
    await settings.save();
    notifyListeners();
  }

  void toast(String message) {
    messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}
