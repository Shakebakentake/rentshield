// Small pieces shared by the Hunt sections: score bars, flag list, cost breakdown,
// a one-field text prompt and a safe "patch the latest copy of a flat" helper.
import 'package:flutter/material.dart';

import '../../core/hunt/flat_scorer.dart';
import '../../state/hunt_controller.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Edits the controller's CURRENT copy of a flat, so a slow sensor reading never
/// overwrites changes made while it was running.
extension HuntFlatPatch on HuntController {
  Future<void> patchFlat(String id, FlatCandidate Function(FlatCandidate f) edit) async {
    final f = flatById(id);
    if (f != null) await saveFlat(edit(f));
  }
}

/// Green >= 70, amber >= 45, red below.
Color scoreColor(num score) => score >= 70
    ? RiskColors.green
    : score >= 45
        ? RiskColors.amber
        : RiskColors.red;

/// Parses "52,000" / "52000.5"; null when empty or not a number.
double? parseAmount(String text) => double.tryParse(text.replaceAll(',', '').trim());

/// One bar per sub-score (0-100); "Not measured" when the sub-score is null.
class SubScoreBars extends StatelessWidget {
  const SubScoreBars({super.key, required this.score});
  final FlatScore score;

  @override
  Widget build(BuildContext context) {
    final rows = [
      ('Inspection', score.inspection),
      ('Cost', score.cost),
      ('Noise', score.noise),
      ('Network', score.network),
      ('Sunlight', score.sunlight),
    ];
    final t = Theme.of(context).textTheme;
    return Column(children: [
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 82, child: Text(label, style: t.bodySmall)),
            Expanded(
              child: value == null
                  ? Text('Not measured', style: t.bodySmall?.copyWith(fontStyle: FontStyle.italic))
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: value / 100,
                        minHeight: 8,
                        color: scoreColor(value),
                        semanticsLabel: '$label score',
                        semanticsValue: '${value.round()}',
                      ),
                    ),
            ),
            SizedBox(
              width: 36,
              child: Text(value == null ? '' : '${value.round()}', textAlign: TextAlign.end, style: t.bodySmall),
            ),
          ]),
        ),
    ]);
  }
}

/// Warning lines from [FlatScore.flags]; a green "no red flags" line when empty.
class FlagList extends StatelessWidget {
  const FlagList({super.key, required this.flags});
  final List<String> flags;

  @override
  Widget build(BuildContext context) {
    if (flags.isEmpty) return const SeverityChip(TrafficLight.green, text: 'No red flags found');
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final f in flags)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.warning_amber_rounded, size: 16, color: RiskColors.amber),
            const SizedBox(width: 6),
            Expanded(child: Text(f, style: t.bodySmall)),
          ]),
        ),
    ]);
  }
}

/// True monthly cost broken into its parts, plus move-in cash.
class TrueCostBreakdown extends StatelessWidget {
  const TrueCostBreakdown({super.key, required this.cost, required this.inputs});
  final TrueMonthlyCost cost;
  final CostInputs inputs;

  @override
  Widget build(BuildContext context) => Column(children: [
        KeyValueRow('Rent', formatInr(cost.rent)),
        KeyValueRow('Maintenance', formatInr(cost.maintenance)),
        KeyValueRow('Brokerage (÷ ${inputs.leaseMonths} months)', formatInr(cost.brokerageAmortized)),
        KeyValueRow('Deposit opportunity cost (${inputs.annualYieldPct.toStringAsFixed(0)}%/yr)',
            formatInr(cost.depositOpportunityCost)),
        KeyValueRow('Commute', formatInr(cost.commute)),
        const Divider(height: 12),
        KeyValueRow('True monthly cost', formatInr(cost.total), emphasize: true),
        KeyValueRow('Upfront cash on move-in', formatInr(cost.upfrontCash)),
      ]);
}

/// Asks for one line of text; null when cancelled.
Future<String?> promptText(BuildContext context, {required String title, required String label, String initial = ''}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextPromptDialog(title: title, label: label, initial: initial),
    );

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({required this.title, required this.label, required this.initial});
  final String title;
  final String label;
  final String initial;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _c,
          autofocus: true,
          decoration: InputDecoration(labelText: widget.label),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _c.text.trim()), child: const Text('Save')),
        ],
      );
}
