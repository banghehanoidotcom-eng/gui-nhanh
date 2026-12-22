import 'dart:io';

import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../core/platform_bridge.dart';
import '../core/utils.dart';
import 'widgets.dart';

class ReceiveTab extends StatelessWidget {
  const ReceiveTab({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.server]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final running = app.server.isRunning;
        final ipText = app.localIps.isEmpty
            ? 'Chưa kết nối mạng Wi-Fi / LAN'
            : '${app.localIps.join('  ·  ')}   (cổng ${app.settings.port})';

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            ContentWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: _PulseAvatar(active: running)),
                  const SizedBox(height: 8),
                  Text(
                    app.settings.alias,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    ipText,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Chip(
                      avatar: Icon(
                        running ? Icons.wifi_tethering : Icons.portable_wifi_off,
                        size: 18,
                        color: running ? cs.primary : cs.error,
                      ),
                      label: Text(running ? 'Đang sẵn sàng nhận' : 'Chưa thể nhận tệp'),
                    ),
                  ),
                  if (app.server.error != null) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: cs.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(app.server.error!, style: TextStyle(color: cs.onErrorContainer)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: const Icon(Icons.flash_on),
                          title: const Text('Tự động nhận'),
                          subtitle: const Text('Không cần bấm đồng ý mỗi lần có người gửi'),
                          value: app.settings.autoAccept,
                          onChanged: app.setAutoAccept,
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: const Text('Tệp được lưu vào'),
                          subtitle: Text(
                            (Platform.isAndroid && app.settings.saveMediaToGallery)
                                ? '${app.saveDir}\nẢnh & video: Thư viện → album GuiNhanh'
                                : app.saveDir,
                          ),
                          trailing: PlatformBridge.canOpenFolder
                              ? IconButton(
                                  tooltip: 'Mở thư mục',
                                  icon: const Icon(Icons.open_in_new),
                                  onPressed: () => PlatformBridge.openFolder(app.saveDir),
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                  SectionTitle(
                    'Đã nhận gần đây',
                    trailing: app.history.isEmpty
                        ? null
                        : TextButton(onPressed: app.clearHistory, child: const Text('Xoá lịch sử')),
                  ),
                  if (app.history.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'Chưa có gì.\nMở Gửi Nhanh (hoặc LocalSend) trên máy khác, cùng mạng Wi-Fi, rồi gửi thử nhé!',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    )
                  else
                    for (final h in app.history.take(60)) _HistoryTile(entry: h),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.entry});

  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final cs = Theme.of(context).colorScheme;
    final isText = entry.isText;
    final sizeText = isText ? 'Tin nhắn' : formatBytes(entry.size);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: cs.secondaryContainer,
          foregroundColor: cs.onSecondaryContainer,
          child: Icon(isText ? Icons.chat_bubble_outline : iconForName(entry.fileName)),
        ),
        title: Text(
          isText ? (entry.text ?? '') : entry.fileName,
          maxLines: isText ? 2 : 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('$sizeText · từ ${entry.from} · ${formatTime(entry.time)}'),
        onTap: () => app.openHistoryEntry(entry),
        trailing: (!isText && PlatformBridge.canOpenFolder && entry.path != null)
            ? IconButton(
                tooltip: 'Hiện trong thư mục',
                icon: const Icon(Icons.folder_open_outlined),
                onPressed: () => PlatformBridge.revealFile(entry.path!),
              )
            : null,
      ),
    );
  }
}

/// Vòng sóng lan toả quanh biểu tượng thiết bị.
class _PulseAvatar extends StatefulWidget {
  const _PulseAvatar({required this.active});

  final bool active;

  @override
  State<_PulseAvatar> createState() => _PulseAvatarState();
}

class _PulseAvatarState extends State<_PulseAvatar> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = widget.active ? cs.primary : cs.error;
    return SizedBox(
      width: 180,
      height: 180,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => CustomPaint(
          painter: _RipplePainter(progress: _controller.value, color: color),
          child: child,
        ),
        child: Center(
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Icon(
              Platform.isAndroid
                  ? Icons.smartphone
                  : Platform.isMacOS
                      ? Icons.laptop_mac
                      : Icons.computer,
              color: widget.active ? cs.onPrimary : cs.onError,
              size: 42,
            ),
          ),
        ),
      ),
    );
  }
}

class _RipplePainter extends CustomPainter {
  _RipplePainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;
    const minR = 44.0;
    for (var i = 0; i < 3; i++) {
      final t = (progress + i / 3) % 1.0;
      final paint = Paint()
        ..style = PaintingStyle.fill
        ..color = color.withValues(alpha: (1 - t) * 0.28);
      canvas.drawCircle(center, minR + (maxR - minR) * t, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RipplePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
