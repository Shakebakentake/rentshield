import 'package:flutter/material.dart';

import '../../../core/tax/rent_tds_engine.dart';
import '../../../state/app_scope.dart';
import '../../../state/shell_navigation.dart';
import '../../../state/tax_controller.dart';
import '../../../ui/widgets.dart';
import 'money_common.dart';
import 'rent_log_hra_cards.dart';
import 'tds_cards.dart';

/// Live > Rent & TDS: the Rent-TDS & HRA Shield (Section 393 status, NRI alert,
/// TDS profile/actuals, Form 141 checklist, rent log and HRA receipts).
class RentTdsSection extends StatelessWidget {
  const RentTdsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final TaxController tax = app.tax;
    return ListenableBuilder(
      listenable: Listenable.merge([tax, app.tenancy]),
      builder: (context, _) {
        final lease = app.tenancy.lease;
        if (lease == null) {
          return ResponsiveScroll(children: [
            SectionCard(
              title: 'Rent-TDS & HRA Shield',
              icon: Icons.receipt_long_outlined,
              child: EmptyHint(
                icon: Icons.assignment_outlined,
                title: 'Activate your lease first',
                message: 'Rent, landlord PAN and residency come from your lease. Once it is active, '
                    'RentShield tracks Section 393 rent-TDS, Form 141 deadlines and HRA receipts.',
                action: FilledButton.icon(
                  onPressed: () => app.nav.go(AppTab.sign, subTab: 2),
                  icon: const Icon(Icons.task_alt_rounded),
                  label: const Text('Go to Activate Lease'),
                ),
              ),
            ),
            const DisclaimerNote(),
          ]);
        }
        final r = tax.tdsResult(DateTime.now());
        return ResponsiveScroll(children: [
          if (r == null)
            Callout.warning('TDS cannot be computed with the current profile. Check the co-tenant share.')
          else ...[
            TdsStatusCard(result: r),
            if (r.regime == TdsRegime.nri393_2) NriAlertCard(tax: tax, result: r),
          ],
          ResponsiveGrid(minTileWidth: 460, maxColumns: 2, children: [
            TdsProfileCard(tax: tax),
            TdsActualsCard(tax: tax),
          ]),
          if (r != null) Form141Card(result: r),
          ResponsiveGrid(minTileWidth: 460, maxColumns: 2, children: [
            RentLogCard(tax: tax, lease: lease),
            HraCard(tax: tax),
          ]),
          const DisclaimerNote(),
        ]);
      },
    );
  }
}
