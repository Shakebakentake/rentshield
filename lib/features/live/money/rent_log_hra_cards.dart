// Monthly UPI rent log and the HRA receipt pack.
import 'package:flutter/material.dart';

import '../../../core/tax/hra_receipt_pdf.dart';
import '../../../core/tax/rent_tds_engine.dart';
import '../../../services/entitlement_service.dart';
import '../../../state/app_scope.dart';
import '../../../state/tax_controller.dart';
import '../../../ui/widgets.dart';
import 'money_common.dart';

/// Every rent payment with its UTR - the proof behind TDS and HRA claims.
class RentLogCard extends StatelessWidget {
  const RentLogCard({super.key, required this.tax, required this.lease});
  final TaxController tax;
  final LeaseTerms lease;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Rent payment log',
        subtitle: '${tax.payments.length} payment${tax.payments.length == 1 ? '' : 's'} logged',
        icon: Icons.payments_outlined,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (tax.payments.isEmpty) const Text('Log each month\'s rent with its UPI/bank reference.'),
          for (final p in tax.payments.reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.receipt_outlined),
              title: Text('${formatMonth(p.month)} · ${formatInr(p.amount)}', overflow: TextOverflow.ellipsis),
              subtitle: Text(
                '${p.mode.label} on ${formatDate(p.paidOn)}${p.reference == null ? '' : ' · ${p.reference}'}',
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: 'Remove ${formatMonth(p.month)} payment',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (await confirmRemove(context, 'this payment')) await tax.removePayment(p.id);
                },
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: () async {
                final p = await showDialog<RentPayment>(
                  context: context,
                  builder: (_) => _PaymentDialog(tax: tax, lease: lease),
                );
                if (p != null) await tax.savePayment(p);
              },
              icon: const Icon(Icons.add),
              label: const Text('Log rent payment'),
            ),
          ),
        ]),
      );
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.tax, required this.lease});
  final TaxController tax;
  final LeaseTerms lease;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late DateTime? _month = DateTime(DateTime.now().year, DateTime.now().month);
  late final _amount = TextEditingController(text: formatPct(_rentFor(_month!)));
  DateTime? _paidOn = DateTime.now();
  var _mode = PaymentMode.upi;
  final _ref = TextEditingController();
  String? _error;

  double _rentFor(DateTime m) => widget.tax.rentSchedule[DateTime(m.year, m.month)] ?? widget.lease.monthlyRent;

  @override
  void dispose() {
    _amount.dispose();
    _ref.dispose();
    super.dispose();
  }

  void _save() {
    final amount = parseAmount(_amount.text);
    if (amount == null || amount <= 0) return setState(() => _error = 'Enter the amount paid.');
    final m = _month ?? DateTime.now();
    Navigator.pop(
      context,
      RentPayment(
        id: newId('rent'),
        month: DateTime(m.year, m.month),
        amount: amount,
        paidOn: _paidOn ?? DateTime.now(),
        mode: _mode,
        reference: _ref.text.trim().isEmpty ? null : _ref.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormDialog(
        title: 'Log rent payment',
        onSave: _save,
        error: _error,
        children: [
          DatePickField(
            label: 'Rent month (any day in it)',
            value: _month,
            onChanged: (d) => setState(() {
              _month = d;
              if (d != null) _amount.text = formatPct(_rentFor(d));
            }),
          ),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (₹)'),
          ),
          DatePickField(label: 'Paid on', value: _paidOn, onChanged: (d) => setState(() => _paidOn = d)),
          DropdownButtonFormField<PaymentMode>(
            initialValue: _mode,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Payment mode'),
            items: [for (final m in PaymentMode.values) DropdownMenuItem(value: m, child: Text(m.label))],
            onChanged: (m) => setState(() => _mode = m ?? _mode),
          ),
          TextField(controller: _ref, decoration: const InputDecoration(labelText: 'UTR / reference (optional)')),
        ],
      );
}

/// Monthly or quarterly HRA rent receipts as one PDF.
class HraCard extends StatefulWidget {
  const HraCard({super.key, required this.tax});
  final TaxController tax;

  @override
  State<HraCard> createState() => _HraCardState();
}

class _HraCardState extends State<HraCard> {
  var _period = ReceiptPeriod.monthly;

  Future<void> _download() async {
    final services = AppScope.of(context).services;
    if (widget.tax.payments.isEmpty) return showSnack(context, 'Log at least one rent payment first.');
    final bytes = await widget.tax.hraPdf(period: _period);
    await services.share.sharePdf(bytes, 'RentShield_HRA_Receipts.pdf');
  }

  @override
  Widget build(BuildContext context) {
    final receipts = buildHraReceipts(widget.tax.payments, period: _period);
    final total = receipts.fold(0.0, (a, r) => a + r.amount);
    return SectionCard(
      title: 'HRA receipts',
      subtitle: 'For your employer\'s HRA exemption',
      icon: Icons.request_quote_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<ReceiptPeriod>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: ReceiptPeriod.monthly, label: Text('Monthly')),
            ButtonSegment(value: ReceiptPeriod.quarterly, label: Text('Quarterly')),
          ],
          selected: {_period},
          onSelectionChanged: (s) => setState(() => _period = s.first),
        ),
        const SizedBox(height: 8),
        Text('${receipts.length} receipt${receipts.length == 1 ? '' : 's'} · ${formatInr(total)}'),
        for (final w in widget.tax.hraWarnings) ...[const SizedBox(height: 8), Callout.warning(w)],
        const SizedBox(height: 12),
        FeatureGate(
          feature: Feature.hraReceiptPack,
          child: AsyncActionButton(
            label: 'Download HRA Receipt PDF pack',
            icon: Icons.picture_as_pdf_outlined,
            onPressed: _download,
          ),
        ),
      ]),
    );
  }
}
