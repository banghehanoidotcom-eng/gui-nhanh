# Gửi Nhanh

Ứng dụng gửi tệp qua mạng Wi-Fi/LAN giữa **Windows**, **macOS** và **Android**, giống LocalSend.
Không cần Internet, không cần tài khoản, không giới hạn dung lượng. Tệp đi thẳng từ máy này sang máy kia.

Gửi Nhanh dùng **giao thức LocalSend v2**, nên gửi và nhận được với cả ứng dụng **LocalSend gốc**
(trên iPhone, Mac, Linux...).

## Tính năng

- Tự tìm thiết bị cùng mạng: dùng multicast như LocalSend, và tự quét dải IP nếu router chặn multicast.
- Thêm thiết bị thủ công bằng địa chỉ IP.
- Gửi tệp, ảnh/video, cả thư mục (Windows) và tin nhắn văn bản (link, số điện thoại, ghi chú).
- **Chia sẻ thẳng từ ứng dụng khác (Android):** trong Thư viện ảnh, Zalo, Chrome, Trình quản lý tệp…
  bấm **Chia sẻ → Gửi Nhanh**. Nội dung tự vào danh sách gửi, bạn chỉ cần bấm vào thiết bị nhận.
- **Kéo thả (Windows):** kéo tệp hoặc cả thư mục từ File Explorer thả vào cửa sổ Gửi Nhanh.
- **Gửi tới (Windows):** chuột phải tệp/thư mục → **Gửi tới → Gửi Nhanh**
  (Windows 11: chọn "Hiện thêm tùy chọn" trước). App tự tạo mục này khi chạy lần đầu.
  Nếu app đang mở, tệp đi vào cửa sổ đang mở, không bật thêm cửa sổ thứ hai.
- **Mở bằng (macOS):** chuột phải tệp trong Finder → **Mở bằng → Gửi Nhanh**,
  hoặc kéo tệp thả lên biểu tượng Gửi Nhanh ở Dock.
- Bên nhận bấm **Nhận/Từ chối**. Có thể bật **Tự động nhận**.
- **Mã PIN**: chỉ ai biết mã mới gửi được cho bạn.
- Hiện tiến trình từng tệp, tốc độ, thời gian còn lại. Huỷ được ở cả hai phía.
- Lưu lịch sử đã nhận. Bấm vào để mở tệp, hoặc sao chép lại tin nhắn.
- Giao diện tiếng Việt, tự đổi sáng/tối theo hệ thống. Điện thoại dùng thanh điều hướng dưới, Windows dùng thanh bên.
- **Tắt màn hình vẫn truyền tiếp (Android):** trong lúc gửi/nhận, app chạy dịch vụ nền kèm thông báo
  tiến trình, giữ CPU và Wi-Fi không ngủ, nên tắt màn hình hay để điện thoại vào chế độ nghỉ (Doze)
  vẫn truyền hết. Xong lượt là tự nhả, không tốn pin. Bấm nút Quay lại ở màn hình chính chỉ đưa app xuống nền.

Tệp nhận được lưu ở:
- **Android:** ảnh và video tự vào **Thư viện** (album **GuiNhanh**, thư mục `Pictures/GuiNhanh`);
  các tệp khác ở `Bộ nhớ trong/Download/GuiNhanh`. Tắt được trong Cài đặt → "Đưa ảnh & video vào Thư viện".
- **Windows:** `Downloads\GuiNhanh` (đổi được trong Cài đặt)
- **macOS:** `Downloads/GuiNhanh` (đổi được trong Cài đặt)

---

## Cách 1: Lấy file cài đặt bằng GitHub (không cần cài gì lên máy)

GitHub sẽ build giúp bạn cả **APK cho Android** lẫn **bản chạy cho Windows**, mất khoảng 10–15 phút.

1. Tạo tài khoản miễn phí ở https://github.com (nếu chưa có).
2. Bấm **New repository**, đặt tên ví dụ `gui-nhanh`, chọn *Public* hoặc *Private* → **Create repository**.
3. Giải nén tệp zip mã nguồn. Trên trang repo vừa tạo, bấm **uploading an existing file**, rồi kéo thả
   **toàn bộ nội dung bên trong** thư mục `gui_nhanh` vào. Phải có cả thư mục `.github`.
   Kéo các tệp và thư mục con vào, đừng kéo cả thư mục `gui_nhanh`.
   Bấm **Commit changes**.
   > Nếu thư mục `.github` không tải lên được (macOS ẩn thư mục bắt đầu bằng dấu chấm):
   > bấm **Add file → Create new file**, gõ tên `.github/workflows/build.yml`,
   > dán nội dung tệp `build.yml`, rồi Commit.
4. Mở tab **Actions**. Quy trình **Build Gui Nhanh** sẽ tự chạy (hoặc bấm **Run workflow**).
   Chờ đến khi cả 3 bước hiện dấu ✓ xanh.
5. Về trang chính của repo, xem cột bên phải, mục **Releases**, rồi tải:
   - `GuiNhanh.apk`: mở trên điện thoại để cài. Nếu được hỏi, cho phép "cài ứng dụng không rõ nguồn gốc".
   - `GuiNhanh-Windows.zip`: giải nén và chạy `GuiNhanh.exe`.
   - `GuiNhanh-macOS.dmg`: mở ra, kéo **GuiNhanh** vào thư mục **Applications**.

   Nếu chưa thấy mục Releases, mở lượt chạy trong tab **Actions** rồi tải ở phần **Artifacts** cuối trang.

Mỗi lần bạn sửa code và Commit, GitHub tự build lại một bản mới.

## Cách 2: Tự build trên máy tính

Cần cài [Flutter](https://docs.flutter.dev/get-started/install) (bản stable mới nhất).
Để build Windows cần thêm Visual Studio 2022 có bộ "Desktop development with C++".
Để build Android cần Android Studio.

```bash
cd gui_nhanh
flutter create --platforms=android,windows --org com.guinhanh --project-name gui_nhanh .
flutter pub get
dart run tool/setup_platforms.dart
dart run flutter_launcher_icons -f tool/icons_android.yaml
dart run flutter_launcher_icons -f tool/icons_windows.yaml

flutter run                      # chạy thử trên máy/điện thoại đang cắm
flutter build apk --release      # -> build/app/outputs/flutter-apk/app-release.apk
flutter build windows --release  # -> build/windows/x64/runner/Release/
```

`flutter create` chỉ tạo các tệp còn thiếu và không ghi đè mã trong `lib/`.
`tool/setup_platforms.dart` thêm quyền mạng, quyền multicast và tên ứng dụng cho Android/Windows.

---

## Cách dùng

1. Mở Gửi Nhanh trên cả hai thiết bị, kết nối **cùng một mạng Wi-Fi**.
   Máy tính cắm dây LAN vào cùng router cũng được.
2. Bên gửi: vào tab **Gửi**, chọn **Tệp / Ảnh-Video / Thư mục / Văn bản**, rồi bấm vào tên thiết bị nhận.
   Trên Android còn nhanh hơn: ở bất kỳ ứng dụng nào, bấm **Chia sẻ → Gửi Nhanh** rồi chọn thiết bị.
   Trên Windows: kéo tệp/thư mục từ File Explorer thả vào cửa sổ app.
3. Bên nhận: bấm **Nhận**. Xong thì bấm vào tệp để mở.

Không thấy thiết bị? Bấm nút **làm mới**, hoặc bấm nút **thêm bằng IP**.
Địa chỉ IP hiện ở tab **Nhận** của máy kia.

## Mở app trên Mac lần đầu

App không mua chứng chỉ nhà phát triển của Apple, nên lần đầu macOS sẽ chặn:
1. Mở **GuiNhanh** trong Applications. macOS báo không mở được, bấm **Done** (Xong).
2. Vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật**, kéo xuống phần **Bảo mật**,
   bấm **Vẫn mở** (*Open Anyway*), nhập mật khẩu máy. Nút này chỉ hiện khoảng 1 giờ sau lần mở bị chặn.
3. Khi macOS hỏi cho phép tìm thiết bị trong **mạng cục bộ** và nhận kết nối đến, bấm **Cho phép**.
   Lỡ từ chối thì bật lại ở *Quyền riêng tư & Bảo mật → Mạng cục bộ*.

Những lần sau chỉ cần mở bình thường.

## Lưu ý quan trọng

- **Windows Firewall:** lần đầu mở app, Windows sẽ hỏi có cho phép truy cập mạng không.
  Hãy tick **Private networks** và bấm **Allow**. Nếu lỡ bấm huỷ, vào
  *Windows Security → Firewall → Allow an app through firewall* để cho phép `GuiNhanh.exe`.
  Mạng Wi-Fi trên Windows nên đặt là **Private** (riêng tư).
- **Wi-Fi quán cà phê, Wi-Fi khách, một số router** bật chế độ "cách ly thiết bị" (AP isolation),
  khiến các máy không nhìn thấy nhau. Hãy dùng mạng khác hoặc phát Wi-Fi từ điện thoại.
- **Cập nhật bản Android mới:** mỗi bản build trên GitHub được ký bằng một khoá tạm khác nhau.
  Vì vậy hãy **gỡ bản cũ trước khi cài bản mới**. Muốn cập nhật đè được thì cần thiết lập khoá ký cố định
  (xem phần "Phát triển thêm").
- **Kéo thả không ăn trên Windows?** Đừng chạy Gửi Nhanh bằng "Run as administrator"
  khi File Explorer chạy quyền thường. Windows chặn kéo thả giữa hai mức quyền khác nhau.
- **Android 10 trở xuống:** lần đầu mở, app sẽ xin quyền lưu trữ để lưu vào thư mục Download.
- **Android 13 trở lên:** lần đầu mở, app xin quyền **thông báo** để hiện tiến trình khi tắt màn hình.
- **Xiaomi, Oppo, Vivo, Samsung… vẫn ngắt khi tắt màn hình?** Các hãng này có thêm chế độ tiết kiệm pin riêng.
  Vào **Cài đặt → "Chạy khi tắt màn hình"** trong Gửi Nhanh và bấm **Cho phép**. Trên Xiaomi nên đặt thêm
  *Tiết kiệm pin → Không hạn chế*; trên Samsung bỏ Gửi Nhanh khỏi danh sách *Ứng dụng ngủ*.
- Cổng mặc định là **53317** (TCP + UDP), giống LocalSend. Không mở cùng lúc Gửi Nhanh và
  LocalSend trên **cùng một máy**, vì hai app sẽ tranh nhau cổng.

## Tương thích với LocalSend

| Gửi Nhanh ⇄ LocalSend | Trạng thái |
|---|---|
| Tìm thấy nhau (multicast + quét IP) | ✓ |
| Gửi tệp / thư mục / văn bản sang LocalSend | ✓ (Gửi Nhanh tự kết nối HTTPS tới LocalSend) |
| Nhận tệp / văn bản từ LocalSend | ✓ |
| Mã PIN | ✓ |
| Tải qua trình duyệt (tính năng "Chia sẻ qua liên kết" của LocalSend) | Chưa có |

Gửi Nhanh nhận tệp qua HTTP không mã hoá. Như vậy là đủ trong mạng nhà/văn phòng mà bạn tin tưởng.
Ở mạng công cộng, hãy bật **mã PIN**.

## Cấu trúc mã nguồn

```
lib/
  main.dart                    Khởi động app, giao diện chung
  core/
    constants.dart             Cổng, địa chỉ multicast, phiên bản giao thức
    models.dart                DeviceInfo, FileDto, lịch sử...
    discovery.dart             Tìm thiết bị: multicast UDP + quét IP
    receive_server.dart        Máy chủ HTTP nhận tệp (/api/localsend/v2/...)
    sender.dart                Gửi tệp: prepare-upload → upload, tiến trình, huỷ
    app_state.dart             Trạng thái chung, chọn tệp, lịch sử, cài đặt
    settings.dart              Lưu cài đặt, chọn thư mục lưu mặc định
    platform_bridge.dart       Gọi phần riêng của Android/Windows
    http_util.dart, utils.dart Hàm tiện ích
  ui/
    home_page.dart             Khung 3 tab: Nhận / Gửi / Cài đặt
    receive_tab.dart, send_tab.dart, settings_tab.dart
    send_progress_page.dart, receive_progress_page.dart
    dialogs.dart, widgets.dart
tool/
  setup_platforms.dart         Vá cấu hình Android/Windows sau `flutter create`
                               (kể cả mã C++ nhận kéo thả trong windows/runner/flutter_window.cpp)
  templates/MainActivity.kt    Mã Android: MulticastLock, xin quyền lưu trữ, nhận "Chia sẻ",
                               dịch vụ nền + wake lock + Wi-Fi lock khi truyền (TransferService)
  ci/android_screen_off.py     Thử trên máy ảo Android: tắt màn hình + Doze giữa lúc nhận tệp
  icons_*.yaml                 Cấu hình tạo icon
assets/icon.png                Icon ứng dụng
.github/workflows/build.yml    Build tự động APK + Windows trên GitHub
```

## Phát triển thêm (gợi ý)

- Chạy ẩn dưới khay hệ thống Windows, tự khởi động cùng máy.
- Mã hoá HTTPS giống LocalSend.
- Khoá ký APK cố định (qua GitHub Secrets) để cập nhật đè không cần gỡ.
- Quét mã QR để kết nối nhanh.
