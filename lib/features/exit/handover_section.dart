// Exit > Handover: mid-month flatmate replacement settlement (from the Flatmates ledger).
import 'package:flutter/material.dart';

import '../../core/shared_flat/handover_ledger.dart';
import '../../services/entitlement_service.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../state/shell_navigation.dart';
import '../../ui/widgets.dart';
import 'exit_common.dart';

/// Settlement for the planned flatmate swap: pro-rata rent, deposit buy-in, asset buy-outs.
class HandoverSection extends StatelessWidget {
  const HandoverSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.listenable,
      builder: (context, _) {
        final r = app.ledger.handoverResult;
        if (r == null) {
          return ResponsiveScroll(children: [
            EmptyHint(
              icon: Icons.swap_horiz_rounded,
              title: 'No flatmate handover planned',
              message: 'Plan who moves out and who replaces them in Live > Flatmates. '
                  'The settlement (rent, deposit buy-in, shared assets) appears here.',
              action: FilledButton.icon(
                onPressed: () => app.nav.go(AppTab.live, subTab: 2),
                icon: const Icon(Icons.group_outlined),
                label: const Text('Go to Live > Flatmates'),
              ),
            ),
          ]);
        }
        String name(String id) => app.ledger.flatmateById(id)?.name ?? id;
        return ResponsiveScroll(children: [
          ResponsiveGrid(minTileWidth: 460, maxColumns: 2, children: [
            _SummaryCard(r: r, name: name),
            _LinesCard(r: r, name: name),
          ]),
          _ExportCard(app: app, r: r),
        ]);
      },
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.r, required this.name});
  final HandoverResult r;
  final String Function(String id) name;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final utilitiesIn = r.utilitiesIncoming.values.fold(0.0, (a, b) => a + b);
    return SectionCard(
      title: 'Flatmate handover',
      icon: Icons.swap_horiz_rounded,
      subtitle: '${name(r.outgoingId)} → ${name(r.incomingId)} on ${formatDate(r.handoverDate)}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KeyValueRow('Outgoing', name(r.outgoingId)),
        KeyValueRow('Incoming', name(r.incomingId)),
        KeyValueRow('Days split', '${r.outgoingDays} / ${r.incomingDays} of ${r.daysInMonth}'),
        KeyValueRow('Room rent share (month)', formatInr(r.monthlyRentShare)),
        KeyValueRow('Rent pro-rata (outgoing)', formatInr(r.rentProRataOutgoing)),
        KeyValueRow('Rent pro-rata (incoming)', formatInr(r.rentProRataIncoming)),
        if (utilitiesIn > 0) KeyValueRow('Utilities pro-rata (incoming)', formatInr(utilitiesIn)),
        KeyValueRow(
            r.outgoingPrepaidMonth ? 'Reimbursement for prepaid month' : 'Reimbursement (month not prepaid)',
            formatInr(r.reimbursementIncomingToOutgoing)),
        KeyValueRow('Deposit buy-in', formatInr(r.depositBuyIn)),
        if (r.assetBuyOuts.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Asset buy-outs (depreciated)', style: t.textTheme.labelLarge),
          for (final a in r.assetBuyOuts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.asset.name, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyMedium),
                    Text(
                      '${formatInr(a.asset.purchasePrice)} new, ${a.monthsUsed} months used, worth '
                      '${formatInr(a.currentValue)} · share ${_pct(a.outgoingShare)} × ${_pct(a.fractionTaken)}',
                      style: t.textTheme.bodySmall,
                    ),
                  ]),
                ),
                const SizedBox(width: 8),
                Text(formatInr(a.amount), style: t.textTheme.bodyMedium),
              ]),
            ),
        ],
        const Divider(height: 20),
        KeyValueRow('${name(r.incomingId)} pays ${name(r.outgoingId)}', formatInr(r.netIncomingPaysOutgoing),
            emphasize: true),
      ]),
    );
  }
}

class _LinesCard extends StatelessWidget {
  const _LinesCard({required this.r, required this.name});
  final HandoverResult r;
  final String Function(String id) name;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SectionCard(
      title: 'Settlement lines',
      icon: Icons.list_alt_rounded,
      child: r.lines.isEmpty
          ? Text('Nothing to settle between the two flatmates.', style: t.bodySmall)
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final l in r.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(l.label, style: t.bodyMedium),
                        Text('${name(l.payerId)} → ${name(l.payeeId)}', style: t.bodySmall),
                      ]),
                    ),
                    const SizedBox(width: 8),
                    Text(formatInr(l.amount), style: t.bodyMedium),
                  ]),
                ),
              const Divider(height: 16),
              KeyValueRow('Total', formatInr(r.netIncomingPaysOutgoing), emphasize: true),
            ]),
    );
  }
}

class _ExportCard extends StatelessWidget {
  const _ExportCard({required this.app, required this.r});
  final AppState app;
  final HandoverResult r;

  @override
  Widget build(BuildContext context) {
    final msg = app.ledger.settlementWhatsApp;
    return SectionCard(
      title: 'Share the settlement',
      icon: Icons.ios_share_rounded,
      subtitle: 'A signed-off record for both flatmates and the remaining ones.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FeatureGate(
          feature: Feature.flatmateSettlementPdf,
          child: AsyncActionButton(
            label: 'Export Flatmate Exit & Settlement PDF',
            icon: Icons.picture_as_pdf_outlined,
            onPressed: () async {
              final bytes = await app.ledger.settlementPdf();
              await app.services.share.sharePdf(bytes, 'RentShield_Flatmate_Settlement.pdf');
            },
          ),
        ),
        if (msg != null) ...[
          const SizedBox(height: 16),
          MessageActions(
            message: msg,
            phoneDigits: app.ledger.flatmateById(r.outgoingId)?.phone,
            openLabel: 'Send on WhatsApp',
          ),
        ],
      ]),
    );
  }
}

String _pct(double f) => '${(f * 100).toStringAsFixed(f * 100 % 1 == 0 ? 0 : 1)}%';
