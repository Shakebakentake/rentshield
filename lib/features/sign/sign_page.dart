import 'package:flutter/material.dart';

import '../../state/shell_navigation.dart';
import '../../ui/stage_page.dart';
import 'activate_lease_section.dart';
import 'pre_token_section.dart';
import 'trap_scanner_section.dart';

/// Stage 2 - Sign: verify the owner, scan the agreement, then lock the lease.
class SignPage extends StatelessWidget {
  const SignPage({super.key});

  @override
  Widget build(BuildContext context) => StagePage(
        tab: AppTab.sign,
        sections: [
          StageSection(label: 'Pre-Token Check', icon: Icons.verified_user_outlined, builder: (_) => const PreTokenSection()),
          StageSection(label: 'Trap Scanner', icon: Icons.document_scanner_outlined, builder: (_) => const TrapScannerSection()),
          StageSection(label: 'Activate Lease', icon: Icons.key_outlined, builder: (_) => const ActivateLeaseSection()),
        ],
      );
}
