import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';

void main() {
  const minuteMs = Duration.millisecondsPerMinute;
  final baseUtc = DateTime.utc(2026, 6, 1, 12).millisecondsSinceEpoch;
  const baseMono = 3600000; // 1 h after boot
  const bootA = 'boot-A';

  ClockAnchor anchorAt({String boot = bootA}) =>
      ClockAnchor(lastTrustedUtcMs: baseUtc, monotonicUptimeMs: baseMono, bootSessionId: boot);

  group('evaluateClockAnchor within one boot session', () {
    test('no wall-clock jump is trusted and the anchor refreshes', () {
      // Both clocks advance 60 min: skew 0.
      final result = evaluateClockAnchor(
        anchor: anchorAt(),
        nowUtcMs: baseUtc + 60 * minuteMs,
        nowMonoMs: baseMono + 60 * minuteMs,
        bootSessionId: bootA,
      );
      expect(result, isA<ClockTrusted>());
      final trusted = result as ClockTrusted;
      expect(trusted.anchor.lastTrustedUtcMs, baseUtc + 60 * minuteMs);
      expect(trusted.anchor.monotonicUptimeMs, baseMono + 60 * minuteMs);
      expect(trusted.anchor.bootSessionId, bootA);
    });

    test('6-minute forward wall jump is tampering', () {
      // Wall advances 66 min while monotonic advances 60 min: skew +6 min.
      final result = evaluateClockAnchor(
        anchor: anchorAt(),
        nowUtcMs: baseUtc + 66 * minuteMs,
        nowMonoMs: baseMono + 60 * minuteMs,
        bootSessionId: bootA,
      );
      expect(result, isA<ClockTampered>());
      final tampered = result as ClockTampered;
      expect(tampered.skewMs, 6 * minuteMs);
      // The trusted anchor must NOT advance on tampering.
      expect(tampered.anchor, anchorAt());
    });

    test('3-minute wall jump stays trusted (within 5-minute tolerance)', () {
      final result = evaluateClockAnchor(
        anchor: anchorAt(),
        nowUtcMs: baseUtc + 63 * minuteMs,
        nowMonoMs: baseMono + 60 * minuteMs,
        bootSessionId: bootA,
      );
      expect(result, isA<ClockTrusted>());
    });

    test('exactly 5 minutes of skew is still trusted (threshold is exclusive)', () {
      final result = evaluateClockAnchor(
        anchor: anchorAt(),
        nowUtcMs: baseUtc + 65 * minuteMs,
        nowMonoMs: baseMono + 60 * minuteMs,
        bootSessionId: bootA,
      );
      expect(result, isA<ClockTrusted>());
    });

    test('backward wall jump beyond tolerance is tampering', () {
      // Wall advances only 50 min while monotonic advances 60 min: the
      // device clock was set back by 10 min relative to uptime.
      final result = evaluateClockAnchor(
        anchor: anchorAt(),
        nowUtcMs: baseUtc + 50 * minuteMs,
        nowMonoMs: baseMono + 60 * minuteMs,
        bootSessionId: bootA,
      );
      expect(result, isA<ClockTampered>());
      expect((result as ClockTampered).skewMs, -10 * minuteMs);
    });
  });

  group('evaluateClockAnchor across a reboot', () {
    test('different boot session resets the anchor without a tamper alarm', () {
      // After reboot monotonic restarts near zero and wall time may differ
      // arbitrarily; this must re-anchor, not alarm.
      final result = evaluateClockAnchor(
        anchor: anchorAt(),
        nowUtcMs: baseUtc + 66 * minuteMs,
        nowMonoMs: 42000,
        bootSessionId: 'boot-B',
      );
      expect(result, isA<ClockAnchorReset>());
      final reset = result as ClockAnchorReset;
      expect(reset.anchor.lastTrustedUtcMs, baseUtc + 66 * minuteMs);
      expect(reset.anchor.monotonicUptimeMs, 42000);
      expect(reset.anchor.bootSessionId, 'boot-B');
    });
  });

  group('isClockTampered pure helper', () {
    bool tamper({required int dWallMin, required int dMonoMin}) => isClockTampered(
      lastTrustedUtcMs: baseUtc,
      lastMonoMs: baseMono,
      nowUtcMs: baseUtc + dWallMin * minuteMs,
      nowMonoMs: baseMono + dMonoMin * minuteMs,
    );

    test('6-minute discrepancy -> true', () => expect(tamper(dWallMin: 66, dMonoMin: 60), isTrue));

    test(
      '3-minute discrepancy -> false',
      () => expect(tamper(dWallMin: 63, dMonoMin: 60), isFalse),
    );

    test('exactly 5 minutes -> false; 5 minutes + 1 ms -> true', () {
      expect(tamper(dWallMin: 65, dMonoMin: 60), isFalse);
      expect(
        isClockTampered(
          lastTrustedUtcMs: baseUtc,
          lastMonoMs: baseMono,
          nowUtcMs: baseUtc + 65 * minuteMs + 1,
          nowMonoMs: baseMono + 60 * minuteMs,
        ),
        isTrue,
      );
    });

    test(
      'negative discrepancy beyond tolerance -> true',
      () => expect(tamper(dWallMin: 54, dMonoMin: 60), isTrue),
    );
  });

  group('ClockAnchor value semantics', () {
    test('equal fields compare equal with equal hashCodes', () {
      expect(anchorAt(), anchorAt());
      expect(anchorAt().hashCode, anchorAt().hashCode);
    });

    test('different boot session compares unequal', () {
      expect(anchorAt(), isNot(anchorAt(boot: 'boot-B')));
    });

    test('refreshed() advances both clocks but keeps the boot session', () {
      final refreshed = anchorAt().refreshed(utcMs: baseUtc + 1000, monoMs: baseMono + 1000);
      expect(refreshed.lastTrustedUtcMs, baseUtc + 1000);
      expect(refreshed.monotonicUptimeMs, baseMono + 1000);
      expect(refreshed.bootSessionId, bootA);
    });

    test('toString renders all three persisted fields', () {
      final text = anchorAt().toString();
      expect(text, contains('lastTrustedUtcMs: $baseUtc'));
      expect(text, contains('monotonicUptimeMs: $baseMono'));
      expect(text, contains('bootSessionId: $bootA'));
    });

    test('threshold constant is 5 minutes (NFR-05)', () {
      expect(clockSkewThresholdMs, 5 * minuteMs);
    });
  });
}
