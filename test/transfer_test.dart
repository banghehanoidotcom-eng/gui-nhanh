// Kiểm thử đầu-cuối: chạy CHÍNH code nhận (ReceiveServer) và gửi (SendSession) của app
// qua localhost, kiểm tra tệp nhận đúng từng byte và in tốc độ (MB/s).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gui_nhanh/core/models.dart';
import 'package:gui_nhanh/core/receive_server.dart';
import 'package:gui_nhanh/core/sender.dart';

const int _port = 53399;

DeviceInfo _info(String alias, String fingerprint) => DeviceInfo(
      alias: alias,
      version: '2.1',
      deviceModel: 'test',
      deviceType: DeviceType.desktop,
      fingerprint: fingerprint,
      port: _port,
      protocol: 'http',
      download: false,
    );

Future<File> _makeFile(String path, int bytes, int seed) async {
  final file = File(path);
  final raf = await file.open(mode: FileMode.write);
  final block = Uint8List(1 << 20);
  for (var i = 0; i < block.length; i++) {
    block[i] = (i * 31 + seed) & 0xff;
  }
  var left = bytes;
  while (left > 0) {
    final n = left < block.length ? left : block.length;
    await raf.writeFrom(block, 0, n);
    left -= n;
  }
  await raf.close();
  return file;
}

Future<bool> _sameContent(File a, File b) async {
  if (await a.length() != await b.length()) return false;
  final ra = await a.open();
  final rb = await b.open();
  try {
    while (true) {
      final x = await ra.read(1 << 20);
      final y = await rb.read(1 << 20);
      if (x.length != y.length) return false;
      if (x.isEmpty) return true;
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return false;
      }
    }
  } finally {
    await ra.close();
    await rb.close();
  }
}

void main() {
  late Directory tmp;
  late Directory recvDir;
  late ReceiveServer server;
  final receiver = _info('Receiver', 'fp-receiver');
  final sender = _info('Sender', 'fp-sender');

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('gn_transfer');
    recvDir = Directory('${tmp.path}/recv')..createSync();
    server = ReceiveServer(
      myInfo: () => receiver,
      saveDir: () => recvDir.path,
      autoAccept: () => true,
      pin: () => '',
      onDevice: (_, __) {},
      onIncoming: (r) => r.decide(true),
      onSessionStarted: (_) {},
      onText: (_, __) {},
      onFileSaved: (_, __) {},
      // Giống bước "đưa vào Thư viện" của Android: chỉ chuyển tệp có tên chứa "thu_vien".
      finalizeFile: (path, dto) async {
        if (!path.contains('thu_vien')) return path;
        final gallery = Directory('${tmp.path}/gallery')..createSync(recursive: true);
        final dest = '${gallery.path}/${path.split('/').last}';
        await File(path).rename(dest);
        return dest;
      },
    );
    await server.start();
  });

  tearDownAll(() async {
    await server.stop();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Future<(SendSession, double)> send(List<SendItem> items) async {
    final target = Device(ip: '127.0.0.1', info: receiver);
    final session = SendSession(target: target, items: items, myInfo: sender);
    final sw = Stopwatch()..start();
    await session.start();
    sw.stop();
    return (session, sw.elapsedMilliseconds / 1000.0);
  }

  test('máy chủ nhận đã mở cổng', () {
    expect(server.isRunning, isTrue, reason: server.error);
  });

  test('gửi 1 tệp lớn 256 MB', () async {
    const mb = 256;
    final big = await _makeFile('${tmp.path}/big.bin', mb << 20, 7);
    final (session, secs) = await send([SendItem.file(big, size: await big.length())]);
    expect(session.state, SendState.finished, reason: session.error);
    final saved = File('${recvDir.path}/big.bin');
    expect(await _sameContent(big, saved), isTrue, reason: 'nội dung tệp nhận khác tệp gửi');
    // ignore: avoid_print
    print('[TOC DO] 1 tep 256 MB: ${(mb / secs).toStringAsFixed(1)} MB/s (${secs.toStringAsFixed(2)} s)');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('gửi 300 tệp nhỏ (200 KB) trong thư mục con', () async {
    const count = 300;
    const size = 200 * 1024;
    final dir = Directory('${tmp.path}/many')..createSync();
    final items = <SendItem>[];
    for (var i = 0; i < count; i++) {
      final f = await _makeFile('${dir.path}/anh_$i.jpg', size, i);
      items.add(SendItem.file(f, size: size, name: 'Album/anh_$i.jpg'));
    }
    final (session, secs) = await send(items);
    expect(session.state, SendState.finished, reason: session.error);
    for (final i in [0, 150, count - 1]) {
      final saved = File('${recvDir.path}/Album/anh_$i.jpg');
      expect(await _sameContent(File('${dir.path}/anh_$i.jpg'), saved), isTrue);
    }
    final totalMb = count * size / (1 << 20);
    // ignore: avoid_print
    print('[TOC DO] $count tep nho: ${(count / secs).toStringAsFixed(0)} tep/s, '
        '${(totalMb / secs).toStringAsFixed(1)} MB/s (${secs.toStringAsFixed(2)} s)');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('bước hoàn tất: ảnh được chuyển vào "thư viện", tệp khác giữ nguyên', () async {
    final img = await _makeFile('${tmp.path}/thu_vien_anh.jpg', 300 * 1024, 3);
    final txt = await _makeFile('${tmp.path}/ghi_chu.txt', 1000, 4);
    final (session, _) = await send([
      SendItem.file(img, size: await img.length()),
      SendItem.file(txt, size: await txt.length()),
    ]);
    expect(session.state, SendState.finished, reason: session.error);
    final movedImg = File('${tmp.path}/gallery/thu_vien_anh.jpg');
    expect(await movedImg.exists(), isTrue, reason: 'ảnh phải nằm trong thư mục thư viện');
    expect(await File('${recvDir.path}/thu_vien_anh.jpg').exists(), isFalse);
    expect(await _sameContent(img, movedImg), isTrue);
    expect(await File('${recvDir.path}/ghi_chu.txt').exists(), isTrue);
    final received = server.session!.files.values.toList();
    expect(received.firstWhere((f) => f.dto.fileName == 'thu_vien_anh.jpg').savedPath, movedImg.path);
  });

  test('gửi tin nhắn văn bản (trả 204, không cần tải tệp)', () async {
    final (session, _) = await send([SendItem.text('Xin chào từ Gửi Nhanh')]);
    expect(session.state, SendState.finished, reason: session.error);
  });
}
