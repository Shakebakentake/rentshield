// Deposit Chain: who holds which slice of the deposit sitting with the landlord.
import 'package:flutter/material.dart';

import '../../../core/shared_flat/handover_ledger.dart';
import '../../../state/ledger_controller.dart';
import '../../../ui/widgets.dart';
import 'money_common.dart';

/// Stakes bar, event links and warnings for the shared security deposit.
class DepositChainCard extends StatelessWidget {
  const DepositChainCard({super.key, required this.ledger, this.leaseDeposit});
  final LedgerController ledger;

  /// Deposit on the lease, to flag a chain that does not add up to it.
  final double? leaseDeposit;

  @override
  Widget build(BuildContext context) {
    final chain = ledger.depositChain;
    final stakes = chain.stakes.entries.where((e) => e.value > 0).toList();
    final total = chain.totalWithLandlord;
    final events = [...ledger.depositEvents]..sort((a, b) => a.date.compareTo(b.date));
    final gap = leaseDeposit == null || events.isEmpty ? 0.0 : leaseDeposit! - total;
    return SectionCard(
      title: 'Deposit Chain',
      subtitle: 'Each flatmate\'s stake in the deposit held by the landlord',
      icon: Icons.link_rounded,
      trailing: IconButton(
        tooltip: 'Add deposit event',
        icon: const Icon(Icons.add_link_rounded),
        onPressed: () async {
          final e = await showDialog<DepositChainEvent>(context: context, builder: (_) => _DepositEventDialog(ledger));
          if (e != null) await ledger.saveDepositEvent(e);
        },
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KeyValueRow('With landlord', formatInr(total), emphasize: true),
        if (total > 0) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 24,
              child: Row(children: [
                for (final s in stakes)
                  Expanded(flex: (s.value * 100).round().clamp(1, 1 << 30), child: ColoredBox(color: ledger.colorOf(s.key))),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 12, runSpacing: 4, children: [
            for (final s in stakes)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.circle, size: 10, color: ledger.colorOf(s.key)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${ledger.firstNameOf(s.key)} ${formatInr(s.value)} (${(s.value / total * 100).round()}%)',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ]),
          ]),
        ],
        if (gap.abs() >= 1) ...[
          const SizedBox(height: 8),
          Callout.warning('Lease deposit is ${formatInr(leaseDeposit!)} but the chain accounts for ${formatInr(total)}.'),
        ],
        for (final w in chain.warnings) ...[const SizedBox(height: 8), Callout.warning(w)],
        const SizedBox(height: 8),
        if (events.isEmpty)
          const Text('No deposit events yet. Record who paid the landlord, buy-ins and refunds.')
        else
          for (final e in events) _EventTile(ledger: ledger, event: e),
      ]),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.ledger, required this.event});
  final LedgerController ledger;
  final DepositChainEvent event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final (from, to, icon) = switch (e.kind) {
      DepositEventKind.paidToLandlord || DepositEventKind.adjustment =>
        (e.flatmateId, DepositChain.landlordId, Icons.north_east_rounded),
      DepositEventKind.buyIn => (e.flatmateId, e.sellerId!, Icons.swap_horiz_rounded),
      DepositEventKind.refundFromLandlord => (DepositChain.landlordId, e.flatmateId, Icons.south_west_rounded),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(icon),
      title: Text('${ledger.firstNameOf(from)} → ${ledger.firstNameOf(to)}', overflow: TextOverflow.ellipsis),
      subtitle: Text('${e.kind.label} · ${formatDate(e.date)}${e.note == null ? '' : ' · ${e.note}'}'),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(formatInr(e.amount)),
        IconButton(
          tooltip: 'Remove deposit event',
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (await confirmRemove(context, 'this deposit event')) await ledger.removeDepositEvent(e.id);
          },
        ),
      ]),
    );
  }
}

class _DepositEventDialog extends StatefulWidget {
  const _DepositEventDialog(this.ledger);
  final LedgerController ledger;

  @override
  State<_DepositEventDialog> createState() => _DepositEventDialogState();
}

class _DepositEventDialogState extends State<_DepositEventDialog> {
  var _kind = DepositEventKind.paidToLandlord;
  late String? _who = widget.ledger.flatmates.firstOrNull?.id;
  String? _seller;
  DateTime? _date = DateTime.now();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final amount = parseAmount(_amount.text);
    final who = _who;
    if (who == null || amount == null || amount <= 0) return setState(() => _error = 'Pick a flatmate and enter an amount.');
    if (_kind == DepositEventKind.buyIn && (_seller == null || _seller == who)) {
      return setState(() => _error = 'Pick a different seller for the buy-in.');
    }
    final id = newId('dep'), date = _date ?? DateTime.now();
    final note = _note.text.trim().isEmpty ? null : _note.text.trim();
    Navigator.pop(context, switch (_kind) {
      DepositEventKind.buyIn =>
        DepositChainEvent.buyIn(id: id, date: date, buyerId: who, sellerId: _seller!, amount: amount, note: note),
      DepositEventKind.refundFromLandlord =>
        DepositChainEvent.refundFromLandlord(id: id, date: date, flatmateId: who, amount: amount, note: note),
      _ => DepositChainEvent.paidToLandlord(id: id, date: date, flatmateId: who, amount: amount, note: note),
    });
  }

  DropdownButtonFormField<String> _person(String label, String? value, ValueChanged<String?> onChanged) =>
      DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [for (final f in widget.ledger.flatmates) DropdownMenuItem(value: f.id, child: Text(f.name))],
        onChanged: onChanged,
      );

  @override
  Widget build(BuildContext context) => FormDialog(
        title: 'Deposit event',
        onSave: _save,
        error: _error,
        children: [
          SegmentedButton<DepositEventKind>(
            segments: const [
              ButtonSegment(value: DepositEventKind.paidToLandlord, label: Text('Paid')),
              ButtonSegment(value: DepositEventKind.buyIn, label: Text('Buy-in')),
              ButtonSegment(value: DepositEventKind.refundFromLandlord, label: Text('Refund')),
            ],
            selected: {_kind},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          _person(_kind == DepositEventKind.buyIn ? 'Buyer (incoming)' : 'Flatmate', _who, (v) => setState(() => _who = v)),
          if (_kind == DepositEventKind.buyIn)
            _person('Seller (outgoing)', _seller, (v) => setState(() => _seller = v)),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (₹)'),
          ),
          DatePickField(label: 'Date', value: _date, onChanged: (d) => setState(() => _date = d)),
          TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)')),
        ],
      );
}
