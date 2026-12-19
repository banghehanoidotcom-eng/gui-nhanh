/// Tên hiển thị của ứng dụng.
const String kAppName = 'Gửi Nhanh';
const String kAppVersion = '1.4.0';

/// Cổng mặc định (TCP cho HTTP, UDP cho multicast) — giống LocalSend.
const int kDefaultPort = 53317;

/// Nhóm multicast dùng để tìm thiết bị — giống LocalSend.
const String kMulticastGroup = '224.0.0.167';

/// Phiên bản giao thức LocalSend mà ứng dụng nói được.
const String kProtocolVersion = '2.1';

/// Tiền tố đường dẫn API.
const String kApiBase = '/api/localsend/v2';
