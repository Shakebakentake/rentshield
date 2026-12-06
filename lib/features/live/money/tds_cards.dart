// Rent-TDS cards: Section 393 status, NRI alert, profile/basis editor, actuals, Form 141 checklist.
import 'package:flutter/material.dart';

import '../../../core/tax/rent_tds_engine.dart';
import '../../../services/entitlement_service.dart';
import '../../../state/tax_controller.dart';
import '../../../ui/theme.dart';
import '../../../ui/widgets.dart';
import 'money_common.dart';

Color _severityColor(BuildContext context, TdsSeverity s) => switch (s) {
      TdsSeverity.info => Theme.of(context).colorScheme.primary,
      TdsSeverity.warning => RiskColors.amber,
      TdsSeverity.critical => RiskColors.red,
    };

String _regimeLabel(TdsRegime r) => switch (r) {
      TdsRegime.notApplicable => 'not applicable',
      TdsRegime.resident393_1 => 'Sec 393(1)',
      TdsRegime.nri393_2 => 'Sec 393(2) NRI',
      TdsRegime.exemptForm121 => 'Form 121 exempt',
    };

/// Live banner for this tax year's rent-TDS obligation.
class TdsStatusCard extends StatelessWidget {
  const TdsStatusCard({super.key, required this.result});
  final TdsResult result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final color = _severityColor(context, r.severity);
    final days = r.daysToForm141;
    final nri = r.regime == TdsRegime.nri393_2;
    return SectionCard(
      title: 'Section 393 TDS status',
      subtitle: 'Rent TDS for the current tax year',
      icon: Icons.account_balance_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Callout(
          color: color,
          icon: r.severity == TdsSeverity.info ? Icons.info_outline_rounded : Icons.warning_amber_rounded,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.bannerTitle, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
            Text(r.bannerDetail),
          ]),
        ),
        if (r.applicable) ...[
          const SizedBox(height: 12),
          ResponsiveGrid(minTileWidth: 150, maxColumns: 4, spacing: 8, children: [
            if (days != null)
              StatTile(
                label: days < 0 ? 'Days Form 141 is overdue' : 'Days to Form 141',
                value: '${days.abs()}',
                icon: Icons.timer_outlined,
                color: color,
              ),
            if (r.deductionMonth != null)
              StatTile(label: 'Deduction month', value: formatMonth(r.deductionMonth!), icon: Icons.event_outlined),
            StatTile(label: 'Total TDS', value: formatInr(r.totalTds), icon: Icons.currency_rupee_rounded),
            StatTile(label: 'Rate', value: '${formatPct(r.ratePct)}%', icon: Icons.percent_rounded),
          ]),
        ],
        const SizedBox(height: 8),
        if (r.form141DueDate != null) KeyValueRow('Form 141 due', formatDate(r.form141DueDate!)),
        if (r.form132DueDate != null) KeyValueRow('TDS certificate to landlord by', formatDate(r.form132DueDate!)),
        for (final o in r.perOwner)
          KeyValueRow('${o.owner.name} · ${_regimeLabel(o.regime)}', '${formatPct(o.ratePct)}% · ${formatInr(o.tds)}'),
        if (r.interest.total > 0)
          KeyValueRow('Interest estimate (${r.interest.monthsLate} month${r.interest.monthsLate == 1 ? '' : 's'} late)',
              formatInr(r.interest.total),
              emphasize: true),
        // NRI warnings are shown in the NRI alert card.
        if (!nri)
          for (final w in r.warnings) ...[const SizedBox(height: 8), Callout.warning(w)],
      ]),
    );
  }
}

/// Critical alert when any owner is an NRI (Section 393(2): every rupee, every month).
class NriAlertCard extends StatelessWidget {
  const NriAlertCard({super.key, required this.tax, required this.result});
  final TaxController tax;
  final TdsResult result;

  @override
  Widget build(BuildContext context) {
    const red = RiskColors.red;
    final t = Theme.of(context).textTheme;
    final p = tax.profile;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: red.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: red, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.gpp_maybe_outlined, color: red),
          const SizedBox(width: 8),
          Expanded(
            child: Text('NRI landlord alert: TAN required',
                style: t.titleMedium?.copyWith(color: red, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 8),
        Text('30% + surcharge + 4% cess = 31.2% base (no surcharge). Your rate: ${formatPct(result.ratePct)}%.',
            style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        for (final w in result.warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('•  '),
              Expanded(child: Text(w, style: t.bodySmall)),
            ]),
          ),
        const SizedBox(height: 8),
        _LdcRateField(
          initial: p.lowerDeductionCertificateRatePct,
          onSubmit: (v) => tax.setProfileOverride(p.copyWith(lowerDeductionCertificateRatePct: v)),
        ),
        if (result.nriMonthly.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Monthly deduction & deposit', style: t.titleSmall),
          for (final m in result.nriMonthly)
            KeyValueRow('${formatMonth(m.month)}: ${formatInr(m.rent)} · deposit by ${formatDate(m.depositDue)}',
                formatInr(m.tds)),
        ],
      ]),
    );
  }
}

class _LdcRateField extends StatefulWidget {
  const _LdcRateField({required this.initial, required this.onSubmit});
  final double? initial;
  final ValueChanged<double> onSubmit;

  @override
  State<_LdcRateField> createState() => _LdcRateFieldState();
}

class _LdcRateFieldState extends State<_LdcRateField> {
  late final _c = TextEditingController(text: widget.initial == null ? '' : formatPct(widget.initial!));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _apply() {
    final v = parseAmount(_c.text);
    if (v == null || v < 0 || v > 100) return showSnack(context, 'Enter the certificate rate between 0 and 100.');
    widget.onSubmit(v);
  }

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: TextField(
            controller: _c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Lower-deduction certificate rate %'),
            onSubmitted: (_) => _apply(),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: _apply, child: const Text('Apply')),
      ]);
}

/// PAN / Form 121 / co-tenant share and the conservative-basis toggle.
class TdsProfileCard extends StatelessWidget {
  const TdsProfileCard({super.key, required this.tax});
  final TaxController tax;

  @override
  Widget build(BuildContext context) {
    final p = tax.profile;
    final leasePan = tax.tenancy.lease?.landlordPan;
    final hasLeasePan = (leasePan ?? '').trim().isNotEmpty;
    final panOn = p.owners.isEmpty ? p.landlordPanAvailable : p.owners.every((o) => o.hasPan);
    return SectionCard(
      title: 'TDS profile',
      subtitle: 'Defaults come from your lease',
      icon: Icons.tune_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Landlord PAN available'),
          subtitle: Text(hasLeasePan ? 'Without PAN the rate jumps to 20%' : 'Add the landlord PAN to the lease to use it'),
          value: panOn,
          onChanged: hasLeasePan || panOn
              ? (v) => tax.setProfileOverride(p.copyWith(
                    landlordPanAvailable: v,
                    owners: [
                      for (final o in p.owners)
                        LandlordShare(name: o.name, pan: v ? leasePan : null, share: o.share, residency: o.residency),
                    ],
                  ))
              : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Form 121 submitted'),
          subtitle: const Text('Resident landlord\'s no-deduction declaration (needs PAN)'),
          value: p.form121Submitted,
          onChanged: (v) => tax.setProfileOverride(p.copyWith(form121Submitted: v)),
        ),
        Text('Your share of the rent: ${(p.tenantShare * 100).round()}%'),
        Slider(
          value: p.tenantShare.clamp(0.05, 1.0),
          min: 0.05,
          divisions: 19,
          label: '${(p.tenantShare * 100).round()}%',
          onChanged: (v) => tax.setProfileOverride(p.copyWith(tenantShare: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Conservative basis'),
          subtitle: const Text('Off: TDS only on months where rent is above ₹50,000. On: once any month crosses '
              '₹50,000, deduct on the whole period\'s rent - the safer reading if the tax office applies '
              'Section 393 strictly.'),
          value: tax.conservative,
          onChanged: tax.setConservative,
        ),
        if (tax.profileOverride != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: () => tax.setProfileOverride(null), child: const Text('Reset to lease details')),
          ),
      ]),
    );
  }
}

/// What actually happened: deducted, deposited and certificate issued dates.
class TdsActualsCard extends StatelessWidget {
  const TdsActualsCard({super.key, required this.tax});
  final TaxController tax;

  void _set({DateTime? deducted, DateTime? deposited, DateTime? cert}) {
    final a = TdsActuals(
      deductedOn: deducted,
      depositedOn: deposited,
      certificateIssuedOn: cert,
      amountDeducted: tax.actuals?.amountDeducted,
    );
    tax.setActuals(deducted == null && deposited == null && cert == null && a.amountDeducted == null ? null : a);
  }

  @override
  Widget build(BuildContext context) {
    final a = tax.actuals;
    return SectionCard(
      title: 'What you have done',
      subtitle: 'Record dates to update the status and interest',
      icon: Icons.fact_check_outlined,
      child: Column(children: [
        DatePickField(
          label: 'TDS deducted on',
          value: a?.deductedOn,
          optional: true,
          onChanged: (d) => _set(deducted: d, deposited: a?.depositedOn, cert: a?.certificateIssuedOn),
        ),
        DatePickField(
          label: 'Deposited (Form 141) on',
          value: a?.depositedOn,
          optional: true,
          onChanged: (d) => _set(deducted: a?.deductedOn, deposited: d, cert: a?.certificateIssuedOn),
        ),
        DatePickField(
          label: 'Certificate issued on',
          value: a?.certificateIssuedOn,
          optional: true,
          onChanged: (d) => _set(deducted: a?.deductedOn, deposited: a?.depositedOn, cert: d),
        ),
      ]),
    );
  }
}

/// Numbered Form 141 steps; the first two are free, the rest need the Tax Shield plan.
class Form141Card extends StatefulWidget {
  const Form141Card({super.key, required this.result});
  final TdsResult result;

  @override
  State<Form141Card> createState() => _Form141CardState();
}

class _Form141CardState extends State<Form141Card> {
  // Limitation: ticks live in widget state only; persist in TaxController if users ask.
  final _done = <int>{};

  Widget _step(int i, String text) => CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _done.contains(i),
        onChanged: (v) => setState(() => v == true ? _done.add(i) : _done.remove(i)),
        title: Text('${i + 1}. $text'),
      );

  @override
  Widget build(BuildContext context) {
    final steps = widget.result.form141Checklist;
    return SectionCard(
      title: 'Form 141 filing checklist',
      subtitle: 'Challan-cum-statement for rent TDS',
      icon: Icons.checklist_rounded,
      child: steps.isEmpty
          ? Text(widget.result.regime == TdsRegime.nri393_2
              ? 'Form 141 is only for resident landlords. For an NRI landlord, deduct monthly under your TAN '
                  'and file the quarterly TDS statement.'
              : 'No Form 141 needed for this tax year.')
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < steps.length && i < 2; i++) _step(i, steps[i]),
              if (steps.length > 2)
                FeatureGate(
                  feature: Feature.tdsFilingAssistant,
                  child: Column(children: [for (var i = 2; i < steps.length; i++) _step(i, steps[i])]),
                ),
            ]),
    );
  }
}
