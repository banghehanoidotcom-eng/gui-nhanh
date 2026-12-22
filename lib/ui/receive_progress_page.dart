import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../core/platform_bridge.dart';
import '../core/receive_server.dart';
import '../core/utils.dart';
import 'dialogs.dart';
import 'widgets.dart';

class ReceiveProgressPage extends StatelessWidget {
  const ReceiveProgressPage({super.key, required this.server, required this.session});

  final ReceiveServer server;
  final ReceiveSession session;

  Future<void> _onBack(BuildContext context) async {
    if (!session.isActive) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'Huỷ nhận?',
      message: 'Các tệp đang nhận dở sẽ bị xoá.',
      confirmLabel: 'Huỷ nhận',
      cancelLabel: 'Tiếp tục',
    );
    if (!ok) return;
    server.cancelSession();
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: server,
      builder: (context, _) {
        final files = session.files.values.toList();
        return PopScope<Object?>(
          canPop: !session.isActive,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) _onBack(context);
          },
          child: Scaffold(
            appBar: AppBar(title: Text('Nhận từ ${session.sender.alias}')),
            body: Column(
              children: [
                _Header(session: session),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: files.length,
                    itemBuilder: (context, i) {
                      final f = files[i];
                      return FileProgressTile(
                        name: f.dto.fileName,
                        size: f.dto.size,
                        done: f.received,
                        status: f.status,
                        error: f.error,
                        onTap: f.status == FileStatus.done
                            ? () => AppState.instance.openReceivedFile(f.savedPath)
                            : null,
                      );
                    },
                  ),
                ),
              ],
            ),
            bottomNavigationBar: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: session.isActive
                    ? OutlinedButton.icon(
                        onPressed: () => _onBack(context),
                        icon: const Icon(Icons.close),
                        label: const Text('Huỷ'),
                      )
                    : Row(
                        children: [
                          if (PlatformBridge.canOpenFolder) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => PlatformBridge.openFolder(AppState.instance.saveDir),
                                icon: const Icon(Icons.folder_open_outlined),
                                label: const Text('Mở thư mục'),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: FilledButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Xong'),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.session});

  final ReceiveSession session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = session;
    final alias = s.sender.alias;

    var icon = Icons.info_outline;
    var color = cs.primary;
    var title = '';
    String? subtitle;

    switch (s.state) {
      case ReceiveState.accepted:
        icon = Icons.hourglass_top;
        title = 'Đang chờ dữ liệu từ "$alias"…';
      case ReceiveState.receiving:
        icon = Icons.download;
        title = 'Đang nhận ${s.doneCount}/${s.files.length} tệp';
        final speed = s.speed.bytesPerSecond;
        subtitle = '${formatBytes(s.receivedBytes)} / ${formatBytes(s.totalBytes)}'
            '${speed > 0 ? ' · ${formatBytes(speed)}/s' : ''}';
      case ReceiveState.finished:
        final failed = s.failedCount;
        icon = failed == 0 ? Icons.check_circle : Icons.warning_amber_rounded;
        color = failed == 0 ? cs.primary : cs.error;
        title = failed == 0 ? 'Đã nhận xong!' : 'Nhận xong, có $failed tệp lỗi';
        final inGallery = s.files.values.where((f) => PlatformBridge.isInGallery(f.savedPath)).length;
        final elsewhere = s.doneCount - inGallery;
        subtitle = [
          if (inGallery > 0) '$inGallery ảnh/video đã vào Thư viện (album GuiNhanh)',
          if (elsewhere > 0) '$elsewhere tệp lưu tại: ${AppState.instance.saveDir}',
        ].join('\n');
      case ReceiveState.canceledBySender:
        icon = Icons.cancel_outlined;
        color = cs.error;
        title = '"$alias" đã huỷ lượt gửi.';
      case ReceiveState.canceledByMe:
        icon = Icons.cancel_outlined;
        color = cs.outline;
        title = 'Bạn đã huỷ.';
    }

    final total = s.totalBytes;
    final progress = total == 0 ? 0.0 : (s.receivedBytes / total).clamp(0.0, 1.0).toDouble();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 36),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (s.state == ReceiveState.accepted) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (s.state == ReceiveState.receiving) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: progress, minHeight: 6, borderRadius: BorderRadius.circular(4)),
          ],
        ],
      ),
    );
  }
}
