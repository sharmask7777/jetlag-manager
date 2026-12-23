import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/features/trip_builder/ocr_sample_pool.dart';

const _manifestAsset = 'assets/ocr_samples/manifest.json';

final class _FakeBundle extends CachingAssetBundle {
  new(this.responses);

  final Map<String, String> responses;

  @override
  Future<ByteData> load(String key) async {
    final raw = responses[key];
    if (raw == null) {
      throw StateError('missing bundle asset $key');
    }
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(raw)));
  }
}

void main() {
  testWidgets('loads every sample from the manifest', (tester) async {
    final samples = await loadOcrSamples();
    expect(samples, isNotEmpty);
    expect(samples.map((s) => s.file), containsAll(['single_leg.pdf', 'multi_leg.jpg']));
    expect(samples.first.id, startsWith('ocr_sample_'));
  });

  testWidgets('rejects manifest entries that are not JSON objects', (tester) async {
    final bundle = _FakeBundle({
      _manifestAsset: jsonEncode({
        'samples': [42],
      }),
    });
    await expectLater(loadOcrSamples(bundle: bundle), throwsFormatException);
  });

  testWidgets('rejects manifest entries without string file and mime', (tester) async {
    final bundle = _FakeBundle({
      _manifestAsset: jsonEncode({
        'samples': [
          {'file': 'single_leg.pdf'},
        ],
      }),
    });
    await expectLater(loadOcrSamples(bundle: bundle), throwsFormatException);
  });

  testWidgets('materializes a sample to a real temp file', (tester) async {
    final samples = await loadOcrSamples();
    final file = await materializeOcrSample(samples.first);
    addTearDown(() {
      final dir = file.parent;
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    expect(file.existsSync(), isTrue);
    expect(file.readAsBytesSync(), isNotEmpty);
  });
}
