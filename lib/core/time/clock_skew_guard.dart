import 'package:flutter/foundation.dart' show immutable;

/// Maximum tolerated discrepancy between wall-clock and monotonic-clock
/// deltas before the discrepancy is treated as manual clock tampering
/// (NFR-05: detect tampering *exceeding* 5 minutes).
const int clockSkewThresholdMs = 5 * Duration.millisecondsPerMinute;

/// One persisted row of `clock_anchors` (spec §3.2): the last UTC instant
/// and monotonic uptime the app trusted, plus the boot session they belong
/// to (monotonic uptime resets on reboot, so the boot id is what makes
/// cross-reboot deltas meaningless). Task 7 persists this value; Task 12
/// supplies `nowMonoMs`/`bootSessionId` from the native monotonic source.
@immutable
final class ClockAnchor {
  const new({
    required this.lastTrustedUtcMs,
    required this.monotonicUptimeMs,
    required this.bootSessionId,
  });

  final int lastTrustedUtcMs;
  final int monotonicUptimeMs;
  final String bootSessionId;

  /// Same anchor advanced to a newly trusted reading (same boot session).
  ClockAnchor refreshed({required int utcMs, required int monoMs}) =>
      ClockAnchor(lastTrustedUtcMs: utcMs, monotonicUptimeMs: monoMs, bootSessionId: bootSessionId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClockAnchor &&
          lastTrustedUtcMs == other.lastTrustedUtcMs &&
          monotonicUptimeMs == other.monotonicUptimeMs &&
          bootSessionId == other.bootSessionId;

  @override
  int get hashCode => Object.hash(lastTrustedUtcMs, monotonicUptimeMs, bootSessionId);

  @override
  String toString() =>
      'ClockAnchor(lastTrustedUtcMs: $lastTrustedUtcMs, monotonicUptimeMs: $monotonicUptimeMs, '
      'bootSessionId: $bootSessionId)';
}

/// Outcome of [evaluateClockAnchor]. Persistence contract for the caller:
/// persist [ClockTrusted.anchor] and [ClockAnchorReset.anchor] as the new
/// `clock_anchors` row; on [ClockTampered] keep the existing row untouched
/// (never advance trust to a reading the guard just rejected).
sealed class ClockGuardResult {
  const new();
}

/// Wall and monotonic deltas agree within tolerance. [anchor] is the
/// refreshed anchor to persist.
final class ClockTrusted extends ClockGuardResult {
  const new({required this.anchor});

  final ClockAnchor anchor;
}

/// Wall and monotonic deltas disagree beyond tolerance within one boot
/// session: the OS clock was most likely set by hand. [anchor] is the
/// unchanged trusted anchor; [skewMs] is the signed
/// `Δwall - Δmono` (positive = wall clock jumped forward).
final class ClockTampered extends ClockGuardResult {
  const new({required this.anchor, required this.skewMs});

  final ClockAnchor anchor;
  final int skewMs;
}

/// The boot session changed, so the stored monotonic reading is meaningless.
/// [anchor] is the fresh anchor to persist; no alarm is raised.
final class ClockAnchorReset extends ClockGuardResult {
  const new({required this.anchor});

  final ClockAnchor anchor;
}

/// The monotonic source was unavailable (no native channel on this platform,
/// e.g. desktop/tests, or the channel failed). No anchor was read or written
/// and there is no evidence either way about the wall clock; the UI shows no
/// banner for this state.
final class ClockGuardUnavailable extends ClockGuardResult {
  const new();
}

/// Pure tamper test for callers that already hold raw readings: true when
/// `|(nowUtc - lastTrustedUtc) - (nowMono - lastMono)|` exceeds
/// [clockSkewThresholdMs]. Only meaningful within one boot session;
/// [evaluateClockAnchor] handles the reboot case.
bool isClockTampered({
  required int lastTrustedUtcMs,
  required int lastMonoMs,
  required int nowUtcMs,
  required int nowMonoMs,
}) {
  final skewMs = (nowUtcMs - lastTrustedUtcMs) - (nowMonoMs - lastMonoMs);
  return skewMs.abs() > clockSkewThresholdMs;
}

/// Compares the current readings ([nowUtcMs], [nowMonoMs], [bootSessionId],
/// supplied by Task 12's native monotonic channel) against the persisted
/// [anchor] and decides whether it is safe to trust the wall clock (NFR-05).
///
/// An empty incoming [bootSessionId] always resets: the platform failed to
/// identify its boot session, so no cross-reading skew math is meaningful —
/// including the degenerate empty-vs-empty case, which must never be treated
/// as "same boot session" (Task 12 wiring fix).
ClockGuardResult evaluateClockAnchor({
  required ClockAnchor anchor,
  required int nowUtcMs,
  required int nowMonoMs,
  required String bootSessionId,
}) {
  if (bootSessionId.isEmpty || bootSessionId != anchor.bootSessionId) {
    return ClockAnchorReset(
      anchor: ClockAnchor(
        lastTrustedUtcMs: nowUtcMs,
        monotonicUptimeMs: nowMonoMs,
        bootSessionId: bootSessionId,
      ),
    );
  }
  final skewMs = (nowUtcMs - anchor.lastTrustedUtcMs) - (nowMonoMs - anchor.monotonicUptimeMs);
  if (skewMs.abs() > clockSkewThresholdMs) {
    return ClockTampered(anchor: anchor, skewMs: skewMs);
  }
  return ClockTrusted(
    anchor: anchor.refreshed(utcMs: nowUtcMs, monoMs: nowMonoMs),
  );
}
