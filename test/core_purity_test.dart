// Guards the architecture rule that lib/core/** is pure Dart (web + VM) and that
// dart:io only appears in platform-specific implementation files.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Matches an import/export of a library that breaks web or pure-Dart builds.
final _forbiddenInCore = RegExp(
  r'''^\s*(?:import|export)\s+['"](dart:io|dart:html|dart:ffi|package:flutter[/_][^'"]*)['"]''',
  multiLine: true,
);

/// Matches an import/export of dart:io.
final _dartIo = RegExp(r'''^\s*(?:import|export)\s+['"]dart:io['"]''', multiLine: true);

/// Every .dart file under [dir], with forward-slash paths for readable failures.
List<File> _dartFiles(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList();

String _rel(File f) => f.path.replaceAll(r'\', '/');

void main() {
  test('the forbidden-import patterns catch what they should and nothing else', () {
    for (final bad in [
      "import 'dart:io';",
      'import "dart:html";',
      "  import 'dart:ffi' as ffi;",
      "import 'package:flutter/foundation.dart';",
      "export 'package:flutter_test/flutter_test.dart';",
    ]) {
      expect(_forbiddenInCore.hasMatch(bad), isTrue, reason: bad);
    }
    for (final ok in [
      "import 'dart:typed_data';",
      "import 'dart:convert';",
      "import 'package:pdf/widgets.dart' as pw;",
      "// import 'dart:io';",
      "import 'stub.dart' if (dart.library.io) 'impl_io.dart';",
    ]) {
      expect(_forbiddenInCore.hasMatch(ok), isFalse, reason: ok);
    }
    expect(_dartIo.hasMatch("import 'dart:io' show File;"), isTrue);
    expect(_dartIo.hasMatch("import 'dart:isolate';"), isFalse);
  });

  test('lib/core has no dart:io, dart:html, dart:ffi or package:flutter imports', () {
    final files = _dartFiles('lib/core');
    expect(files, isNotEmpty, reason: 'run from the project root');
    final offenders = [
      for (final f in files)
        for (final m in _forbiddenInCore.allMatches(f.readAsStringSync())) '${_rel(f)}: ${m.group(1)}',
    ];
    expect(offenders, isEmpty);
  });

  test('dart:io appears in lib/ only in *_io.dart or *_mobile.dart files', () {
    final files = _dartFiles('lib');
    expect(files, isNotEmpty, reason: 'run from the project root');
    final offenders = [
      for (final f in files)
        if (!f.path.endsWith('_io.dart') && !f.path.endsWith('_mobile.dart') && _dartIo.hasMatch(f.readAsStringSync()))
          _rel(f),
    ];
    expect(offenders, isEmpty);
  });
}
