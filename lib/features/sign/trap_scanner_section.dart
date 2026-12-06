// Sign > Trap Scanner: state-aware clause scan of the draft agreement with amendment kit.
import 'package:flutter/material.dart';

import '../../core/rules/state_rule_engine.dart';
import '../../core/sign/verification_and_clause_engine.dart';
import '../../services/entitlement_service.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../ui/widgets.dart';
import 'sign_widgets.dart';

/// Scans the agreement for one-sided clauses against the selected state preset.
class TrapScannerSection extends StatefulWidget {
  const TrapScannerSection({super.key});

  @override
  State<TrapScannerSection> createState() => _TrapScannerSectionState();
}

class _TrapScannerSectionState extends State<TrapScannerSection> {
  /// Null shows every finding.
  RiskLevel? _filter;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.sign, app.tenancy]),
      builder: (context, _) {
        final report = app.sign.trapReport;
        final rule = app.services.rules.byCode(app.sign.stateCode);
        final shown = [
          for (final f in report?.findings ?? const <TrapFinding>[])
            if (_filter == null || f.severity == _filter) f,
        ];
        return ResponsiveScroll(children: [
          TwoColumn(
            left: [const _AgreementCard(), _RulesCheckCard(app: app, rule: rule, report: report)],
            right: [
              if (report == null)
                const SectionCard(
                  title: 'Agreement scorecard',
                  icon: Icons.policy_outlined,
                  child: EmptyHint(
                    icon: Icons.document_scanner_outlined,
                    title: 'Add the draft agreement',
                    message: 'Upload the PDF, capture a page or paste its text to scan it for one-sided clauses.',
                  ),
                )
              else ...[
                _Scorecard(app: app, report: report, rule: rule),
                _NegotiationCard(message: app.sign.negotiationMessage ?? ''),
              ],
            ],
          ),
          if (report != null) ...[
            _FilterChips(report: report, selected: _filter, onSelected: (l) => setState(() => _filter = l)),
            if (shown.isEmpty)
              const EmptyHint(icon: Icons.filter_alt_off_outlined, title: 'Nothing here', message: 'No findings at this level.')
            else
              ResponsiveGrid(
                minTileWidth: 460,
                maxColumns: 2,
                children: [for (final f in shown) _FindingCard(key: ValueKey('finding_${f.trapId}'), finding: f)],
              ),
          ],
          const DisclaimerNote(),
        ]);
      },
    );
  }
}

class _AgreementCard extends StatelessWidget {
  const _AgreementCard();

  @override
  Widget build(BuildContext context) => const SectionCard(
        title: 'Agreement & state',
        subtitle: 'Rules differ by state: pick where the flat is.',
        icon: Icons.description_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          StatePresetSelector(),
          SizedBox(height: 12),
          DocImportCard(
            kind: DocKind.agreement,
            title: 'Draft agreement',
            hint: 'Digital PDFs are read on every device; scanned pages need a photo (Android/iOS) or paste.',
          ),
        ]),
      );
}

class _Scorecard extends StatelessWidget {
  const _Scorecard({required this.app, required this.report, required this.rule});
  final AppState app;
  final ScanReport report;
  final StateRule rule;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final d = app.sign.draft;
    final reg = app.services.rules.registrationCheck(rule,
        leaseMonths: d.leaseMonths, executionDate: d.possessionDate, registered: d.registered);
    return SectionCard(
      title: 'Agreement scorecard',
      subtitle: rule.name,
      icon: Icons.policy_outlined,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _ScoreGauge(score: report.score),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              SeverityChip(TrafficLight.red, text: '${report.redCount} red'),
              SeverityChip(TrafficLight.amber, text: '${report.amberCount} amber'),
              SeverityChip(TrafficLight.green, text: '${report.greenCount} green'),
            ]),
            const SizedBox(height: 8),
            Text(rule.framework, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            Text(
              reg.required ? 'Registration required: ${rule.registrationSection}' : 'Registration optional for this lease',
              style: t.bodySmall,
            ),
          ]),
        ),
      ]),
    );
  }
}

class _ScoreGauge extends StatelessWidget {
  const _ScoreGauge({required this.score});
  final int score;

  @override
  Widget build(BuildContext context) {
    final level = score >= 75
        ? TrafficLight.green
        : score >= 50
            ? TrafficLight.amber
            : TrafficLight.red;
    return Semantics(
      label: 'Agreement score $score out of 100',
      child: SizedBox(
        width: 76,
        height: 76,
        child: Stack(alignment: Alignment.center, children: [
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: score / 100,
              strokeWidth: 8,
              color: level.color,
              backgroundColor: level.color.withValues(alpha: 0.15),
            ),
          ),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text('$score', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            Text('/100', style: Theme.of(context).textTheme.labelSmall),
          ]),
        ]),
      ),
    );
  }
}

class _RulesCheckCard extends StatelessWidget {
  const _RulesCheckCard({required this.app, required this.rule, required this.report});
  final AppState app;
  final StateRule rule;
  final ScanReport? report;

  @override
  Widget build(BuildContext context) {
    final d = app.sign.draft;
    final rent = d.monthlyRent > 0 ? d.monthlyRent : report?.terms.rent ?? 0;
    final deposit = d.securityDeposit > 0 ? d.securityDeposit : report?.terms.deposit ?? 0;
    final rules = app.services.rules;
    final dep = rules.depositCheck(rule, monthlyRent: rent, deposit: deposit);
    final reg = rules.registrationCheck(rule,
        leaseMonths: d.leaseMonths, executionDate: d.possessionDate, registered: d.registered);
    return SectionCard(
      title: 'Deposit cap & registration',
      subtitle: '${rule.name}: ${rule.frameworkShort}',
      icon: Icons.account_balance_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (rent > 0)
          RiskRow(
            level: dep.compliant ? TrafficLight.green : TrafficLight.red,
            title: 'Deposit ${formatInr(deposit)} on rent ${formatInr(rent)}',
            detail: dep.message,
          )
        else
          const RiskRow(
            level: TrafficLight.amber,
            title: 'Deposit cap not checked yet',
            detail: 'Add the agreement or enter rent and deposit in Activate Lease.',
          ),
        RiskRow(
          level: !reg.required || d.registered
              ? TrafficLight.green
              : reg.overdue
                  ? TrafficLight.red
                  : TrafficLight.amber,
          title: reg.required ? 'Registration required' : 'Registration optional',
          detail: reg.message,
        ),
      ]),
    );
  }
}

class _NegotiationCard extends StatelessWidget {
  const _NegotiationCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Amendment kit',
        subtitle: 'One polite message asking for every red/amber clause to be fixed before you sign.',
        icon: Icons.handshake_outlined,
        child: FeatureGate(
          feature: Feature.amendmentKit,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MessageActions(message: message, copyLabel: 'Copy full negotiation message'),
            const SizedBox(height: 6),
            Text('Nothing is sent until you tap Send in WhatsApp.', style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      );
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.report, required this.selected, required this.onSelected});
  final ScanReport report;
  final RiskLevel? selected;
  final ValueChanged<RiskLevel?> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = <(RiskLevel?, String)>[
      (null, 'All (${report.findings.length})'),
      (RiskLevel.red, 'Red (${report.redCount})'),
      (RiskLevel.amber, 'Amber (${report.amberCount})'),
      (RiskLevel.green, 'Green (${report.greenCount})'),
    ];
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final (level, label) in options)
        ChoiceChip(label: Text(label), selected: selected == level, onSelected: (_) => onSelected(level)),
    ]);
  }
}

class _FindingCard extends StatelessWidget {
  const _FindingCard({super.key, required this.finding});
  final TrapFinding finding;

  @override
  Widget build(BuildContext context) {
    final sign = AppScope.of(context).sign;
    final t = Theme.of(context).textTheme;
    final f = finding;
    final resolved = sign.resolvedTrapIds.contains(f.trapId);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        title: Text(f.title,
            style: t.titleSmall?.copyWith(decoration: resolved ? TextDecoration.lineThrough : null)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SeverityChip(f.severity.light),
            if (resolved) const SeverityChip(TrafficLight.green, text: 'Resolved'),
            Text(f.category, style: t.bodySmall),
          ]),
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text(f.explanation),
          if (f.snippet.trim().isNotEmpty) QuoteBlock(f.snippet),
          if (f.stateNote != null) ...[
            const SizedBox(height: 8),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.account_balance_outlined, size: 16),
              const SizedBox(width: 6),
              Expanded(child: Text(f.stateNote!, style: t.bodySmall)),
            ]),
          ],
          if (f.severity != RiskLevel.green) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Amended / resolved'),
              value: resolved,
              onChanged: (v) => sign.setTrapResolved(f.trapId, v),
            ),
            FeatureGate(
              feature: Feature.amendmentKit,
              child: MessageActions(message: sign.amendmentMessage(f), copyLabel: 'Copy Amendment WhatsApp Message'),
            ),
          ],
        ],
      ),
    );
  }
}
