// Sign > Pre-Token Check: ownership document cross-check and WhatsApp deal audit.
import 'package:flutter/material.dart';

import '../../core/sign/verification_and_clause_engine.dart';
import '../../state/app_scope.dart';
import '../../state/sign_controller.dart';
import '../../ui/widgets.dart';
import 'sign_widgets.dart';

/// Verify the owner before paying any token: documents, payee and the broker chat.
class PreTokenSection extends StatelessWidget {
  const PreTokenSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.sign, app.tenancy]),
      builder: (context, _) => ResponsiveScroll(children: [
        TwoColumn(
          left: [const _DocumentsCard(), _MatchDetailsCard(sign: app.sign)],
          right: [_CrossCheckCard(report: app.sign.crossCheck), _ChatAnalyzerCard(sign: app.sign)],
        ),
        const DisclaimerNote(),
      ]),
    );
  }
}

const _docMeta = {
  DocKind.ownerId: ('Owner ID (PAN / Aadhaar)', 'The owner name here must match every other document.'),
  DocKind.utilityBill: ('Electricity / utility bill', 'Shows who holds the connection for this exact flat.'),
  DocKind.agreement: ('Draft agreement', 'Names the licensor (owner) and the flat being let.'),
  DocKind.eStamp: ('E-stamp certificate (optional)', 'First party should be the owner. Checked only once added.'),
};

class _DocumentsCard extends StatelessWidget {
  const _DocumentsCard();

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Owner documents',
        subtitle: 'Capture, upload or paste. Everything stays on this device.',
        icon: Icons.folder_shared_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final kind in SignController.docKinds) ...[
            DocImportCard(kind: kind, title: _docMeta[kind]!.$1, hint: _docMeta[kind]!.$2),
            const SizedBox(height: 12),
          ],
        ]),
      );
}

class _MatchDetailsCard extends StatelessWidget {
  const _MatchDetailsCard({required this.sign});
  final SignController sign;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Details to match',
        subtitle: 'Blank flat/tower fall back to the flat you picked in Hunt.',
        icon: Icons.rule_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: SyncedField(
                label: 'Expected flat',
                hint: 'B-1104',
                value: sign.expectedFlat ?? '',
                onChanged: (v) => sign.setExpectedFlat(flat: v, tower: sign.expectedTower),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SyncedField(
                label: 'Tower / wing',
                hint: 'B',
                value: sign.expectedTower ?? '',
                onChanged: (v) => sign.setExpectedFlat(flat: sign.expectedFlat, tower: v),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          SyncedField(
            label: 'Owner name override',
            helper: 'Only if the ID text was misread.',
            value: sign.ownerNameOverride,
            onChanged: sign.setOwnerNameOverride,
          ),
          const SizedBox(height: 12),
          SyncedField(
            label: 'Bank payee account holder name',
            helper: 'The name your bank app shows when you add the payee for the token.',
            value: sign.payeeAccountName,
            capitalization: TextCapitalization.characters,
            onChanged: sign.setPayeeAccountName,
          ),
        ]),
      );
}

class _CrossCheckCard extends StatelessWidget {
  const _CrossCheckCard({required this.report});
  final CrossCheckReport report;

  @override
  Widget build(BuildContext context) {
    final overall = report.overall.light;
    final verdict = switch (report.overall) {
      RiskLevel.red => 'Do not pay token',
      RiskLevel.amber => 'Verify first',
      RiskLevel.green => 'All consistent',
    };
    return SectionCard(
      title: 'Traffic-light report',
      subtitle: 'Updates instantly as you add documents.',
      icon: Icons.traffic_outlined,
      trailing: SeverityChip(overall, text: verdict),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (report.ownerName != null) KeyValueRow('Owner name used', report.ownerName!, emphasize: true),
        for (final item in report.items) RiskRow(level: item.level.light, title: item.title, detail: item.detail),
      ]),
    );
  }
}

class _ChatAnalyzerCard extends StatelessWidget {
  const _ChatAnalyzerCard({required this.sign});
  final SignController sign;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final messages = sign.chatMessages;
    final flags = sign.chatFlags;
    final terms = _termRows(sign.dealTerms);
    return SectionCard(
      title: 'WhatsApp Chat Analyzer',
      subtitle: 'Export the broker/owner chat (without media) and paste it here.',
      icon: Icons.forum_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SyncedField(
          label: 'WhatsApp chat',
          hint: '20/04/26, 6:42 pm - Broker: Rent 52k, deposit 3 months...',
          value: sign.chatRaw,
          minLines: 4,
          maxLines: 10,
          onChanged: sign.setChat,
        ),
        const SizedBox(height: 8),
        Text(messages.isEmpty ? 'No messages yet.' : '${messages.length} messages parsed', style: t.bodySmall),
        if (messages.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Deal-breakers', style: t.titleSmall),
          if (flags.isEmpty)
            const RiskRow(level: TrafficLight.green, title: 'No deal-breakers found', detail: '')
          else
            for (final f in flags) _FlagTile(flag: f),
          if (terms.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Deal terms found', style: t.titleSmall),
            for (final (label, value) in terms) KeyValueRow(label, value),
          ],
          const SizedBox(height: 12),
          Text('Confirmation message', style: t.titleSmall),
          const SizedBox(height: 6),
          MessagePreview(sign.confirmationMessage),
          const SizedBox(height: 8),
          MessageActions(message: sign.confirmationMessage),
          const SizedBox(height: 6),
          Text('Nothing is sent until you tap Send in WhatsApp.', style: t.bodySmall),
        ],
      ]),
    );
  }
}

class _FlagTile extends StatelessWidget {
  const _FlagTile({required this.flag});
  final DealBreakerFlag flag;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            SeverityChip(flag.severity.light),
            const SizedBox(width: 8),
            Expanded(child: Text(flag.title, style: const TextStyle(fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 4),
          Text(flag.explanation, style: Theme.of(context).textTheme.bodySmall),
          if (flag.evidence.trim().isNotEmpty) QuoteBlock(flag.evidence),
        ]),
      );
}

List<(String, String)> _termRows(DealTerms t) => [
      if (t.rent != null) ('Rent', '${formatInr(t.rent!)} / month'),
      if (t.deposit != null)
        ('Deposit', formatInr(t.deposit!))
      else if (t.depositMonths != null)
        ('Deposit', "${plainNum(t.depositMonths!)} months' rent"),
      if (t.token != null) ('Token', formatInr(t.token!)),
      if (t.brokerage != null)
        ('Brokerage', formatInr(t.brokerage!))
      else if (t.brokerageMonths != null)
        ('Brokerage', "${plainNum(t.brokerageMonths!)} month's rent"),
      if (t.brokerageTrigger != null) ('Brokerage due', t.brokerageTrigger!),
      if (t.maintenance != null) ('Maintenance', formatInr(t.maintenance!)),
      if (t.maintenanceIncluded != null) ('Maintenance in rent', t.maintenanceIncluded! ? 'Included' : 'Extra'),
      if (t.possessionDate != null) ('Possession', t.possessionDate!),
      if (t.lockInMonths != null) ('Lock-in', '${t.lockInMonths} months'),
      if (t.noticeMonths != null) ('Notice', '${t.noticeMonths} month(s)'),
    ];
