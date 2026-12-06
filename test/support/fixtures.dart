// Test-only helpers. dart:io is allowed here (tests never ship to web).
import 'dart:io';

import 'package:rentshield/core/rules/state_rule_engine.dart';

StateRuleEngine loadStateRules() =>
    StateRuleEngine.fromJsonString(File('assets/data/state_tenancy_rules.json').readAsStringSync());

String readAsset(String path) => File(path).readAsStringSync();
