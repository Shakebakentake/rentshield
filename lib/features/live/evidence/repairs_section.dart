import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/vault/evidence_service.dart';
import '../../../state/app_scope.dart';
import '../../../ui/widgets.dart';
import 'evidence_widgets.dart';
import 'ticket_detail.dart';

/// Live > Repairs: the repair paper trail (tickets, notices, follow-ups, history).
class RepairsSection extends StatefulWidget {
  const RepairsSection({super.key});

  @override
  State<RepairsSection> createState() => _RepairsSectionState();
}

class _RepairsSectionState extends State<RepairsSection> {
  bool _openOnly = true;
  String? _selectedId;

  void _open(String id) {
    if (isWide(context)) {
      setState(() => _selectedId = id);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _TicketPage(ticketId: id)));
    }
  }

  Future<void> _logDefect() async {
    final draft = await showDialog<_DefectDraft>(context: context, builder: (_) => const _LogDefectDialog());
    if (draft == null || !mounted) return;
    final evidence = AppScope.of(context).evidence;
    final photo = draft.photo == null
        ? null
        : await evidence.capturePhoto(kind: EvidenceKind.repair, room: 'Repairs', title: draft.title, bytes: draft.photo!);
    final t = await evidence.addTicket(
      title: draft.title,
      category: draft.category,
      description: draft.description,
      evidenceIds: [?photo?.id],
    );
    if (!mounted) return;
    setState(() => _openOnly = true);
    showSnack(context, 'Logged ${t.shortRef}. Send the landlord a notice next.');
    _open(t.id);
  }

  @override
  Widget build(BuildContext context) {
    final evidence = AppScope.of(context).evidence;
    return ListenableBuilder(
      listenable: evidence,
      builder: (context, _) {
        final tickets = (_openOnly ? evidence.openTickets : evidence.tickets).reversed.toList();
        final wide = isWide(context);
        final list = ResponsiveScroll(children: [
          _Header(
            openOnly: _openOnly,
            onFilter: (v) => setState(() => _openOnly = v),
            onLog: _logDefect,
          ),
          if (tickets.isEmpty)
            EmptyHint(
              icon: Icons.build_circle_outlined,
              title: evidence.tickets.isEmpty ? 'No repairs logged' : 'No open repairs',
              message: evidence.tickets.isEmpty
                  ? 'Log a defect the day you notice it: a dated record beats a verbal complaint.'
                  : 'Everything reported has been resolved or closed. Switch to "All" to see the history.',
            )
          else
            for (final t in tickets)
              _TicketCard(ticket: t, selected: wide && t.id == _selectedId, onTap: () => _open(t.id)),
        ]);
        if (!wide) return list;
        final selected = _selectedId != null && evidence.ticketById(_selectedId!) != null ? _selectedId : null;
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 420, child: list),
          const VerticalDivider(width: 1),
          Expanded(
            child: selected == null
                ? const Center(
                    child: EmptyHint(
                        icon: Icons.touch_app_outlined,
                        title: 'Select a ticket',
                        message: 'Its history, notices and status updates appear here.'),
                  )
                : TicketDetailView(key: ValueKey(selected), ticketId: selected),
          ),
        ]);
      },
    );
  }
}

class _TicketPage extends StatelessWidget {
  const _TicketPage({required this.ticketId});
  final String ticketId;

  @override
  Widget build(BuildContext context) =>
      Scaffold(appBar: AppBar(title: const Text('Repair ticket')), body: TicketDetailView(ticketId: ticketId));
}

class _Header extends StatelessWidget {
  const _Header({required this.openOnly, required this.onFilter, required this.onLog});
  final bool openOnly;
  final ValueChanged<bool> onFilter;
  final VoidCallback onLog;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Repair Paper Trail',
        subtitle: 'Every defect, notice and reply, dated. It decides who pays at move-out.',
        icon: Icons.build_outlined,
        child: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.icon(onPressed: onLog, icon: const Icon(Icons.add), label: const Text('Log defect')),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Open')),
              ButtonSegment(value: false, label: Text('All')),
            ],
            selected: {openOnly},
            onSelectionChanged: (s) => onFilter(s.first),
          ),
        ]),
      );
}

class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket, required this.selected, required this.onTap});
  final MaintenanceTicket ticket;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = ticket, now = DateTime.now(), theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      color: selected ? theme.colorScheme.secondaryContainer : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(child: Icon(categoryIcon(t.category), size: 20)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                Text('${t.category.label} · ${t.shortRef}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  TicketStatusChip(t.status),
                  if (t.isOverdue(now)) const SeverityChip(TrafficLight.red, text: 'Overdue'),
                  Text(t.status.isClosed ? 'Closed in ${t.daysOpen(now)} d' : '${t.daysOpen(now)} days open',
                      style: theme.textTheme.bodySmall),
                ]),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }
}

typedef _DefectDraft = ({String title, TicketCategory category, String description, Uint8List? photo});

class _LogDefectDialog extends StatefulWidget {
  const _LogDefectDialog();

  @override
  State<_LogDefectDialog> createState() => _LogDefectDialogState();
}

class _LogDefectDialogState extends State<_LogDefectDialog> {
  final _title = TextEditingController(), _description = TextEditingController();
  TicketCategory _category = TicketCategory.plumbing;
  Uint8List? _photo;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await AppScope.of(context).services.media.pickImage();
    if (picked != null && mounted) setState(() => _photo = picked.bytes);
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo;
    return AlertDialog(
      title: const Text('Log defect'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _title,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Title', hintText: 'e.g. Kitchen tap leaking'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<TicketCategory>(
            initialValue: _category,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in TicketCategory.values)
                DropdownMenuItem(value: c, child: Text(c.label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _description,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Description'),
          ),
          const SizedBox(height: 12),
          Row(children: [
            if (photo != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(photo, width: 64, height: 48, fit: BoxFit.cover, gaplessPlayback: true),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: Text(photo == null ? 'Attach photo' : 'Retake photo', overflow: TextOverflow.ellipsis),
              ),
            ),
          ]),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _title.text.trim().isEmpty
              ? null
              : () => Navigator.pop<_DefectDraft>(context, (
                    title: _title.text.trim(),
                    category: _category,
                    description: _description.text.trim(),
                    photo: _photo,
                  )),
          child: const Text('Log defect'),
        ),
      ],
    );
  }
}
