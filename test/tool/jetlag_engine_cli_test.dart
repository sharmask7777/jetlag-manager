import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
    expect(out, contains('"command":"golden"'));
    expect(out, contains('"ok":true'));
  }, timeout: const Timeout(Duration(minutes: 3)));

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
