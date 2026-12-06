// Hunt > Compare: the Flat Comparison Matrix, cheapest true monthly cost first,
// with scores, flags and the hand-off to the Sign stage.
import 'package:flutter/material.dart';

import '../../core/hunt/flat_scorer.dart';
import '../../state/app_scope.dart';
import '../../state/shell_navigation.dart';
import '../../ui/widgets.dart';
import 'hunt_widgets.dart';

/// Side-by-side comparison of every shortlisted flat.
class CompareSection extends StatelessWidget {
  const CompareSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.hunt, app.tenancy]),
      builder: (context, _) {
        final ranking = app.hunt.ranking;
        if (ranking.flats.isEmpty) {
          return ResponsiveScroll(children: [
            SectionCard(
              title: 'Flat Comparison Matrix',
              icon: Icons.compare_arrows_rounded,
              child: EmptyHint(
                icon: Icons.table_chart_outlined,
                title: 'No flats to compare yet',
                message: 'Audit the flats you visit and they line up here by true monthly cost - rent plus '
                    'maintenance, brokerage, the deposit\'s lost interest and your commute.',
                action: FilledButton.icon(
                  onPressed: () => app.nav.go(AppTab.hunt, subTab: 0),
                  icon: const Icon(Icons.travel_explore_rounded),
                  label: const Text('Audit a flat'),
                ),
              ),
            ),
          ]);
        }
        return ResponsiveScroll(children: [
          const _BudgetCard(),
          ResponsiveGrid(minTileWidth: 320, maxColumns: 3, children: [
            for (final (i, r) in ranking.flats.indexed)
              _FlatCompareCard(
                ranked: r,
                rank: i + 1,
                best: r.candidate.id == ranking.bestValueId,
                selected: app.tenancy.prefill?.flatId == r.candidate.id,
              ),
          ]),
        ]);
      },
    );
  }
}

class _BudgetCard extends StatefulWidget {
  const _BudgetCard();

  @override
  State<_BudgetCard> createState() => _BudgetCardState();
}

class _BudgetCardState extends State<_BudgetCard> {
  late final _budget = TextEditingController(text: AppScope.of(context).hunt.budget?.toStringAsFixed(0) ?? '');

  @override
  void dispose() {
    _budget.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    await AppScope.of(context).hunt.setBudget(parseAmount(_budget.text));
    if (mounted) showSnack(context, _budget.text.trim().isEmpty ? 'Budget cleared' : 'Budget updated');
  }

  @override
  Widget build(BuildContext context) {
    final w = AppScope.of(context).hunt.weights;
    final t = Theme.of(context).textTheme;
    String pct(double v) => v.toStringAsFixed(0);
    return SectionCard(
      title: 'Budget & scoring',
      subtitle: 'Sorted by true monthly cost, cheapest first',
      icon: Icons.tune_rounded,
      child: ResponsiveGrid(minTileWidth: 320, maxColumns: 2, children: [
        TextField(
          controller: _budget,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Monthly all-in budget',
            prefixText: '₹ ',
            helperText: 'Leave empty to score cost relative to your shortlist',
            suffixIcon: IconButton(tooltip: 'Apply budget', icon: const Icon(Icons.check_rounded), onPressed: _apply),
          ),
          onSubmitted: (_) => _apply(),
        ),
        Text(
          'Score weights: inspection ${pct(w.inspection)} · cost ${pct(w.cost)} · noise ${pct(w.noise)} · '
          'network ${pct(w.network)} · sunlight ${pct(w.sunlight)}. Unmeasured items are left out and the rest '
          're-weighted. With a budget, cost scores 100 at ≤80% of it and 0 at ≥130%.',
          style: t.bodySmall,
        ),
      ]),
    );
  }
}

class _FlatCompareCard extends StatelessWidget {
  const _FlatCompareCard({required this.ranked, required this.rank, required this.best, required this.selected});
  final RankedFlat ranked;
  final int rank;
  final bool best;
  final bool selected;

  Future<void> _select(BuildContext context) async {
    final app = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final f = ranked.candidate;
    await app.hunt.selectForSign(f.id);
    // A draft for a different flat (e.g. the previous lease) would be stale.
    if (app.sign.draft.flatLabel != f.label) await app.sign.resetDraft();
    app.nav.go(AppTab.sign);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${f.label} moved to the Sign stage. Start with the Pre-Token Check.')));
  }

  @override
  Widget build(BuildContext context) {
    final f = ranked.candidate;
    final s = ranked.score;
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            Chip(label: Text('#$rank by cost'), visualDensity: VisualDensity.compact),
            if (best) const SeverityChip(TrafficLight.green, text: 'Best value'),
            if (selected) const SeverityChip(TrafficLight.amber, text: 'Selected for Sign'),
          ]),
          const SizedBox(height: 8),
          Text(f.label, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (f.address.isNotEmpty) Text(f.address, style: t.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: StatTile(label: 'True monthly cost', value: formatInr(s.trueCost.total))),
            const SizedBox(width: 8),
            Expanded(child: StatTile(label: 'Score / 100', value: '${s.total}', color: scoreColor(s.total))),
          ]),
          const SizedBox(height: 12),
          TrueCostBreakdown(cost: s.trueCost, inputs: f.costInputs),
          const SizedBox(height: 12),
          SubScoreBars(score: s),
          const SizedBox(height: 12),
          FlagList(flags: s.flags),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: ValueKey('select_${f.id}'),
            onPressed: () => _select(context),
            icon: const Icon(Icons.draw_outlined),
            label: const Text('Select & Move to Sign Stage', overflow: TextOverflow.ellipsis),
          ),
        ]),
      ),
    );
  }
}
