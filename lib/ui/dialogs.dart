import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/receive_server.dart';
import '../core/utils.dart';
import 'widgets.dart';

/// Hộp thoại nhập chữ dùng chung (tên thiết bị, PIN, văn bản, IP...).
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  String? helper,
  int maxLines = 1,
  TextInputType? keyboardType,
  String confirmLabel = 'Lưu',
  bool showPaste = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _TextInputDialog(
      title: title,
      initial: initial,
      hint: hint,
      helper: helper,
      maxLines: maxLines,
      keyboardType: keyboardType,
      confirmLabel: confirmLabel,
      showPaste: showPaste,
    ),
  );
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.helper,
    required this.maxLines,
    required this.keyboardType,
    required this.confirmLabel,
    required this.showPaste,
  });

  final String title;
  final String initial;
  final String? hint;
  final String? helper;
  final int maxLines;
  final TextInputType? keyboardType;
  final String confirmLabel;
  final bool showPaste;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    _controller.text = text;
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    final multi = widget.maxLines > 1;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLines: widget.maxLines,
          minLines: multi ? 3 : 1,
          keyboardType: multi ? TextInputType.multiline : widget.keyboardType,
          textInputAction: multi ? TextInputAction.newline : TextInputAction.done,
          onSubmitted: multi ? null : (_) => _submit(),
          decoration: InputDecoration(
            hintText: widget.hint,
            helperText: widget.helper,
            helperMaxLines: 3,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        if (widget.showPaste)
          TextButton.icon(
            onPressed: _paste,
            icon: const Icon(Icons.content_paste),
            label: const Text('Dán'),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Huỷ')),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// Hỏi người dùng có nhận tệp hay không.
class IncomingRequestDialog extends StatefulWidget {
  const IncomingRequestDialog({super.key, required this.request});

  final IncomingRequest request;

  @override
  State<IncomingRequestDialog> createState() => _IncomingRequestDialogState();
}

class _IncomingRequestDialogState extends State<IncomingRequestDialog> {
  bool _done = false;

  @override
  void initState() {
    super.initState();
    widget.request.closed.addListener(_onClosed);
  }

  @override
  void dispose() {
    widget.request.closed.removeListener(_onClosed);
    super.dispose();
  }

  /// Bên gửi huỷ hoặc hết thời gian chờ -> tự đóng hộp thoại.
  void _onClosed() {
    if (_done || !mounted || !widget.request.closed.value) return;
    _done = true;
    final route = ModalRoute.of(context);
    if (route == null) return;
    if (route.isCurrent) {
      Navigator.of(context).pop(false);
    } else if (route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  void _answer(bool accept) {
    if (_done) return;
    _done = true;
    widget.request.decide(accept);
    Navigator.of(context).pop(accept);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return AlertDialog(
      icon: const Icon(Icons.download_rounded, size: 36),
      title: Text('${r.sender.alias} muốn gửi cho bạn'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${r.files.length} tệp · ${formatBytes(r.totalSize)}', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            for (final f in r.files.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(iconForName(f.fileName), size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(f.fileName, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 8),
                    Text(formatBytes(f.size), style: muted),
                  ],
                ),
              ),
            if (r.files.length > 6) Text('… và ${r.files.length - 6} tệp khác', style: muted),
            const SizedBox(height: 10),
            Text('Từ địa chỉ ${r.senderIp}', style: muted),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _answer(false), child: const Text('Từ chối')),
        FilledButton.icon(
          onPressed: () => _answer(true),
          icon: const Icon(Icons.check),
          label: const Text('Nhận'),
        ),
      ],
    );
  }
}

/// Hiển thị tin nhắn văn bản nhận được.
class TextMessageDialog extends StatelessWidget {
  const TextMessageDialog({super.key, required this.from, required this.text});

  final String from;
  final String text;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.chat_bubble_outline),
      title: Text('Tin nhắn từ $from'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360, maxWidth: 480),
        child: SingleChildScrollView(child: SelectableText(text)),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            AppState.instance.toast('Đã sao chép vào bộ nhớ tạm');
          },
          icon: const Icon(Icons.copy),
          label: const Text('Sao chép'),
        ),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Đóng')),
      ],
    );
  }
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Đồng ý',
  String cancelLabel = 'Không',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(cancelLabel)),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(confirmLabel)),
      ],
    ),
  );
  return result ?? false;
}
