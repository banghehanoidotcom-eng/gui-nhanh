import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'constants.dart';
import 'models.dart';
import 'utils.dart';

/// Yêu cầu gửi tệp đang chờ người dùng đồng ý.
class IncomingRequest {
  IncomingRequest({required this.senderIp, required this.sender, required this.files});

  final String senderIp;
  final DeviceInfo sender;
  final List<FileDto> files;
  final Completer<bool> _decision = Completer<bool>();

  /// Chuyển thành true khi yêu cầu hết hiệu lực (bên gửi huỷ / hết giờ) để hộp thoại tự đóng.
  final ValueNotifier<bool> closed = ValueNotifier<bool>(false);

  int get totalSize => files.fold<int>(0, (sum, f) => sum + f.size);
  Future<bool> get decision => _decision.future;

  void decide(bool accept) {
    if (!_decision.isCompleted) _decision.complete(accept);
  }

  void close() {
    decide(false);
    closed.value = true;
  }
}

class ReceiveFile {
  ReceiveFile(this.dto, this.token);

  final FileDto dto;
  final String token;
  int received = 0;
  FileStatus status = FileStatus.queued;
  String? savedPath;
  String? error;
}

enum ReceiveState { accepted, receiving, finished, canceledBySender, canceledByMe }

class ReceiveSession {
  ReceiveSession({
    required this.id,
    required this.senderIp,
    required this.sender,
    required this.files,
  });

  final String id;
  final String senderIp;
  final DeviceInfo sender;
  final Map<String, ReceiveFile> files;
  final SpeedMeter speed = SpeedMeter();
  ReceiveState state = ReceiveState.accepted;

  bool get isActive => state == ReceiveState.accepted || state == ReceiveState.receiving;
  int get totalBytes => files.values.fold<int>(0, (sum, f) => sum + f.dto.size);
  int get receivedBytes => files.values.fold<int>(0, (sum, f) => sum + f.received);
  int get doneCount => files.values.where((f) => f.status == FileStatus.done).length;
  int get failedCount => files.values.where((f) => f.status == FileStatus.failed).length;
  bool get allSettled => files.values
      .every((f) => f.status == FileStatus.done || f.status == FileStatus.failed);
}

class _Canceled implements Exception {
  const _Canceled();
}

/// Kích thước khối ghi xuống ổ đĩa khi nhận tệp.
const int _writeBlockSize = 1 << 20; // 1 MB

/// Máy chủ HTTP nhận tệp, nói giao thức LocalSend v2 (không mã hoá).
class ReceiveServer extends ChangeNotifier {
  ReceiveServer({
    required this.myInfo,
    required this.saveDir,
    required this.autoAccept,
    required this.pin,
    required this.onDevice,
    required this.onIncoming,
    required this.onSessionStarted,
    required this.onText,
    required this.onFileSaved,
    this.finalizeFile,
  });

  final DeviceInfo Function() myInfo;
  final String Function() saveDir;
  final bool Function() autoAccept;
  final String Function() pin;
  final void Function(String ip, DeviceInfo info) onDevice;

  /// Hiện hộp thoại hỏi người dùng; câu trả lời đi qua [IncomingRequest.decide].
  final void Function(IncomingRequest request) onIncoming;
  final void Function(ReceiveSession session) onSessionStarted;
  final void Function(DeviceInfo sender, String text) onText;
  final void Function(ReceiveSession session, ReceiveFile file) onFileSaved;

  /// Chạy sau khi một tệp đã nhận xong (ví dụ: chuyển ảnh/video vào Thư viện Android).
  /// Trả về đường dẫn cuối cùng của tệp.
  final Future<String> Function(String path, FileDto dto)? finalizeFile;

  HttpServer? _server;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  String? error;
  IncomingRequest? pending;
  ReceiveSession? session;

  bool get isRunning => _server != null;

  Future<void> start() async {
    final port = myInfo().port;
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      server.autoCompress = false;
      server.listen((req) => unawaited(_handle(req)), onError: (Object _) {});
      _server = server;
      error = null;
    } catch (e) {
      error = 'Không mở được cổng $port. Có thể ứng dụng đang mở ở một cửa sổ khác.\n($e)';
    }
    notifyListeners();
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  /// Người nhận bấm Huỷ.
  void cancelSession() {
    final s = session;
    if (s != null && s.isActive) {
      s.state = ReceiveState.canceledByMe;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.path;
      final isPost = req.method == 'POST';
      if (path == '$kApiBase/info') {
        await _json(req, 200, myInfo().toInfoJson());
      } else if (isPost && path == '$kApiBase/register') {
        await _register(req);
      } else if (isPost && path == '$kApiBase/prepare-upload') {
        await _prepareUpload(req);
      } else if (isPost && path == '$kApiBase/upload') {
        await _upload(req);
      } else if (isPost && path == '$kApiBase/cancel') {
        await _cancel(req);
      } else {
        await _json(req, 404, {'message': 'Not found'});
      }
    } catch (e) {
      try {
        await _json(req, 500, {'message': e.toString()});
      } catch (_) {}
    }
  }

  String _remoteIp(HttpRequest req) => req.connectionInfo?.remoteAddress.address ?? '';

  Future<void> _json(HttpRequest req, int status, [Object? body]) async {
    final res = req.response;
    res.statusCode = status;
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      res.headers.contentType = ContentType.json;
      res.contentLength = bytes.length;
      res.add(bytes);
    } else {
      res.contentLength = 0;
    }
    await res.close();
  }

  /// Từ chối và đóng kết nối (không cần đọc hết phần thân đang tải lên).
  Future<void> _reject(HttpRequest req, int status, String message) async {
    req.response.persistentConnection = false;
    await _json(req, status, {'message': message});
  }

  Future<Map<String, dynamic>?> _readJson(HttpRequest req) async {
    try {
      final text = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _register(HttpRequest req) async {
    final json = await _readJson(req);
    if (json == null) {
      await _json(req, 400, {'message': 'Invalid body'});
      return;
    }
    final info = DeviceInfo.fromJson(json);
    final ip = _remoteIp(req);
    if (ip.isNotEmpty && info.fingerprint.isNotEmpty && info.fingerprint != myInfo().fingerprint) {
      onDevice(ip, info);
    }
    await _json(req, 200, myInfo().toInfoJson());
  }

  Future<void> _prepareUpload(HttpRequest req) async {
    final ip = _remoteIp(req);
    final json = await _readJson(req);

    final requiredPin = pin();
    if (requiredPin.isNotEmpty && req.uri.queryParameters['pin'] != requiredPin) {
      await _json(req, 401, {'message': 'PIN required'});
      return;
    }
    final infoJson = json?['info'];
    final filesJson = json?['files'];
    if (infoJson is! Map || filesJson is! Map) {
      await _json(req, 400, {'message': 'Invalid body'});
      return;
    }

    // Phiên cũ của chính bên gửi này mà chưa nhận byte nào -> thay bằng phiên mới.
    final current = session;
    if (current != null && current.isActive && current.senderIp == ip && current.receivedBytes == 0) {
      current.state = ReceiveState.canceledBySender;
      notifyListeners();
    }
    if (pending != null || (session?.isActive ?? false)) {
      await _json(req, 409, {'message': 'Blocked by another session'});
      return;
    }

    final sender = DeviceInfo.fromJson(Map<String, dynamic>.from(infoJson));
    final files = <FileDto>[];
    filesJson.forEach((key, value) {
      if (value is Map) {
        files.add(FileDto.fromJson(Map<String, dynamic>.from(value), id: '$key'));
      }
    });
    if (files.isEmpty) {
      await _json(req, 400, {'message': 'No files'});
      return;
    }
    if (ip.isNotEmpty && sender.fingerprint.isNotEmpty) onDevice(ip, sender);

    // Tin nhắn văn bản: hiển thị ngay, không cần truyền tệp.
    if (files.length == 1 && files.first.isTextMessage) {
      onText(sender, files.first.preview ?? '');
      await _json(req, 204);
      return;
    }

    var accepted = autoAccept();
    if (!accepted) {
      final request = IncomingRequest(senderIp: ip, sender: sender, files: files);
      pending = request;
      notifyListeners();
      try {
        onIncoming(request);
        accepted = await request.decision.timeout(
          const Duration(minutes: 3),
          onTimeout: () => false,
        );
      } finally {
        request.close();
        if (identical(pending, request)) pending = null;
        notifyListeners();
      }
    }
    if (!accepted) {
      await _json(req, 403, {'message': 'Rejected'});
      return;
    }
    if (session?.isActive ?? false) {
      await _json(req, 409, {'message': 'Blocked by another session'});
      return;
    }

    final s = ReceiveSession(
      id: randomId(24),
      senderIp: ip,
      sender: sender,
      files: {for (final f in files) f.id: ReceiveFile(f, randomId(24))},
    );
    session = s;
    notifyListeners();
    onSessionStarted(s);
    try {
      await _json(req, 200, {
        'sessionId': s.id,
        'files': {for (final e in s.files.entries) e.key: e.value.token},
      });
    } catch (_) {
      // Bên gửi đã ngắt kết nối trong lúc chờ.
      s.state = ReceiveState.canceledBySender;
      notifyListeners();
    }
  }

  Future<void> _upload(HttpRequest req) async {
    final q = req.uri.queryParameters;
    final sessionId = q['sessionId'];
    final fileId = q['fileId'];
    final token = q['token'];
    if (sessionId == null || fileId == null || token == null) {
      await _reject(req, 400, 'Missing parameters');
      return;
    }
    final s = session;
    if (s == null || s.id != sessionId || !s.isActive) {
      await _reject(req, 409, 'No active session');
      return;
    }
    if (_remoteIp(req) != s.senderIp) {
      await _reject(req, 403, 'Invalid IP');
      return;
    }
    final f = s.files[fileId];
    if (f == null || f.token != token) {
      await _reject(req, 403, 'Invalid token');
      return;
    }
    if (f.status == FileStatus.transferring || f.status == FileStatus.done) {
      await _reject(req, 409, 'File already received');
      return;
    }

    s.state = ReceiveState.receiving;
    f.status = FileStatus.transferring;
    f.received = 0;
    notifyListeners();

    File? out;
    RandomAccessFile? raf;
    Future<void>? pendingWrite;
    try {
      final target = await createUniqueFile(saveDir(), safePathSegments(f.dto.fileName));
      out = target;
      final handle = await target.open(mode: FileMode.write);
      raf = handle;

      // Gom dữ liệu thành khối ~1 MB rồi mới ghi, và ghi song song với việc nhận tiếp.
      // Ghi từng mẩu nhỏ (vài KB) rồi đứng chờ là rất chậm, nhất là thư mục Download
      // trên Android (đi qua lớp FUSE) và khi Windows Defender quét từng lần ghi.
      final buffer = BytesBuilder(copy: false);
      Object? writeError;
      Future<void> startWrite(Uint8List block) => handle.writeFrom(block).then<void>(
            (_) {},
            onError: (Object e) => writeError = e,
          );
      await for (final chunk in req) {
        if (!s.isActive) throw const _Canceled();
        buffer.add(chunk);
        f.received += chunk.length;
        if (buffer.length >= _writeBlockSize) {
          final block = buffer.takeBytes();
          final previous = pendingWrite;
          if (previous != null) await previous; // chỉ chờ khi ổ đĩa chậm hơn mạng
          final err = writeError;
          if (err != null) throw err;
          pendingWrite = startWrite(block);
        }
        _progress(s);
      }
      final last = pendingWrite;
      pendingWrite = null;
      if (last != null) await last;
      final err = writeError;
      if (err != null) throw err;
      if (buffer.isNotEmpty) await handle.writeFrom(buffer.takeBytes());
      await handle.close();
      raf = null;
      var finalPath = target.path;
      final finalize = finalizeFile;
      if (finalize != null) {
        try {
          finalPath = await finalize(target.path, f.dto);
        } catch (_) {
          // Giữ tệp ở chỗ cũ nếu bước hoàn tất lỗi.
        }
      }
      f.status = FileStatus.done;
      f.savedPath = finalPath;
      onFileSaved(s, f);
      if (s.isActive && s.allSettled) s.state = ReceiveState.finished;
      notifyListeners();
      await _json(req, 200);
    } catch (e) {
      try {
        await pendingWrite;
      } catch (_) {}
      try {
        await raf?.close();
      } catch (_) {}
      try {
        final o = out;
        if (o != null && await o.exists()) await o.delete();
      } catch (_) {}
      debugPrint('GuiNhanh: nhận "${f.dto.fileName}" lỗi sau ${f.received} byte: $e');
      f.status = FileStatus.failed;
      f.error = e is _Canceled ? 'Đã huỷ' : e.toString();
      if (s.isActive && s.allSettled) s.state = ReceiveState.finished;
      notifyListeners();
      try {
        await _reject(req, 500, f.error ?? 'Error');
      } catch (_) {}
    }
  }

  Future<void> _cancel(HttpRequest req) async {
    final ip = _remoteIp(req);
    final id = req.uri.queryParameters['sessionId'];
    final p = pending;
    if (p != null && p.senderIp == ip) p.close();
    final s = session;
    if (s != null && s.isActive && s.senderIp == ip && (id == null || id == s.id)) {
      s.state = ReceiveState.canceledBySender;
    }
    notifyListeners();
    await _json(req, 200);
  }

  void _progress(ReceiveSession s) {
    final now = DateTime.now();
    if (now.difference(_lastNotify).inMilliseconds < 120) return;
    _lastNotify = now;
    s.speed.update(s.receivedBytes);
    notifyListeners();
  }
}
