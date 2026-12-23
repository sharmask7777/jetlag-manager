/// Committed sample ticket pool (`assets/ocr_samples/`) backing the debug-only
/// OCR sample menu and the host validation tests.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

const _manifestAsset = 'assets/ocr_samples/manifest.json';
const _samplesAssetDir = 'assets/ocr_samples';

/// One sample ticket entry from the bundled manifest.
final class OcrSample {
  const new({required this.file, required this.mime});

  final String file;
  final String mime;

  /// Stable semantics identifier for the sample menu entry.
  String get id => 'ocr_sample_${file.replaceAll('.', '_')}';
}

/// Loads every sample listed in `assets/ocr_samples/manifest.json` from
/// [bundle].
Future<List<OcrSample>> loadOcrSamples({AssetBundle? bundle}) async {
  final data = await (bundle ?? rootBundle).load(_manifestAsset);
  final raw = utf8.decode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  final decoded = jsonDecode(raw);
  if (decoded is! Map<Object?, Object?>) {
    throw const FormatException('OCR sample manifest is not a JSON object');
  }
  final entries = decoded['samples'];
  if (entries is! List<Object?>) {
    throw const FormatException('OCR sample manifest is missing its samples list');
  }
  return [
    for (var index = 0; index < entries.length; index++) _parseOcrSample(entries[index], index),
  ];
}

OcrSample _parseOcrSample(Object? entry, int index) {
  if (entry is! Map<Object?, Object?>) {
    throw FormatException('OCR sample manifest entry $index is not a JSON object');
  }
  final file = entry['file'];
  final mime = entry['mime'];
  if (file is! String || file.isEmpty || mime is! String || mime.isEmpty) {
    throw FormatException('OCR sample manifest entry $index needs non-empty string file and mime');
  }
  return OcrSample(file: file, mime: mime);
}

/// Writes the bundled bytes for [sample] to a real temp file (inside a fresh
/// directory under [Directory.systemTemp], or [directory] when given) so
/// native OCR can read it as a file path. The caller owns deleting the file
/// (and the fresh directory when [directory] is omitted).
Future<File> materializeOcrSample(
  OcrSample sample, {
  AssetBundle? bundle,
  Directory? directory,
}) async {
  final data = await (bundle ?? rootBundle).load('$_samplesAssetDir/${sample.file}');
  final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  final dir = directory ?? Directory.systemTemp.createTempSync('ocr_sample_');
  final file = File('${dir.path}/${sample.file}')..writeAsBytesSync(bytes, flush: true);
  return file;
}
