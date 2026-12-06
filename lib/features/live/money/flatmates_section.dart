import 'package:flutter/material.dart';

import '../../../state/app_scope.dart';
import '../../../ui/widgets.dart';
import 'assets_handover_cards.dart';
import 'bill_splitter_card.dart';
import 'deposit_chain_card.dart';
import 'roster_cards.dart';

/// Live > Flatmates: the Shared-Flat Ledger (roster, balances, deposit chain,
/// bill splitter, appliance depreciation and handover planner).
class FlatmatesSection extends StatelessWidget {
  const FlatmatesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final ledger = app.ledger;
    return ListenableBuilder(
      listenable: Listenable.merge([ledger, app.tenancy]),
      builder: (context, _) {
        if (ledger.flatmates.isEmpty) {
          return ResponsiveScroll(children: [
            SectionCard(
              title: 'Shared-Flat Ledger',
              icon: Icons.groups_outlined,
              child: EmptyHint(
                icon: Icons.group_add_outlined,
                title: 'No flatmates yet',
                message: 'Add everyone sharing the flat to split rent and bills by room, '
                    'track the deposit chain and plan handovers.',
                action: FilledButton.icon(
                  onPressed: () => showFlatmateDialog(context, ledger),
                  icon: const Icon(Icons.person_add_alt_1_outlined),
                  label: const Text('Add flatmate'),
                ),
              ),
            ),
          ]);
        }
        return ResponsiveScroll(children: [
          ResponsiveGrid(minTileWidth: 460, maxColumns: 2, children: [
            BalanceCard(ledger: ledger),
            RosterCard(ledger: ledger),
          ]),
          DepositChainCard(ledger: ledger, leaseDeposit: app.tenancy.lease?.securityDeposit),
          BillSplitterCard(ledger: ledger),
          ResponsiveGrid(minTileWidth: 460, maxColumns: 2, children: [
            AssetsCard(ledger: ledger),
            HandoverCard(ledger: ledger),
          ]),
        ]);
      },
    );
  }
}
