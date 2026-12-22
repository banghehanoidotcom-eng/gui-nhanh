import 'dart:io';
import 'dart:math';

final Random _rng = Random.secure();

/// Chuỗi ngẫu nhiên dạng hex, dùng cho id phiên, token, fingerprint.
String randomId([int length = 16]) {
  const chars = '0123456789abcdef';
  final sb = StringBuffer();
  for (var i = 0; i < length; i++) {
    sb.write(chars[_rng.nextInt(chars.length)]);
  }
  return sb.toString();
}

const List<String> _fruits = [
  'Xoài', 'Cam', 'Mít', 'Ổi', 'Chuối', 'Bưởi', 'Nho', 'Đào', 'Vải', //
  'Nhãn', 'Dứa', 'Táo', 'Lê', 'Dưa Hấu', 'Măng Cụt', 'Thanh Long',
];
const List<String> _traits = [
  'Vui Vẻ', 'Nhanh Nhẹn', 'Dũng Cảm', 'Thông Minh', 'Hiền Lành', //
  'Tinh Nghịch', 'Chăm Chỉ', 'Lém Lỉnh', 'Bình Tĩnh', 'Tốt Bụng',
];

/// Tên thiết bị ngẫu nhiên kiểu "Xoài Vui Vẻ".
String randomAlias() =>
    '${_fruits[_rng.nextInt(_fruits.length)]} ${_traits[_rng.nextInt(_traits.length)]}';

String formatBytes(num bytes) {
  if (bytes < 1024) return '${bytes.toInt()} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var i = 0;
  while (value >= 1024 && i < units.length - 1) {
    value /= 1024;
    i++;
  }
  final digits = value >= 100 ? 0 : (value >= 10 ? 1 : 2);
  return '${value.toStringAsFixed(digits)} ${units[i]}';
}

String formatDuration(Duration d) {
  final s = d.inSeconds;
  if (s < 60) return '${s}s';
  final m = s ~/ 60;
  if (m < 60) return '${m}p ${s % 60}s';
  return '${m ~/ 60}g ${m % 60}p';
}

String _two(int v) => v.toString().padLeft(2, '0');

String formatTime(DateTime t) {
  final now = DateTime.now();
  final hm = '${_two(t.hour)}:${_two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return hm;
  return '$hm ${_two(t.day)}/${_two(t.month)}';
}

/// Ghép đường dẫn theo dấu phân cách của hệ điều hành.
String joinPath(String a, String b) {
  if (a.isEmpty) return b;
  if (a.endsWith('/') || a.endsWith('\\')) return '$a$b';
  return '$a${Platform.pathSeparator}$b';
}

/// Tên cuối cùng của một đường dẫn (chấp nhận cả / và \).
String baseName(String path) {
  final parts = path.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty).toList();
  return parts.isEmpty ? path : parts.last;
}

const Map<String, String> _mimeByExt = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'bmp': 'image/bmp',
  'svg': 'image/svg+xml',
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  'webm': 'video/webm',
  '3gp': 'video/3gpp',
  'mp3': 'audio/mpeg',
  'wav': 'audio/wav',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'ogg': 'audio/ogg',
  'flac': 'audio/flac',
  'pdf': 'application/pdf',
  'zip': 'application/zip',
  'rar': 'application/vnd.rar',
  '7z': 'application/x-7z-compressed',
  'apk': 'application/vnd.android.package-archive',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'txt': 'text/plain',
  'csv': 'text/csv',
  'json': 'application/json',
  'html': 'text/html',
  'exe': 'application/vnd.microsoft.portable-executable',
};

String mimeFromName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return 'application/octet-stream';
  return _mimeByExt[name.substring(dot + 1).toLowerCase()] ?? 'application/octet-stream';
}

final RegExp _badChars = RegExp(r'[<>:"|?*\x00-\x1F]');
final RegExp _reservedWin =
    RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$', caseSensitive: false);

/// Tách tên tệp (có thể kèm thư mục con "a/b/c.txt") thành các phần an toàn:
/// bỏ "..", ký tự cấm của Windows, đường dẫn tuyệt đối.
List<String> safePathSegments(String fileName) {
  final out = <String>[];
  for (final raw in fileName.split(RegExp(r'[\\/]'))) {
    var p = raw.replaceAll(_badChars, '_').trim();
    while (p.endsWith('.') || p.endsWith(' ')) {
      p = p.substring(0, p.length - 1);
    }
    if (p.isEmpty) continue;
    if (_reservedWin.hasMatch(p)) p = '_$p';
    out.add(p);
  }
  if (out.isEmpty) out.add('tep_${randomId(6)}');
  return out;
}

/// Tạo tệp mới không trùng tên trong [baseDir] (tự thêm " (1)", " (2)"...).
Future<File> createUniqueFile(String baseDir, List<String> segments) async {
  var dir = baseDir;
  for (var i = 0; i < segments.length - 1; i++) {
    dir = joinPath(dir, segments[i]);
  }
  await Directory(dir).create(recursive: true);
  final name = segments.last;
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var n = 0; n < 10000; n++) {
    final candidate = File(joinPath(dir, n == 0 ? name : '$stem ($n)$ext'));
    if (await candidate.exists()) continue;
    try {
      await candidate.create(exclusive: true);
      return candidate;
    } on FileSystemException {
      continue;
    }
  }
  throw FileSystemException('Không tạo được tệp', joinPath(dir, name));
}

/// Đường dẫn chưa tồn tại trong [dir] cho tên [name] (thêm " (1)", " (2)"... nếu trùng).
Future<String> freePath(String dir, String name) async {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var n = 0; n < 10000; n++) {
    final candidate = joinPath(dir, n == 0 ? name : '$stem ($n)$ext');
    if (await FileSystemEntity.type(candidate) == FileSystemEntityType.notFound) return candidate;
  }
  return joinPath(dir, '$stem ${randomId(6)}$ext');
}

int _ipScore(String ip) {
  if (ip.startsWith('192.168.')) return 3;
  if (ip.startsWith('10.')) return 2;
  if (RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) return 1;
  return 0;
}

/// Các địa chỉ IPv4 của máy trong mạng LAN (ưu tiên 192.168.x.x).
Future<List<String>> localIPv4Addresses() async {
  final result = <String>[];
  try {
    final ifaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    for (final iface in ifaces) {
      for (final a in iface.addresses) {
        if (a.type != InternetAddressType.IPv4) continue;
        if (a.isLoopback || a.address.startsWith('169.254.')) continue;
        if (!result.contains(a.address)) result.add(a.address);
      }
    }
  } catch (_) {}
  result.sort((a, b) => _ipScore(b).compareTo(_ipScore(a)));
  return result;
}

/// Chạy [task] cho từng phần tử với tối đa [concurrency] việc song song.
Future<void> runPool<T>(List<T> items, int concurrency, Future<void> Function(T item) task) async {
  var index = 0;
  Future<void> worker() async {
    while (index < items.length) {
      final item = items[index++];
      try {
        await task(item);
      } catch (_) {}
    }
  }

  final n = min(concurrency, items.length);
  await Future.wait(List.generate(n, (_) => worker()));
}

/// Đo tốc độ truyền (byte/giây), làm mượt.
class SpeedMeter {
  int _lastBytes = 0;
  DateTime _lastTime = DateTime.now();
  double bytesPerSecond = 0;

  void reset() {
    _lastBytes = 0;
    _lastTime = DateTime.now();
    bytesPerSecond = 0;
  }

  void update(int totalBytes) {
    final now = DateTime.now();
    final ms = now.difference(_lastTime).inMilliseconds;
    if (ms < 500) return;
    final delta = totalBytes - _lastBytes;
    if (delta < 0) {
      _lastBytes = totalBytes;
      _lastTime = now;
      return;
    }
    final current = delta * 1000 / ms;
    bytesPerSecond = bytesPerSecond == 0 ? current : bytesPerSecond * 0.6 + current * 0.4;
    _lastBytes = totalBytes;
    _lastTime = now;
  }
}
