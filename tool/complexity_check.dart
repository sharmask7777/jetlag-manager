// Cognitive-complexity gate (design §6): fails any function above the configured
// threshold. 15 is the app ceiling; the pure-Dart circadian engine is held to 10.
//
// Usage: dart run tool/complexity_check.dart [--max=15] [--max-engine=10] [--paths=lib,tool]
import 'dart:io';

import 'src/cognitive_complexity.dart';

const _defaultMax = 15;
const _defaultEngineMax = 10;
const _enginePrefix = 'packages/circadian_engine/';
const _skippedDirectories = {'.dart_tool', '.git', 'build', 'generated', 'node_modules'};
const _skippedSuffixes = ['.g.dart', '.freezed.dart', '.gr.dart', '.pb.dart', '.mapper.dart'];

void main(List<String> args) {
  final options = _parseArgs(args);
  final files = <String>[];
  for (final root in options.paths) {
    files.addAll(_collectDartFiles(root));
  }
  if (files.isEmpty) {
    stderr.writeln(
      'ERROR: no Dart files found under ${options.paths.join(', ')} — '
      'the complexity gate would be a no-op, refusing to pass.',
    );
    exit(2);
  }

  final violations = <ComplexityViolation>[];
  var measured = 0;
  for (final file in files) {
    final content = File(file).readAsStringSync();
    final isEngine = file.startsWith(_enginePrefix);
    final report = analyzeSource(
      path: file,
      content: content,
      maxComplexity: isEngine ? options.engineMax : options.max,
    );
    measured += report.functions.length;
    violations.addAll(report.violations);
  }

  violations.sort((a, b) {
    final byPath = a.path.compareTo(b.path);
    return byPath != 0 ? byPath : a.line.compareTo(b.line);
  });

  for (final violation in violations) {
    stdout.writeln(
      '${violation.path}:${violation.line}: ${violation.functionName} '
      'cognitive complexity ${violation.complexity} '
      '(max ${violation.maxComplexity})',
    );
  }

  stdout.writeln(
    'complexity: $measured functions in ${files.length} files '
    '(max ${options.max}, engine max ${options.engineMax}), '
    '${violations.length} violation(s)',
  );

  if (violations.isNotEmpty) {
    exit(1);
  }
}

class _Options {
  new({required this.max, required this.engineMax, required this.paths});

  final int max;
  final int engineMax;
  final List<String> paths;
}

_Options _parseArgs(List<String> args) {
  var max = _defaultMax;
  var engineMax = _defaultEngineMax;
  var paths = ['lib', 'tool'];

  for (final arg in args) {
    if (arg.startsWith('--max=')) {
      max = int.parse(arg.substring('--max='.length));
    } else if (arg.startsWith('--max-engine=')) {
      engineMax = int.parse(arg.substring('--max-engine='.length));
    } else if (arg.startsWith('--paths=')) {
      paths = arg.substring('--paths='.length).split(',').where((path) => path.isNotEmpty).toList();
    } else {
      stderr.writeln('ERROR: unknown argument "$arg"');
      exit(2);
    }
  }

  return _Options(max: max, engineMax: engineMax, paths: paths);
}

List<String> _collectDartFiles(String root) {
  final directory = Directory(root);
  if (!directory.existsSync()) {
    return const [];
  }

  final files = <String>[];
  for (final entity in directory.listSync(recursive: true)) {
    if (entity is! File) {
      continue;
    }
    final path = entity.path.replaceAll(r'\', '/');
    if (!path.endsWith('.dart')) {
      continue;
    }
    if (path.split('/').any((segment) => _skippedDirectories.contains(segment))) {
      continue;
    }
    if (_skippedSuffixes.any(path.endsWith)) {
      continue;
    }
    files.add(path);
  }
  files.sort();
  return files;
}
