// Shared pieces of the evidence vault screens: sealed-photo tiles, the integrity
// details sheet, a text prompt dialog and the photo capture flow.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/vault/evidence_service.dart';
import '../../../state/app_scope.dart';
import '../../../ui/theme.dart';
import '../../../ui/widgets.dart';

final _utcFmt = DateFormat("d MMM yyyy, HH:mm:ss 'UTC'");

/// "1 May 2026, 04:30:00 UTC".
String formatUtc(DateTime d) => _utcFmt.format(d.toUtc());

/// First 12 hex chars of a hash, for compact captions.
String shortHash(String hex) => hex.length <= 12 ? hex : '${hex.substring(0, 12)}…';

/// True when the layout should show list + detail side by side.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= kDesktopBreakpoint;

/// One-field text dialog; returns the trimmed text, or null when cancelled.
Future<String?> promptText(BuildContext context,
        {required String title, required String label, String initial = '', String action = 'Save'}) =>
    showDialog<String>(
        context: context,
        builder: (_) => _TextPromptDialog(title: title, label: label, initial: initial, action: action));

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({required this.title, required this.label, required this.initial, required this.action});
  final String title, label, initial, action;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final _ctrl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _ctrl.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: widget.label),
          onSubmitted: (_) => _done(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _done, child: Text(widget.action)),
        ],
      );
}

/// Asks for the angle, picks a photo (camera or gallery) and seals it into the vault.
/// Returns null when the user cancels at any step.
Future<EvidenceRecord?> captureSealedPhoto(BuildContext context,
    {required EvidenceKind kind, required String room, required bool camera, String? title}) async {
  final app = AppScope.of(context);
  final angle = title ??
      await promptText(context,
          title: 'What does this photo show?', label: 'Angle / subject (e.g. North wall)', action: 'Continue');
  if (angle == null) return null;
  final picked = await app.services.media.pickImage(camera: camera);
  if (picked == null) return null;
  return app.evidence.capturePhoto(
      kind: kind, room: room, title: angle.isEmpty ? 'General view' : angle, bytes: picked.bytes);
}

/// Thumbnail of a sealed record captioned with UTC time, GPS and short SHA-256,
/// plus a Verify action and a details sheet with the full hashes.
class EvidenceTile extends StatefulWidget {
  const EvidenceTile({super.key, required this.record});
  final EvidenceRecord record;

  @override
  State<EvidenceTile> createState() => _EvidenceTileState();
}

class _EvidenceTileState extends State<EvidenceTile> {
  VerificationResult? _result;

  @override
  void didUpdateWidget(EvidenceTile old) {
    super.didUpdateWidget(old);
    if (old.record.id != widget.record.id) _result = null;
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.record, t = Theme.of(context);
    final evidence = AppScope.of(context).evidence;
    final bytes = r.photoBlobId == null ? null : evidence.photoBytes(r.photoBlobId!);
    final caption = t.textTheme.bodySmall;
    final result = _result;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: bytes == null
              ? ColoredBox(
                  color: t.colorScheme.surfaceContainerHighest,
                  child: Icon(r.meterValue != null ? Icons.speed_outlined : Icons.image_not_supported_outlined,
                      size: 36, color: t.colorScheme.onSurfaceVariant),
                )
              : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.meterValue == null ? r.title : '${r.title}: ${r.meterValue}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.titleSmall),
            Text(formatUtc(r.capturedAtUtc), style: caption),
            Text(r.geo == null ? 'no GPS' : 'GPS ${r.geo!.label}', maxLines: 1, overflow: TextOverflow.ellipsis, style: caption),
            Text(
                r.photoSha256 == null ? 'Digest ${shortHash(r.recordDigest)}' : 'SHA-256 ${shortHash(r.photoSha256!)}',
                style: caption?.copyWith(fontFamily: 'monospace')),
            if (r.condition != null || r.note.isNotEmpty)
              Text([?r.condition?.label, if (r.note.isNotEmpty) r.note].join(' · '),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: caption),
            if (result != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SeverityChip(result.ok ? TrafficLight.green : TrafficLight.red,
                    text: result.ok ? 'Intact' : 'Tampered'),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: Row(children: [
            TextButton.icon(
              onPressed: () => setState(() => _result = evidence.verify(r.id)),
              icon: const Icon(Icons.verified_outlined, size: 18),
              label: const Text('Verify'),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Integrity details',
              icon: const Icon(Icons.info_outline),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => _IntegritySheet(record: r, result: result),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _IntegritySheet extends StatelessWidget {
  const _IntegritySheet({required this.record, required this.result});
  final EvidenceRecord record;
  final VerificationResult? result;

  @override
  Widget build(BuildContext context) {
    final r = record, t = Theme.of(context);
    final mono = t.textTheme.bodySmall?.copyWith(fontFamily: 'monospace');
    Widget field(String label, String value, {bool monospace = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.textTheme.labelMedium),
            SelectableText(value, style: monospace ? mono : t.textTheme.bodyMedium),
          ]),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Integrity details', style: t.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('The photo hash and record digest were sealed at capture. Any edit to the photo, time, '
              'place or reading changes them, so a mismatch proves tampering.', style: t.textTheme.bodySmall),
          const SizedBox(height: 12),
          field('Subject', '${r.room} - ${r.title}'),
          field('Captured (UTC)', formatUtc(r.capturedAtUtc)),
          field('GPS', r.geo?.label ?? 'not recorded'),
          if (r.meterValue != null) field('Reading', '${r.meterType ?? r.title}: ${r.meterValue}'),
          field('Photo SHA-256', r.photoSha256 ?? 'no photo', monospace: true),
          field('Record digest', r.recordDigest, monospace: true),
          field('Record id', r.id, monospace: true),
          if (result != null)
            SeverityChip(result!.ok ? TrafficLight.green : TrafficLight.red,
                text: result!.ok
                    ? 'Verified: photo and record intact'
                    : result!.photoOk == false
                        ? 'Photo hash mismatch'
                        : 'Record digest mismatch'),
        ]),
      ),
    );
  }
}
