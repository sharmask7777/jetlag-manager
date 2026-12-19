import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:circadian_engine/circadian_engine.dart';
import 'package:ffi/ffi.dart';
import 'package:test/test.dart';

void main() {
  group('ce-ffi C ABI safety & error handling', () {
    test('ce_is_valid_sleep_window validates [0, 1439] bounds', () {
      expect(isValidSleepWindowFfi(22 * 60, 6 * 60), isTrue);
      expect(isValidSleepWindowFfi(-1, 6 * 60), isFalse);
      expect(isValidSleepWindowFfi(22 * 60, 1440), isFalse);
      expect(isValidSleepWindowFfi(0, 0), isFalse);
    });

    test('ce_free_buffer is a no-op on null or zero length', () {
      ceFreeBufferNative(ffi.nullptr, 0);
      ceFreeBufferNative(ffi.nullptr, 16);
    });

    test('null pointer with non-zero length returns INVALID_ARGUMENT', () {
      using((arena) {
        final outPtr = arena<ffi.Pointer<ffi.Uint8>>();
        final outLen = arena<ffi.Size>();
        final status = ceSolveTripJsonNative(
          ffi.nullptr,
          10,
          outPtr,
          outLen,
        );
        try {
          expect(status, equals(ceFfiStatusInvalidArgument));
          expect(outPtr.value, isNot(equals(ffi.nullptr)));
          expect(outLen.value, greaterThan(0));
        } finally {
          ceFreeBufferNative(outPtr.value, outLen.value);
        }
      });
    });

    test('oversized (>16 MB) payload returns INVALID_ARGUMENT', () {
      using((arena) {
        final outPtr = arena<ffi.Pointer<ffi.Uint8>>();
        final outLen = arena<ffi.Size>();
        const oversizedLen = 16 * 1024 * 1024 + 1;
        final status = ceSolveTripJsonNative(
          ffi.nullptr,
          oversizedLen,
          outPtr,
          outLen,
        );
        try {
          expect(status, equals(ceFfiStatusInvalidArgument));
        } finally {
          ceFreeBufferNative(outPtr.value, outLen.value);
        }
      });
    });

    test('invalid UTF-8 bytes return INVALID_ARGUMENT', () {
      using((arena) {
        final badBytes = Uint8List.fromList([0xFF, 0xFE, 0xFD]);
        final reqPtr = arena<ffi.Uint8>(badBytes.length);
        reqPtr.asTypedList(badBytes.length).setAll(0, badBytes);
        final outPtr = arena<ffi.Pointer<ffi.Uint8>>();
        final outLen = arena<ffi.Size>();

        final status = ceSolveTripJsonNative(
          reqPtr,
          badBytes.length,
          outPtr,
          outLen,
        );
        try {
          expect(status, equals(ceFfiStatusInvalidArgument));
        } finally {
          ceFreeBufferNative(outPtr.value, outLen.value);
        }
      });
    });

    test('malformed JSON and NaN/Infinity tokens return CODEC_ERROR', () {
      for (final raw in ['{not json', '{"x": NaN}', '{"x": Infinity}']) {
        using((arena) {
          final bytes = utf8.encode(raw);
          final reqPtr = arena<ffi.Uint8>(bytes.length);
          reqPtr.asTypedList(bytes.length).setAll(0, bytes);
          final outPtr = arena<ffi.Pointer<ffi.Uint8>>();
          final outLen = arena<ffi.Size>();

          final status = ceSolveTripJsonNative(
            reqPtr,
            bytes.length,
            outPtr,
            outLen,
          );
          try {
            expect(status, equals(ceFfiStatusCodecError));
          } finally {
            ceFreeBufferNative(outPtr.value, outLen.value);
          }
        });
      }
    });

    test('currentProfileClinicalWarningCodesFfi evaluates profile', () {
      const profile = ProfileSnapshot(
        sleepStartMin: 23 * 60,
        sleepEndMin: 7 * 60,
        chronotype: Chronotype.intermediate,
        useMelatonin: true,
        ageYears: 30,
        sex: Sex.female,
        clinicalScreen: ClinicalScreen(pregnantOrNursing: true),
      );
      final codes = currentProfileClinicalWarningCodesFfi(
        profile,
        includeUnconditionalMelatonin: true,
      );
      expect(codes, isNotEmpty);
    });

    test('computeTripPlanOfflineFfi runs in Isolate.run', () async {
      final nowMs = DateTime.utc(2026, 6, 1, 12).millisecondsSinceEpoch;
      final input = SolverInput(
        nowUtcMs: nowMs,
        replanFromNow: false,
        profile: const ProfileSnapshot(
          sleepStartMin: 23 * 60,
          sleepEndMin: 7 * 60,
          chronotype: Chronotype.intermediate,
          useMelatonin: true,
          ageYears: 30,
          sex: Sex.male,
        ),
        legs: [
          FlightLegUtc(
            originIata: 'JFK',
            destIata: 'LHR',
            depTzOffsetMin: -240,
            arrTzOffsetMin: 60,
            depUtcMs: nowMs + const Duration(days: 2).inMilliseconds,
            arrUtcMs:
                nowMs + const Duration(days: 2, hours: 7).inMilliseconds,
            tzdataVersion: '2026a',
          ),
        ],
        airportLocations: const {
          'JFK': AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
          'LHR': AirportLocation(lat: 51.4700, lon: -0.4543, elevationM: 25),
        },
      );
      final plan = await computeTripPlanOfflineFfi(input);
      expect(plan['blocks'], isNotEmpty);
    });
  });
}
