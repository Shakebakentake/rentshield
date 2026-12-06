// Exit > Move-Out Compare: start move-out, Day-1 vs move-out photo pairs with a verdict,
// and closing meter readings.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/exit/deposit_refund_engine.dart';
import '../../core/vault/evidence_service.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../state/feature_controller.dart';
import '../../state/shell_navigation.dart';
import '../../ui/widgets.dart';
import 'exit_common.dart';

final _stampFmt = DateFormat('d MMM yyyy, h:mm a');

/// Day-1 vs move-out comparison for every Day-1 photo, plus closing meters.
class MoveOutCompareSection extends StatelessWidget {
  const MoveOutCompareSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.listenable,
      builder: (context, _) {
        if (app.tenancy.lease == null) {
          return const ResponsiveScroll(children: [
            NoLeaseHint(message: 'Move-out comparison pairs new photos with the Day-1 photos of your active lease.'),
          ]);
        }
        final byRoom = <String, List<EvidenceRecord>>{};
        for (final r in app.evidence.day1Records) {
          (byRoom[r.room] ??= []).add(r);
        }
        return ResponsiveScroll(children: [
          _MoveOutStatusCard(app: app),
          if (byRoom.isEmpty)
            EmptyHint(
              icon: Icons.photo_camera_outlined,
              title: 'No Day-1 photos to compare',
              message: 'Move-out photos are compared spot by spot with the Day-1 inspection.',
              action: FilledButton.icon(
                onPressed: () => app.nav.go(AppTab.live, subTab: 0),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Go to Live > Day-1 Inspection'),
              ),
            )
          else
            ResponsiveGrid(minTileWidth: 480, maxColumns: 2, children: [
              for (final e in byRoom.entries)
                SectionCard(
                  title: e.key,
                  icon: Icons.meeting_room_outlined,
                  subtitle: '${e.value.length} Day-1 spot${e.value.length == 1 ? '' : 's'}',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (var i = 0; i < e.value.length; i++) ...[
                      if (i > 0) const Divider(height: 32),
                      _ComparePair(app: app, moveIn: e.value[i]),
                    ],
                  ]),
                ),
            ]),
          _MetersCard(app: app),
        ]);
      },
    );
  }
}

/// "Start move-out" before the Exit stage; handover date and keys switch during it.
class _MoveOutStatusCard extends StatelessWidget {
  const _MoveOutStatusCard({required this.app});
  final AppState app;

  Future<void> _pickDate(BuildContext context) async {
    final lease = app.tenancy.lease!;
    final first = lease.possessionDate, last = DateTime(lease.endDate.year + 3);
    var initial = app.exit.handoverDate;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final d = await showDatePicker(
        context: context, initialDate: initial, firstDate: first, lastDate: last, helpText: 'Key handover date');
    if (d == null) return;
    await app.exit.setHandoverDate(d);
    if (app.tenancy.stage == LifecycleStage.exit) await app.tenancy.startExit(handover: d);
  }

  Future<void> _start() async {
    final d = app.exit.handoverDate;
    await app.tenancy.startExit(handover: d);
    await app.exit.setHandoverDate(d);
  }

  @override
  Widget build(BuildContext context) {
    final inExit = app.tenancy.stage == LifecycleStage.exit;
    final dateButton = OutlinedButton.icon(
      onPressed: () => _pickDate(context),
      icon: const Icon(Icons.event_outlined),
      label: Text('Handover: ${formatDate(app.exit.handoverDate)}'),
    );
    return SectionCard(
      title: inExit ? 'Move-out in progress' : 'Start move-out',
      icon: Icons.logout_rounded,
      subtitle: inExit
          ? 'The deposit refund clock runs from the key handover date.'
          : 'Pick the key handover date, then start the Exit stage.',
      child: inExit
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              dateButton,
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keys returned to landlord'),
                value: app.exit.keysReturned,
                onChanged: app.exit.setKeysReturned,
              ),
            ])
          : Wrap(spacing: 8, runSpacing: 8, children: [
              dateButton,
              FilledButton.icon(onPressed: _start, icon: const Icon(Icons.flag_outlined), label: const Text('Start move-out')),
            ]),
    );
  }
}

/// Day-1 photo next to its move-out counterpart, with the verdict and a note.
class _ComparePair extends StatelessWidget {
  const _ComparePair({required this.app, required this.moveIn});
  final AppState app;
  final EvidenceRecord moveIn;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cmp = app.exit.comparisonFor(moveIn.id);
    final moveOut = cmp?.moveOutRecordId == null ? null : app.evidence.recordById(cmp!.moveOutRecordId!);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(moveIn.title, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      if (moveIn.note.isNotEmpty)
        Text('Day-1: ${moveIn.note}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _PhotoTile(app: app, label: 'Day-1', record: moveIn)),
        const SizedBox(width: 8),
        Expanded(
          child: moveOut == null
              ? _CaptureSlot(app: app, moveInId: moveIn.id)
              : _PhotoTile(app: app, label: 'Move-out', record: moveOut),
        ),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final v in ComparisonVerdict.values)
          ChoiceChip(
            label: Text(v.label),
            selected: cmp?.verdict == v,
            onSelected: (_) => app.exit.setVerdict(moveIn.id, v),
          ),
      ]),
      const SizedBox(height: 8),
      CommitTextField(
        label: 'Move-out note',
        hint: 'e.g. light scuffs near the switchboard',
        value: cmp?.note ?? '',
        onCommit: (text) => app.exit.setVerdict(moveIn.id, cmp?.verdict ?? ComparisonVerdict.unchanged, note: text),
      ),
    ]);
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 4 / 3,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: child),
        ),
      );
}

/// Sealed photo with its label, capture time and short SHA-256.
class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.app, required this.label, required this.record});
  final AppState app;
  final String label;
  final EvidenceRecord record;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final Uint8List? bytes = record.photoBlobId == null ? null : app.evidence.photoBytes(record.photoBlobId!);
    final hash = record.photoSha256 == null ? '' : ' · #${record.photoSha256!.substring(0, 8)}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Frame(
        child: bytes == null
            ? const Center(child: Icon(Icons.broken_image_outlined))
            : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
      ),
      const SizedBox(height: 4),
      Text(label, style: t.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
      Text('${_stampFmt.format(record.capturedAtUtc.toLocal())}$hash',
          maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall),
    ]);
  }
}

/// Empty move-out slot: camera capture, or upload from the gallery.
class _CaptureSlot extends StatefulWidget {
  const _CaptureSlot({required this.app, required this.moveInId});
  final AppState app;
  final String moveInId;

  @override
  State<_CaptureSlot> createState() => _CaptureSlotState();
}

class _CaptureSlotState extends State<_CaptureSlot> {
  bool _busy = false;

  Future<void> _add({required bool camera}) async {
    setState(() => _busy = true);
    try {
      final m = await widget.app.services.media.pickImage(camera: camera);
      if (m != null) await widget.app.exit.addMoveOutPhoto(widget.moveInId, m.bytes);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not add the photo: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Frame(
        child: InkWell(
          onTap: _busy ? null : () => _add(camera: true),
          child: Center(
            child: _busy
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.add_a_photo_outlined, color: t.colorScheme.primary),
                      const SizedBox(height: 4),
                      Text('Same angle as Day-1',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.labelMedium),
                    ]),
                  ),
          ),
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _busy ? null : () => _add(camera: false),
          icon: const Icon(Icons.photo_library_outlined, size: 18),
          label: const Text('Upload'),
        ),
      ),
    ]);
  }
}

/// Closing reading per Day-1 meter, with units consumed.
class _MetersCard extends StatelessWidget {
  const _MetersCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final openings = app.exit.meterOpenings;
    return SectionCard(
      title: 'Closing meter readings',
      icon: Icons.speed_rounded,
      subtitle: 'Units consumed since Day-1 settle the last utility bills.',
      child: openings.isEmpty
          ? Text('No Day-1 meter readings recorded. Add them in Live > Day-1 Inspection.',
              style: Theme.of(context).textTheme.bodySmall)
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final e in openings.entries) _MeterRow(app: app, type: e.key, opening: e.value),
            ]),
    );
  }
}

class _MeterRow extends StatelessWidget {
  const _MeterRow({required this.app, required this.type, required this.opening});
  final AppState app;
  final String type;
  final double opening;

  Future<void> _commit(BuildContext context, String text) async {
    if (text.trim().isEmpty) return app.exit.removeMeterClosing(type);
    final v = double.tryParse(text.trim());
    if (v == null || !v.isFinite || v < 0) {
      showSnack(context, 'Enter the closing reading as a number');
      return;
    }
    await app.exit.setMeterClosing(type, v);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final closing = app.exit.meterClosings.where((m) => m.meterType == type).firstOrNull;
    final units = closing?.unitsConsumed;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(type, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
            Text('Opening ${_reading(opening)}', style: t.bodySmall),
            Text(
              units == null
                  ? 'Enter the closing reading'
                  : units < 0
                      ? 'Closing is below opening - check the reading'
                      : 'Units consumed: ${_reading(units)}',
              style: t.bodySmall,
            ),
          ]),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 140,
          child: CommitTextField(
            label: 'Closing',
            value: closing == null ? '' : _reading(closing.closingValue),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onCommit: (text) => _commit(context, text),
          ),
        ),
      ]),
    );
  }
}

String _reading(double v) => v.toStringAsFixed(1);
