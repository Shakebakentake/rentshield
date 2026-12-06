// One room of the Day-1 inspection wizard: checklist with condition chips,
// sealed photos (or meter readings for "Utility Meters").
import 'package:flutter/material.dart';

import '../../../core/vault/evidence_service.dart';
import '../../../state/app_scope.dart';
import '../../../ui/widgets.dart';
import 'evidence_widgets.dart';

/// Name of the meter room in [kInspectionRooms].
const kMetersRoom = 'Utility Meters';

/// Icon for an inspection room.
IconData roomIcon(String name) => switch (name) {
      'Living Room' => Icons.weekend_outlined,
      'Kitchen' => Icons.kitchen_outlined,
      'Balcony' => Icons.balcony_outlined,
      kMetersRoom => Icons.speed_outlined,
      _ when name.startsWith('Bedroom') => Icons.bed_outlined,
      _ when name.startsWith('Bathroom') => Icons.bathtub_outlined,
      _ => Icons.meeting_room_outlined,
    };

/// Scrollable body for one room. [onNext] advances the wizard (null on the last room).
class RoomDetailView extends StatelessWidget {
  const RoomDetailView({super.key, required this.room, this.onNext});
  final InspectionRoom room;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final evidence = AppScope.of(context).evidence;
    return ListenableBuilder(
      listenable: evidence,
      builder: (context, _) {
        final isMeters = room.name == kMetersRoom;
        return ResponsiveScroll(children: [
          _ChecklistCard(room: room),
          if (isMeters) const _MeterReadingCard() else _PhotosCard(room: room),
          if (onNext != null)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                  onPressed: onNext, icon: const Icon(Icons.arrow_forward), label: const Text('Next room')),
            ),
        ]);
      },
    );
  }
}

class _ChecklistCard extends StatelessWidget {
  const _ChecklistCard({required this.room});
  final InspectionRoom room;

  @override
  Widget build(BuildContext context) {
    final checklist = AppScope.of(context).evidence.checklistFor(room.name);
    return SectionCard(
      title: '${room.name} checklist',
      subtitle: '${checklist.items.length} of ${room.items.length} items checked',
      icon: Icons.checklist_rounded,
      child: Column(children: [
        for (final item in room.items) ...[
          if (item != room.items.first) const Divider(height: 20),
          _ChecklistItem(room: room.name, item: item, check: checklist.items[item]),
        ],
      ]),
    );
  }
}

class _ChecklistItem extends StatelessWidget {
  const _ChecklistItem({required this.room, required this.item, required this.check});
  final String room, item;
  final ItemCheck? check;

  @override
  Widget build(BuildContext context) {
    final evidence = AppScope.of(context).evidence, t = Theme.of(context);
    final c = check;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(item, style: t.textTheme.bodyLarge)),
        IconButton(
          tooltip: c == null ? 'Pick a condition first' : 'Add note',
          icon: Icon(c?.note.isNotEmpty == true ? Icons.edit_note : Icons.note_add_outlined),
          onPressed: c == null
              ? null
              : () async {
                  final note = await promptText(context, title: item, label: 'Note', initial: c.note);
                  if (note != null) await evidence.setChecklistItem(room, item, c.condition, note: note);
                },
        ),
      ]),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final cond in ItemCondition.values)
          ChoiceChip(
            label: Text(cond.label),
            selected: c?.condition == cond,
            onSelected: (_) => evidence.setChecklistItem(room, item, cond, note: c?.note ?? ''),
          ),
      ]),
      if (c != null && c.note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(c.note, style: t.textTheme.bodySmall),
        ),
    ]);
  }
}

class _PhotosCard extends StatelessWidget {
  const _PhotosCard({required this.room});
  final InspectionRoom room;

  Future<void> _capture(BuildContext context, {required bool camera}) async {
    final r = await captureSealedPhoto(context, kind: EvidenceKind.moveIn, room: room.name, camera: camera);
    if (r != null && context.mounted) showSnack(context, 'Photo sealed: SHA-256 ${shortHash(r.photoSha256 ?? '')}');
  }

  @override
  Widget build(BuildContext context) {
    final photos = AppScope.of(context).evidence.recordsOf(EvidenceKind.moveIn, room: room.name);
    return SectionCard(
      title: 'Day-1 photos',
      subtitle: 'Each photo is hashed (SHA-256) and time-stamped the moment you take it.',
      icon: Icons.photo_camera_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          AsyncActionButton(label: 'Take photo', icon: Icons.photo_camera, onPressed: () => _capture(context, camera: true)),
          AsyncActionButton(
              label: 'From gallery',
              icon: Icons.photo_library_outlined,
              tonal: true,
              onPressed: () => _capture(context, camera: false)),
        ]),
        const SizedBox(height: 12),
        if (photos.isEmpty)
          const EmptyHint(
            icon: Icons.add_a_photo_outlined,
            title: 'No photos yet',
            message: 'Photograph every wall, fixture and existing defect from a few angles.',
          )
        else
          ResponsiveGrid(minTileWidth: 220, maxColumns: 4, spacing: 12, children: [
            for (final r in photos.reversed) EvidenceTile(key: ValueKey(r.id), record: r),
          ]),
      ]),
    );
  }
}

class _MeterReadingCard extends StatefulWidget {
  const _MeterReadingCard();

  @override
  State<_MeterReadingCard> createState() => _MeterReadingCardState();
}

class _MeterReadingCardState extends State<_MeterReadingCard> {
  final _value = TextEditingController();
  String _type = kInspectionRooms.firstWhere((r) => r.name == kMetersRoom).items.first;
  bool _withPhoto = true;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final value = double.tryParse(_value.text.trim().replaceAll(',', ''));
    if (value == null || !value.isFinite) return showSnack(context, 'Enter the meter reading as a number.');
    final app = AppScope.of(context);
    final picked = _withPhoto ? await app.services.media.pickImage() : null;
    if (_withPhoto && picked == null) return;
    await app.evidence.addMeterReading(meterType: _type, value: value, bytes: picked?.bytes);
    _value.clear();
    if (mounted) showSnack(context, '$_type reading sealed.');
  }

  @override
  Widget build(BuildContext context) {
    final meters = kInspectionRooms.firstWhere((r) => r.name == kMetersRoom).items;
    final readings = AppScope.of(context).evidence.meterReadings;
    return SectionCard(
      title: 'Meter readings',
      subtitle: 'Opening readings settle the final utility bill at move-out.',
      icon: Icons.speed_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
          initialValue: _type,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Meter'),
          items: [for (final m in meters) DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => _type = v ?? _type),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _value,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Reading (units)'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Attach a photo of the dial'),
          value: _withPhoto,
          onChanged: (v) => setState(() => _withPhoto = v),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: AsyncActionButton(label: 'Save reading', icon: Icons.save_outlined, onPressed: _save),
        ),
        const SizedBox(height: 12),
        if (readings.isEmpty)
          const EmptyHint(icon: Icons.speed_outlined, title: 'No readings yet', message: 'Record every meter on Day 1.')
        else
          ResponsiveGrid(minTileWidth: 220, maxColumns: 4, spacing: 12, children: [
            for (final r in readings.reversed) EvidenceTile(key: ValueKey(r.id), record: r),
          ]),
      ]),
    );
  }
}
