import 'dart:io';

import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';

import 'utils.dart';

/// Một tệp được ứng dụng khác chia sẻ sang (đã chép vào bộ nhớ đệm của app).
class SharedFile {
  const SharedFile({required this.path, required this.name, required this.size});

  final String path;
  final String name;
  final int size;
}

/// Nội dung nhận được từ menu "Chia sẻ" của Android.
class SharedPayload {
  const SharedPayload({required this.files, this.text});

  final List<SharedFile> files;
  final String? text;

  bool get isEmpty => files.isEmpty && (text ?? '').trim().isEmpty;

  static SharedPayload? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final files = <SharedFile>[];
    final list = raw['files'];
    if (list is List) {
      for (final f in list) {
        if (f is! Map) continue;
        final path = f['path'];
        final name = f['name'];
        final size = f['size'];
        if (path is String && name is String) {
          files.add(SharedFile(path: path, name: name, size: size is int ? size : 0));
        }
      }
    }
    final text = raw['text'];
    return SharedPayload(files: files, text: text is String ? text : null);
  }
}

/// Các thao tác riêng của từng hệ điều hành.
/// Phía Android được cài trong MainActivity.kt (kênh "gui_nhanh/native").
class PlatformBridge {
  static const MethodChannel _channel = MethodChannel('gui_nhanh/native');

  /// Kênh nhận đường dẫn tệp từ phần native:
  /// - Windows (flutter_window.cpp): kéo thả vào cửa sổ, "Gửi tới" khi app đang mở.
  /// - macOS (AppDelegate.swift): "Mở bằng" trong Finder, thả tệp lên biểu tượng Dock.
  static const MethodChannel _dropChannel = MethodChannel('gui_nhanh/drop');

  static bool get supportsDragDrop => Platform.isWindows;

  /// Gợi ý cách thêm tệp nhanh từ bên ngoài app, theo từng hệ điều hành.
  static String? get quickAddHint {
    if (Platform.isWindows) {
      return 'Kéo thả tệp/thư mục vào cửa sổ này, hoặc chuột phải tệp → Gửi tới → Gửi Nhanh '
          '(Windows 11: chọn "Hiện thêm tùy chọn" trước).';
    }
    if (Platform.isMacOS) {
      return 'Chuột phải tệp trong Finder → Mở bằng → Gửi Nhanh, hoặc kéo tệp thả lên biểu tượng Gửi Nhanh ở Dock.';
    }
    if (Platform.isAndroid) {
      return 'Trong Thư viện ảnh, Zalo, Chrome… bấm Chia sẻ → Gửi Nhanh.';
    }
    return null;
  }

  /// Lắng nghe đường dẫn tệp gửi vào từ bên ngoài app (Windows, macOS).
  static void listenForDrops(void Function(List<String> paths) onDrop) {
    if (!Platform.isWindows && !Platform.isMacOS) return;
    _dropChannel.setMethodCallHandler((call) async {
      if (call.method == 'onDropFiles') {
        final args = call.arguments;
        if (args is List) {
          final paths = args.whereType<String>().where((p) => p.isNotEmpty).toList();
          if (paths.isNotEmpty) onDrop(paths);
        }
      }
      return null;
    });
  }

  /// Lắng nghe nội dung được chia sẻ sang khi app đang mở (Android).
  static void listenForShares({
    required void Function(SharedPayload payload) onShare,
    required void Function(int count) onPreparing,
  }) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onShare':
          final payload = SharedPayload.fromChannel(call.arguments);
          if (payload != null && !payload.isEmpty) onShare(payload);
        case 'onShareLoading':
          final count = call.arguments;
          if (count is int) onPreparing(count);
      }
      return null;
    });
  }

  /// macOS: các tệp đã được "Mở bằng" trước khi giao diện sẵn sàng. Gọi sau [listenForDrops].
  static Future<List<String>> getInitialFiles() async {
    if (!Platform.isMacOS) return const <String>[];
    try {
      final raw = await _dropChannel.invokeMethod<List<Object?>>('getInitialFiles');
      return raw?.whereType<String>().toList() ?? const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  /// Nội dung đã được chia sẻ lúc mở app (nếu có). Gọi sau [listenForShares].
  static Future<SharedPayload?> getInitialShare() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('getInitialShare');
      return SharedPayload.fromChannel(raw);
    } catch (_) {
      return null;
    }
  }

  /// Android lọc gói multicast khi chưa giữ MulticastLock.
  static Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('acquireMulticastLock');
    } catch (_) {}
  }

  static Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('releaseMulticastLock');
    } catch (_) {}
  }

  /// Android 10 trở xuống cần quyền ghi bộ nhớ để lưu vào thư mục Download.
  static Future<bool> ensureStoragePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('ensureStoragePermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openFile(String path) async {
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [path], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.run('open', [path]);
    } else {
      await OpenFilex.open(path);
    }
  }

  /// Máy tính (Windows, macOS) mở được thư mục bằng trình quản lý tệp.
  static bool get canOpenFolder => Platform.isWindows || Platform.isMacOS;

  /// Album "GuiNhanh" trong Thư viện của Android (thư mục chuẩn Pictures).
  static const String androidGalleryDir = '/storage/emulated/0/Pictures/GuiNhanh';

  /// Android: chuyển ảnh/video vừa nhận vào Thư viện rồi báo cho hệ thống quét.
  /// Lỗi ở bất kỳ bước nào thì giữ nguyên tệp và trả về đường dẫn cũ.
  static Future<String> moveToGallery(String path, String mime) async {
    if (!Platform.isAndroid) return path;
    try {
      await Directory(androidGalleryDir).create(recursive: true);
      final dest = await freePath(androidGalleryDir, baseName(path));
      final source = File(path);
      try {
        await source.rename(dest);
      } on FileSystemException {
        // Không đổi chỗ được (khác phân vùng / bị chặn): chép rồi xoá bản cũ.
        await source.copy(dest);
        try {
          await source.delete();
        } catch (_) {}
      }
      try {
        await _channel.invokeMethod<bool>('scanMedia', <String, String>{'path': dest, 'mime': mime});
      } catch (_) {}
      return dest;
    } catch (_) {
      return path;
    }
  }

  static bool isInGallery(String? path) => path != null && path.startsWith(androidGalleryDir);

  // --- Android: giữ app chạy khi tắt màn hình trong lúc truyền tệp ---

  /// Bật (lần đầu) hoặc cập nhật thông báo tiến trình + dịch vụ nền + wake lock + Wi-Fi lock.
  /// [percent] < 0: thanh tiến trình chạy vô hạn.
  static Future<void> showTransferKeepAlive({
    required String title,
    required String text,
    int percent = -1,
    bool upload = false,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('updateTransfer', <String, Object>{
        'title': title,
        'text': text,
        'percent': percent,
        'upload': upload,
      });
    } catch (_) {}
  }

  static Future<void> stopTransferKeepAlive() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stopTransfer');
    } catch (_) {}
  }

  /// Android: đưa app xuống nền (như bấm nút Home) thay vì đóng hẳn.
  static Future<void> moveToBackground() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('moveToBackground');
    } catch (_) {}
  }

  /// Android 13+: xin quyền hiện thông báo (để thấy tiến trình khi tắt màn hình).
  static Future<void> ensureNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('ensureNotificationPermission');
    } catch (_) {}
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  static Future<void> openFolder(String path) async {
    if (!canOpenFolder) return;
    await Directory(path).create(recursive: true);
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [path], mode: ProcessStartMode.detached);
    } else {
      await Process.run('open', [path]);
    }
  }

  /// Mở thư mục chứa tệp và chọn sẵn tệp đó (Windows Explorer / macOS Finder).
  static Future<void> revealFile(String path) async {
    if (Platform.isWindows) {
      await Process.start('explorer.exe', ['/select,', path], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    }
  }
}
