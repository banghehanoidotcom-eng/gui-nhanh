// Chạy SAU khi `flutter create --platforms=android,windows .`
//
//   dart run tool/setup_platforms.dart
//
// Script vá các tệp do Flutter sinh ra để Gửi Nhanh chạy đúng:
//  - Android: quyền mạng/multicast/lưu trữ, cho phép HTTP trong LAN, tên app,
//    MainActivity (MulticastLock + xin quyền), targetSdk tối đa 36.
//  - Windows: tiêu đề cửa sổ, tên tệp .exe, thông tin phiên bản, kéo thả tệp.
//  - macOS: tắt sandbox + quyền mạng, lời xin quyền "mạng cục bộ", tên app, tiêu đề cửa sổ.
import 'dart:io';

const appLabel = 'Gửi Nhanh';

void main() {
  var changed = 0;
  changed += _patchManifest();
  changed += _patchMainActivity();
  changed += _patchGradle();
  changed += _patchWindows();
  changed += _patchMacos();
  stdout.writeln('setup_platforms: xong ($changed tệp được cập nhật).');
}

int _patchManifest() {
  final f = File('android/app/src/main/AndroidManifest.xml');
  if (!f.existsSync()) {
    stdout.writeln('- Bỏ qua Android (chưa có thư mục android/).');
    return 0;
  }
  var s = f.readAsStringSync();
  const permissions = [
    '<uses-permission android:name="android.permission.INTERNET"/>',
    '<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>',
    '<uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>',
    '<uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>',
    '<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29"/>',
    // Giữ app chạy khi tắt màn hình trong lúc truyền tệp.
    '<uses-permission android:name="android.permission.WAKE_LOCK"/>',
    '<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>',
    '<uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC"/>',
    '<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>',
    '<uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>',
  ];
  if (!s.contains('CHANGE_WIFI_MULTICAST_STATE')) {
    final start = s.indexOf('<manifest');
    final end = s.indexOf('>', start);
    if (start < 0 || end < 0) throw StateError('AndroidManifest.xml không hợp lệ');
    s = '${s.substring(0, end + 1)}\n    ${permissions.join('\n    ')}${s.substring(end + 1)}';
  }
  s = s.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="$appLabel"');
  if (!s.contains('usesCleartextTraffic')) {
    s = s.replaceFirst(
      '<application',
      '<application\n        android:usesCleartextTraffic="true"\n        android:requestLegacyExternalStorage="true"',
    );
  }
  // Chỉ một cửa sổ app: lượt chia sẻ mới đi vào app đang mở thay vì mở bản thứ hai
  // (bản thứ hai sẽ tranh cổng 53317 với bản đầu).
  s = s.replaceFirst('android:launchMode="singleTop"', 'android:launchMode="singleTask"');
  // Hiện Gửi Nhanh trong menu "Chia sẻ" của Android.
  if (!s.contains('android.intent.action.SEND_MULTIPLE')) {
    const shareFilters = '''
            <intent-filter>
                <action android:name="android.intent.action.SEND"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="*/*"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.SEND_MULTIPLE"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="*/*"/>
            </intent-filter>
        ''';
    final close = s.indexOf('</activity>');
    if (close < 0) throw StateError('Không tìm thấy </activity> trong AndroidManifest.xml');
    s = '${s.substring(0, close)}$shareFilters${s.substring(close)}';
  }
  // Dịch vụ nền trong lúc truyền tệp (lớp TransferService nằm trong MainActivity.kt).
  if (!s.contains('.TransferService')) {
    const service = '    <service\n'
        '            android:name=".TransferService"\n'
        '            android:exported="false"\n'
        '            android:foregroundServiceType="dataSync"/>\n'
        '    ';
    final close = s.lastIndexOf('</application>');
    if (close < 0) throw StateError('Không tìm thấy </application> trong AndroidManifest.xml');
    s = '${s.substring(0, close)}$service${s.substring(close)}';
  }
  f.writeAsStringSync(s);
  stdout.writeln('- Đã vá ${f.path}');
  return 1;
}

int _patchMainActivity() {
  final root = Directory('android/app/src/main');
  if (!root.existsSync()) return 0;
  final candidates = root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('MainActivity.kt') || f.path.endsWith('MainActivity.java'))
      .toList();
  if (candidates.isEmpty) {
    stderr.writeln('! Không tìm thấy MainActivity — bỏ qua.');
    return 0;
  }
  final current = candidates.first;
  final match = RegExp(r'^\s*package\s+([\w.]+)', multiLine: true).firstMatch(current.readAsStringSync());
  if (match == null) {
    stderr.writeln('! Không đọc được package của MainActivity — bỏ qua.');
    return 0;
  }
  final pkg = match.group(1)!;
  final template = File('tool/templates/MainActivity.kt').readAsStringSync();
  final target = File('${current.parent.path}${Platform.pathSeparator}MainActivity.kt');
  target.writeAsStringSync(template.replaceFirst('__PACKAGE__', pkg));
  if (current.path.endsWith('.java')) current.deleteSync();
  stdout.writeln('- Đã ghi ${target.path} (package $pkg)');
  return 1;
}

int _patchGradle() {
  for (final name in ['android/app/build.gradle.kts', 'android/app/build.gradle']) {
    final f = File(name);
    if (!f.existsSync()) continue;
    final s = f.readAsStringSync();
    final kts = name.endsWith('.kts');
    // Android 17 (SDK 37) bắt buộc xin quyền "mạng cục bộ" lúc chạy; giữ targetSdk <= 36.
    final capped = kts ? 'minOf(flutter.targetSdkVersion, 36)' : 'Math.min(flutter.targetSdkVersion, 36)';
    final out = s.replaceAllMapped(
      RegExp(r'targetSdk(Version)?(\s*=\s*|\s+)flutter\.targetSdkVersion'),
      (m) => 'targetSdk = $capped',
    );
    if (out != s) {
      f.writeAsStringSync(out);
      stdout.writeln('- Đã giới hạn targetSdk trong ${f.path}');
      return 1;
    }
    stdout.writeln('- ${f.path}: không thấy targetSdk mặc định, giữ nguyên.');
  }
  return 0;
}

int _patchWindows() {
  var n = 0;
  final main = File('windows/runner/main.cpp');
  if (main.existsSync()) {
    final s = main.readAsStringSync();
    // "Gửi Nhanh" viết bằng mã \u để trình biên dịch MSVC không lỗi bảng mã.
    final out = s.replaceAll(RegExp(r'L"gui_nhanh"'), r'L"G\u1eedi Nhanh"');
    if (out != s) {
      main.writeAsStringSync(out);
      n++;
    }
  }
  final cmake = File('windows/CMakeLists.txt');
  if (cmake.existsSync()) {
    final s = cmake.readAsStringSync();
    final out = s.replaceFirst('set(BINARY_NAME "gui_nhanh")', 'set(BINARY_NAME "GuiNhanh")');
    if (out != s) {
      cmake.writeAsStringSync(out);
      n++;
    }
  }
  final rc = File('windows/runner/Runner.rc');
  if (rc.existsSync()) {
    final s = rc.readAsStringSync();
    final out = s
        .replaceAll('"FileDescription", "gui_nhanh"', '"FileDescription", "Gui Nhanh"')
        .replaceAll('"ProductName", "gui_nhanh"', '"ProductName", "Gui Nhanh"')
        .replaceAll('"OriginalFilename", "gui_nhanh.exe"', '"OriginalFilename", "GuiNhanh.exe"');
    if (out != s) {
      rc.writeAsStringSync(out);
      n++;
    }
  }
  n += _patchWindowsDrop();
  n += _patchWindowsSingleInstance();
  if (main.existsSync()) stdout.writeln('- Đã vá các tệp Windows ($n tệp).');
  return n;
}

// -----------------------------------------------------------------------------
// Windows: kéo thả tệp từ File Explorer vào cửa sổ (Win32 WM_DROPFILES).
// Mã C++ chèn vào chỉ dùng ký tự ASCII vì runner biên dịch với /W4 /WX.

const _dropMarker = 'GN_DROP_FILES';

const _hIncludeAnchor = '#include <flutter/flutter_view_controller.h>';
// Lưu ý: Dart bỏ dòng trống đầu tiên của chuỗi ''' nên các đoạn dưới đây không bắt đầu bằng
// dòng trống; dấu xuống dòng được thêm tường minh lúc chèn.
const _hIncludes = '#include <flutter/method_channel.h>\n#include <flutter/standard_method_codec.h>';

const _hMemberAnchor = 'std::unique_ptr<flutter::FlutterViewController> flutter_controller_;';
const _hMember = r'''  // GN_DROP_FILES: channel that reports files dropped onto the window.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> drop_channel_;''';

const _cppIncludeAnchor = '#include "flutter_window.h"';
const _cppHelpers = r'''// GN_DROP_FILES: drag & drop support for Gui Nhanh.
#include <shellapi.h>

#include <string>

#ifdef _MSC_VER
#pragma comment(lib, "shell32.lib")
#endif

namespace {

// Id of WM_COPYDATA messages sent by a second GuiNhanh.exe (see main.cpp).
constexpr ULONG_PTR kGnCopyDataId = 0x474E;

std::string GnWideToUtf8(const std::wstring& wide) {
  if (wide.empty()) {
    return std::string();
  }
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                       static_cast<int>(wide.size()), nullptr,
                                       0, nullptr, nullptr);
  if (size <= 0) {
    return std::string();
  }
  std::string out(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      out.data(), size, nullptr, nullptr);
  return out;
}

}  // namespace''';

const _cppSetupAnchor = 'SetChildContent(flutter_controller_->view()->GetNativeWindow());';
const _cppSetup = r'''  // GN_DROP_FILES: accept files dragged from File Explorer.
  drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "gui_nhanh/drop",
          &flutter::StandardMethodCodec::GetInstance());
  DragAcceptFiles(GetHandle(), TRUE);
  // Still allow drops when the app runs as administrator.
  ChangeWindowMessageFilterEx(GetHandle(), WM_DROPFILES, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(GetHandle(), WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(GetHandle(), 0x0049, MSGFLT_ALLOW, nullptr);''';

const _cppCaseAnchor = 'case WM_FONTCHANGE:';
const _cppCase = r'''case WM_COPYDATA: {
      // GN_SINGLE_INSTANCE: file paths forwarded by a second GuiNhanh.exe.
      const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (data != nullptr && data->dwData == kGnCopyDataId) {
        flutter::EncodableList paths;
        if (data->lpData != nullptr && data->cbData > 0) {
          const std::string payload(static_cast<const char*>(data->lpData),
                                    data->cbData);
          size_t start = 0;
          while (start < payload.size()) {
            size_t end = payload.find('\n', start);
            if (end == std::string::npos) {
              end = payload.size();
            }
            if (end > start) {
              paths.push_back(
                  flutter::EncodableValue(payload.substr(start, end - start)));
            }
            start = end + 1;
          }
        }
        if (drop_channel_ && flutter_controller_ && !paths.empty()) {
          drop_channel_->InvokeMethod(
              "onDropFiles", std::make_unique<flutter::EncodableValue>(paths));
        }
        return TRUE;
      }
      break;
    }
    case WM_DROPFILES: {
      HDROP drop = reinterpret_cast<HDROP>(wparam);
      flutter::EncodableList paths;
      const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      for (UINT i = 0; i < count; ++i) {
        const UINT len = DragQueryFileW(drop, i, nullptr, 0);
        std::wstring path(static_cast<size_t>(len) + 1, L'\0');
        DragQueryFileW(drop, i, path.data(), len + 1);
        path.resize(len);
        paths.push_back(flutter::EncodableValue(GnWideToUtf8(path)));
      }
      DragFinish(drop);
      if (drop_channel_ && flutter_controller_) {
        drop_channel_->InvokeMethod(
            "onDropFiles", std::make_unique<flutter::EncodableValue>(paths));
      }
      return 0;
    }''';

int _patchWindowsDrop() {
  final header = File('windows/runner/flutter_window.h');
  final source = File('windows/runner/flutter_window.cpp');
  if (!header.existsSync() || !source.existsSync()) return 0;
  var h = header.readAsStringSync();
  var cpp = source.readAsStringSync();
  if (h.contains(_dropMarker) && cpp.contains(_dropMarker)) return 0; // đã vá

  // Chỉ vá khi tìm thấy đủ mọi chỗ cần chèn, để không bao giờ làm hỏng bản build.
  final anchors = {
    'flutter_window.h: include': h.contains(_hIncludeAnchor),
    'flutter_window.h: member': h.contains(_hMemberAnchor),
    'flutter_window.cpp: include': cpp.contains(_cppIncludeAnchor),
    'flutter_window.cpp: SetChildContent': cpp.contains(_cppSetupAnchor),
    'flutter_window.cpp: WM_FONTCHANGE': cpp.contains(_cppCaseAnchor),
  };
  final missing = anchors.entries.where((e) => !e.value).map((e) => e.key).toList();
  if (missing.isNotEmpty) {
    stderr.writeln('! Bỏ qua kéo thả trên Windows: mẫu Flutter khác dự kiến (${missing.join(', ')}).');
    return 0;
  }

  h = h.replaceFirst(_hIncludeAnchor, '$_hIncludeAnchor\n$_hIncludes');
  h = h.replaceFirst(_hMemberAnchor, '$_hMemberAnchor\n\n$_hMember');
  cpp = cpp.replaceFirst(_cppIncludeAnchor, '$_cppIncludeAnchor\n\n$_cppHelpers\n');
  cpp = cpp.replaceFirst(_cppSetupAnchor, '$_cppSetupAnchor\n\n$_cppSetup');
  cpp = cpp.replaceFirst(_cppCaseAnchor, '$_cppCase\n    $_cppCaseAnchor');
  header.writeAsStringSync(h);
  source.writeAsStringSync(cpp);
  stdout.writeln('- Đã thêm kéo thả tệp vào cửa sổ Windows.');
  return 2;
}

// -----------------------------------------------------------------------------
// macOS
// (Không dùng chuỗi ''' ở đây: Dart bỏ dòng trống đầu của chuỗi ''' rất dễ gây lỗi.)

/// App phát hành ngoài App Store: tắt sandbox để lưu vào Downloads, mở tệp/thư mục
/// và dùng mạng LAN thoải mái; vẫn khai báo quyền mạng cho chắc.
String _macEntitlements({required bool debug}) {
  final b = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8"?>\n')
    ..write('<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n')
    ..write('<plist version="1.0">\n<dict>\n')
    ..write('\t<key>com.apple.security.app-sandbox</key>\n\t<false/>\n')
    ..write('\t<key>com.apple.security.network.client</key>\n\t<true/>\n')
    ..write('\t<key>com.apple.security.network.server</key>\n\t<true/>\n');
  if (debug) b.write('\t<key>com.apple.security.cs.allow-jit</key>\n\t<true/>\n');
  b.write('</dict>\n</plist>\n');
  return b.toString();
}

const _macPlistExtra = '\t<key>CFBundleDocumentTypes</key>\n'
    '\t<array>\n'
    '\t\t<dict>\n'
    '\t\t\t<key>CFBundleTypeName</key>\n'
    '\t\t\t<string>Mọi tệp</string>\n'
    '\t\t\t<key>CFBundleTypeRole</key>\n'
    '\t\t\t<string>Viewer</string>\n'
    '\t\t\t<key>LSHandlerRank</key>\n'
    '\t\t\t<string>Alternate</string>\n'
    '\t\t\t<key>LSItemContentTypes</key>\n'
    '\t\t\t<array>\n'
    '\t\t\t\t<string>public.item</string>\n'
    '\t\t\t\t<string>public.folder</string>\n'
    '\t\t\t</array>\n'
    '\t\t</dict>\n'
    '\t</array>\n'
    '\t<key>CFBundleDisplayName</key>\n'
    '\t<string>Gửi Nhanh</string>\n'
    '\t<key>NSLocalNetworkUsageDescription</key>\n'
    '\t<string>Gửi Nhanh cần tìm và kết nối các thiết bị trong cùng mạng Wi-Fi để gửi và nhận tệp.</string>\n';

const _macWindowAnchor = 'RegisterGeneratedPlugins(registry: flutterViewController)';
const _macWindowExtra = '\n\n    self.title = "Gửi Nhanh"\n    self.minSize = NSSize(width: 420, height: 600)'
    '\n    GnFileOpenBridge.shared.attach(messenger: flutterViewController.engine.binaryMessenger)';

int _patchMacos() {
  if (!Directory('macos/Runner').existsSync()) return 0;
  var n = 0;

  for (final debug in [false, true]) {
    final f = File(debug ? 'macos/Runner/DebugProfile.entitlements' : 'macos/Runner/Release.entitlements');
    if (f.existsSync()) {
      f.writeAsStringSync(_macEntitlements(debug: debug));
      n++;
    }
  }

  final plist = File('macos/Runner/Info.plist');
  if (plist.existsSync()) {
    var s = plist.readAsStringSync();
    final close = s.lastIndexOf('</dict>');
    if (!s.contains('NSLocalNetworkUsageDescription') && close > 0) {
      s = '${s.substring(0, close)}$_macPlistExtra${s.substring(close)}';
      plist.writeAsStringSync(s);
      n++;
    }
  }

  final appInfo = File('macos/Runner/Configs/AppInfo.xcconfig');
  if (appInfo.existsSync()) {
    final s = appInfo.readAsStringSync();
    final out = s.replaceFirst('PRODUCT_NAME = gui_nhanh', 'PRODUCT_NAME = GuiNhanh');
    if (out != s) {
      appInfo.writeAsStringSync(out);
      n++;
    }
  }

  final window = File('macos/Runner/MainFlutterWindow.swift');
  if (window.existsSync()) {
    final s = window.readAsStringSync();
    if (s.contains(_macWindowAnchor) && !s.contains('self.title')) {
      window.writeAsStringSync(s.replaceFirst(_macWindowAnchor, '$_macWindowAnchor$_macWindowExtra'));
      n++;
    }
  }

  final delegate = File('macos/Runner/AppDelegate.swift');
  if (delegate.existsSync()) {
    final s = delegate.readAsStringSync();
    if (s.contains(_macDelegateAnchor) && !s.contains('GnFileOpenBridge')) {
      delegate.writeAsStringSync(
          '${s.replaceFirst(_macDelegateAnchor, '$_macDelegateAnchor\n$_macDelegateOpen')}\n$_macBridge');
      n++;
    } else if (!s.contains('GnFileOpenBridge')) {
      stderr.writeln('! AppDelegate.swift khác mẫu dự kiến: bỏ qua "Mở bằng".');
    }
  }

  stdout.writeln('- Đã vá các tệp macOS ($n tệp).');
  return n;
}

// -----------------------------------------------------------------------------
// Windows: chỉ một cửa sổ Gửi Nhanh + mục "Gửi tới" (Send to) khi chuột phải tệp.

const _mainIncludeAnchor = '#include "utils.h"';
const _mainHelpers = r'''// GN_SINGLE_INSTANCE: one Gui Nhanh window + "Send to" shortcut.
#include <knownfolders.h>
#include <objbase.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <cwchar>
#include <string>
#include <vector>

namespace {

constexpr ULONG_PTR kGnCopyDataId = 0x474E;

// If Gui Nhanh is already open: send it the file paths, bring it to front, return true.
bool GnForwardToRunningInstance(const std::vector<std::string>& args) {
  HWND existing =
      ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"G\u1eedi Nhanh");
  if (existing == nullptr) {
    return false;
  }
  std::string payload;
  for (const std::string& arg : args) {
    payload += arg;
    payload.push_back('\n');
  }
  COPYDATASTRUCT data = {};
  data.dwData = kGnCopyDataId;
  data.cbData = static_cast<DWORD>(payload.size());
  data.lpData = payload.empty() ? nullptr : payload.data();
  DWORD_PTR ignored = 0;
  ::SendMessageTimeoutW(existing, WM_COPYDATA, 0,
                        reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG,
                        3000, &ignored);
  if (::IsIconic(existing)) {
    ::ShowWindow(existing, SW_RESTORE);
  }
  ::SetForegroundWindow(existing);
  return true;
}

// Creates or updates "Gui Nhanh.lnk" in the user's SendTo folder.
void GnEnsureSendToShortcut() {
  wchar_t exe_path[MAX_PATH] = L"";
  const DWORD length = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    return;
  }
  std::wstring exe_dir(exe_path);
  const size_t slash = exe_dir.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    exe_dir.resize(slash);
  }
  PWSTR send_to = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_SendTo, 0, nullptr, &send_to))) {
    return;
  }
  const std::wstring link_path =
      std::wstring(send_to) + L"\\G\u1eedi Nhanh.lnk";
  ::CoTaskMemFree(send_to);

  IShellLinkW* link = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&link)))) {
    return;
  }
  IPersistFile* file = nullptr;
  if (SUCCEEDED(link->QueryInterface(IID_PPV_ARGS(&file)))) {
    bool up_to_date = false;
    if (SUCCEEDED(file->Load(link_path.c_str(), STGM_READ))) {
      wchar_t current[MAX_PATH] = L"";
      if (SUCCEEDED(link->GetPath(current, MAX_PATH, nullptr, 0))) {
        up_to_date = (_wcsicmp(current, exe_path) == 0);
      }
    }
    if (!up_to_date) {
      link->SetPath(exe_path);
      link->SetWorkingDirectory(exe_dir.c_str());
      link->SetIconLocation(exe_path, 0);
      link->SetDescription(L"G\u1eedi b\u1eb1ng G\u1eedi Nhanh");
      file->Save(link_path.c_str(), TRUE);
    }
    file->Release();
  }
  link->Release();
}

}  // namespace''';

const _mainArgsAnchor = 'GetCommandLineArguments();';
const _mainStartup = r'''  // GN_SINGLE_INSTANCE: if Gui Nhanh is already open, hand it the files and exit.
  if (GnForwardToRunningInstance(command_line_arguments)) {
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }
  GnEnsureSendToShortcut();''';

int _patchWindowsSingleInstance() {
  final main = File('windows/runner/main.cpp');
  if (!main.existsSync()) return 0;
  var s = main.readAsStringSync();
  if (s.contains('GN_SINGLE_INSTANCE')) return 0; // đã vá
  if (!s.contains(_mainIncludeAnchor) || !s.contains(_mainArgsAnchor)) {
    stderr.writeln('! Bỏ qua "Gửi tới": main.cpp khác mẫu dự kiến.');
    return 0;
  }
  s = s.replaceFirst(_mainIncludeAnchor, '$_mainIncludeAnchor\n\n$_mainHelpers\n');
  s = s.replaceFirst(_mainArgsAnchor, '$_mainArgsAnchor\n\n$_mainStartup');
  main.writeAsStringSync(s);
  stdout.writeln('- Đã thêm "Gửi tới" và chế độ một cửa sổ (Windows).');
  return 1;
}

// macOS: "Mở bằng → Gửi Nhanh" trong Finder và thả tệp lên biểu tượng Dock.
const _macDelegateAnchor = 'class AppDelegate: FlutterAppDelegate {';
const _macDelegateOpen = r'''  // GN_OPEN_FILES: "Open With" in Finder / files dropped on the Dock icon.
  override func application(_ application: NSApplication, open urls: [URL]) {
    GnFileOpenBridge.shared.open(paths: urls.filter { $0.isFileURL }.map { $0.path })
  }
''';
const _macBridge = r'''/// Gui Nhanh: passes files opened with the app to Dart (channel "gui_nhanh/drop").
final class GnFileOpenBridge {
  static let shared = GnFileOpenBridge()

  private var channel: FlutterMethodChannel?
  private var pending: [String] = []
  private var dartReady = false

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "gui_nhanh/drop", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
      guard let self = self else {
        result(nil)
        return
      }
      if call.method == "getInitialFiles" {
        self.dartReady = true
        result(self.pending)
        self.pending = []
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  func open(paths: [String]) {
    if paths.isEmpty {
      return
    }
    if dartReady, let channel = channel {
      channel.invokeMethod("onDropFiles", arguments: paths)
    } else {
      pending.append(contentsOf: paths)
    }
  }
}
''';
