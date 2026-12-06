// Sign > Activate Lease: final lease terms that lock the tenancy into Stage 3 (Live).
import 'package:flutter/material.dart';

import '../../core/common/lease_terms.dart';
import '../../state/app_scope.dart';
import '../../state/feature_controller.dart';
import '../../state/shell_navigation.dart';
import '../../state/sign_controller.dart';
import '../../ui/widgets.dart';
import 'sign_widgets.dart';

/// Lease draft form + "Activate Lease" CTA; read-only (with edit) once a lease exists,
/// except in the Sign stage, where a newly selected flat's draft can replace it.
class ActivateLeaseSection extends StatefulWidget {
  const ActivateLeaseSection({super.key});

  @override
  State<ActivateLeaseSection> createState() => _ActivateLeaseSectionState();
}

class _ActivateLeaseSectionState extends State<ActivateLeaseSection> {
  bool _editing = false;

  Future<void> _activate() async {
    final app = AppScope.of(context);
    final errors = await app.sign.activateLease();
    if (!mounted) return;
    if (errors.isNotEmpty) {
      showSnack(context, 'Fix ${errors.length} item(s) first: ${errors.first}');
      return;
    }
    showSnack(context, 'Lease activated. You are now in Stage 3: Live.');
    app.nav.go(AppTab.live);
  }

  Future<void> _saveEdits() async {
    final app = AppScope.of(context);
    final errors = app.sign.draftErrors;
    if (errors.isNotEmpty) {
      showSnack(context, 'Fix ${errors.length} item(s) first: ${errors.first}');
      return;
    }
    await app.tenancy.updateLease(app.sign.draft);
    if (!mounted) return;
    setState(() => _editing = false);
    showSnack(context, 'Lease updated.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.sign, app.tenancy]),
      builder: (context, _) {
        final lease = app.tenancy.lease;
        final signing = app.tenancy.stage == LifecycleStage.sign;
        if (lease != null && !_editing && !signing) {
          return ResponsiveScroll(children: [
            _ActiveLeaseCard(
              lease: lease,
              onEdit: () async {
                await app.sign.updateDraft(lease);
                if (mounted) setState(() => _editing = true);
              },
            ),
            const DisclaimerNote(),
          ]);
        }
        final sign = app.sign;
        final d = sign.draft;
        final errors = sign.draftErrors;
        final editing = lease != null && _editing;
        return ResponsiveScroll(children: [
          if (errors.isNotEmpty) _ErrorsCard(errors: errors),
          TwoColumn(
            left: [_PartiesCard(sign: sign, d: d), _TermsCard(sign: sign, d: d)],
            right: [
              SectionCard(
                title: editing ? 'Edit active lease' : 'What gets locked',
                subtitle: 'These terms drive Rent & TDS, Day-1 evidence, repairs and the deposit refund.',
                icon: Icons.lock_outline_rounded,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ...leaseSummaryRows(d),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (editing) ...[
                      AsyncActionButton(label: 'Save lease changes', icon: Icons.save_outlined, onPressed: _saveEdits),
                      TextButton(onPressed: () => setState(() => _editing = false), child: const Text('Cancel')),
                    ] else ...[
                      AsyncActionButton(label: 'Activate Lease', icon: Icons.verified_outlined, onPressed: _activate),
                      if (sign.draftEdited)
                        TextButton(onPressed: sign.resetDraft, child: const Text('Reset to prefilled')),
                    ],
                  ]),
                  if (!editing) ...[
                    const SizedBox(height: 8),
                    Text('You can still edit the lease later.', style: Theme.of(context).textTheme.bodySmall),
                  ],
                ]),
              ),
            ],
          ),
          const DisclaimerNote(),
        ]);
      },
    );
  }
}

/// Applies a partial JSON patch to the draft (lets optional fields go back to null).
Future<void> _patch(SignController sign, Map<String, dynamic> patch) =>
    sign.updateDraft(LeaseTerms.fromJson({...sign.draft.toJson(), ...patch}));

double _toDouble(String v) => double.tryParse(v.replaceAll(',', '').trim()) ?? 0;
int _toInt(String v) => int.tryParse(v.trim()) ?? 0;
String? _blankNull(String v) => v.trim().isEmpty ? null : v.trim();

class _ErrorsCard extends StatelessWidget {
  const _ErrorsCard({required this.errors});
  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.errorContainer, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Before you activate', style: TextStyle(fontWeight: FontWeight.w700, color: c.onErrorContainer)),
        for (final e in errors)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.error_outline, size: 16, color: c.onErrorContainer),
              const SizedBox(width: 6),
              Expanded(child: Text(e, style: TextStyle(color: c.onErrorContainer))),
            ]),
          ),
      ]),
    );
  }
}

class _PartiesCard extends StatelessWidget {
  const _PartiesCard({required this.sign, required this.d});
  final SignController sign;
  final LeaseTerms d;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    const gap = SizedBox(height: 12);
    return SectionCard(
      title: 'Flat & parties',
      subtitle: 'Prefilled from Hunt, your documents and the chat. Check every field.',
      icon: Icons.people_outline,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SyncedField(
            label: 'Flat', hint: 'B-1104, Tower B', value: d.flatLabel, onChanged: (v) => _patch(sign, {'flatLabel': v})),
        gap,
        SyncedField(
            label: 'Property address',
            value: d.propertyAddress,
            maxLines: 3,
            minLines: 1,
            onChanged: (v) => _patch(sign, {'propertyAddress': v})),
        gap,
        SyncedField(label: 'Tenant name', value: d.tenantName, onChanged: (v) => _patch(sign, {'tenantName': v})),
        gap,
        SyncedField(label: 'Landlord name', value: d.landlordName, onChanged: (v) => _patch(sign, {'landlordName': v})),
        gap,
        SyncedField(
          label: 'Landlord PAN',
          hint: 'ABCDE1234F',
          helper: 'Needed for rent TDS and HRA claims above ₹1 lakh a year.',
          value: d.landlordPan ?? '',
          capitalization: TextCapitalization.characters,
          onChanged: (v) => _patch(sign, {'landlordPan': _blankNull(v)?.toUpperCase()}),
        ),
        gap,
        SyncedField(
          label: 'Landlord phone',
          hint: '919812345678',
          helper: 'With country code. Used to open WhatsApp chats with the landlord.',
          value: d.landlordPhone ?? '',
          keyboardType: TextInputType.phone,
          onChanged: (v) => _patch(sign, {'landlordPhone': _blankNull(v)}),
        ),
        gap,
        Text('Landlord residency', style: t.labelLarge),
        const SizedBox(height: 6),
        SegmentedButton<LandlordResidency>(
          segments: const [
            ButtonSegment(value: LandlordResidency.resident, label: Text('Resident')),
            ButtonSegment(value: LandlordResidency.nri, label: Text('NRI')),
          ],
          selected: {d.landlordResidency},
          onSelectionChanged: (s) => _patch(sign, {'landlordResidency': s.first.name}),
        ),
        if (d.isNri) ...[
          const SizedBox(height: 8),
          const RiskRow(
            level: TrafficLight.red,
            title: 'NRI landlord: TDS from the first rupee',
            detail: 'Rent paid to a non-resident attracts TDS under Section 393(2) of the Income-tax Act, 2025 '
                'from the first rupee, at a much higher rate than for residents, and you need a TAN to deposit it. '
                'Rent & TDS (Live) will walk you through it.',
          ),
        ],
      ]),
    );
  }
}

class _TermsCard extends StatelessWidget {
  const _TermsCard({required this.sign, required this.d});
  final SignController sign;
  final LeaseTerms d;

  Widget _number(String label, num value, String key, {bool integer = false, String? hint}) => SyncedField(
        label: label,
        hint: hint ?? '0',
        value: value == 0 ? '' : plainNum(value),
        keyboardType: TextInputType.numberWithOptions(decimal: !integer),
        onChanged: (v) => _patch(sign, {key: integer ? _toInt(v) : _toDouble(v)}),
      );

  Widget _pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: a),
        const SizedBox(width: 12),
        Expanded(child: b),
      ]);

  Future<void> _pickDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: d.possessionDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Possession date',
    );
    if (picked != null) await _patch(sign, {'possessionDate': picked.toIso8601String()});
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return SectionCard(
      title: 'Money & dates',
      icon: Icons.payments_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const StatePresetSelector(),
        gap,
        _pair(_number('Monthly rent (₹)', d.monthlyRent, 'monthlyRent'),
            _number('Security deposit (₹)', d.securityDeposit, 'securityDeposit')),
        gap,
        _pair(_number('Maintenance (₹/month)', d.monthlyMaintenance, 'monthlyMaintenance'),
            _number('Escalation (%/year)', d.annualEscalationPct, 'annualEscalationPct')),
        gap,
        _pair(_number('Lease (months)', d.leaseMonths, 'leaseMonths', integer: true, hint: '11'),
            _number('Lock-in (months)', d.lockInMonths, 'lockInMonths', integer: true)),
        gap,
        _pair(_number('Tenant notice (days)', d.tenantNoticeDays, 'tenantNoticeDays', integer: true),
            _number('Landlord notice (days)', d.landlordNoticeDays, 'landlordNoticeDays', integer: true)),
        gap,
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => _pickDate(context),
            icon: const Icon(Icons.event_outlined),
            label: Text('Possession: ${formatDate(d.possessionDate)}', overflow: TextOverflow.ellipsis),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Agreement registered'),
          subtitle: const Text('Turn on once the agreement is registered / intimated as your state requires.'),
          value: d.registered,
          onChanged: (v) => _patch(sign, {'registered': v}),
        ),
      ]),
    );
  }
}

class _ActiveLeaseCard extends StatelessWidget {
  const _ActiveLeaseCard({required this.lease, required this.onEdit});
  final LeaseTerms lease;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return SectionCard(
      title: 'Active lease',
      subtitle: 'Locked into Stage 3: Live. Edit if anything changes in writing.',
      icon: Icons.verified_outlined,
      trailing: const SeverityChip(TrafficLight.green, text: 'Active'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ...leaseSummaryRows(lease),
        KeyValueRow('State', app.services.rules.byCode(lease.stateCode).name),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.edit_outlined), label: const Text('Edit lease')),
          FilledButton.tonalIcon(
            onPressed: () => app.nav.go(AppTab.live),
            icon: const Icon(Icons.home_work_outlined),
            label: const Text('Go to Live'),
          ),
        ]),
      ]),
    );
  }
}
