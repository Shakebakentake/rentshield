import 'package:flutter/material.dart';

import '../../state/shell_navigation.dart';
import '../../ui/stage_page.dart';
import 'deposit_refund_section.dart';
import 'handover_section.dart';
import 'move_out_compare_section.dart';

/// Stage 4 (Exit): move-out comparison, deposit refund demand and flatmate handover.
class ExitPage extends StatelessWidget {
  const ExitPage({super.key});

  @override
  Widget build(BuildContext context) => StagePage(tab: AppTab.exit, sections: [
        StageSection(
            label: 'Move-Out Compare', icon: Icons.compare_rounded, builder: (_) => const MoveOutCompareSection()),
        StageSection(
            label: 'Deposit Refund',
            icon: Icons.account_balance_wallet_outlined,
            builder: (_) => const DepositRefundSection()),
        StageSection(label: 'Handover', icon: Icons.swap_horiz_rounded, builder: (_) => const HandoverSection()),
      ]);
}
