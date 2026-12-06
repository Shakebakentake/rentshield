// Small widgets shared by the Exit sections.
import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../state/shell_navigation.dart';
import '../../ui/widgets.dart';

/// Empty state shown when no lease has been activated yet.
class NoLeaseHint extends StatelessWidget {
  const NoLeaseHint({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => EmptyHint(
        icon: Icons.description_outlined,
        title: 'Activate a lease first',
        message: message,
        action: FilledButton.icon(
          onPressed: () => AppScope.of(context).nav.go(AppTab.sign, subTab: 2),
          icon: const Icon(Icons.draw_outlined),
          label: const Text('Go to Sign > Activate Lease'),
        ),
      );
}

/// Text field that saves through [onCommit] when submitted or when it loses focus.
class CommitTextField extends StatefulWidget {
  const CommitTextField({
    super.key,
    required this.label,
    required this.value,
    required this.onCommit,
    this.hint,
    this.keyboardType,
  });

  final String label;
  final String value;
  final String? hint;
  final TextInputType? keyboardType;
  final Future<void> Function(String text) onCommit;

  @override
  State<CommitTextField> createState() => _CommitTextFieldState();
}

class _CommitTextFieldState extends State<CommitTextField> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(CommitTextField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && widget.value != _text.text) _text.text = widget.value;
  }

  void _commit() {
    if (_text.text != widget.value) widget.onCommit(_text.text);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _text,
        focusNode: _focus,
        keyboardType: widget.keyboardType,
        onSubmitted: (_) => _commit(),
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      );
}

/// Message preview with "open in WhatsApp" and "copy" actions (the user still taps Send).
class MessageActions extends StatelessWidget {
  const MessageActions({super.key, required this.message, this.phoneDigits, required this.openLabel});
  final String message;
  final String? phoneDigits;
  final String openLabel;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final share = AppScope.of(context).services.share;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: t.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(message, maxLines: 8, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.tonalIcon(
          onPressed: () async {
            final opened = await share.openWhatsApp(message, phoneDigits: phoneDigits);
            if (!opened) {
              await share.copy(message);
              if (context.mounted) showSnack(context, 'WhatsApp is not available - message copied instead.');
            }
          },
          icon: const Icon(Icons.chat_outlined),
          label: Text(openLabel),
        ),
        OutlinedButton.icon(
          onPressed: () async {
            await share.copy(message);
            if (context.mounted) showSnack(context, 'Message copied');
          },
          icon: const Icon(Icons.copy_rounded),
          label: const Text('Copy'),
        ),
      ]),
    ]);
  }
}
