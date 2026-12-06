import 'package:flutter/material.dart';

import '../../state/shell_navigation.dart';
import '../../ui/stage_page.dart';
import 'compare_section.dart';
import 'flat_audit_section.dart';
import 'passport_section.dart';

/// Stage 1 - Hunt: audit flats on a visit, compare them by true cost, prepare the KYC pack.
class HuntPage extends StatelessWidget {
  const HuntPage({super.key});

  @override
  Widget build(BuildContext context) => StagePage(
        tab: AppTab.hunt,
        sections: [
          StageSection(label: 'Flat Audit', icon: Icons.travel_explore_outlined, builder: (_) => const FlatAuditSection()),
          StageSection(label: 'Compare', icon: Icons.compare_arrows_rounded, builder: (_) => const CompareSection()),
          StageSection(label: 'Passport', icon: Icons.badge_outlined, builder: (_) => const PassportSection()),
        ],
      );
}
