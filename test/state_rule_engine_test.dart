import 'package:flutter_test/flutter_test.dart';
import 'package:rentshield/core/rules/state_rule_engine.dart';

import 'support/fixtures.dart';

void main() {
  final engine = loadStateRules();

  test('loads all required presets', () {
    for (final code in ['MH', 'TN', 'UP', 'AP', 'AS', 'KA', 'DL', 'HR', 'GENERIC']) {
      expect(engine.byCode(code).code, code);
    }
    expect(engine.byCode('ZZ').code, 'GENERIC');
  });

  test('Maharashtra: no deposit cap, registration always mandatory (Sec 55)', () {
    final mh = engine.byCode('MH');
    final d = engine.depositCheck(mh, monthlyRent: 40000, deposit: 240000);
    expect(d.capMonths, isNull);
    expect(d.compliant, isTrue);
    final r = engine.registrationCheck(mh,
        leaseMonths: 11, executionDate: DateTime(2026, 4, 1), registered: false, today: DateTime(2026, 4, 2));
    expect(r.required, isTrue);
    expect(r.overdue, isTrue);
    expect(r.message, contains('Section 55'));
  });

  test('MTA states: 2-month cap and 60-day registration', () {
    for (final code in ['TN', 'UP', 'AP', 'AS']) {
      final s = engine.byCode(code);
      expect(s.mtaAdopted, isTrue, reason: code);
      final d = engine.depositCheck(s, monthlyRent: 30000, deposit: 90000);
      expect(d.maxAllowed, 60000, reason: code);
      expect(d.excess, 30000, reason: code);
      expect(d.compliant, isFalse);
      final r = engine.registrationCheck(s,
          leaseMonths: 11, executionDate: DateTime(2026, 4, 1), registered: false, today: DateTime(2026, 5, 30));
      expect(r.deadline, DateTime(2026, 5, 31), reason: code);
      expect(r.overdue, isFalse);
      final late = engine.registrationCheck(s,
          leaseMonths: 11, executionDate: DateTime(2026, 4, 1), registered: false, today: DateTime(2026, 6, 1));
      expect(late.overdue, isTrue);
    }
  });

  test('Karnataka: 10-month cap; registration only above 11 months', () {
    final ka = engine.byCode('KA');
    expect(engine.depositCheck(ka, monthlyRent: 30000, deposit: 300000).compliant, isTrue);
    expect(engine.depositCheck(ka, monthlyRent: 30000, deposit: 330000).excess, 30000);
    expect(
        engine.registrationCheck(ka, leaseMonths: 11, executionDate: DateTime(2026, 4, 1), registered: false).required,
        isFalse);
    expect(
        engine.registrationCheck(ka, leaseMonths: 24, executionDate: DateTime(2026, 4, 1), registered: false).required,
        isTrue);
  });

  test('state rule is a RegistrationRuleKind', () {
    expect(engine.byCode('MH').registrationRule, RegistrationRuleKind.always);
    expect(engine.byCode('GENERIC').registrationRule, RegistrationRuleKind.none);
  });
}
