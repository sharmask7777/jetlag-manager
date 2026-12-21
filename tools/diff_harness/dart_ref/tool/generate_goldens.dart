import 'dart:convert';
import 'dart:io';

import 'package:circadian_engine_dart_ref/circadian_engine.dart';

import '../test/golden_fixtures.dart';

/// Deliberate golden regeneration: re-solves every fixture in
/// `test/golden_fixtures.dart` with the current engine and rewrites
/// `test/fixtures/<name>.json`. Run only after an intentional solver
/// change, and review the resulting diff before committing — the golden
/// tests must fail when solver output changes unintentionally (NFR-07).
Future<void> main() async {
  const encoder = JsonEncoder.withIndent('  ');
  for (final fixture in goldenFixtures) {
    final plan = solveTrip(fixture.buildInput()).stitchedPlan;
    final encoded = encodeGoldenPlan(fixture.name, fixture.description, plan);
    final file = File('test/fixtures/${fixture.name}.json');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('${encoder.convert(encoded)}\n');
    // Tool progress output is its user interface.
    // ignore: avoid_print
    print(
      'wrote ${file.path} (${plan.blocks.length} blocks, ${plan.checkpoints.length} checkpoints)',
    );
  }
}
