// Flatmate roster (add/edit/set me) and the my-balance + settle-up card.
import 'package:flutter/material.dart';

import '../../../core/shared_flat/handover_ledger.dart';
import '../../../state/app_scope.dart';
import '../../../state/ledger_controller.dart';
import '../../../ui/theme.dart';
import '../../../ui/widgets.dart';
import 'money_common.dart';

/// Opens the add/edit flatmate dialog and saves the result.
Future<void> showFlatmateDialog(BuildContext context, LedgerController ledger, {Flatmate? existing}) async {
  final f = await showDialog<Flatmate>(context: context, builder: (_) => _FlatmateDialog(existing: existing));
  if (f != null) await ledger.saveFlatmate(f);
}

/// Everyone sharing the flat, with room weights and stay dates.
class RosterCard extends StatelessWidget {
  const RosterCard({super.key, required this.ledger});
  final LedgerController ledger;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Flatmates',
        subtitle: 'Room weight sets each person\'s share of weighted bills',
        icon: Icons.groups_outlined,
        trailing: IconButton(
          tooltip: 'Add flatmate',
          icon: const Icon(Icons.person_add_alt_1_outlined),
          onPressed: () => showFlatmateDialog(context, ledger),
        ),
        child: Column(children: [for (final f in ledger.flatmates) _FlatmateTile(ledger: ledger, flatmate: f)]),
      );
}

class _FlatmateTile extends StatelessWidget {
  const _FlatmateTile({required this.ledger, required this.flatmate});
  final LedgerController ledger;
  final Flatmate flatmate;

  @override
  Widget build(BuildContext context) {
    final f = flatmate;
    final isMe = ledger.meId == f.id;
    final stay = 'In ${formatDate(f.moveIn)}${f.moveOut == null ? '' : ' · out ${formatDate(f.moveOut!)}'}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: ledger.colorOf(f.id),
        foregroundColor: Colors.white,
        child: Text(f.name.isEmpty ? '?' : f.name[0].toUpperCase()),
      ),
      title: Row(children: [
        Flexible(child: Text(f.name, overflow: TextOverflow.ellipsis)),
        if (isMe) ...[const SizedBox(width: 6), const SeverityChip(TrafficLight.green, text: 'Me')],
      ]),
      subtitle: Text('${f.roomLabel.isEmpty ? 'Room' : f.roomLabel} · weight ${formatPct(f.roomWeight)}\n$stay'),
      isThreeLine: true,
      trailing: PopupMenuButton<String>(
        tooltip: 'Actions for ${f.name}',
        onSelected: (v) async {
          switch (v) {
            case 'edit':
              await showFlatmateDialog(context, ledger, existing: f);
            case 'me':
              await ledger.setMe(f.id);
            case 'remove':
              if (await confirmRemove(context, f.name)) await ledger.removeFlatmate(f.id);
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: Text('Edit')),
          if (!isMe) const PopupMenuItem(value: 'me', child: Text('This is me')),
          const PopupMenuItem(value: 'remove', child: Text('Remove')),
        ],
      ),
    );
  }
}

class _FlatmateDialog extends StatefulWidget {
  const _FlatmateDialog({this.existing});
  final Flatmate? existing;

  @override
  State<_FlatmateDialog> createState() => _FlatmateDialogState();
}

class _FlatmateDialogState extends State<_FlatmateDialog> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _room = TextEditingController(text: widget.existing?.roomLabel);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late double _weight = widget.existing?.roomWeight ?? 1.0;
  late DateTime? _moveIn = widget.existing?.moveIn ?? DateTime.now();
  late DateTime? _moveOut = widget.existing?.moveOut;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _room.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _save() {
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter a name.');
    final phone = _phone.text.replaceAll(RegExp(r'\D'), '');
    try {
      Navigator.pop(
        context,
        Flatmate(
          id: widget.existing?.id ?? newId('fm'),
          name: _name.text.trim(),
          roomLabel: _room.text.trim(),
          roomWeight: _weight,
          moveIn: _moveIn ?? DateTime.now(),
          moveOut: _moveOut,
          phone: phone.isEmpty ? null : phone,
        ),
      );
    } on ArgumentError catch (e) {
      setState(() => _error = '${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) => FormDialog(
        title: widget.existing == null ? 'Add flatmate' : 'Edit flatmate',
        onSave: _save,
        error: _error,
        children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
          TextField(controller: _room, decoration: const InputDecoration(labelText: 'Room (e.g. Master bedroom)')),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'WhatsApp number (with country code)'),
          ),
          Text('Room weight: ${formatPct(_weight)}'),
          Slider(
            value: _weight,
            min: 0.5,
            max: 3,
            divisions: 10,
            label: formatPct(_weight),
            onChanged: (v) => setState(() => _weight = v),
          ),
          DatePickField(label: 'Move-in', value: _moveIn, onChanged: (d) => setState(() => _moveIn = d)),
          DatePickField(
            label: 'Move-out',
            value: _moveOut,
            optional: true,
            onChanged: (d) => setState(() => _moveOut = d),
          ),
        ],
      );
}

/// My balance banner plus the minimum set of transfers to settle everyone.
class BalanceCard extends StatelessWidget {
  const BalanceCard({super.key, required this.ledger});
  final LedgerController ledger;

  String _reminder(List<Transfer> ts) => [
        'Flat settle-up (RentShield):',
        for (final t in ts) '- ${ledger.nameOf(t.fromId)} pays ${ledger.nameOf(t.toId)} ${formatInr(t.amount)}',
      ].join('\n');

  @override
  Widget build(BuildContext context) {
    final share = AppScope.of(context).services.share;
    final transfers = ledger.settleUpTransfers;
    final b = ledger.myBalance;
    final (color, title) = ledger.me == null
        ? (Theme.of(context).colorScheme.primary, 'Choose which flatmate is you')
        : b.abs() < 1
            ? (RiskColors.green, 'You are all settled')
            : b > 0
                ? (RiskColors.green, 'Flatmates owe you ${formatInr(b)}')
                : (RiskColors.red, 'You owe flatmates ${formatInr(-b)}');
    return SectionCard(
      title: 'My balance',
      subtitle: ledger.me == null ? null : 'As ${ledger.me!.name}',
      icon: Icons.account_balance_wallet_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Callout(
          color: color,
          icon: Icons.savings_outlined,
          child: Text(title, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
        ),
        const SizedBox(height: 8),
        if (transfers.isEmpty)
          const Text('No transfers needed.')
        else ...[
          Text('Settle up in ${transfers.length} transfer${transfers.length == 1 ? '' : 's'}',
              style: Theme.of(context).textTheme.titleSmall),
          for (final t in transfers)
            Row(children: [
              Expanded(
                child: Text('${ledger.firstNameOf(t.fromId)} → ${ledger.firstNameOf(t.toId)}',
                    overflow: TextOverflow.ellipsis),
              ),
              Text(formatInr(t.amount), style: const TextStyle(fontWeight: FontWeight.w600)),
              IconButton(
                tooltip: 'WhatsApp reminder to ${ledger.firstNameOf(t.fromId)}',
                icon: const Icon(Icons.chat_outlined),
                onPressed: () => share.openWhatsApp(
                  'Hi ${ledger.firstNameOf(t.fromId)}, as per our flat ledger please pay '
                  '${formatInr(t.amount)} to ${ledger.firstNameOf(t.toId)}. Thanks!',
                  phoneDigits: ledger.flatmateById(t.fromId)?.phone,
                ),
              ),
            ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.tonalIcon(
              onPressed: () => share.openWhatsApp(_reminder(transfers)),
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Share on WhatsApp'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                await share.copy(_reminder(transfers));
                if (context.mounted) showSnack(context, 'Settle-up text copied');
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copy'),
            ),
          ]),
        ],
      ]),
    );
  }
}
