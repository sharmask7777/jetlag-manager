// Generates the canonical JSON golden hashes pinned by the Rust `ce-types`
// test `canonical_json_test.rs`.
//
// The Flutter app has no canonical JSON serializer of its own: it encodes
// engine payloads with `dart:convert`'s `jsonEncode`. Canonical JSON is defined
// here as that encoding made deterministic:
//
//   * object keys sorted by Unicode code point (the order a Rust `BTreeMap`
//     produces),
//   * `-0.0` normalized to `0.0`,
//   * non-finite numbers rejected,
//   * no insignificant whitespace,
//   * scalars encoded by `jsonEncode`, so numbers use Dart's
//     `double.toString` - the app's number format.
//
// This script lives outside the frozen `dart_ref/` oracle and never edits it.
//
// Usage (from the repository root):
//   dart run tools/diff_harness/canonical_hashes.dart          # print hashes
//   dart run tools/diff_harness/canonical_hashes.dart --write  # update vectors

import 'dart:convert';
import 'dart:io';

/// Fixtures shared with `ce-types/tests/canonical_json_test.rs`.
///
/// Each value is raw JSON text so both languages decode exactly the same
/// input: the Rust test parses `input` with `serde_json`, this script with
/// `jsonDecode`.
const Map<String, String> _fixtures = <String, String>{
  'negative_zero': '{"value":-0.0,"list":[-0.0,0.0],"nested":{"z":-0.0}}',
  'integer_valued_floats':
      '{"one":1.0,"minusOne":-1.0,"hundred":100.0,"intFive":5,"floatFive":5.0}',
  'large_exponents':
      '{"e16":1e16,"e20":1e20,"e21":1e21,"e22":1e22,"e300":1e300,'
      '"max":1.7976931348623157e308}',
  'small_exponents':
      '{"eMinus4":1e-4,"eMinus5":1e-5,"eMinus6":1e-6,"eMinus7":1e-7,'
      '"eMinus300":1e-300,"subnormal":5e-324,'
      '"normalMin":2.2250738585072014e-308}',
  'shortest_digits': '{"ties":[1675862819481060.3,1188437963384567.3,177621045765461.63]}',
  'unicode_escapes':
      r'{"text":"quote \" backslash \\ newline \n tab \t nul '
      r'\u0000 unit \u0001 del \u007f nel \u0085 c1 \u009f nbsp \u00a0 '
      r'accent é cjk 日本語 emoji 😀 separator \u2028"}',
  'sorted_keys': '{"b":1,"a":{"d":4,"c":3},"C":2,"aa":[{"z":0,"y":1}]}',
  'mixed_nested': '[null,true,false,0,-1,1.5,"s",[],[1,[2,[3.0]]],{"k":{"j":[]}}]',
  'integer_bounds': '{"min":-9223372036854775808,"max":9223372036854775807}',
  'plan_like':
      '{"blocks":[{"type":"SEEK_LIGHT","startUtcMs":1797499800000,'
      '"endUtcMs":1797510600000,"priority":1,"targetLuxMin":5,'
      '"targetLuxMax":250,"doseMgMin":null,"doseMgMax":null}],'
      '"checkpoints":[{"timestampUtcMs":1797499800000,"state":'
      '{"x":1.035551020776484,"xc":-0.070050837370304,'
      '"n":0.653647893618379,"s":0.446720395615286,"caffeineMgL":0.0,'
      '"melatoninH1":0.0,"melatoninH2":0.0,"melatoninH3":0.0,'
      '"sleepInertiaW":0.0,"phaseSigmaH":1.5},'
      '"predictedCbtminMs":1797520000000}],'
      '"strategy":"SHIFT_ADVANCE","solvedDeltaPhiRad":0.5,'
      '"clinicalWarnings":["eastward guard"],'
      '"requestedHorizonStartUtcMs":null}',
};

/// Round constants for SHA-256 (FIPS 180-4 §4.2.2).
const List<int> _sha256K = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

/// Initial SHA-256 hash state (FIPS 180-4 §5.3.3).
const List<int> _sha256H = <int>[
  0x6a09e667,
  0xbb67ae85,
  0x3c6ef372,
  0xa54ff53a,
  0x510e527f,
  0x9b05688c,
  0x1f83d9ab,
  0x5be0cd19,
];

/// Rotates the 32-bit [value] right by [count] bits.
int _rotr32(int value, int count) => ((value >>> count) | (value << (32 - count))) & 0xffffffff;

/// Returns the SHA-256 digest of [message] as bytes.
///
/// A local implementation keeps this generator dependency-free: the
/// `diff_harness` package only depends on the frozen Dart oracle.
List<int> _sha256(List<int> message) {
  final bitLength = message.length * 8;
  final padded = <int>[...message, 0x80];
  while (padded.length % 64 != 56) {
    padded.add(0);
  }
  for (var shift = 56; shift >= 0; shift -= 8) {
    padded.add((bitLength >>> shift) & 0xff);
  }

  final state = List<int>.of(_sha256H);
  final schedule = List<int>.filled(64, 0);
  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      final base = offset + i * 4;
      schedule[i] =
          (padded[base] << 24) |
          (padded[base + 1] << 16) |
          (padded[base + 2] << 8) |
          padded[base + 3];
    }
    for (var i = 16; i < 64; i++) {
      final w15 = schedule[i - 15];
      final w2 = schedule[i - 2];
      final s0 = _rotr32(w15, 7) ^ _rotr32(w15, 18) ^ (w15 >>> 3);
      final s1 = _rotr32(w2, 17) ^ _rotr32(w2, 19) ^ (w2 >>> 10);
      schedule[i] = (schedule[i - 16] + s0 + schedule[i - 7] + s1) & 0xffffffff;
    }

    var a = state[0];
    var b = state[1];
    var c = state[2];
    var d = state[3];
    var e = state[4];
    var f = state[5];
    var g = state[6];
    var h = state[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (h + s1 + ch + _sha256K[i] + schedule[i]) & 0xffffffff;
      final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    state[0] = (state[0] + a) & 0xffffffff;
    state[1] = (state[1] + b) & 0xffffffff;
    state[2] = (state[2] + c) & 0xffffffff;
    state[3] = (state[3] + d) & 0xffffffff;
    state[4] = (state[4] + e) & 0xffffffff;
    state[5] = (state[5] + f) & 0xffffffff;
    state[6] = (state[6] + g) & 0xffffffff;
    state[7] = (state[7] + h) & 0xffffffff;
  }

  final digest = <int>[];
  for (final word in state) {
    digest
      ..add((word >>> 24) & 0xff)
      ..add((word >>> 16) & 0xff)
      ..add((word >>> 8) & 0xff)
      ..add(word & 0xff);
  }
  return digest;
}

/// Lowercase hex encoding of [bytes].
String _hex(List<int> bytes) => bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

/// Fails loudly if the local SHA-256 disagrees with known FIPS 180-4 vectors.
void _selfCheckSha256() {
  const vectors = <String, String>{
    '': 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    'abc': 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    'The quick brown fox jumps over the lazy dog':
        'd7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592',
  };
  vectors.forEach((input, expected) {
    final actual = _hex(_sha256(utf8.encode(input)));
    if (actual != expected) {
      throw StateError('SHA-256 self-check failed for "$input": $actual');
    }
  });
}

/// Compares two strings by Unicode code point, the Rust `String` order.
int _compareCodePoints(String a, String b) {
  final aRunes = a.runes.toList();
  final bRunes = b.runes.toList();
  final shared = aRunes.length < bRunes.length ? aRunes.length : bRunes.length;
  for (var i = 0; i < shared; i++) {
    final difference = aRunes[i] - bRunes[i];
    if (difference != 0) {
      return difference;
    }
  }
  return aRunes.length - bRunes.length;
}

/// Recursively normalizes a decoded JSON value for canonical encoding.
///
/// Rejects non-finite numbers, maps `-0.0` to `0.0`, and re-inserts object
/// entries in Unicode code-point order.
Object? _normalize(Object? value) {
  if (value is double) {
    if (!value.isFinite) {
      throw FormatException('non-finite number in canonical JSON: $value');
    }
    return value == 0.0 ? 0.0 : value;
  }
  if (value is List<Object?>) {
    return <Object?>[for (final item in value) _normalize(item)];
  }
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort(_compareCodePoints);
    return <String, Object?>{for (final key in keys) key: _normalize(value[key])};
  }
  return value;
}

/// Returns the canonical JSON text of the fixture [input].
String _canonicalJson(String input) => jsonEncode(_normalize(jsonDecode(input)));

void main(List<String> args) {
  _selfCheckSha256();

  final entries = <Map<String, Object?>>[];
  for (final MapEntry(key: name, value: input) in _fixtures.entries) {
    final canonical = _canonicalJson(input);
    entries.add(<String, Object?>{
      'name': name,
      'input': input,
      'sha256': _hex(_sha256(utf8.encode(canonical))),
    });
  }

  final document = <String, Object?>{
    'generator': 'tools/diff_harness/canonical_hashes.dart',
    'note':
        'Dart-reference canonical JSON SHA-256 hashes (code-point-sorted '
        'keys, compact separators, -0.0 normalized to 0.0). Regenerate with: '
        'dart run tools/diff_harness/canonical_hashes.dart --write',
    'fixtures': entries,
  };
  final text = '${const JsonEncoder.withIndent('  ').convert(document)}\n';

  if (args.contains('--write')) {
    final file = File.fromUri(Platform.script.resolve('vectors/canonical_hashes.json'));
    file.writeAsStringSync(text);
    stdout.writeln('Wrote ${file.path}');
  } else {
    stdout.write(text);
  }
}
