// One repair ticket: summary, photos, landlord notice / follow-up, status moves
// allowed by the engine, and the dated history timeline.
import 'package:flutter/material.dart';

import '../../../core/vault/evidence_service.dart';
import '../../../state/app_scope.dart';
import '../../../state/shell_navigation.dart';
import '../../../ui/widgets.dart';
import 'evidence_widgets.dart';

/// Icon for a repair category.
IconData categoryIcon(TicketCategory c) => switch (c) {
      TicketCategory.plumbing => Icons.water_drop_outlined,
      TicketCategory.electrical => Icons.electrical_services,
      TicketCategory.appliance => Icons.kitchen_outlined,
      TicketCategory.structural => Icons.foundation,
      TicketCategory.pest => Icons.pest_control_outlined,
      TicketCategory.internet => Icons.wifi,
      TicketCategory.other => Icons.handyman_outlined,
    };

/// Status badge: green resolved, red rejected, amber while the repair is pending.
class TicketStatusChip extends StatelessWidget {
  const TicketStatusChip(this.status, {super.key});
  final TicketStatus status;

  @override
  Widget build(BuildContext context) => SeverityChip(
        switch (status) {
          TicketStatus.resolved => TrafficLight.green,
          TicketStatus.rejected => TrafficLight.red,
          _ => TrafficLight.amber,
        },
        text: status.label,
      );
}

/// Scrollable detail body for ticket [ticketId].
class TicketDetailView extends StatelessWidget {
  const TicketDetailView({super.key, required this.ticketId});
  final String ticketId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.evidence, app.tenancy]),
      builder: (context, _) {
        final t = app.evidence.ticketById(ticketId);
        if (t == null) {
          return const ResponsiveScroll(children: [
            EmptyHint(icon: Icons.search_off, title: 'Ticket not found', message: 'It may have been removed.'),
          ]);
        }
        return ResponsiveScroll(children: [
          _SummaryCard(ticket: t),
          _PhotosCard(ticket: t),
          _NoticeCard(key: ValueKey('notice_${t.id}'), ticket: t),
          _StatusCard(ticket: t),
          _HistoryCard(ticket: t),
        ]);
      },
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.ticket});
  final MaintenanceTicket ticket;

  @override
  Widget build(BuildContext context) {
    final t = ticket, now = DateTime.now();
    return SectionCard(
      title: t.title,
      subtitle: '${t.category.label} · ${t.shortRef}',
      icon: categoryIcon(t.category),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          TicketStatusChip(t.status),
          if (t.isOverdue(now)) const SeverityChip(TrafficLight.red, text: 'Overdue'),
        ]),
        const SizedBox(height: 8),
        KeyValueRow('Reported', formatDate(t.reportedAt.toLocal())),
        KeyValueRow('Fix due by (SLA ${t.slaDays} days)', formatDate(t.dueBy.toLocal())),
        KeyValueRow(t.status.isClosed ? 'Days to close' : 'Days open', '${t.daysOpen(now)}'),
        if (t.description.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(t.description, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ]),
    );
  }
}

class _PhotosCard extends StatelessWidget {
  const _PhotosCard({required this.ticket});
  final MaintenanceTicket ticket;

  @override
  Widget build(BuildContext context) {
    final evidence = AppScope.of(context).evidence;
    final records = ticket.evidenceIds.map(evidence.recordById).whereType<EvidenceRecord>().toList();
    return SectionCard(
      title: 'Photos',
      subtitle: 'The notice cites the first photo\'s SHA-256 hash.',
      icon: Icons.photo_library_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: AsyncActionButton(
            label: 'Add photo',
            icon: Icons.add_a_photo_outlined,
            tonal: true,
            onPressed: () async {
              final r = await captureSealedPhoto(context,
                  kind: EvidenceKind.repair, room: 'Repairs', camera: true, title: ticket.title);
              if (r == null) return;
              final current = evidence.ticketById(ticket.id) ?? ticket;
              await evidence.updateTicket(current.copyWith(evidenceIds: [...current.evidenceIds, r.id]));
            },
          ),
        ),
        const SizedBox(height: 12),
        if (records.isEmpty)
          Text('No photos attached.', style: Theme.of(context).textTheme.bodySmall)
        else
          ResponsiveGrid(minTileWidth: 220, maxColumns: 3, spacing: 12, children: [
            for (final r in records) EvidenceTile(key: ValueKey(r.id), record: r),
          ]),
      ]),
    );
  }
}

class _NoticeCard extends StatefulWidget {
  const _NoticeCard({super.key, required this.ticket});
  final MaintenanceTicket ticket;

  @override
  State<_NoticeCard> createState() => _NoticeCardState();
}

class _NoticeCardState extends State<_NoticeCard> {
  bool _preExisting = false;

  Future<void> _send(String msg, {required bool offerNotified}) async {
    final app = AppScope.of(context);
    await app.services.share.openWhatsApp(msg, phoneDigits: app.tenancy.lease?.landlordPhone);
    final t = app.evidence.ticketById(widget.ticket.id);
    if (!offerNotified || t == null || !t.allowedNext.contains(TicketStatus.notified) || !mounted) return;
    final mark = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mark as notified?'),
        content: const Text('Record in the paper trail that the landlord was sent this notice today.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mark notified')),
        ],
      ),
    );
    if (mark != true) return;
    try {
      await app.evidence.transitionTicket(t.id, TicketStatus.notified, note: 'WhatsApp notice sent');
    } on StateError catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  Future<void> _copy(String msg) async {
    await AppScope.of(context).services.share.copy(msg);
    if (mounted) showSnack(context, 'Copied to clipboard.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), t = widget.ticket;
    final notice = app.evidence.repairNoticeMessage(t.id, preExisting: _preExisting);
    if (notice == null) {
      return SectionCard(
        title: 'Notify the landlord',
        icon: Icons.chat_outlined,
        child: EmptyHint(
          icon: Icons.draw_outlined,
          title: 'No active lease',
          message: 'Notices quote your lease and landlord details. Activate the lease in Sign first.',
          action: OutlinedButton(
            onPressed: () {
              Navigator.of(context).popUntil((r) => r.isFirst); // leave the phone detail page
              app.nav.go(AppTab.sign, subTab: 2);
            },
            child: const Text('Activate lease in Sign'),
          ),
        ),
      );
    }
    final followUp = t.isOverdue() ? app.evidence.followUpMessage(t.id) : null;
    return SectionCard(
      title: 'Notify the landlord',
      subtitle: 'A dated written notice is the start of your paper trail.',
      icon: Icons.chat_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Issue existed at move-in'),
          subtitle: const Text('Says the defect is pre-existing, so it is not your damage.'),
          value: _preExisting,
          onChanged: (v) => setState(() => _preExisting = v),
        ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          AsyncActionButton(
              label: 'Send WhatsApp notice',
              icon: Icons.send_outlined,
              onPressed: () => _send(notice, offerNotified: t.status == TicketStatus.open)),
          OutlinedButton.icon(onPressed: () => _copy(notice), icon: const Icon(Icons.copy), label: const Text('Copy')),
        ]),
        if (followUp != null) ...[
          const Divider(height: 28),
          SeverityChip(TrafficLight.red, text: 'Past the ${t.slaDays}-day repair window'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            AsyncActionButton(
                label: 'Send follow-up',
                icon: Icons.notification_important_outlined,
                tonal: true,
                onPressed: () => _send(followUp, offerNotified: false)),
            OutlinedButton.icon(
                onPressed: () => _copy(followUp), icon: const Icon(Icons.copy), label: const Text('Copy follow-up')),
          ]),
        ],
      ]),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.ticket});
  final MaintenanceTicket ticket;

  Future<void> _move(BuildContext context, TicketStatus to) async {
    final evidence = AppScope.of(context).evidence;
    final note = await promptText(context, title: 'Move to "${to.label}"', label: 'Note (optional)', action: 'Update');
    if (note == null) return;
    try {
      await evidence.transitionTicket(ticket.id, to, note: note);
    } on StateError catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Update status',
        subtitle: 'Log every reply, visit or refusal as it happens.',
        icon: Icons.swap_horiz,
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in TicketStatus.values)
            if (ticket.allowedNext.contains(s))
              OutlinedButton(
                onPressed: () => _move(context, s),
                child: Text(s == TicketStatus.open ? 'Reopen' : s.label),
              ),
        ]),
      );
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.ticket});
  final MaintenanceTicket ticket;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), events = ticket.history.reversed.toList();
    return SectionCard(
      title: 'History',
      icon: Icons.timeline,
      child: Column(children: [
        for (final (i, e) in events.indexed)
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Column(children: [
                Icon(Icons.circle, size: 12, color: i == 0 ? t.colorScheme.primary : t.colorScheme.outline),
                if (i < events.length - 1) Expanded(child: VerticalDivider(width: 12, color: t.colorScheme.outlineVariant)),
              ]),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.status.label, style: t.textTheme.titleSmall),
                    Text(formatUtc(e.at), style: t.textTheme.bodySmall),
                    if (e.note.isNotEmpty) Text(e.note, style: t.textTheme.bodyMedium),
                  ]),
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}
