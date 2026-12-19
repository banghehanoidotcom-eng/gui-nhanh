import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/sender.dart';
import '../core/utils.dart';
import 'dialogs.dart';
import 'widgets.dart';

class SendProgressPage extends StatefulWidget {
  const SendProgressPage({super.key, required this.session});

  final SendSession session;

  @override
  State<SendProgressPage> createState() => _SendProgressPageState();
}

class _SendProgressPageState extends State<SendProgressPage> {
  SendState? _lastState;
  bool _askingPin = false;

  SendSession get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _s.addListener(_onChange);
    _onChange();
  }

  @override
  void dispose() {
    _s.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final state = _s.state;
    if (state == SendState.pinRequired && _lastState != SendState.pinRequired && !_askingPin) {
      _askingPin = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _askPin());
    }
    _lastState = state;
  }

  Future<void> _askPin() async {
    if (!mounted) return;
    final pin = await showTextInputDialog(
      context,
      title: _s.pinAttempts == 0 ? 'Cần mã PIN' : 'Sai mã PIN, nhập lại',
      hint: 'Mã PIN do bên nhận đặt',
      keyboardType: TextInputType.number,
      confirmLabel: 'Gửi',
    );
    _askingPin = false;
    if (!mounted) return;
    if (pin == null || pin.trim().isEmpty) return;
    unawaited(_s.start(pin: pin.trim()));
  }

  Future<void> _onBack() async {
    if (!_s.isActive) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'Huỷ gửi?',
      message: 'Các tệp chưa gửi xong sẽ bị dừng.',
      confirmLabel: 'Huỷ gửi',
      cancelLabel: 'Tiếp tục gửi',
    );
    if (!ok) return;
    await _s.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _s,
      builder: (context, _) {
        return PopScope<Object?>(
          canPop: !_s.isActive,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) _onBack();
          },
          child: Scaffold(
            appBar: AppBar(title: Text('Gửi tới ${_s.target.info.alias}')),
            body: Column(
              children: [
                _Header(session: _s, onRetryPin: () => _askPin()),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: _s.files.length,
                    itemBuilder: (context, i) {
                      final f = _s.files[i];
                      return FileProgressTile(
                        name: f.item.isText ? (f.item.text ?? '') : f.item.name,
                        isText: f.item.isText,
                        size: f.item.size,
                        done: f.sent,
                        status: f.status,
                        error: f.error,
                      );
                    },
                  ),
                ),
              ],
            ),
            bottomNavigationBar: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _s.isActive
                    ? OutlinedButton.icon(
                        onPressed: _onBack,
                        icon: const Icon(Icons.close),
                        label: const Text('Huỷ'),
                      )
                    : FilledButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Xong'),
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
  const _Header({required this.session, required this.onRetryPin});

  final SendSession session;
  final VoidCallback onRetryPin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = session;
    final alias = s.target.info.alias;

    var icon = Icons.info_outline;
    var color = cs.primary;
    var title = '';
    String? subtitle;
    var busy = false;

    switch (s.state) {
      case SendState.connecting:
        icon = Icons.wifi;
        title = 'Đang kết nối…';
        busy = true;
      case SendState.waiting:
        icon = Icons.hourglass_top;
        title = 'Đang chờ "$alias" đồng ý…';
        subtitle = 'Bên nhận cần bấm "Nhận" trên thiết bị của họ.';
        busy = true;
      case SendState.sending:
        icon = Icons.upload;
        title = 'Đang gửi ${s.doneCount}/${s.files.length} tệp';
        final speed = s.speed.bytesPerSecond;
        final remain = s.totalBytes - s.sentBytes;
        final eta = speed > 0 ? ' · còn ${formatDuration(Duration(seconds: (remain / speed).round()))}' : '';
        subtitle = '${formatBytes(s.sentBytes)} / ${formatBytes(s.totalBytes)}'
            '${speed > 0 ? ' · ${formatBytes(speed)}/s' : ''}$eta';
      case SendState.finished:
        icon = Icons.check_circle;
        title = 'Đã gửi xong!';
        subtitle = '${s.doneCount} mục · ${formatBytes(s.totalBytes)}';
      case SendState.rejected:
        icon = Icons.block;
        color = cs.error;
        title = '"$alias" đã từ chối.';
      case SendState.busy:
        icon = Icons.do_not_disturb_on;
        color = cs.error;
        title = '"$alias" đang bận nhận từ thiết bị khác.';
        subtitle = 'Hãy thử lại sau ít phút.';
      case SendState.pinRequired:
        icon = Icons.lock_outline;
        color = cs.tertiary;
        title = 'Bên nhận yêu cầu mã PIN.';
      case SendState.failed:
        icon = Icons.error_outline;
        color = cs.error;
        title = 'Gửi không thành công';
        subtitle = s.error;
      case SendState.canceled:
        icon = Icons.cancel_outlined;
        color = cs.outline;
        title = 'Đã huỷ.';
    }

    final progress = s.totalBytes == 0 ? 0.0 : (s.sentBytes / s.totalBytes).clamp(0.0, 1.0).toDouble();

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
          if (busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (s.state == SendState.sending) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: progress, minHeight: 6, borderRadius: BorderRadius.circular(4)),
          ],
          if (s.state == SendState.pinRequired) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onRetryPin,
              icon: const Icon(Icons.lock_open),
              label: const Text('Nhập mã PIN'),
            ),
          ],
          if (s.state == SendState.finished && s.files.any((f) => f.status == FileStatus.skipped)) ...[
            const SizedBox(height: 8),
            Text('Một số tệp bị bên nhận bỏ qua.', style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}
