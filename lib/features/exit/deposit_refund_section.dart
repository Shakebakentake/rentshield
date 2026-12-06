// Exit > Deposit Refund: refund computation, deductions, refund account and the demand kit
// (PDF + WhatsApp).
import 'package:flutter/material.dart';

import '../../core/exit/deposit_refund_engine.dart';
import '../../core/vault/evidence_service.dart' show newRecordId;
import '../../services/entitlement_service.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'exit_common.dart';

/// Net refundable deposit and the Deposit Refund Demand kit.
class DepositRefundSection extends StatelessWidget {
  const DepositRefundSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.listenable,
      builder: (context, _) {
        final c = app.exit.refundComputation;
        if (c == null) {
          return const ResponsiveScroll(children: [
            NoLeaseHint(message: 'The refund is computed from the security deposit in your active lease.'),
          ]);
        }
        return ResponsiveScroll(children: [
          ResponsiveGrid(minTileWidth: 460, maxColumns: 2, children: [
            _ComputationCard(app: app, c: c),
            _DeductionsCard(app: app),
          ]),
          _DemandKitCard(app: app),
          const DisclaimerNote(),
        ]);
      },
    );
  }
}

class _ComputationCard extends StatelessWidget {
  const _ComputationCard({required this.app, required this.c});
  final AppState app;
  final RefundComputation c;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final rule = app.tenancy.stateRule;
    return SectionCard(
      title: 'Refund computation',
      icon: Icons.account_balance_wallet_outlined,
      subtitle: rule.frameworkShort,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KeyValueRow('Security deposit', formatInr(c.deposit)),
        KeyValueRow('Unpaid rent', '- ${formatInr(c.unpaidRent)}'),
        KeyValueRow('Unpaid utilities', '- ${formatInr(c.unpaidUtilities)}'),
        KeyValueRow('Agreed deductions', '- ${formatInr(c.agreedDeductions)}'),
        KeyValueRow('Disputed (listed, not deducted)', formatInr(c.disputedTotal)),
        const Divider(height: 20),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: RiskColors.green.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Expanded(child: Text('Net refundable', style: t.textTheme.titleMedium)),
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(formatInr(c.netRefundable),
                    style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
        if (c.tenantOwes > 0) ...[
          const SizedBox(height: 8),
          KeyValueRow('You owe the landlord', formatInr(c.tenantOwes), emphasize: true),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('Due by ${formatDate(c.dueDate)}', style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          SeverityChip(c.dueDateIsStatutory ? TrafficLight.green : TrafficLight.amber,
              text: c.dueDateIsStatutory ? 'Statutory deadline' : 'Requested deadline'),
        ]),
        Text('Handover ${formatDate(c.handoverDate)}', style: t.textTheme.bodySmall),
        if (rule.depositRefundText.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(rule.depositRefundText, style: t.textTheme.bodySmall),
        ],
      ]),
    );
  }
}

class _DeductionsCard extends StatelessWidget {
  const _DeductionsCard({required this.app});
  final AppState app;

  Future<void> _edit(BuildContext context, [DeductionItem? item]) async {
    final d = await showDialog<DeductionItem>(context: context, builder: (_) => _DeductionDialog(item: item));
    if (d != null) await app.exit.saveDeduction(d);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final items = app.exit.deductions;
    return SectionCard(
      title: 'Deductions claimed',
      icon: Icons.receipt_long_outlined,
      subtitle: 'Disputed claims are listed in the demand but never deducted.',
      trailing: IconButton(
        tooltip: 'Add deduction',
        onPressed: () => _edit(context),
        icon: const Icon(Icons.add_circle_outline_rounded),
      ),
      child: items.isEmpty
          ? Text('No deductions. Add unpaid bills you accept, or disputed claims the landlord makes.',
              style: t.textTheme.bodySmall)
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final d in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(d.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyMedium),
                        Text(
                          [d.category.label, if (d.note.isNotEmpty) d.note].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(
                              color: d.category == DeductionCategory.disputed ? RiskColors.amber : null),
                        ),
                      ]),
                    ),
                    const SizedBox(width: 8),
                    Text(formatInr(d.amount),
                        style: t.textTheme.bodyMedium?.copyWith(
                            decoration: d.category == DeductionCategory.disputed ? TextDecoration.lineThrough : null)),
                    IconButton(
                      tooltip: 'Edit deduction',
                      onPressed: () => _edit(context, d),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    IconButton(
                      tooltip: 'Delete deduction',
                      onPressed: () => app.exit.removeDeduction(d.id),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ]),
                ),
            ]),
    );
  }
}

/// Add/edit form; pops the saved [DeductionItem].
class _DeductionDialog extends StatefulWidget {
  const _DeductionDialog({this.item});
  final DeductionItem? item;

  @override
  State<_DeductionDialog> createState() => _DeductionDialogState();
}

class _DeductionDialogState extends State<_DeductionDialog> {
  final _form = GlobalKey<FormState>();
  late final _label = TextEditingController(text: widget.item?.label ?? '');
  late final _amount = TextEditingController(text: widget.item == null ? '' : widget.item!.amount.toStringAsFixed(0));
  late final _note = TextEditingController(text: widget.item?.note ?? '');
  late DeductionCategory _category = widget.item?.category ?? DeductionCategory.unpaidUtility;

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final amount = double.parse(_amount.text.trim());
    final old = widget.item;
    Navigator.of(context).pop(old == null
        ? DeductionItem(
            id: newRecordId(), label: _label.text.trim(), amount: amount, category: _category, note: _note.text.trim())
        : old.copyWith(label: _label.text.trim(), amount: amount, category: _category, note: _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.item == null ? 'Add deduction' : 'Edit deduction'),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextFormField(
                controller: _label,
                decoration: const InputDecoration(labelText: 'What is being deducted'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a label' : null,
              ),
              TextFormField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount (₹)'),
                validator: (v) {
                  final a = double.tryParse((v ?? '').trim());
                  return a == null || !a.isFinite || a < 0 ? 'Enter an amount of 0 or more' : null;
                },
              ),
              const SizedBox(height: 12),
              Text('Category', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final c in DeductionCategory.values)
                  ChoiceChip(
                    label: Text(c.label),
                    selected: _category == c,
                    onSelected: (_) => setState(() => _category = c),
                  ),
              ]),
              TextFormField(
                controller: _note,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      );
}

class _DemandKitCard extends StatelessWidget {
  const _DemandKitCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final msg = app.exit.refundWhatsApp;
    return SectionCard(
      title: 'Move-Out Inspection & Deposit Refund Demand',
      icon: Icons.mark_email_unread_outlined,
      subtitle: 'Photo comparison, meters and the refund demand citing your state law.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CommitTextField(
          label: 'Refund account details',
          hint: 'e.g. UPI: name@bank',
          value: app.exit.refundAccountDetails,
          onCommit: app.exit.setRefundAccountDetails,
        ),
        const SizedBox(height: 12),
        FeatureGate(
          feature: Feature.exitDemandKit,
          child: AsyncActionButton(
            label: 'Export Refund Demand PDF',
            icon: Icons.picture_as_pdf_outlined,
            onPressed: () async {
              final bytes = await app.exit.demandPdf();
              await app.services.share.sharePdf(bytes, 'RentShield_Deposit_Refund_Demand.pdf');
            },
          ),
        ),
        if (msg != null) ...[
          const SizedBox(height: 16),
          MessageActions(
              message: msg, phoneDigits: app.tenancy.lease?.landlordPhone, openLabel: 'Send demand on WhatsApp'),
        ],
      ]),
    );
  }
}
