// Standard layout for a lifecycle tab: a scrollable TabBar of sub-sections whose
// selection can be driven from the Dashboard via ShellNavigation.
import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../state/shell_navigation.dart';

class StageSection {
  const StageSection({required this.label, required this.icon, required this.builder});
  final String label;
  final IconData icon;
  final WidgetBuilder builder;
}

class StagePage extends StatefulWidget {
  const StagePage({super.key, required this.tab, required this.sections});
  final AppTab tab;
  final List<StageSection> sections;

  @override
  State<StagePage> createState() => _StagePageState();
}

class _StagePageState extends State<StagePage> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  ShellNavigation? _nav;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: widget.sections.length, vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nav = AppScope.of(context).nav;
    if (!identical(nav, _nav)) {
      _nav?.removeListener(_syncFromNav);
      _nav = nav..addListener(_syncFromNav);
      _syncFromNav();
    }
  }

  void _syncFromNav() {
    final i = _nav!.subTabOf(widget.tab).clamp(0, widget.sections.length - 1);
    if (_tabs.index != i) _tabs.animateTo(i);
  }

  @override
  void dispose() {
    _nav?.removeListener(_syncFromNav);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Material(
        color: Theme.of(context).colorScheme.surface,
        child: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          onTap: (i) => _nav!.setSubTab(widget.tab, i),
          tabs: [for (final s in widget.sections) Tab(icon: Icon(s.icon, size: 20), text: s.label, height: 56)],
        ),
      ),
      Expanded(
        child: TabBarView(
          controller: _tabs,
          children: [for (final s in widget.sections) Builder(builder: s.builder)],
        ),
      ),
    ]);
  }
}
