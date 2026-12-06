// Shared, responsive UI building blocks used by every feature screen.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/common/disclaimer.dart';
import '../services/entitlement_service.dart';
import '../state/app_scope.dart';
import 'theme.dart';

final _inrFmt = NumberFormat.decimalPattern('en_IN');

/// "₹1,23,457" (rounded to the rupee). UI only - PDFs use pdf_kit.inr().
String formatInr(num v) => '₹${_inrFmt.format(v.round())}';

final _dateFmt = DateFormat('d MMM yyyy');
String formatDate(DateTime d) => _dateFmt.format(d);

enum TrafficLight { red, amber, green }

extension TrafficLightX on TrafficLight {
  Color get color => switch (this) {
        TrafficLight.red => RiskColors.red,
        TrafficLight.amber => RiskColors.amber,
        TrafficLight.green => RiskColors.green,
      };
  String get label => switch (this) {
        TrafficLight.red => 'High risk',
        TrafficLight.amber => 'Check',
        TrafficLight.green => 'OK',
      };
  IconData get icon => switch (this) {
        TrafficLight.red => Icons.error_rounded,
        TrafficLight.amber => Icons.warning_amber_rounded,
        TrafficLight.green => Icons.check_circle_rounded,
      };
}

/// Compact Red/Amber/Green badge.
class SeverityChip extends StatelessWidget {
  const SeverityChip(this.level, {super.key, this.text});
  final TrafficLight level;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final c = level.color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: c.withValues(alpha: 0.6)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(level.icon, size: 14, color: c),
        const SizedBox(width: 4),
        Flexible(
          child: Text(text ?? level.label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 12)),
        ),
      ]),
    );
  }
}

/// Card with a title row; the standard container for every section.
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, this.subtitle, this.icon, this.trailing, required this.child});
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (icon != null) ...[Icon(icon, color: t.colorScheme.primary), const SizedBox(width: 10)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (subtitle != null)
                  Text(subtitle!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ]),
            ),
            ?trailing,
          ]),
          const SizedBox(height: 12),
          child,
        ]),
      ),
    );
  }
}

/// Label/value row that wraps instead of overflowing on narrow screens.
class KeyValueRow extends StatelessWidget {
  const KeyValueRow(this.label, this.value, {super.key, this.emphasize = false});
  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: Text(label, style: t.bodyMedium)),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: Text(value,
              textAlign: TextAlign.end,
              style: emphasize ? t.titleSmall?.copyWith(fontWeight: FontWeight.w700) : t.bodyMedium),
        ),
      ]),
    );
  }
}

/// Small stat block for dashboards / summaries.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.icon, this.color});
  final String label;
  final String value;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (color ?? t.colorScheme.primary).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) Icon(icon, size: 18, color: color ?? t.colorScheme.primary),
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
      ]),
    );
  }
}

/// Centers content with a max width and responsive padding; scrolls vertically.
class ResponsiveScroll extends StatelessWidget {
  const ResponsiveScroll({super.key, required this.children, this.maxWidth = 1100, this.spacing = 16});
  final List<Widget> children;
  final double maxWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final pad = w < 600 ? 12.0 : 24.0;
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: pad, vertical: pad),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: spacing),
                children[i],
              ],
            ]),
          ),
        ),
      ],
    );
  }
}

/// Lays children in a responsive grid: 1 column on phones, up to [maxColumns] on desktop.
class ResponsiveGrid extends StatelessWidget {
  const ResponsiveGrid({super.key, required this.children, this.minTileWidth = 320, this.maxColumns = 3, this.spacing = 16});
  final List<Widget> children;
  final double minTileWidth;
  final int maxColumns;
  final double spacing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / minTileWidth).floor().clamp(1, maxColumns);
        final w = (c.maxWidth - spacing * (cols - 1)) / cols;
        return Wrap(spacing: spacing, runSpacing: spacing, children: [
          for (final child in children) SizedBox(width: w, child: child),
        ]);
      });
}

class DisclaimerNote extends StatelessWidget {
  const DisclaimerNote({super.key, this.short = true});
  final bool short;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.gavel_rounded, size: 18, color: t.colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(short ? kLegalDisclaimerShort : kLegalDisclaimer, style: t.textTheme.bodySmall)),
      ]),
    );
  }
}

class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.icon, required this.title, required this.message, this.action});
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      child: Column(children: [
        Icon(icon, size: 40, color: t.colorScheme.primary.withValues(alpha: 0.7)),
        const SizedBox(height: 8),
        Text(title, style: t.textTheme.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(message, style: t.textTheme.bodySmall, textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 12), action!],
      ]),
    );
  }
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Button running an async action with a spinner; errors become a SnackBar.
class AsyncActionButton extends StatefulWidget {
  const AsyncActionButton({super.key, required this.label, required this.icon, required this.onPressed, this.tonal = false});
  final String label;
  final IconData icon;
  final Future<void> Function() onPressed;
  final bool tonal;

  @override
  State<AsyncActionButton> createState() => _AsyncActionButtonState();
}

class _AsyncActionButtonState extends State<AsyncActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed();
    } catch (e) {
      if (mounted) showSnack(context, 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = _busy
        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : Icon(widget.icon);
    final label = Text(widget.label, overflow: TextOverflow.ellipsis);
    return widget.tonal
        ? FilledButton.tonalIcon(onPressed: _busy ? null : _run, icon: icon, label: label)
        : FilledButton.icon(onPressed: _busy ? null : _run, icon: icon, label: label);
  }
}

/// Wraps a premium action: shows [child] when entitled, else an unlock card.
class FeatureGate extends StatelessWidget {
  const FeatureGate({super.key, required this.feature, required this.child});
  final Feature feature;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.services.entitlements,
      builder: (context, _) {
        if (app.services.entitlements.can(feature, leaseKey: app.tenancy.leaseKey)) return child;
        final plan = kPlans.firstWhere((p) => p.features.contains(feature));
        final t = Theme.of(context);
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: t.colorScheme.primary.withValues(alpha: 0.4)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Icon(Icons.lock_outline_rounded, color: t.colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Included in ${plan.title} (${plan.price}). Manage plans in Settings.',
                  style: t.textTheme.bodySmall),
            ),
          ]),
        );
      },
    );
  }
}
