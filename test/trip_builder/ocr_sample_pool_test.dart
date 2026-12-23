import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/features/trip_builder/ocr_sample_pool.dart';

void main() {
  testWidgets('loads every sample from the manifest', (tester) async {
    final samples = await loadOcrSamples();
    expect(samples, isNotEmpty);
    expect(samples.map((s) => s.file), containsAll(['single_leg.pdf', 'multi_leg.jpg']));
    expect(samples.first.id, startsWith('ocr_sample_'));
  });

  testWidgets('materializes a sample to a real temp file', (tester) async {
    final samples = await loadOcrSamples();
    final file = await materializeOcrSample(samples.first);
    addTearDown(file.deleteSync);
    expect(file.existsSync(), isTrue);
    expect(file.readAsBytesSync(), isNotEmpty);
  });
}
