import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/plan_controller.dart';

/// Resolves the `dart` executable: PATH first (check.sh exports flutter/bin),
/// then the conventional Flutter install location as a fallback.
String dartExecutable() {
  final fromPath = Process.runSync('which', ['dart']);
  if (fromPath.exitCode == 0 && fromPath.stdout.toString().trim().isNotEmpty) {
    return fromPath.stdout.toString().trim();
  }
  return '${Platform.environment['HOME']}/flutter/bin/dart';
}

void main() {
  test('engine CLI `golden` exits 0 and prints PASS + JSON summary', () async {
    final result = await Process.run(dartExecutable(), [
      'run',
      'tool/jetlag_engine_cli.dart',
      'golden',
    ], workingDirectory: Directory.current.path).timeout(const Duration(minutes: 2));

    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final out = result.stdout.toString();
    expect(out, contains('PASS'));
    expect(out, contains('max_sleep_hours='));
    expect(out, contains('sleep_ok=true'));
    expect(out, contains('validator_ok=true'));
    expect(out, contains('"command":"golden"'));
    expect(out, contains('"ok":true'));
    final lines = out.trim().split('\n');
    final summary = jsonDecode(lines.last) as Map<String, dynamic>;
    expect(summary['command'], 'golden');
    expect(summary['ok'], isTrue);
    expect(summary['sleep_ok'], isTrue);
    expect(summary['validator_ok'], isTrue);
    final maxSleep = (summary['max_sleep_hours'] as num).toDouble();
    final maxSleepCap = (summary['max_sleep_cap_hours'] as num).toDouble();
    expect(maxSleep, lessThanOrEqualTo(maxSleepCap));
    final scenarios = summary['scenarios'] as List<dynamic>;
    expect(scenarios, isNotEmpty);
    for (final entry in scenarios) {
      final scenario = entry as Map<String, dynamic>;
      expect(scenario['validator_ok'], isTrue);
      expect(scenario['sleep_ok'], isTrue);
      expect(
        (scenario['max_sleep_hours'] as num).toDouble(),
        lessThanOrEqualTo((scenario['max_sleep_cap_hours'] as num).toDouble()),
      );
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('app engine stamp matches the circadian_engine package version', () {
    final pubspec = File('packages/circadian_engine/pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*(\S+)\s*$', multiLine: true).firstMatch(pubspec);
    expect(match, isNotNull);
    expect(planEngineVersion, 'circadian_engine-${match!.group(1)}');
    expect(planEngineVersion, 'circadian_engine-0.2.0');
  });

  test('engine CLI unknown scenario exits 2 (usage)', () async {
    final result = await Process.run(dartExecutable(), [
      'run',
      'tool/jetlag_engine_cli.dart',
      'scenario',
      'no_such_scenario',
    ], workingDirectory: Directory.current.path).timeout(const Duration(minutes: 2));

    expect(result.exitCode, 2, reason: '${result.stdout}\n${result.stderr}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
