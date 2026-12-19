import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'constants.dart';
import 'http_util.dart';
import 'models.dart';
import 'utils.dart';

/// Một mục đã chọn để gửi (tệp hoặc tin nhắn văn bản).
class SendItem {
  SendItem({
    required this.name,
    required this.size,
    required this.mime,
    required this.open,
    this.text,
    this.localPath,
  }) : id = randomId(16);

  factory SendItem.text(String text) {
    final bytes = utf8.encode(text);
    return SendItem(
      name: '${randomId(12)}.txt',
      size: bytes.length,
      mime: 'text/plain',
      open: () => Stream<List<int>>.value(bytes),
      text: text,
    );
  }

  factory SendItem.file(File file, {required int size, String? name}) {
    final n = name ?? baseName(file.path);
    return SendItem(
      name: n,
      size: size,
      mime: mimeFromName(n),
      open: () => _readInBlocks(file),
      localPath: file.path,
    );
  }

  final String id;

  /// Tên tệp; có thể chứa thư mục con dạng "ThuMuc/anh.jpg".
  final String name;
  final int size;
  final String mime;
  final Stream<List<int>> Function() open;
  final String? text;
  final String? localPath;

  bool get isText => text != null;

  FileDto toDto() => FileDto(id: id, fileName: name, size: size, fileType: mime, preview: text);
}

/// Đọc tệp theo khối lớn để gửi qua mạng nhanh hơn.
Stream<List<int>> _readInBlocks(File file) async* {
  final raf = await file.open();
  try {
    while (true) {
      final block = await raf.read(_readBlockSize);
      if (block.isEmpty) break;
      yield block;
    }
  } finally {
    await raf.close();
  }
}

const int _readBlockSize = 512 * 1024;

/// Số tệp gửi cùng lúc (giao thức LocalSend cho phép tải lên song song).
const int _parallelUploads = 3;

class SendFileProgress {
  SendFileProgress(this.item);

  final SendItem item;
  int sent = 0;
  FileStatus status = FileStatus.queued;
  String? error;
}

enum SendState { connecting, waiting, sending, finished, rejected, busy, pinRequired, failed, canceled }

/// Một lượt gửi tới một thiết bị.
class SendSession extends ChangeNotifier {
  SendSession({required this.target, required List<SendItem> items, required this.myInfo})
      : files = items.map(SendFileProgress.new).toList();

  final Device target;
  final DeviceInfo myInfo;
  final List<SendFileProgress> files;
  final SpeedMeter speed = SpeedMeter();

  SendState state = SendState.connecting;
  String? error;
  int pinAttempts = 0;

  String? _remoteSessionId;
  final Set<HttpClientRequest> _active = <HttpClientRequest>{};
  bool _canceled = false;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  int get totalBytes => files.fold<int>(0, (sum, f) => sum + f.item.size);
  int get sentBytes => files.fold<int>(0, (sum, f) => sum + f.sent);
  int get doneCount => files.where((f) => f.status == FileStatus.done).length;
  bool get isActive =>
      state == SendState.connecting || state == SendState.waiting || state == SendState.sending;

  Uri _uri(String endpoint, [Map<String, String>? query]) => Uri(
        scheme: target.info.protocol,
        host: target.ip,
        port: target.info.port,
        path: '$kApiBase/$endpoint',
        queryParameters: (query == null || query.isEmpty) ? null : query,
      );

  Future<void> start({String? pin}) async {
    if (_canceled) return;
    if (pin != null) pinAttempts++;
    state = SendState.connecting;
    error = null;
    _remoteSessionId = null;
    speed.reset();
    for (final f in files) {
      f.sent = 0;
      f.status = FileStatus.queued;
      f.error = null;
    }
    _notify(force: true);

    final client = createHttpClient(connectTimeout: const Duration(seconds: 8));
    try {
      await _run(client, pin);
    } finally {
      client.close();
    }
  }

  Future<void> _run(HttpClient client, String? pin) async {
    final body = <String, dynamic>{
      'info': myInfo.toJson(),
      'files': {for (final f in files) f.item.id: f.item.toDto().toJson()},
    };
    final uri = _uri('prepare-upload', (pin != null && pin.isNotEmpty) ? {'pin': pin} : null);

    SimpleResponse res;
    try {
      res = await postJson(
        client,
        uri,
        body,
        timeout: const Duration(minutes: 5),
        onRequest: (r) {
          _active.add(r);
          if (state == SendState.connecting) {
            state = SendState.waiting;
            _notify(force: true);
          }
        },
      );
    } catch (e) {
      _active.clear();
      if (_canceled) return;
      _fail('Không kết nối được tới "${target.info.alias}" (${target.ip}).\n'
          'Hãy kiểm tra hai thiết bị đang dùng chung một mạng Wi-Fi.\n\nChi tiết: $e');
      return;
    }
    _active.clear();
    if (_canceled) return;

    switch (res.statusCode) {
      case 200:
        break;
      case 204:
        // Bên nhận không cần tệp (ví dụ tin nhắn văn bản đã hiển thị).
        for (final f in files) {
          f.status = FileStatus.done;
          f.sent = f.item.size;
        }
        state = SendState.finished;
        _notify(force: true);
        return;
      case 401:
        state = SendState.pinRequired;
        _notify(force: true);
        return;
      case 403:
        state = SendState.rejected;
        _notify(force: true);
        return;
      case 409:
        state = SendState.busy;
        _notify(force: true);
        return;
      case 429:
        _fail('Bên nhận đang nhận quá nhiều yêu cầu. Hãy thử lại sau ít phút.');
        return;
      default:
        _fail('Bên nhận báo lỗi (mã ${res.statusCode}).');
        return;
    }

    final j = res.json;
    final sessionId = j?['sessionId'];
    final tokensRaw = j?['files'];
    if (sessionId is! String || tokensRaw is! Map) {
      _fail('Phản hồi không hợp lệ từ bên nhận.');
      return;
    }
    _remoteSessionId = sessionId;
    final tokens = <String, String>{};
    tokensRaw.forEach((k, v) {
      tokens['$k'] = '$v';
    });

    state = SendState.sending;
    _notify(force: true);

    final queue = <SendFileProgress>[];
    for (final f in files) {
      if (tokens.containsKey(f.item.id)) {
        queue.add(f);
      } else {
        f.status = FileStatus.skipped; // bên nhận không chọn tệp này
      }
    }

    // Gửi song song tối đa [_parallelUploads] tệp: nhanh hơn hẳn khi gửi nhiều tệp nhỏ (ảnh).
    final String sid = sessionId;
    var next = 0;
    var receiverStopped = false;
    Future<void> worker() async {
      while (!_canceled && !receiverStopped && next < queue.length) {
        final f = queue[next++];
        final code = await _uploadOne(client, f, sid, tokens[f.item.id]!);
        // 403/409: phiên đã bị bên nhận huỷ -> dừng các tệp còn lại.
        if (code == 403 || code == 409) receiverStopped = true;
      }
    }

    final workers = queue.length < _parallelUploads ? queue.length : _parallelUploads;
    await Future.wait(List<Future<void>>.generate(workers, (_) => worker()));
    if (_canceled) return;
    if (receiverStopped) {
      for (final f in queue) {
        if (f.status == FileStatus.queued) {
          f.status = FileStatus.failed;
          f.error = 'Bên nhận đã huỷ';
        }
      }
    }

    final failed = files.where((f) => f.status == FileStatus.failed).length;
    if (failed > 0) {
      state = SendState.failed;
      error = failed == files.length
          ? 'Không gửi được tệp nào. Bên nhận có thể đã huỷ hoặc mất kết nối.'
          : 'Có $failed/${files.length} tệp gửi không thành công.';
    } else {
      state = SendState.finished;
    }
    _notify(force: true);
  }

  /// Trả về mã HTTP, hoặc null nếu lỗi kết nối.
  Future<int?> _uploadOne(HttpClient client, SendFileProgress f, String sessionId, String token) async {
    f.status = FileStatus.transferring;
    f.sent = 0;
    _notify(force: true);
    final uri = _uri('upload', {'sessionId': sessionId, 'fileId': f.item.id, 'token': token});
    HttpClientRequest? req;
    try {
      req = await client.postUrl(uri);
      _active.add(req);
      req.headers.contentType = ContentType.binary;
      req.contentLength = f.item.size;
      await req.addStream(f.item.open().map((chunk) {
        f.sent += chunk.length;
        _notify();
        return chunk;
      }));
      final res = await req.close();
      await res.drain<void>();
      _active.remove(req);
      if (res.statusCode == 200) {
        f.status = FileStatus.done;
        f.sent = f.item.size;
      } else {
        f.status = FileStatus.failed;
        f.error = 'Bên nhận báo lỗi (mã ${res.statusCode})';
      }
      _notify(force: true);
      return res.statusCode;
    } catch (e) {
      if (req != null) _active.remove(req);
      f.status = FileStatus.failed;
      f.error = _canceled ? 'Đã huỷ' : e.toString();
      _notify(force: true);
      return null;
    }
  }

  Future<void> cancel() async {
    if (!isActive) return;
    _canceled = true;
    state = SendState.canceled;
    for (final f in files) {
      if (f.status == FileStatus.queued || f.status == FileStatus.transferring) {
        f.status = FileStatus.failed;
        f.error = 'Đã huỷ';
      }
    }
    _notify(force: true);
    for (final r in _active.toList()) {
      try {
        r.abort();
      } catch (_) {}
    }
    _active.clear();
    final sid = _remoteSessionId;
    final client = createHttpClient(connectTimeout: const Duration(seconds: 3));
    try {
      await postJson(
        client,
        _uri('cancel', sid == null ? null : {'sessionId': sid}),
        null,
        timeout: const Duration(seconds: 3),
      );
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  void _fail(String message) {
    state = SendState.failed;
    error = message;
    _notify(force: true);
  }

  void _notify({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastNotify).inMilliseconds < 120) return;
    _lastNotify = now;
    speed.update(sentBytes);
    notifyListeners();
  }
}
