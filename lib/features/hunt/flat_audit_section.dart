// Hunt > Flat Audit: pick the flat being viewed, measure it live (noise, sunlight,
// network), run the 12-point inspection, add photo notes and watch the score update.
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/hunt/flat_scorer.dart';
import '../../core/vault/evidence_service.dart' show newRecordId;
import '../../services/entitlement_service.dart' show kFreeFlatLimit;
import '../../state/app_scope.dart';
import '../../state/hunt_controller.dart';
import '../../ui/widgets.dart';
import 'audit_sensor_cards.dart';
import 'hunt_widgets.dart';

/// Live flat-viewing audit for one shortlisted flat at a time.
class FlatAuditSection extends StatefulWidget {
  const FlatAuditSection({super.key});

  @override
  State<FlatAuditSection> createState() => _FlatAuditSectionState();
}

class _FlatAuditSectionState extends State<FlatAuditSection> {
  String? _selectedId;

  Future<void> _addFlat(HuntController hunt) async {
    if (!hunt.canAddFlat) return showSnack(context, _upsell);
    final flat = await showFlatDialog(context);
    if (flat == null) return;
    final saved = await hunt.saveFlat(flat);
    if (!mounted) return;
    saved ? setState(() => _selectedId = flat.id) : showSnack(context, _upsell);
  }

  Future<void> _editFlat(HuntController hunt, FlatCandidate f) async {
    final edited = await showFlatDialog(context, existing: f);
    if (edited != null) await hunt.patchFlat(f.id, (_) => edited);
  }

  Future<void> _removeFlat(HuntController hunt, FlatCandidate f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove flat?'),
        content: Text('${f.label} and its photo notes will be deleted from this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await hunt.removeFlat(f.id);
  }

  @override
  Widget build(BuildContext context) {
    final hunt = AppScope.of(context).hunt;
    return ListenableBuilder(
      listenable: hunt,
      builder: (context, _) {
        final flat = hunt.flatById(_selectedId ?? '') ?? hunt.flats.firstOrNull;
        final selector = _FlatSelector(
          flats: hunt.flats,
          selected: flat,
          canAdd: hunt.canAddFlat,
          onSelect: (id) => setState(() => _selectedId = id),
          onAdd: () => _addFlat(hunt),
          onEdit: flat == null ? null : () => _editFlat(hunt, flat),
          onRemove: flat == null ? null : () => _removeFlat(hunt, flat),
        );
        if (flat == null) {
          return ResponsiveScroll(children: [
            selector,
            SectionCard(
              title: 'Audit a flat while you view it',
              icon: Icons.travel_explore_rounded,
              child: EmptyHint(
                icon: Icons.apartment_rounded,
                title: 'No flat being audited',
                message: 'Add the flat you are visiting. RentShield measures noise, sunlight and network, '
                    'walks you through a 12-point inspection and works out its true monthly cost.',
                action: FilledButton.icon(
                  onPressed: () => _addFlat(hunt),
                  icon: const Icon(Icons.add_home_outlined),
                  label: const Text('Add a flat to audit'),
                ),
              ),
            ),
          ]);
        }
        final ranked = hunt.ranking.flats.firstWhere((r) => r.candidate.id == flat.id);
        final k = ValueKey(flat.id);
        return ResponsiveScroll(children: [
          selector,
          _ScoreSummaryCard(ranked: ranked, hasBudget: hunt.budget != null),
          ResponsiveGrid(minTileWidth: 400, maxColumns: 2, children: [
            NoiseMeterCard(key: k, flat: flat),
            CompassCard(key: k, flat: flat),
            NetworkCheckCard(key: k, flat: flat),
            _PhotoNotesCard(key: k, flat: flat),
          ]),
          _InspectionCard(flat: flat),
        ]);
      },
    );
  }
}

const _upsell = 'The free plan compares up to $kFreeFlatLimit flats. Tenant Shield Pass unlocks unlimited '
    'comparisons - see Settings > Plans, or remove a flat first.';

class _FlatSelector extends StatelessWidget {
  const _FlatSelector({
    required this.flats,
    required this.selected,
    required this.canAdd,
    required this.onSelect,
    required this.onAdd,
    required this.onEdit,
    required this.onRemove,
  });
  final List<FlatCandidate> flats;
  final FlatCandidate? selected;
  final bool canAdd;
  final ValueChanged<String> onSelect;
  final VoidCallback onAdd;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SectionCard(
      title: 'Flat being audited',
      subtitle: selected?.address.isNotEmpty == true ? selected!.address : null,
      icon: Icons.home_work_outlined,
      trailing: onRemove == null
          ? null
          : IconButton(tooltip: 'Remove flat', icon: const Icon(Icons.delete_outline_rounded), onPressed: onRemove),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (flats.isNotEmpty)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in flats)
              ChoiceChip(
                label: Text(f.label, overflow: TextOverflow.ellipsis),
                selected: f.id == selected?.id,
                onSelected: (_) => onSelect(f.id),
              ),
          ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(onPressed: onAdd, icon: const Icon(Icons.add_rounded), label: const Text('Add flat')),
          if (onEdit != null)
            OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.edit_outlined), label: const Text('Edit costs')),
        ]),
        if (!canAdd) ...[
          const SizedBox(height: 8),
          Text(_upsell, style: t.bodySmall),
        ],
      ]),
    );
  }
}

class _ScoreSummaryCard extends StatelessWidget {
  const _ScoreSummaryCard({required this.ranked, required this.hasBudget});
  final RankedFlat ranked;
  final bool hasBudget;

  @override
  Widget build(BuildContext context) {
    final s = ranked.score;
    final t = Theme.of(context).textTheme;
    return SectionCard(
      title: 'Live flat score',
      subtitle: hasBudget ? 'Cost scored against your budget' : 'Cost scored against your other shortlisted flats',
      icon: Icons.insights_rounded,
      child: ResponsiveGrid(minTileWidth: 300, maxColumns: 2, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            SizedBox(width: 120, child: StatTile(label: 'Score / 100', value: '${s.total}', color: scoreColor(s.total))),
            SizedBox(
              width: 150,
              child: StatTile(label: 'True monthly cost', value: formatInr(s.trueCost.total), icon: Icons.payments_outlined),
            ),
          ]),
          const SizedBox(height: 12),
          SubScoreBars(score: s),
        ]),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Flags', style: t.titleSmall),
          const SizedBox(height: 4),
          FlagList(flags: s.flags),
          const SizedBox(height: 8),
          KeyValueRow('Upfront cash on move-in', formatInr(s.trueCost.upfrontCash)),
        ]),
      ]),
    );
  }
}

class _InspectionCard extends StatelessWidget {
  const _InspectionCard({required this.flat});
  final FlatCandidate flat;

  @override
  Widget build(BuildContext context) {
    final hunt = AppScope.of(context).hunt;
    final counts = {for (final s in CheckState.values) s: 0};
    for (final i in InspectionItem.values) {
      counts[flat.stateOf(i)] = counts[flat.stateOf(i)]! + 1;
    }
    return SectionCard(
      title: '12-point inspection',
      subtitle: '${counts[CheckState.pass]} pass · ${counts[CheckState.fail]} fail · ${counts[CheckState.unknown]} unsure',
      icon: Icons.checklist_rounded,
      child: ResponsiveGrid(minTileWidth: 260, maxColumns: 3, spacing: 12, children: [
        for (final item in InspectionItem.values)
          _InspectionTile(
            item: item,
            state: flat.stateOf(item),
            onChanged: (s) => hunt.patchFlat(flat.id, (f) => f.copyWith(checklist: {...f.checklist, item: s})),
          ),
      ]),
    );
  }
}

class _InspectionTile extends StatelessWidget {
  const _InspectionTile({required this.item, required this.state, required this.onChanged});
  final InspectionItem item;
  final CheckState state;
  final ValueChanged<CheckState> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: t.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(item.label, style: t.textTheme.titleSmall, overflow: TextOverflow.ellipsis)),
          Text('weight ${item.weight}', style: t.textTheme.bodySmall),
        ]),
        const SizedBox(height: 8),
        SegmentedButton<CheckState>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: CheckState.pass, label: Text('Pass'), tooltip: 'Pass'),
            ButtonSegment(value: CheckState.fail, label: Text('Fail'), tooltip: 'Fail'),
            ButtonSegment(value: CheckState.unknown, label: Text('Unsure'), tooltip: 'Not checked / unsure'),
          ],
          selected: {state},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      ]),
    );
  }
}

class _PhotoNotesCard extends StatelessWidget {
  const _PhotoNotesCard({super.key, required this.flat});
  final FlatCandidate flat;

  Future<void> _add(BuildContext context, {required bool camera}) async {
    final app = AppScope.of(context);
    final picked = await app.services.media.pickImage(camera: camera);
    if (picked == null || !context.mounted) return;
    final note = await promptText(context, title: 'Photo note', label: 'What does this photo show?');
    if (note == null) return;
    await app.hunt.addPhotoNote(flat.id, picked.bytes, note);
  }

  @override
  Widget build(BuildContext context) {
    final hunt = AppScope.of(context).hunt;
    return SectionCard(
      title: 'Photo notes',
      subtitle: 'Seepage, meters, views - kept only on this device',
      icon: Icons.photo_camera_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          AsyncActionButton(label: 'Take photo', icon: Icons.photo_camera_rounded, onPressed: () => _add(context, camera: true)),
          AsyncActionButton(
              label: 'From gallery', icon: Icons.photo_library_outlined, tonal: true, onPressed: () => _add(context, camera: false)),
        ]),
        const SizedBox(height: 12),
        if (flat.photoNotes.isEmpty)
          Text('No photos yet.', style: Theme.of(context).textTheme.bodySmall)
        else
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in flat.photoNotes)
              _PhotoThumb(
                note: p,
                bytes: p.blobId == null ? null : hunt.photoBytes(p.blobId!),
                onDelete: () => hunt.removePhotoNote(flat.id, p.id),
              ),
          ]),
      ]),
    );
  }
}

class _PhotoThumb extends StatelessWidget {
  const _PhotoThumb({required this.note, required this.bytes, required this.onDelete});
  final PhotoNote note;
  final Uint8List? bytes;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final b = bytes;
    return SizedBox(
      width: 132,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Stack(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 132,
              height: 96,
              child: b == null
                  ? const ColoredBox(color: Colors.black12, child: Icon(Icons.broken_image_outlined))
                  : Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            child: IconButton.filledTonal(
              tooltip: 'Delete photo',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              icon: const Icon(Icons.close_rounded),
              onPressed: onDelete,
            ),
          ),
        ]),
        const SizedBox(height: 4),
        Text(note.note, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }
}

/// Add/edit dialog for a flat's quoted costs; returns the updated candidate or null.
Future<FlatCandidate?> showFlatDialog(BuildContext context, {FlatCandidate? existing}) =>
    showDialog<FlatCandidate>(context: context, builder: (_) => _FlatFormDialog(existing: existing));

class _FlatFormDialog extends StatefulWidget {
  const _FlatFormDialog({this.existing});
  final FlatCandidate? existing;

  @override
  State<_FlatFormDialog> createState() => _FlatFormDialogState();
}

class _FlatFormDialogState extends State<_FlatFormDialog> {
  final _form = GlobalKey<FormState>();
  late final CostInputs? _c = widget.existing?.costInputs;
  late final _label = TextEditingController(text: widget.existing?.label);
  late final _address = TextEditingController(text: widget.existing?.address);
  late final _rent = _num(_c?.baseRent);
  late final _maintenance = _num(_c?.maintenance);
  late final _brokerage = _num(_c?.brokerage);
  late final _deposit = _num(_c?.securityDeposit);
  late final _months = TextEditingController(text: '${_c?.leaseMonths ?? 11}');
  late final _km = TextEditingController();
  late final _perKm = TextEditingController(text: '8');
  late final _monthlyCommute = _num(_c?.monthlyCommute);

  /// Editing keeps the stored monthly figure; new flats start from distance.
  late bool _byDistance = widget.existing == null;

  static TextEditingController _num(double? v) =>
      TextEditingController(text: v == null || v == 0 ? '' : v.toStringAsFixed(0));

  List<TextEditingController> get _all =>
      [_label, _address, _rent, _maintenance, _brokerage, _deposit, _months, _km, _perKm, _monthlyCommute];

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  double _amount(TextEditingController c) => parseAmount(c.text) ?? 0;

  void _save() {
    if (!_form.currentState!.validate()) return;
    final commute = _byDistance
        ? CommuteEstimate.monthly(oneWayKm: _amount(_km), costPerKm: _amount(_perKm))
        : _amount(_monthlyCommute);
    final inputs = (_c ?? CostInputs(baseRent: 0)).copyWith(
      baseRent: _amount(_rent),
      maintenance: _amount(_maintenance),
      brokerage: _amount(_brokerage),
      securityDeposit: _amount(_deposit),
      leaseMonths: int.parse(_months.text.trim()),
      monthlyCommute: commute,
    );
    final e = widget.existing;
    Navigator.pop(
      context,
      e == null
          ? FlatCandidate(id: newRecordId(), label: _label.text.trim(), address: _address.text.trim(), costInputs: inputs)
          : e.copyWith(label: _label.text.trim(), address: _address.text.trim(), costInputs: inputs),
    );
  }

  Widget _field(TextEditingController c, String label,
          {String? Function(String?)? validator, bool number = true, bool rupees = true}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: c,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
          decoration: InputDecoration(labelText: label, prefixText: number && rupees ? '₹ ' : null),
          validator: validator ??
              (number ? (v) => v!.trim().isEmpty || (parseAmount(v) ?? -1) >= 0 ? null : 'Enter a number' : null),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add flat' : 'Edit flat'),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _field(_label, 'Flat label (e.g. B-1104, Tower B)',
                  number: false, validator: (v) => v!.trim().isEmpty ? 'Give the flat a name' : null),
              _field(_address, 'Address', number: false, validator: (_) => null),
              _field(_rent, 'Monthly rent',
                  validator: (v) => (parseAmount(v!) ?? 0) > 0 ? null : 'Enter the monthly rent'),
              _field(_maintenance, 'Monthly maintenance'),
              _field(_brokerage, 'Brokerage (one-time)'),
              _field(_deposit, 'Security deposit'),
              _field(_months, 'Lease length (months)', rupees: false,
                  validator: (v) => (int.tryParse(v!.trim()) ?? 0) > 0 ? null : 'Whole months, e.g. 11'),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Commute to work', style: Theme.of(context).textTheme.titleSmall),
              ),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('By distance')),
                  ButtonSegment(value: false, label: Text('Monthly ₹')),
                ],
                selected: {_byDistance},
                onSelectionChanged: (s) => setState(() => _byDistance = s.first),
              ),
              const SizedBox(height: 12),
              if (_byDistance) ...[
                _field(_km, 'One-way distance (km)', rupees: false),
                _field(_perKm, 'Cost per km'),
                Text('Round trip × 22 work days a month.', style: Theme.of(context).textTheme.bodySmall),
              ] else
                _field(_monthlyCommute, 'Monthly commute cost'),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
