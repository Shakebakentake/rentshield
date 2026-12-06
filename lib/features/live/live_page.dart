import 'package:flutter/material.dart';

import '../../state/shell_navigation.dart';
import '../../ui/stage_page.dart';
import 'evidence/day1_inspection_section.dart';
import 'evidence/repairs_section.dart';
import 'money/flatmates_section.dart';
import 'money/rent_tds_section.dart';

/// Stage 3 - Live: evidence, repairs, flatmate money, rent-TDS & HRA.
class LivePage extends StatelessWidget {
  const LivePage({super.key});

  @override
  Widget build(BuildContext context) => StagePage(
        tab: AppTab.live,
        sections: [
          StageSection(label: 'Day-1 Inspection', icon: Icons.fact_check_outlined, builder: (_) => const Day1InspectionSection()),
          StageSection(label: 'Repairs', icon: Icons.build_outlined, builder: (_) => const RepairsSection()),
          StageSection(label: 'Flatmates', icon: Icons.groups_outlined, builder: (_) => const FlatmatesSection()),
          StageSection(label: 'Rent & TDS', icon: Icons.receipt_long_outlined, builder: (_) => const RentTdsSection()),
        ],
      );
}
