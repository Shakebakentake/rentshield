// Small helpers shared by the Flatmates and Rent & TDS sections.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/shared_flat/handover_ledger.dart';
import '../../../state/ledger_controller.dart';
import '../../../ui/theme.dart';
import '../../../ui/widgets.dart';

/// Unique-enough id for user-created records on one device.
String newId(String prefix) => '${prefix}_${DateTime.now().microsecondsSinceEpoch}';

/// Parses "52,000" / "52000.5"; null when not a number.
double? parseAmount(String s) => double.tryParse(s.replaceAll(',', '').trim());

final _monthFmt = DateFormat('MMM yyyy');
String formatMonth(DateTime d) => _monthFmt.format(d);

/// "31.2" / "2" - percentage without trailing zeros.
String formatPct(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

/// Stable colours for flatmates in bars and legends.
const kFlatmateColors = [
  Color(0xFF1B5E52),
  Color(0xFF5C6BC0),
  Color(0xFFEF8F00),
  Color(0xFFAD1457),
  Color(0xFF00838F),
  Color(0xFF6D4C41),
];

/// Display names for ledger ids (including the landlord pseudo-id).
extension LedgerNames on LedgerController {
  String nameOf(String? id) {
    if (id == null) return 'Everyone';
    if (id == DepositChain.landlordId) return 'Landlord';
    return flatmateById(id)?.name ?? id;
  }

  String firstNameOf(String? id) => nameOf(id).split(' ').first;

  Color colorOf(String id) {
    final i = flatmates.indexWhere((f) => f.id == id);
    return i < 0 ? Colors.grey : kFlatmateColors[i % kFlatmateColors.length];
  }
}

/// Tappable date row; [optional] adds a clear button.
class DatePickField extends StatelessWidget {
  const DatePickField({super.key, required this.label, required this.value, required this.onChanged, this.optional = false});
  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final bool optional;

  Future<void> _pick(BuildContext context) async {
    final d = await showDatePicker(
      context: context,
      initialDate: value ?? DateTime.now(),
      firstDate: DateTime(2015),
      lastDate: DateTime(2035, 12, 31),
      helpText: label,
    );
    if (d != null) onChanged(d);
  }

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: const Icon(Icons.event_outlined),
        title: Text(label),
        subtitle: Text(value == null ? 'Not set' : formatDate(value!)),
        trailing: optional && value != null
            ? IconButton(tooltip: 'Clear $label', icon: const Icon(Icons.clear), onPressed: () => onChanged(null))
            : null,
        onTap: () => _pick(context),
      );
}

/// Coloured callout used for warnings and critical alerts.
class Callout extends StatelessWidget {
  const Callout({super.key, required this.color, required this.icon, required this.child});
  final Color color;
  final IconData icon;
  final Widget child;

  /// Amber warning line.
  factory Callout.warning(String text, {Key? key}) =>
      Callout(key: key, color: RiskColors.amber, icon: Icons.warning_amber_rounded, child: Text(text));

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: child),
        ]),
      );
}

/// Confirm dialog for removals; true when confirmed.
Future<bool> confirmRemove(BuildContext context, String what) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove $what?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
        ],
      ),
    ) ??
    false;

/// Standard dialog scaffold: scrollable body, Cancel/Save actions, width-capped.
class FormDialog extends StatelessWidget {
  const FormDialog({super.key, required this.title, required this.children, required this.onSave, this.error});
  final String title;
  final List<Widget> children;
  final VoidCallback onSave;
  final String? error;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: onSave, child: const Text('Save')),
        ],
      );
}
