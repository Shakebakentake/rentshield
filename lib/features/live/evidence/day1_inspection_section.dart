import 'package:flutter/material.dart';

import '../../../core/vault/evidence_service.dart';
import '../../../services/entitlement_service.dart';
import '../../../state/app_scope.dart';
import '../../../state/evidence_controller.dart';
import '../../../state/shell_navigation.dart';
import '../../../ui/widgets.dart';
import 'evidence_widgets.dart';
import 'room_detail.dart';

/// Live > Day-1 Inspection: room-by-room move-in wizard with sealed photos,
/// meter readings and the Day-1 Condition Report PDF.
class Day1InspectionSection extends StatefulWidget {
  const Day1InspectionSection({super.key});

  @override
  State<Day1InspectionSection> createState() => _Day1InspectionSectionState();
}

class _Day1InspectionSectionState extends State<Day1InspectionSection> {
  int _selected = 0;

  void _open(BuildContext context, int i) {
    if (isWide(context)) {
      setState(() => _selected = i);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _RoomPage(index: i)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.tenancy, app.evidence]),
      builder: (context, _) {
        if (app.tenancy.lease == null) {
          return ResponsiveScroll(children: [
            EmptyHint(
              icon: Icons.fact_check_outlined,
              title: 'Activate your lease first',
              message: 'The Day-1 inspection is tied to your lease. Activate it in Sign, then record every room '
                  'on move-in day with sealed, time-stamped photos.',
              action: FilledButton.icon(
                onPressed: () => app.nav.go(AppTab.sign, subTab: 2),
                icon: const Icon(Icons.draw_outlined),
                label: const Text('Activate lease in Sign'),
              ),
            ),
          ]);
        }
        final overview = [
          const _ProgressCard(),
          _RoomList(selected: isWide(context) ? _selected : null, onOpen: (i) => _open(context, i)),
          const _ExportCard(),
        ];
        if (!isWide(context)) return ResponsiveScroll(children: overview);
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 400, child: ResponsiveScroll(children: overview)),
          const VerticalDivider(width: 1),
          Expanded(
            child: RoomDetailView(
              key: ValueKey(_selected),
              room: kInspectionRooms[_selected],
              onNext: _selected + 1 < kInspectionRooms.length ? () => setState(() => _selected++) : null,
            ),
          ),
        ]);
      },
    );
  }
}

/// Phone layout: one room per pushed page; "Next room" replaces the page.
class _RoomPage extends StatelessWidget {
  const _RoomPage({required this.index});
  final int index;

  @override
  Widget build(BuildContext context) {
    final room = kInspectionRooms[index];
    final hasNext = index + 1 < kInspectionRooms.length;
    return Scaffold(
      appBar: AppBar(title: Text(room.name)),
      body: RoomDetailView(
        room: room,
        onNext: hasNext
            ? () => Navigator.of(context)
                .pushReplacement(MaterialPageRoute<void>(builder: (_) => _RoomPage(index: index + 1)))
            : null,
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard();

  @override
  Widget build(BuildContext context) {
    final evidence = AppScope.of(context).evidence, t = Theme.of(context);
    final total = kInspectionRooms.length, missing = evidence.roomsMissingDay1;
    final done = total - missing.length;
    return SectionCard(
      title: 'Day-1 Move-In Inspection',
      subtitle: 'Record each room before you unpack: it is your proof against deposit deductions.',
      icon: Icons.fact_check_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$done of $total rooms recorded', style: t.textTheme.titleSmall),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: done / total, minHeight: 8, borderRadius: BorderRadius.circular(8)),
        const SizedBox(height: 8),
        Text(
          missing.isEmpty ? 'Every room has sealed evidence.' : 'Still to record: ${missing.join(', ')}',
          style: t.textTheme.bodySmall,
        ),
      ]),
    );
  }
}

class _RoomList extends StatelessWidget {
  const _RoomList({required this.selected, required this.onOpen});
  final int? selected;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final evidence = AppScope.of(context).evidence;
    final missing = evidence.roomsMissingDay1.toSet();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (final (i, room) in kInspectionRooms.indexed)
          ListTile(
            selected: selected == i,
            leading: Icon(roomIcon(room.name)),
            title: Text(room.name),
            subtitle: Text(
              '${_evidenceCount(evidence, room.name)} · '
              '${evidence.checklistFor(room.name).items.length}/${room.items.length} items checked',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: missing.contains(room.name)
                ? const Icon(Icons.chevron_right)
                : const Icon(Icons.check_circle, color: Colors.green, semanticLabel: 'Recorded'),
            onTap: () => onOpen(i),
          ),
      ]),
    );
  }

  static String _evidenceCount(EvidenceController evidence, String room) {
    final meters = room == kMetersRoom;
    final n = evidence.recordsOf(meters ? EvidenceKind.meterReading : EvidenceKind.moveIn, room: room).length;
    return '$n ${meters ? 'reading' : 'photo'}${n == 1 ? '' : 's'}';
  }
}

class _ExportCard extends StatelessWidget {
  const _ExportCard();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final missing = app.evidence.roomsMissingDay1.length;
    return SectionCard(
      title: 'Day-1 Condition Report',
      icon: Icons.picture_as_pdf_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          'A dated PDF with every room checklist, the sealed photos with their SHA-256 hashes, the meter readings '
          'and an integrity appendix. It ends with tenant & landlord acknowledgement blocks: get it signed at '
          'handover and keep a copy each.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (missing > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SeverityChip(TrafficLight.amber, text: '$missing room${missing == 1 ? '' : 's'} not recorded yet'),
          ),
        const SizedBox(height: 12),
        FeatureGate(
          feature: Feature.day1ReportPdf,
          child: AsyncActionButton(
            label: 'Export Day-1 Condition Report PDF',
            icon: Icons.ios_share,
            onPressed: () async {
              final bytes = await app.evidence.day1Pdf();
              await app.services.share.sharePdf(bytes, 'RentShield_Day1_Condition_Report.pdf');
            },
          ),
        ),
      ]),
    );
  }
}
