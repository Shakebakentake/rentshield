import 'package:flutter/material.dart';

import 'app.dart';
import 'state/app_services.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState(await AppServices.boot())..loadAll();
  runApp(RentShieldApp(state: state));
}
