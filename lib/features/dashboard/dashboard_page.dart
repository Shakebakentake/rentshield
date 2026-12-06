// Home tab: lifecycle stage, lease summary, critical alerts and quick actions.
import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../state/feature_controller.dart';
import '../../state/shell_navigation.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Home dashboard (tab body, no Scaffold). Rebuilds on any controller change.
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.listenable,
      builder: (context, _) {
        final t = app.tenancy;
        final fresh = t.lease == null && t.prefill == null && app.hunt.flats.isEmpty;
        return ResponsiveScroll(children: [
          if (fresh) _WelcomeHero(app: app),
          ResponsiveGrid(minTileWidth: 440, maxColumns: 2, children: [
            _StageCard(app: app),
            if (t.lease != null) _LeaseSummary(app: app),
          ]),
          _AlertsCard(app: app),
          _QuickActions(app: app),
        ]);
      },
    );
  }
}

class _WelcomeHero extends StatelessWidget {
  const _WelcomeHero({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    return Card(
      color: c.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.shield_rounded, size: 36, color: c.onPrimaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text('Welcome to RentShield',
                  style: t.textTheme.headlineSmall?.copyWith(color: c.onPrimaryContainer, fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 12),
          Text(
            'Protect yourself at every step of renting: hunt, sign, live and exit. '
            'Everything stays on this device - no login, no cloud, no tracking.',
            style: t.textTheme.bodyMedium?.copyWith(color: c.onPrimaryContainer),
          ),
          const SizedBox(height: 16),
          Wrap(spacing: 12, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: () => app.nav.go(AppTab.hunt, subTab: 0),
              icon: const Icon(Icons.travel_explore_rounded),
              label: const Text('Start hunting'),
            ),
            AsyncActionButton(
              tonal: true,
              label: 'Load Demo Metro Tenancy',
              icon: Icons.auto_awesome_rounded,
              onPressed: app.loadDemo,
            ),
          ]),
        ]),
      ),
    );
  }
}

const _stageIcons = {
  LifecycleStage.hunt: Icons.travel_explore_rounded,
  LifecycleStage.sign: Icons.draw_rounded,
  LifecycleStage.live: Icons.home_work_rounded,
  LifecycleStage.exit: Icons.logout_rounded,
};

const _stageTodo = {
  LifecycleStage.hunt: 'Audit shortlisted flats and compare them before paying any token.',
  LifecycleStage.sign: 'Verify the owner and scan the agreement for traps before you sign or pay.',
  LifecycleStage.live: 'Record Day-1 condition, log repairs and keep rent & TDS on schedule.',
  LifecycleStage.exit: 'Compare move-out photos with Day-1 and claim your deposit refund on time.',
};

class _StageCard extends StatelessWidget {
  const _StageCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final stage = app.tenancy.stage;
    final t = Theme.of(context);
    return SectionCard(
      title: 'Current stage: ${stage.label}',
      subtitle: 'Step ${stage.index + 1} of ${LifecycleStage.values.length}',
      icon: Icons.route_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _StageStepper(current: stage),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: app.tenancy.stageProgress, borderRadius: BorderRadius.circular(4)),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.lightbulb_outline_rounded, size: 18, color: t.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(_stageTodo[stage]!, style: t.textTheme.bodyMedium)),
        ]),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => app.nav.goStage(stage),
            icon: const Icon(Icons.arrow_forward_rounded),
            label: Text('Open ${stage.label}'),
          ),
        ),
        const Divider(),
        Text('Lifecycle switcher', style: t.textTheme.labelLarge),
        const SizedBox(height: 8),
        _StageSwitcher(app: app),
      ]),
    );
  }
}

/// Hunt -> Sign -> Live -> Exit with done / current / upcoming styling.
class _StageStepper extends StatelessWidget {
  const _StageStepper({required this.current});
  final LifecycleStage current;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Row(children: [
      for (final s in LifecycleStage.values) ...[
        if (s.index > 0)
          Expanded(child: Divider(thickness: 2, color: s.index <= current.index ? c.primary : c.outlineVariant)),
        _Step(stage: s, done: s.index < current.index, active: s == current),
      ],
    ]);
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.stage, required this.done, required this.active});
  final LifecycleStage stage;
  final bool done;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final filled = done || active;
    return Semantics(
      label: '${stage.label} ${active ? '(current)' : done ? '(done)' : ''}',
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(
          radius: active ? 18 : 15,
          backgroundColor: filled ? c.primary : c.surfaceContainerHighest,
          child: Icon(done ? Icons.check_rounded : _stageIcons[stage],
              size: active ? 20 : 16, color: filled ? c.onPrimary : c.onSurfaceVariant),
        ),
        const SizedBox(height: 4),
        Text(stage.label,
            style: t.textTheme.labelMedium?.copyWith(
              fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              color: active ? c.primary : c.onSurfaceVariant,
            )),
      ]),
    );
  }
}

class _StageSwitcher extends StatelessWidget {
  const _StageSwitcher({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final withIcons = c.maxWidth >= 420;
        return SegmentedButton<LifecycleStage>(
          showSelectedIcon: false,
          segments: [
            for (final s in LifecycleStage.values)
              ButtonSegment(
                value: s,
                label: Text(s.label, overflow: TextOverflow.ellipsis),
                icon: withIcons ? Icon(_stageIcons[s]) : null,
                tooltip: 'Switch to ${s.label} stage',
              ),
          ],
          selected: {app.tenancy.stage},
          onSelectionChanged: (s) => app.tenancy.setStage(s.first),
        );
      });
}

class _LeaseSummary extends StatelessWidget {
  const _LeaseSummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final l = app.tenancy.lease!;
    final days = l.endDate.difference(DateTime.now()).inDays;
    return SectionCard(
      title: 'Active lease',
      subtitle: l.flatLabel,
      icon: Icons.apartment_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ResponsiveGrid(minTileWidth: 120, maxColumns: 3, spacing: 8, children: [
          StatTile(label: 'Monthly rent', value: formatInr(l.monthlyRent), icon: Icons.payments_outlined),
          StatTile(label: 'Deposit', value: formatInr(l.securityDeposit), icon: Icons.savings_outlined),
          StatTile(
            label: days >= 0 ? 'Days to lease end' : 'Days since lease end',
            value: '${days.abs()}',
            icon: Icons.event_outlined,
            color: days <= 60 ? RiskColors.amber : null,
          ),
        ]),
        const SizedBox(height: 8),
        KeyValueRow('Lease ends', formatDate(l.endDate)),
        KeyValueRow('Landlord', l.landlordName),
      ]),
    );
  }
}

class _AlertsCard extends StatelessWidget {
  const _AlertsCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final alerts = app.alerts();
    return SectionCard(
      title: 'Upcoming critical alerts',
      subtitle: alerts.isEmpty ? null : '${alerts.length} need attention',
      icon: Icons.notifications_active_outlined,
      child: alerts.isEmpty
          ? const EmptyHint(
              icon: Icons.verified_user_outlined,
              title: 'All clear',
              message: 'No deadlines, renewals or pending tasks right now.',
            )
          : Column(children: [
              for (var i = 0; i < alerts.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _AlertTile(alert: alerts[i], onTap: () => app.nav.goStage(alerts[i].stage, subTab: alerts[i].subTab)),
              ],
            ]),
    );
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile({required this.alert, required this.onTap});
  final AppAlert alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final (color, icon) = switch (alert.severity) {
      AlertSeverity.critical => (RiskColors.red, Icons.error_rounded),
      AlertSeverity.warning => (RiskColors.amber, Icons.warning_amber_rounded),
      AlertSeverity.info => (t.colorScheme.primary, Icons.info_outline_rounded),
    };
    final due = alert.dueDate;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(icon, color: color),
      title: Text(alert.title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(alert.detail),
        if (due != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('Due ${formatDate(due)} · ${alert.stage.label}',
                style: t.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
          ),
      ]),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

class _Action {
  const _Action(this.label, this.icon, this.tab, this.subTab);
  final String label;
  final IconData icon;
  final AppTab tab;
  final int subTab;
}

const _actions = [
  _Action('Audit a flat', Icons.fact_check_outlined, AppTab.hunt, 0),
  _Action('Compare flats', Icons.compare_arrows_rounded, AppTab.hunt, 1),
  _Action('KYC pack', Icons.badge_outlined, AppTab.hunt, 2),
  _Action('Pre-token check', Icons.verified_outlined, AppTab.sign, 0),
  _Action('Scan agreement', Icons.document_scanner_outlined, AppTab.sign, 1),
  _Action('Day-1 inspection', Icons.photo_camera_outlined, AppTab.live, 0),
  _Action('Log repair', Icons.build_outlined, AppTab.live, 1),
  _Action('Split bills', Icons.groups_outlined, AppTab.live, 2),
  _Action('Rent & TDS', Icons.receipt_long_outlined, AppTab.live, 3),
  _Action('Deposit refund', Icons.currency_rupee_rounded, AppTab.exit, 1),
  _Action('Flatmate handover', Icons.swap_horiz_rounded, AppTab.exit, 2),
];

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Quick actions',
        icon: Icons.bolt_rounded,
        child: ResponsiveGrid(minTileWidth: 150, maxColumns: 5, spacing: 8, children: [
          for (final a in _actions) _ActionTile(action: a, onTap: () => app.nav.go(a.tab, subTab: a.subTab)),
        ]),
      );
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.action, required this.onTap});
  final _Action action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Material(
      color: c.secondaryContainer.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Icon(action.icon, size: 20, color: c.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(child: Text(action.label, maxLines: 2, overflow: TextOverflow.ellipsis)),
          ]),
        ),
      ),
    );
  }
}
