// Monthly bill splitter: month picker, bills list with add/edit, per-flatmate split.
import 'package:flutter/material.dart';

import '../../../core/shared_flat/handover_ledger.dart';
import '../../../state/ledger_controller.dart';
import '../../../ui/widgets.dart';
import 'money_common.dart';

/// Splits each month's bills by occupied days (and room weight for weighted bills).
class BillSplitterCard extends StatefulWidget {
  const BillSplitterCard({super.key, required this.ledger});
  final LedgerController ledger;

  @override
  State<BillSplitterCard> createState() => _BillSplitterCardState();
}

class _BillSplitterCardState extends State<BillSplitterCard> {
  DateTime? _picked;

  LedgerController get _ledger => widget.ledger;

  DateTime get _month {
    final months = _ledger.billMonths;
    final now = DateTime.now();
    return _picked ?? months.lastOrNull ?? DateTime(now.year, now.month);
  }

  List<DateTime> get _months => {..._ledger.billMonths, _month}.toList()..sort();

  Future<void> _addMonth() async {
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2015),
      lastDate: DateTime(2035, 12, 31),
      helpText: 'Any day in the month',
    );
    if (d != null) setState(() => _picked = DateTime(d.year, d.month));
  }

  Future<void> _editBill([SharedBill? existing]) async {
    final bill = await showDialog<SharedBill>(
      context: context,
      builder: (_) => _BillDialog(ledger: _ledger, existing: existing),
    );
    if (bill == null) return;
    try {
      await _ledger.saveBill(_month, bill);
    } on ArgumentError catch (e) {
      if (mounted) showSnack(context, 'Could not split this bill: ${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final month = _month;
    final bills = _ledger.billsFor(month);
    final split = _ledger.splitFor(month);
    return SectionCard(
      title: 'Monthly bill splitter',
      subtitle: 'Rent, cook, maid, Wi-Fi and utilities, pro-rated by days in the flat',
      icon: Icons.receipt_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<DateTime>(
              key: ValueKey(month),
              initialValue: month,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Month'),
              items: [for (final m in _months) DropdownMenuItem(value: m, child: Text(formatMonth(m)))],
              onChanged: (m) => setState(() => _picked = m),
            ),
          ),
          IconButton(tooltip: 'Add month', icon: const Icon(Icons.calendar_month_outlined), onPressed: _addMonth),
        ]),
        const SizedBox(height: 8),
        if (bills.isEmpty) const Text('No bills for this month yet.'),
        for (final b in bills) _BillTile(ledger: _ledger, bill: b, onEdit: () => _editBill(b), month: month),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: _editBill, icon: const Icon(Icons.add), label: const Text('Add bill')),
        ),
        if (bills.isNotEmpty && split == null)
          Callout.warning('This month cannot be split - check that every payer is still a flatmate.'),
        if (split != null) _SplitTable(ledger: _ledger, split: split),
      ]),
    );
  }
}

class _BillTile extends StatelessWidget {
  const _BillTile({required this.ledger, required this.bill, required this.onEdit, required this.month});
  final LedgerController ledger;
  final SharedBill bill;
  final VoidCallback onEdit;
  final DateTime month;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(_categoryIcon(bill.category)),
        title: Text(bill.label, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '${_modeLabel(bill.splitMode)} · ${bill.payerId == null ? 'each paid own share' : 'paid by ${ledger.firstNameOf(bill.payerId)}'}',
        ),
        onTap: onEdit,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(formatInr(bill.amount)),
          IconButton(
            tooltip: 'Remove ${bill.label}',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => ledger.removeBill(month, bill.id),
          ),
        ]),
      );
}

class _SplitTable extends StatelessWidget {
  const _SplitTable({required this.ledger, required this.split});
  final LedgerController ledger;
  final MonthlySplit split;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final rows = [
      for (final f in ledger.flatmates)
        if ((split.occupiedDays[f.id] ?? 0) > 0 || (split.perFlatmate[f.id] ?? 0) != 0) f,
    ];
    Widget row(String a, String b, String c, {TextStyle? style}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(flex: 3, child: Text(a, style: style, overflow: TextOverflow.ellipsis)),
            Expanded(flex: 2, child: Text(b, style: style, textAlign: TextAlign.end)),
            Expanded(flex: 3, child: Text(c, style: style, textAlign: TextAlign.end)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      row('Flatmate', 'Days', 'Share', style: t.labelLarge),
      for (final f in rows)
        row(f.name, '${split.occupiedDays[f.id] ?? 0}/${split.daysInMonth}', formatInr(split.perFlatmate[f.id] ?? 0)),
      row('Total', '', formatInr(split.perFlatmate.values.fold(0.0, (a, b) => a + b)), style: t.titleSmall),
    ]);
  }
}

class _BillDialog extends StatefulWidget {
  const _BillDialog({required this.ledger, this.existing});
  final LedgerController ledger;
  final SharedBill? existing;

  @override
  State<_BillDialog> createState() => _BillDialogState();
}

class _BillDialogState extends State<_BillDialog> {
  late final _label = TextEditingController(text: widget.existing?.label);
  late final _amount = TextEditingController(text: widget.existing == null ? '' : formatPct(widget.existing!.amount));
  late var _category = widget.existing?.category ?? BillCategory.rent;
  late var _mode = widget.existing?.splitMode ?? SplitMode.weighted;
  late String? _payer = widget.existing == null ? widget.ledger.meId : widget.existing!.payerId;
  late final _custom = {
    for (final f in widget.ledger.flatmates)
      f.id: TextEditingController(text: formatPct(widget.existing?.customShares?[f.id] ?? 1)),
  };
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    for (final c in _custom.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final amount = parseAmount(_amount.text);
    if (amount == null) return setState(() => _error = 'Enter the bill amount.');
    final label = _label.text.trim().isEmpty ? _categoryLabel(_category) : _label.text.trim();
    Navigator.pop(
      context,
      SharedBill(
        id: widget.existing?.id ?? newId('bill'),
        label: label,
        category: _category,
        amount: amount,
        splitMode: _mode,
        customShares: _mode == SplitMode.custom
            ? {for (final e in _custom.entries) e.key: parseAmount(e.value.text) ?? 0}
            : null,
        payerId: _payer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormDialog(
        title: widget.existing == null ? 'Add bill' : 'Edit bill',
        onSave: _save,
        error: _error,
        children: [
          DropdownButtonFormField<BillCategory>(
            initialValue: _category,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in BillCategory.values) DropdownMenuItem(value: c, child: Text(_categoryLabel(c))),
            ],
            onChanged: (c) => setState(() => _category = c ?? _category),
          ),
          TextField(controller: _label, decoration: const InputDecoration(labelText: 'Label (optional)')),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: const InputDecoration(labelText: 'Amount for the month (₹)'),
          ),
          SegmentedButton<SplitMode>(
            showSelectedIcon: false,
            segments: [for (final m in SplitMode.values) ButtonSegment(value: m, label: Text(_modeLabel(m)))],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          if (_mode == SplitMode.custom)
            for (final f in widget.ledger.flatmates)
              TextField(
                controller: _custom[f.id],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'Relative share - ${f.name}'),
              ),
          DropdownButtonFormField<String?>(
            initialValue: _payer,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Paid by'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Each paid own share')),
              for (final f in widget.ledger.flatmates) DropdownMenuItem(value: f.id, child: Text(f.name)),
            ],
            onChanged: (v) => setState(() => _payer = v),
          ),
        ],
      );
}

String _modeLabel(SplitMode m) => switch (m) {
      SplitMode.weighted => 'Weighted',
      SplitMode.equal => 'Equal',
      SplitMode.custom => 'Custom',
    };

String _categoryLabel(BillCategory c) => switch (c) {
      BillCategory.rent => 'Rent',
      BillCategory.cook => 'Cook',
      BillCategory.maid => 'Maid',
      BillCategory.wifi => 'Wi-Fi',
      BillCategory.electricity => 'Electricity',
      BillCategory.gas => 'Gas',
      BillCategory.water => 'Water',
      BillCategory.maintenance => 'Maintenance',
      BillCategory.other => 'Other',
    };

IconData _categoryIcon(BillCategory c) => switch (c) {
      BillCategory.rent => Icons.home_outlined,
      BillCategory.cook => Icons.restaurant_outlined,
      BillCategory.maid => Icons.cleaning_services_outlined,
      BillCategory.wifi => Icons.wifi_rounded,
      BillCategory.electricity => Icons.bolt_outlined,
      BillCategory.gas => Icons.local_fire_department_outlined,
      BillCategory.water => Icons.water_drop_outlined,
      BillCategory.maintenance => Icons.apartment_outlined,
      BillCategory.other => Icons.more_horiz_rounded,
    };
