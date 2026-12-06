// Appliance depreciation calculator and the flatmate handover planner.
import 'package:flutter/material.dart';

import '../../../core/shared_flat/handover_ledger.dart';
import '../../../state/app_scope.dart';
import '../../../state/ledger_controller.dart';
import '../../../state/shell_navigation.dart';
import '../../../ui/widgets.dart';
import 'money_common.dart';

/// Shared appliances: straight-line depreciation to a salvage floor, owner buy-outs.
class AssetsCard extends StatelessWidget {
  const AssetsCard({super.key, required this.ledger});
  final LedgerController ledger;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Appliance depreciation',
        subtitle: 'Fair buy-out value of jointly bought items today',
        icon: Icons.kitchen_outlined,
        trailing: IconButton(
          tooltip: 'Add appliance',
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () async {
            final a = await showDialog<SharedAsset>(context: context, builder: (_) => _AssetDialog(ledger));
            if (a != null) await ledger.saveAsset(a);
          },
        ),
        child: ledger.assets.isEmpty
            ? const Text('No shared appliances yet. Add the fridge, washing machine or router you bought together.')
            : Column(children: [
                for (final (i, a) in ledger.assets.indexed) ...[
                  if (i > 0) const Divider(height: 24),
                  _AssetTile(ledger: ledger, asset: a),
                ],
              ]),
      );
}

class _AssetTile extends StatelessWidget {
  const _AssetTile({required this.ledger, required this.asset});
  final LedgerController ledger;
  final SharedAsset asset;

  @override
  Widget build(BuildContext context) {
    final a = asset, now = DateTime.now();
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(a.name, style: t.titleSmall, overflow: TextOverflow.ellipsis)),
        IconButton(
          tooltip: 'Remove ${a.name}',
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (await confirmRemove(context, a.name)) await ledger.removeAsset(a.id);
          },
        ),
      ]),
      Text('Bought ${formatDate(a.purchaseDate)} for ${formatInr(a.purchasePrice)} · ${a.monthsUsed(now)} months used',
          style: t.bodySmall),
      KeyValueRow('Current value', formatInr(a.currentValue(now)), emphasize: true),
      Text('Useful life: ${a.usefulLifeMonths} months', style: t.bodySmall),
      Slider(
        value: a.usefulLifeMonths.toDouble(),
        min: SharedAsset.minUsefulLifeMonths.toDouble(),
        max: SharedAsset.maxUsefulLifeMonths.toDouble(),
        divisions: (SharedAsset.maxUsefulLifeMonths - SharedAsset.minUsefulLifeMonths) ~/ 6,
        label: '${a.usefulLifeMonths} months',
        onChanged: (v) => ledger.saveAsset(a.copyWith(usefulLifeMonths: v.round())),
      ),
      Text('Salvage value: ${formatPct(a.salvagePct)}% (${formatInr(a.salvageValue)})', style: t.bodySmall),
      Slider(
        value: a.salvagePct,
        max: SharedAsset.maxSalvagePct,
        divisions: 10,
        label: '${formatPct(a.salvagePct)}%',
        onChanged: (v) => ledger.saveAsset(a.copyWith(salvagePct: v)),
      ),
      for (final e in a.ownerShares.entries)
        KeyValueRow('${ledger.nameOf(e.key)} (${(e.value * 100).round()}%) buy-out', formatInr(a.buyOutValue(e.key, now))),
    ]);
  }
}

class _AssetDialog extends StatefulWidget {
  const _AssetDialog(this.ledger);
  final LedgerController ledger;

  @override
  State<_AssetDialog> createState() => _AssetDialogState();
}

class _AssetDialogState extends State<_AssetDialog> {
  final _name = TextEditingController();
  final _price = TextEditingController();
  DateTime? _bought = DateTime.now();
  late final _owners = {if (widget.ledger.meId != null) widget.ledger.meId!};
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    super.dispose();
  }

  void _save() {
    final price = parseAmount(_price.text);
    if (_name.text.trim().isEmpty || price == null || price < 0) {
      return setState(() => _error = 'Enter a name and the purchase price.');
    }
    if (_owners.isEmpty) return setState(() => _error = 'Pick at least one owner.');
    Navigator.pop(
      context,
      SharedAsset(
        id: newId('asset'),
        name: _name.text.trim(),
        purchasePrice: price,
        purchaseDate: _bought ?? DateTime.now(),
        // Equal shares; the last owner takes the rounding remainder so shares never exceed 1.
        ownerShares: {
          for (final (i, id) in _owners.indexed)
            id: i == _owners.length - 1 ? 1 - (_owners.length - 1) * (1 / _owners.length) : 1 / _owners.length,
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FormDialog(
        title: 'Add appliance',
        onSave: _save,
        error: _error,
        children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Item')),
          TextField(
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Purchase price (₹)'),
          ),
          DatePickField(label: 'Bought on', value: _bought, onChanged: (d) => setState(() => _bought = d)),
          const Text('Owners (equal shares)'),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final f in widget.ledger.flatmates)
              FilterChip(
                label: Text(f.name),
                selected: _owners.contains(f.id),
                onSelected: (v) => setState(() => v ? _owners.add(f.id) : _owners.remove(f.id)),
              ),
          ]),
        ],
      );
}

/// Plans one flatmate leaving and another moving in; links to Exit > Handover for the PDF.
class HandoverCard extends StatelessWidget {
  const HandoverCard({super.key, required this.ledger});
  final LedgerController ledger;

  void _set(HandoverPlan p, {String? out, String? inc, DateTime? date, bool? prepaid, bool? deposit, Map<String, double>? fr}) {
    ledger.setHandoverPlan(HandoverPlan(
      outgoingId: out ?? p.outgoingId,
      incomingId: inc ?? p.incomingId,
      date: date ?? p.date,
      outgoingPrepaidMonth: prepaid ?? p.outgoingPrepaidMonth,
      incomingBuysDeposit: deposit ?? p.incomingBuysDeposit,
      buyOutFractions: fr ?? p.buyOutFractions,
    ));
  }

  void _start() {
    final fs = ledger.flatmates;
    final out = fs.firstWhere((f) => f.moveOut != null && f.id != ledger.meId, orElse: () => fs.last);
    final inc = fs.firstWhere((f) => f.id != out.id && f.moveIn.isAfter(out.moveIn), orElse: () => fs.firstWhere((f) => f.id != out.id));
    final now = DateTime.now();
    ledger.setHandoverPlan(HandoverPlan(outgoingId: out.id, incomingId: inc.id, date: out.moveOut ?? DateTime(now.year, now.month, now.day)));
  }

  @override
  Widget build(BuildContext context) {
    final p = ledger.handoverPlan;
    Widget card(Widget child) => SectionCard(
          title: 'Handover planner',
          subtitle: 'When a flatmate leaves mid-lease',
          icon: Icons.swap_horiz_rounded,
          child: child,
        );
    if (ledger.flatmates.length < 2) return card(const Text('Add the outgoing and incoming flatmates to plan a handover.'));
    if (p == null) {
      return card(Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonalIcon(onPressed: _start, icon: const Icon(Icons.add), label: const Text('Plan a handover')),
      ));
    }
    final r = ledger.handoverResult;
    final outAssets = ledger.assets.where((a) => (a.ownerShares[p.outgoingId] ?? 0) > 0).toList();
    DropdownButtonFormField<String> person(String label, String value, String exclude, ValueChanged<String> onChanged) =>
        DropdownButtonFormField<String>(
          key: ValueKey('$label$value'),
          initialValue: ledger.flatmateById(value) == null ? null : value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [
            for (final f in ledger.flatmates)
              if (f.id != exclude) DropdownMenuItem(value: f.id, child: Text(f.name, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => v == null ? null : onChanged(v),
        );
    return card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      person('Outgoing', p.outgoingId, p.incomingId, (v) => _set(p, out: v)),
      const SizedBox(height: 12),
      person('Incoming', p.incomingId, p.outgoingId, (v) => _set(p, inc: v)),
      DatePickField(label: 'Handover date', value: p.date, onChanged: (d) => d == null ? null : _set(p, date: d)),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Outgoing prepaid this month'),
        subtitle: const Text('Incoming reimburses their days of rent and utilities'),
        value: p.outgoingPrepaidMonth,
        onChanged: (v) => _set(p, prepaid: v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Incoming buys the deposit stake'),
        value: p.incomingBuysDeposit,
        onChanged: (v) => _set(p, deposit: v),
      ),
      for (final a in outAssets) ...[
        Text('${a.name}: incoming buys ${((p.buyOutFractions[a.id] ?? 1) * 100).round()}%'),
        Slider(
          value: p.buyOutFractions[a.id] ?? 1,
          divisions: 4,
          label: '${((p.buyOutFractions[a.id] ?? 1) * 100).round()}%',
          onChanged: (v) => _set(p, fr: {...p.buyOutFractions, a.id: v}),
        ),
      ],
      const Divider(),
      if (r == null)
        Callout.warning('Cannot settle this plan - the handover date must be on or after the outgoing move-in.')
      else
        _HandoverSummary(ledger: ledger, result: r),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(
          onPressed: () => AppScope.of(context).nav.go(AppTab.exit, subTab: 2),
          icon: const Icon(Icons.picture_as_pdf_outlined),
          label: const Text('Settlement PDF in Exit > Handover'),
        ),
        TextButton(onPressed: () => ledger.setHandoverPlan(null), child: const Text('Clear plan')),
      ]),
    ]));
  }
}

class _HandoverSummary extends StatelessWidget {
  const _HandoverSummary({required this.ledger, required this.result});
  final LedgerController ledger;
  final HandoverResult result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final share = AppScope.of(context).services.share;
    final msg = ledger.settlementWhatsApp;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${formatDate(r.handoverDate)}: ${ledger.firstNameOf(r.outgoingId)} ${r.outgoingDays} days, '
          '${ledger.firstNameOf(r.incomingId)} ${r.incomingDays} days of ${r.daysInMonth}'),
      for (final l in r.lines) KeyValueRow(l.label, formatInr(l.amount)),
      KeyValueRow('${ledger.firstNameOf(r.incomingId)} pays ${ledger.firstNameOf(r.outgoingId)}',
          formatInr(r.netIncomingPaysOutgoing),
          emphasize: true),
      if (msg != null)
        Wrap(spacing: 8, children: [
          TextButton.icon(
            onPressed: () => share.openWhatsApp(msg, phoneDigits: ledger.flatmateById(r.outgoingId)?.phone),
            icon: const Icon(Icons.chat_outlined),
            label: const Text('WhatsApp'),
          ),
          TextButton.icon(
            onPressed: () async {
              await share.copy(msg);
              if (context.mounted) showSnack(context, 'Settlement text copied');
            },
            icon: const Icon(Icons.copy_rounded),
            label: const Text('Copy'),
          ),
        ]),
    ]);
  }
}
