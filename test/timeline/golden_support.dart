import 'dart:typed_data' show Uint8List;

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter_test/flutter_test.dart';

/// Tolerant golden comparator (flutter_test docs pattern): passes when the
/// pixel diff is within the precision tolerance. Day-row goldens are
/// rasterized on the developer Mac (macOS 27) but compared on the macos-15
/// CI runner, whose rasterizer anti-aliases a handful of edge pixels
/// differently (observed: 7px, 0.00% diff — no layout change). 1% absorbs
/// that class of variance while any real visual change (geometry, colors,
/// labels) moves orders of magnitude more pixels.
final class TolerantGoldenFileComparator extends LocalFileComparator {
  new(super.testFile, {required this.precisionTolerance});

  final double precisionTolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    final passed = result.passed || result.diffPercent <= precisionTolerance;
    if (passed) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}

/// Compares [finder] against [goldenPath] (relative to `test/timeline/`)
/// through [TolerantGoldenFileComparator], restoring the previous comparator
/// afterwards.
Future<void> expectGolden(
  WidgetTester tester,
  Finder finder,
  String goldenPath, {
  double tolerance = 0.01,
}) async {
  final previous = goldenFileComparator;
  // LocalFileComparator derives its basedir with path.dirname, which treats a
  // trailing-slash URI as a file name ('test/timeline/' -> 'test/'); a file
  // URI inside the directory yields the intended 'test/timeline/' basedir.
  goldenFileComparator = TolerantGoldenFileComparator(
    Uri.parse('test/timeline/golden_support.dart'),
    precisionTolerance: tolerance,
  );
  addTearDown(() => goldenFileComparator = previous);
  await expectLater(finder, matchesGoldenFile(goldenPath));
}
