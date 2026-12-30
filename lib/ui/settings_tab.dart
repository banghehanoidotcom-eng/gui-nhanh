import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/constants.dart';
import '../core/platform_bridge.dart';
import 'dialogs.dart';
import 'widgets.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key});

  static bool get _isDesktop => Platform.isWindows || Platform.isMacOS;

  Future<void> _editAlias(BuildContext context) async {
    final app = AppState.instance;
    final v = await showTextInputDialog(
      context,
      title: 'Tên hiển thị',
      initial: app.settings.alias,
      hint: 'Ví dụ: Laptop văn phòng',
      helper: 'Tên này hiện trên thiết bị khác khi họ tìm thấy bạn.',
    );
    if (v != null) await app.setAlias(v);
  }

  Future<void> _editPin(BuildContext context) async {
    final app = AppState.instance;
    final v = await showTextInputDialog(
      context,
      title: 'Mã PIN khi nhận',
      initial: app.settings.pin,
      hint: 'Để trống để tắt',
      helper: 'Khi bật, người gửi phải nhập đúng mã này thì mới gửi được cho bạn.',
      keyboardType: TextInputType.number,
    );
    if (v != null) await app.setPin(v);
  }

  Future<void> _pickSaveDir() async {
    final app = AppState.instance;
    try {
      // ignore: deprecated_member_use
      final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Chọn thư mục lưu tệp nhận được');
      if (dir != null) await app.setSaveDir(dir);
    } catch (e) {
      app.toast('Không chọn được thư mục: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final fp = app.settings.fingerprint;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            ContentWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionTitle('Thiết bị này'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.person_outline),
                          title: const Text('Tên hiển thị'),
                          subtitle: Text(app.settings.alias),
                          trailing: const Icon(Icons.edit_outlined),
                          onTap: () => _editAlias(context),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.wifi),
                          title: const Text('Địa chỉ IP'),
                          subtitle: Text(app.localIps.isEmpty ? 'Chưa có mạng' : app.localIps.join(', ')),
                        ),
                      ],
                    ),
                  ),
                  const SectionTitle('Nhận tệp'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: const Icon(Icons.flash_on),
                          title: const Text('Tự động nhận'),
                          subtitle: const Text('Nhận luôn, không hỏi'),
                          value: app.settings.autoAccept,
                          onChanged: app.setAutoAccept,
                        ),
                        if (Platform.isAndroid) ...[
                          const Divider(height: 1),
                          const _BatteryTile(),
                          const Divider(height: 1),
                          SwitchListTile(
                            secondary: const Icon(Icons.photo_library_outlined),
                            title: const Text('Đưa ảnh & video vào Thư viện'),
                            subtitle: const Text('Lưu vào album GuiNhanh để xem ngay trong Thư viện / Google Photos'),
                            value: app.settings.saveMediaToGallery,
                            onChanged: app.setSaveMediaToGallery,
                          ),
                        ],
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.lock_outline),
                          title: const Text('Mã PIN'),
                          subtitle: Text(app.settings.pin.isEmpty
                              ? 'Đang tắt – ai cùng mạng cũng gửi được'
                              : 'Đang bật – người gửi phải nhập mã'),
                          trailing: const Icon(Icons.edit_outlined),
                          onTap: () => _editPin(context),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: const Text('Thư mục lưu'),
                          subtitle: Text(app.saveDir),
                          trailing: _isDesktop ? const Icon(Icons.edit_outlined) : null,
                          onTap: _isDesktop ? _pickSaveDir : null,
                        ),
                        if (app.settings.customSaveDir != null)
                          ListTile(
                            leading: const Icon(Icons.restore),
                            title: const Text('Dùng thư mục mặc định'),
                            onTap: () => app.setSaveDir(null),
                          ),
                      ],
                    ),
                  ),
                  const SectionTitle('Thông tin'),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.info_outline),
                          title: const Text('$kAppName $kAppVersion'),
                          subtitle: Text(
                            'Chia sẻ tệp trong mạng LAN, tương thích LocalSend '
                            '(giao thức v2, HTTP, cổng ${app.settings.port}).',
                          ),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.fingerprint),
                          title: const Text('Mã thiết bị'),
                          subtitle: Text(fp.length > 12 ? fp.substring(0, 12) : fp),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Mẹo: nếu không thấy thiết bị, hãy chắc chắn cả hai cùng một mạng Wi-Fi, '
                    'Wi-Fi không bật "cách ly thiết bị" (thường gặp ở Wi-Fi khách/quán cà phê), '
                    'trên Windows đã cho phép ứng dụng qua tường lửa, và trên Mac đã cho phép '
                    '"Mạng cục bộ" (Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Mạng cục bộ).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Android: cho Gửi Nhanh chạy ổn định khi tắt màn hình (bỏ tối ưu pin).
/// Nhiều máy Xiaomi, Oppo, Vivo, Samsung tự ngắt app ở nền nếu chưa bật mục này.
class _BatteryTile extends StatefulWidget {
  const _BatteryTile();

  @override
  State<_BatteryTile> createState() => _BatteryTileState();
}

class _BatteryTileState extends State<_BatteryTile> with WidgetsBindingObserver {
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Quay lại từ màn hình cài đặt pin của Android -> đọc lại trạng thái.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final v = await PlatformBridge.isIgnoringBatteryOptimizations();
    if (mounted) setState(() => _allowed = v);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final allowed = _allowed;
    return ListTile(
      leading: Icon(Icons.battery_saver_outlined, color: allowed == false ? cs.error : null),
      title: const Text('Chạy khi tắt màn hình'),
      subtitle: Text(allowed == null
          ? 'Đang kiểm tra…'
          : allowed
              ? 'Đã cho phép: gửi/nhận vẫn chạy khi tắt màn hình'
              : 'Nên bật: bấm để cho Gửi Nhanh bỏ qua chế độ tối ưu pin'),
      trailing: allowed == true ? Icon(Icons.check_circle, color: cs.primary) : const Icon(Icons.chevron_right),
      onTap: allowed == true ? null : PlatformBridge.requestIgnoreBatteryOptimizations,
    );
  }
}
