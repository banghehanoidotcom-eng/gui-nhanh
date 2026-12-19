import 'dart:convert';
import 'dart:io';

/// HttpClient chấp nhận chứng chỉ tự ký (LocalSend dùng HTTPS tự ký).
HttpClient createHttpClient({Duration connectTimeout = const Duration(seconds: 5)}) {
  final client = HttpClient();
  client.connectionTimeout = connectTimeout;
  client.idleTimeout = const Duration(seconds: 15);
  client.userAgent = 'GuiNhanh';
  client.badCertificateCallback = (X509Certificate cert, String host, int port) => true;
  return client;
}

class SimpleResponse {
  SimpleResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;

  Map<String, dynamic>? get json {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}

/// POST một JSON (hoặc thân rỗng) và đọc phản hồi dạng chuỗi.
/// [onRequest] nhận đối tượng request để có thể abort() khi người dùng huỷ.
Future<SimpleResponse> postJson(
  HttpClient client,
  Uri uri,
  Object? body, {
  Duration timeout = const Duration(seconds: 5),
  void Function(HttpClientRequest request)? onRequest,
}) async {
  final req = await client.postUrl(uri).timeout(timeout);
  onRequest?.call(req);
  if (body != null) {
    final bytes = utf8.encode(jsonEncode(body));
    req.headers.contentType = ContentType.json;
    req.contentLength = bytes.length;
    req.add(bytes);
  } else {
    req.contentLength = 0;
  }
  final res = await req.close().timeout(timeout);
  final text = await res.transform(utf8.decoder).join().timeout(timeout);
  return SimpleResponse(res.statusCode, text);
}
