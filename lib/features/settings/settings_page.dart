// Settings (pushed route): demo data, theme, state preset, plans, privacy and erase.
import 'package:flutter/material.dart';

import '../../services/entitlement_service.dart';
import '../../state/app_scope.dart';
import '../../state/app_state.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// App settings with its own Scaffold; opened from the shell's settings button.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([app.listenable, app.themeMode]),
        builder: (context, _) => ResponsiveScroll(maxWidth: 900, children: [
          _DemoCard(app: app),
          _AppearanceCard(app: app),
          _PlansCard(app: app),
          _PrivacyCard(app: app),
          const DisclaimerNote(short: false),
          const _AboutCard(),
        ]),
      ),
    );
  }
}

class _DemoCard extends StatelessWidget {
  const _DemoCard({required this.app});
  final AppState app;

  Future<void> _load(BuildContext context) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await app.loadDemo();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Demo Metro Tenancy loaded. Developer unlock is on.')));
    navigator.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Try the demo',
        icon: Icons.auto_awesome_rounded,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text(
            'Fills every stage with a realistic Thane 2BHK tenancy (flats, agreement, Day-1 photos, '
            'flatmates, rent & TDS, move-out) so you can try each flow in seconds. It also turns on the '
            'developer unlock so premium exports can be tested. It replaces any data you entered.',
          ),
          const SizedBox(height: 12),
          AsyncActionButton(
            label: 'Load Demo Metro Tenancy',
            icon: Icons.play_circle_outline_rounded,
            onPressed: () => _load(context),
          ),
        ]),
      );
}

class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final rules = app.services.rules.rules;
    final code = app.tenancy.stateCode;
    return SectionCard(
      title: 'Preferences',
      icon: Icons.tune_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Theme', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
            ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
            ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
          ],
          selected: {app.themeMode.value},
          onSelectionChanged: (s) => app.setThemeMode(s.first),
        ),
        const SizedBox(height: 20),
        DropdownButtonFormField<String>(
          key: ValueKey(code),
          initialValue: rules.any((r) => r.code == code) ? code : null,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Default state rules',
            helperText: app.tenancy.lease == null
                ? 'Used for scans and checks until you activate a lease.'
                : 'Your active lease uses ${app.tenancy.lease!.stateCode} rules.',
          ),
          items: [
            for (final r in rules)
              DropdownMenuItem(value: r.code, child: Text('${r.name} (${r.code})', overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) {
            if (v != null) app.tenancy.setStateCode(v);
          },
        ),
      ]),
    );
  }
}

String _featureLabel(Feature f) => switch (f) {
      Feature.unlimitedFlatCompare => 'Unlimited flat comparison',
      Feature.kycPackPdf => 'KYC pack PDF',
      Feature.amendmentKit => 'Agreement amendment kit',
      Feature.day1ReportPdf => 'Day-1 inspection report PDF',
      Feature.exitDemandKit => 'Deposit demand kit',
      Feature.flatmateSettlementPdf => 'Flatmate settlement PDF',
      Feature.hraReceiptPack => 'HRA receipt pack',
      Feature.tdsFilingAssistant => 'Rent-TDS filing assistant',
    };

class _PlansCard extends StatelessWidget {
  const _PlansCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final ent = app.services.entitlements;
    return SectionCard(
      title: 'Plans',
      subtitle: 'Payments via ${ent.gateway.name}',
      icon: Icons.workspace_premium_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ResponsiveGrid(minTileWidth: 260, maxColumns: 3, spacing: 12, children: [
          for (final p in kPlans) _PlanTile(app: app, plan: p),
        ]),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Developer unlock (testing only)'),
          subtitle: const Text('Unlocks every premium export on this device without payment.'),
          value: ent.devUnlock,
          onChanged: ent.setDevUnlock,
        ),
      ]),
    );
  }
}

class _PlanTile extends StatelessWidget {
  const _PlanTile({required this.app, required this.plan});
  final AppState app;
  final PlanInfo plan;

  Future<void> _buy(BuildContext context) async {
    final ent = app.services.entitlements;
    final r = await ent.purchase(plan.plan, leaseKey: app.tenancy.leaseKey);
    if (context.mounted) showSnack(context, '${ent.gateway.name}: ${r.message}');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final owned = app.services.entitlements.owns(plan.plan);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: t.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(plan.title, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
          if (owned) const SeverityChip(TrafficLight.green, text: 'Owned'),
        ]),
        Text(plan.price, style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.primary)),
        const SizedBox(height: 6),
        Text(plan.blurb, style: t.textTheme.bodySmall),
        for (final f in plan.features)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.check_rounded, size: 16, color: RiskColors.green),
              const SizedBox(width: 6),
              Expanded(child: Text(_featureLabel(f), style: t.textTheme.bodySmall)),
            ]),
          ),
        if (!owned) ...[
          const SizedBox(height: 10),
          FilledButton.tonal(
            onPressed: () => _buy(context),
            child: Text(plan.plan == Plan.tenantShieldPass ? 'Unlock for this lease' : 'Buy'),
          ),
        ],
      ]),
    );
  }
}

String _formatBytes(int b) => b < 1024
    ? '$b B'
    : b < 1024 * 1024
        ? '${(b / 1024).toStringAsFixed(1)} KB'
        : '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';

class _PrivacyCard extends StatelessWidget {
  const _PrivacyCard({required this.app});
  final AppState app;

  Future<void> _erase(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Erase all data?'),
        content: const Text('This deletes every lease, photo, ID scan, log and setting stored on this device. '
            'It cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: RiskColors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Erase everything'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await app.resetAll();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('All data on this device was erased.')));
    navigator.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final store = app.services.store;
    return SectionCard(
      title: 'Privacy & storage',
      icon: Icons.lock_outline_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KeyValueRow('Photos & scans on this device', '${store.blobCount}'),
        KeyValueRow('Storage used', _formatBytes(store.blobBytes)),
        const SizedBox(height: 8),
        const Text(
          'No login and no cloud: everything is stored only on this device. The network is used only when '
          'you trigger it - a latency check, opening WhatsApp, or sharing a PDF.',
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: RiskColors.red,
              side: const BorderSide(color: RiskColors.red),
            ),
            onPressed: () => _erase(context),
            icon: const Icon(Icons.delete_forever_outlined),
            label: const Text('Erase all data on this device'),
          ),
        ),
      ]),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context) => const SectionCard(
        title: 'About',
        icon: Icons.info_outline_rounded,
        child: Text('RentShield 1.0.0 - offline-first tenant protection. Works without an account or internet.'),
      );
}
