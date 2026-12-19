import 'dart:io';

import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../core/platform_bridge.dart';
import '../core/sender.dart';
import '../core/utils.dart';
import 'dialogs.dart';
import 'send_progress_page.dart';
import 'widgets.dart';

class SendTab extends StatelessWidget {
  const SendTab({super.key});

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      AppState.instance.toast('Có lỗi khi chọn tệp: $e');
    }
  }

  Future<void> _addText(BuildContext context) async {
    final text = await showTextInputDialog(
      context,
      title: 'Gửi văn bản',
      hint: 'Nhập hoặc dán nội dung (link, số điện thoại, ghi chú...)',
      maxLines: 8,
      confirmLabel: 'Thêm',
      showPaste: true,
    );
    if (text != null) AppState.instance.addText(text);
  }

  Future<void> _addByIp(BuildContext context) async {
    final input = await showTextInputDialog(
      context,
      title: 'Thêm thiết bị bằng IP',
      hint: 'Ví dụ: 192.168.1.20',
      helper: 'Xem địa chỉ IP ở tab "Nhận" trên thiết bị kia.',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      confirmLabel: 'Kết nối',
    );
    if (input == null || input.trim().isEmpty) return;
    final app = AppState.instance;
    app.toast('Đang kết nối tới ${input.trim()}…');
    final ok = await app.addDeviceByIp(input);
    app.toast(ok
        ? 'Đã thêm thiết bị.'
        : 'Không tìm thấy Gửi Nhanh/LocalSend ở ${input.trim()}. Kiểm tra IP và tường lửa.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final theme = Theme.of(context);
        final devices = app.devices;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            ContentWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionTitle('Chọn nội dung'),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _PickButton(
                        icon: Icons.insert_drive_file_outlined,
                        label: 'Tệp',
                        onTap: () => _guard(() => app.pickFiles()),
                      ),
                      _PickButton(
                        icon: Icons.photo_library_outlined,
                        label: 'Ảnh / Video',
                        onTap: () => _guard(() => app.pickFiles(media: true)),
                      ),
                      if (!Platform.isAndroid)
                        _PickButton(
                          icon: Icons.folder_outlined,
                          label: 'Thư mục',
                          onTap: () => _guard(app.pickFolder),
                        ),
                      _PickButton(
                        icon: Icons.text_fields,
                        label: 'Văn bản',
                        onTap: () => _addText(context),
                      ),
                    ],
                  ),
                  if (PlatformBridge.supportsDragDrop)
                    Padding(
                      padding: const EdgeInsets.only(top: 10, left: 2),
                      child: Row(
                        children: [
                          Icon(Icons.file_download_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Hoặc kéo thả tệp / thư mục từ File Explorer vào cửa sổ này.',
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (app.selection.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const _SelectionCard(),
                  ],
                  SectionTitle(
                    'Thiết bị gần đây',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (app.scanning)
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        else
                          IconButton(
                            tooltip: 'Tìm lại',
                            icon: const Icon(Icons.refresh),
                            onPressed: app.refreshDevices,
                          ),
                        IconButton(
                          tooltip: 'Thêm bằng địa chỉ IP',
                          icon: const Icon(Icons.add_link),
                          onPressed: () => _addByIp(context),
                        ),
                      ],
                    ),
                  ),
                  if (devices.isEmpty)
                    _EmptyDevices(scanning: app.scanning)
                  else
                    for (final d in devices) _DeviceTile(device: d),
                  if (devices.isNotEmpty && app.selection.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Chọn tệp ở trên, sau đó bấm vào thiết bị để gửi.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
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

class _PickButton extends StatelessWidget {
  const _PickButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 104,
      height: 88,
      child: Material(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: cs.onPrimaryContainer, size: 28),
              const SizedBox(height: 6),
              Text(label, style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectionCard extends StatelessWidget {
  const _SelectionCard();

  static const int _maxShown = 8;

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final items = app.selection;
    final total = items.fold<int>(0, (sum, i) => sum + i.size);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Đã chọn ${items.length} mục · ${formatBytes(total)}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  TextButton(onPressed: app.clearSelection, child: const Text('Bỏ chọn hết')),
                ],
              ),
            ),
            for (final item in items.take(_maxShown)) _SelectedItemTile(item: item),
            if (items.length > _maxShown)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text('… và ${items.length - _maxShown} mục khác'),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectedItemTile extends StatelessWidget {
  const _SelectedItemTile({required this.item});

  final SendItem item;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: Icon(item.isText ? Icons.chat_bubble_outline : iconForName(item.name)),
      title: Text(item.isText ? (item.text ?? '') : item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(item.isText ? 'Văn bản' : formatBytes(item.size)),
      trailing: IconButton(
        tooltip: 'Bỏ chọn',
        icon: const Icon(Icons.close),
        onPressed: () => AppState.instance.removeItem(item),
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.device});

  final Device device;

  void _send(BuildContext context) {
    final app = AppState.instance;
    if (app.selection.isEmpty) {
      app.toast('Hãy chọn tệp hoặc văn bản cần gửi trước.');
      return;
    }
    final session = app.startSend(device);
    if (session == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SendProgressPage(session: session)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final info = device.info;
    final details = <String>[
      if (info.deviceModel != null && info.deviceModel!.isNotEmpty) info.deviceModel!,
      device.ip,
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(
          backgroundColor: cs.primaryContainer,
          foregroundColor: cs.onPrimaryContainer,
          child: Icon(deviceIcon(info.deviceType)),
        ),
        title: Text(info.alias, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(details),
        trailing: Icon(Icons.send, color: cs.primary),
        onTap: () => _send(context),
      ),
    );
  }
}

class _EmptyDevices extends StatelessWidget {
  const _EmptyDevices({required this.scanning});

  final bool scanning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
      child: Column(
        children: [
          Icon(Icons.devices_other, size: 48, color: theme.colorScheme.outline),
          const SizedBox(height: 12),
          Text(
            scanning
                ? 'Đang tìm thiết bị trong mạng…'
                : 'Chưa thấy thiết bị nào.\n'
                    'Mở Gửi Nhanh (hoặc LocalSend) trên thiết bị kia, dùng chung mạng Wi-Fi, '
                    'rồi bấm nút làm mới. Có thể thêm thủ công bằng địa chỉ IP.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
