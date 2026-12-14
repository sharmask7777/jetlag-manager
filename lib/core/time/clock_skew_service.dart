import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/data/repositories/clock_anchor_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';

/// Method channel carrying the native monotonic clock (NFR-05):
/// Android `SystemClock.elapsedRealtime()`, iOS `ProcessInfo.systemUptime`,
/// each with a per-boot-session token (Android `boot_count` on API 28+,
/// iOS `kern.boottime`). Registered on every engine by
/// `jetlag_platform_plugin` (see that package's Dart constants).
const String clockChannelName = jetlagClockChannel;

/// One native monotonic reading: device uptime since boot plus the token
/// identifying that boot session.
@immutable
final class MonotonicReading {
  const new({required this.uptimeMs, required this.bootSessionId});

  final int uptimeMs;
  final String bootSessionId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MonotonicReading &&
          uptimeMs == other.uptimeMs &&
          bootSessionId == other.bootSessionId;

  @override
  int get hashCode => Object.hash(uptimeMs, bootSessionId);

  @override
  String toString() => 'MonotonicReading(uptimeMs: $uptimeMs, bootSessionId: $bootSessionId)';
}

/// Source of monotonic device uptime. Production is
/// [MethodChannelMonotonicClockSource]; tests fake it.
abstract interface class MonotonicClockSource {
  Future<MonotonicReading> readMonotonic();
}

/// Reads [clockChannelName] `getMonotonic`, which the native sides answer
/// with `{uptimeMs: int, bootSessionId: String}`. Malformed payloads fail
/// loudly with a [FormatException] rather than being guessed at.
final class MethodChannelMonotonicClockSource implements MonotonicClockSource {
  const new({this.channel = const MethodChannel(clockChannelName)});

  final MethodChannel channel;

  @override
  Future<MonotonicReading> readMonotonic() async {
    final result = await channel.invokeMapMethod<String, Object?>('getMonotonic');
    final uptimeMs = result?['uptimeMs'];
    final bootSessionId = result?['bootSessionId'];
    if (uptimeMs is! int || bootSessionId is! String) {
      throw FormatException(
        'jetlag_manager/clock getMonotonic returned a malformed payload: $result '
        '(expected {uptimeMs: int, bootSessionId: String})',
      );
    }
    return MonotonicReading(uptimeMs: uptimeMs, bootSessionId: bootSessionId);
  }
}

/// Runs the NFR-05 tamper check: reads the native monotonic clock, compares
/// it with the persisted anchor via [evaluateClockAnchor], and persists the
/// outcome per the guard's contract (advance trust on trusted/reset, never
/// on tampered, never write anything when the source is unavailable).
final class ClockSkewService {
  const new({required this.anchors, required this.monotonic, required this.nowUtcMs});

  final ClockAnchorRepository anchors;
  final MonotonicClockSource monotonic;
  final NowUtcMsProvider nowUtcMs;

  ///_checks the wall clock right now. A missing/failing native channel is
  /// reported as [ClockGuardUnavailable] (desktop, tests, handler bugs are
  /// "no evidence", never a tamper alarm and never a silent trust).
  Future<ClockGuardResult> checkNow() async {
    final MonotonicReading reading;
    try {
      reading = await monotonic.readMonotonic();
    } on MissingPluginException {
      return const ClockGuardUnavailable();
    } on PlatformException {
      return const ClockGuardUnavailable();
    }
    final now = nowUtcMs();
    final stored = await anchors.get();
    if (stored == null) {
      // First ever reading: nothing to compare against, so anchor and report
      // a reset (subsequent checks within this boot compare properly).
      final fresh = ClockAnchor(
        lastTrustedUtcMs: now,
        monotonicUptimeMs: reading.uptimeMs,
        bootSessionId: reading.bootSessionId,
      );
      await anchors.save(fresh);
      return ClockAnchorReset(anchor: fresh);
    }
    final result = evaluateClockAnchor(
      anchor: stored,
      nowUtcMs: now,
      nowMonoMs: reading.uptimeMs,
      bootSessionId: reading.bootSessionId,
    );
    if (result is ClockTampered) {
      return result;
    }
    // Trusted or reset: persist the anchor the verdict carries.
    await anchors.save(switch (result) {
      ClockTrusted(:final anchor) => anchor,
      ClockAnchorReset(:final anchor) => anchor,
      ClockTampered() || ClockGuardUnavailable() => stored,
    });
    return result;
  }
}
