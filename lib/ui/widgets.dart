import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/utils.dart';

IconData iconForName(String name) {
  final mime = mimeFromName(name);
  if (mime.startsWith('image/')) return Icons.image_outlined;
  if (mime.startsWith('video/')) return Icons.movie_outlined;
  if (mime.startsWith('audio/')) return Icons.music_note_outlined;
  if (mime == 'application/pdf') return Icons.picture_as_pdf_outlined;
  if (mime == 'application/vnd.android.package-archive') return Icons.android;
  if (mime.contains('zip') || mime.contains('rar') || mime.contains('7z')) return Icons.archive_outlined;
  if (mime.startsWith('text/') || mime.contains('word') || mime.contains('sheet') || mime.contains('presentation')) {
    return Icons.description_outlined;
  }
  return Icons.insert_drive_file_outlined;
}

IconData deviceIcon(DeviceType type) => switch (type) {
      DeviceType.mobile => Icons.smartphone,
      DeviceType.web => Icons.language,
      DeviceType.headless || DeviceType.server => Icons.dns_outlined,
      DeviceType.desktop => Icons.computer,
    };

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Giới hạn bề rộng nội dung trên màn hình lớn (Windows).
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child, this.maxWidth = 760});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Dòng hiển thị một tệp kèm thanh tiến trình.
class FileProgressTile extends StatelessWidget {
  const FileProgressTile({
    super.key,
    required this.name,
    required this.size,
    required this.done,
    required this.status,
    this.error,
    this.isText = false,
    this.onTap,
  });

  final String name;
  final int size;
  final int done;
  final FileStatus status;
  final String? error;
  final bool isText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final double progress =
        size <= 0 ? (status == FileStatus.done ? 1.0 : 0.0) : (done / size).clamp(0.0, 1.0).toDouble();
    final Widget trailing = switch (status) {
      FileStatus.done => Icon(Icons.check_circle, color: cs.primary),
      FileStatus.failed => Icon(Icons.error_outline, color: cs.error),
      FileStatus.skipped => Icon(Icons.remove_circle_outline, color: cs.outline),
      FileStatus.transferring => Text('${(progress * 100).toStringAsFixed(0)}%'),
      FileStatus.queued => Icon(Icons.schedule, color: cs.outline),
    };
    final subtitle = status == FileStatus.failed && error != null
        ? error!
        : status == FileStatus.skipped
            ? 'Bên nhận bỏ qua tệp này'
            : status == FileStatus.transferring
                ? '${formatBytes(done)} / ${formatBytes(size)}'
                : formatBytes(size);
    return ListTile(
      onTap: onTap,
      leading: Icon(isText ? Icons.chat_bubble_outline : iconForName(name)),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (status == FileStatus.transferring) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress, borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 4),
          ],
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: status == FileStatus.failed ? cs.error : null),
          ),
        ],
      ),
      trailing: trailing,
    );
  }
}
