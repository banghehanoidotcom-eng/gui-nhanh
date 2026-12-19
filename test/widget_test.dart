import 'package:flutter_test/flutter_test.dart';
import 'package:gui_nhanh/core/models.dart';
import 'package:gui_nhanh/core/utils.dart';

void main() {
  test('formatBytes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.50 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.00 MB');
  });

  test('safePathSegments chặn đường dẫn nguy hiểm', () {
    expect(safePathSegments('../../etc/passwd'), ['etc', 'passwd']);
    expect(safePathSegments(r'C:\Windows\win.ini'), ['C_', 'Windows', 'win.ini']);
    expect(safePathSegments('a/b:c?.txt'), ['a', 'b_c_.txt']);
    expect(safePathSegments('CON.txt'), ['_CON.txt']);
    expect(safePathSegments('ThuMuc/anh.jpg'), ['ThuMuc', 'anh.jpg']);
  });

  test('DeviceInfo đọc thông báo của LocalSend', () {
    final info = DeviceInfo.fromJson({
      'alias': 'Nice Orange',
      'version': '2.0',
      'deviceModel': 'Samsung',
      'deviceType': 'mobile',
      'fingerprint': 'abc',
      'port': 53317,
      'protocol': 'https',
      'download': true,
      'announce': true,
    });
    expect(info.alias, 'Nice Orange');
    expect(info.deviceType, DeviceType.mobile);
    expect(info.protocol, 'https');
    expect(info.port, 53317);
  });

  test('FileDto nhận diện tin nhắn văn bản', () {
    final dto = FileDto.fromJson({
      'id': 'x',
      'fileName': 'x.txt',
      'size': 5,
      'fileType': 'text/plain',
      'preview': 'hello',
    });
    expect(dto.isTextMessage, isTrue);
    expect(mimeFromName('Anh.JPG'), 'image/jpeg');
  });
}
