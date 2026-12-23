// Generates the PDF samples declared in assets/ocr_samples/manifest.json with a
// tiny pure-Dart PDF writer. Image samples are committed and skipped here:
// single_leg.png was rasterized from single_leg.pdf with macOS `qlmanage`
// (`qlmanage -t -s 2000`; `sips` produced a transparent/black PNG), and
// multi_leg.jpg was rasterized from multi_leg.pdf with
// `sips -s format jpeg -Z 2000` (JPEG has no alpha, so sips renders it opaque).
// Manifest `pages` hold the ideal OCR text with `→`, while the generated PDFs
// contain `->` because Helvetica/WinAnsi has no arrow glyph (the parser accepts
// both, and the review sheet displays `→` from the parsed IATA codes).
//
// Usage: dart run tool/ocr_samples/generate_ocr_samples.dart
import 'dart:convert';
import 'dart:io';

const _manifestPath = 'assets/ocr_samples/manifest.json';
const _sampleDir = 'assets/ocr_samples';

void main() {
  final manifest = jsonDecode(File(_manifestPath).readAsStringSync()) as Map<String, dynamic>;
  final samples = manifest['samples'] as List<dynamic>;
  var count = 0;
  for (final rawSample in samples) {
    final sample = rawSample as Map<String, dynamic>;
    if (sample['mime'] != 'application/pdf') {
      continue;
    }
    final file = sample['file'] as String;
    final pages = _pagesOf(sample);
    final bytes = _buildPdf(pages);
    File('$_sampleDir/$file').writeAsBytesSync(bytes);
    stdout.writeln('wrote $_sampleDir/$file (${bytes.length} bytes)');
    count++;
  }
  stdout.writeln('generated $count PDF sample(s)');
}

List<List<String>> _pagesOf(Map<String, dynamic> sample) {
  final rawPages = sample['pages'] as List<dynamic>;
  return [
    for (final rawPage in rawPages) [for (final line in rawPage as List<dynamic>) line as String],
  ];
}

List<int> _buildPdf(List<List<String>> pages) {
  // Object numbering: 1 catalog, 2 pages tree, 3 shared Helvetica font, then a
  // page object and content stream pair for every manifest page.
  final bodies = List<String>.filled(4 + 2 * pages.length, '');
  bodies[1] = '<< /Type /Catalog /Pages 2 0 R >>';
  final kids = [for (var i = 0; i < pages.length; i++) '${4 + 2 * i} 0 R'].join(' ');
  bodies[2] = '<< /Type /Pages /Kids [$kids] /Count ${pages.length} >>';
  bodies[3] =
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica '
      '/Encoding /WinAnsiEncoding >>';
  for (var i = 0; i < pages.length; i++) {
    final pageId = 4 + 2 * i;
    final contentId = pageId + 1;
    final content = _contentStream(pages[i]);
    bodies[pageId] =
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /Font << /F1 3 0 R >> >> /Contents $contentId 0 R >>';
    bodies[contentId] =
        '<< /Length ${latin1.encode(content).length} >>\nstream\n$content\nendstream';
  }

  final bytes = <int>[];
  void write(String text) => bytes.addAll(latin1.encode(text));

  write('%PDF-1.4\n');
  final offsets = List<int>.filled(bodies.length, 0);
  for (var id = 1; id < bodies.length; id++) {
    offsets[id] = bytes.length;
    write('$id 0 obj\n${bodies[id]}\nendobj\n');
  }

  final xrefOffset = bytes.length;
  final xref = StringBuffer('xref\n0 ${bodies.length}\n0000000000 65535 f \n');
  for (var id = 1; id < bodies.length; id++) {
    xref.write('${offsets[id].toString().padLeft(10, '0')} 00000 n \n');
  }
  xref.write(
    'trailer\n<< /Size ${bodies.length} /Root 1 0 R >>\n'
    'startxref\n$xrefOffset\n%%EOF\n',
  );
  write(xref.toString());
  return bytes;
}

String _contentStream(List<String> lines) {
  final buffer = StringBuffer('BT /F1 20 Tf 60 780 Td 28 TL\n');
  for (final line in lines) {
    buffer.write('(${_escapePdfText(_pdfSafe(line))}) Tj T*\n');
  }
  buffer.write('ET');
  return buffer.toString();
}

/// Helvetica's WinAnsi encoding has no arrow glyph; render the route arrow as
/// ASCII so the rasterized sample stays legible to OCR.
String _pdfSafe(String line) {
  final text = line.replaceAll('→', '->');
  for (final rune in text.runes) {
    if (rune < 0x20 || rune > 0x7E) {
      throw ArgumentError('sample text is not printable ASCII: "$line"');
    }
  }
  return text;
}

String _escapePdfText(String text) {
  return text.replaceAll(r'\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)');
}
