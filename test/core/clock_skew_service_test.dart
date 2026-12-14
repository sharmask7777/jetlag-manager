import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/core/time/clock_skew_service.dart';
import 'package:jetlag_manager/data/db/app_database.dart' hide ClockAnchor;
import 'package:jetlag_manager/data/repositories/clock_anchor_repository.dart';

final class FakeMonotonicClockSource implements MonotonicClockSource {
  MonotonicReading reading = const MonotonicReading(uptimeMs: 0, bootSessionId: '');
  Object? error;

  @override
  Future<MonotonicReading> readMonotonic() async {
    final failure = error;
    if (failure != null) {
      // The fake rethrows whatever the test configured (plugin or platform
      // errors, exactly like the real channel would).
      // ignore: only_throw_errors
      throw failure;
    }
    return reading;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const minuteMs = Duration.millisecondsPerMinute;
  final baseUtc = DateTime.utc(2026, 6, 1, 12).millisecondsSinceEpoch;
  const baseMono = 3600000;

  late AppDatabase db;
  late ClockAnchorRepository anchors;
  late FakeMonotonicClockSource source;
  late ClockSkewService service;
  late int nowMs;

  setUp(() async {
    db = AppDatabase.memory();
    addTearDown(db.close);
    anchors = ClockAnchorRepository(db);
    source = FakeMonotonicClockSource();
    nowMs = baseUtc;
    service = ClockSkewService(anchors: anchors, monotonic: source, nowUtcMs: () => nowMs);
  });

  ClockAnchor anchor({int? utc, int? mono, String boot = 'boot-A'}) => ClockAnchor(
    lastTrustedUtcMs: utc ?? baseUtc,
    monotonicUptimeMs: mono ?? baseMono,
    bootSessionId: boot,
  );

  test('first run stores a fresh anchor and reports a reset (no prior trust)', () async {
    source.reading = const MonotonicReading(uptimeMs: baseMono, bootSessionId: 'boot-A');

    final result = await service.checkNow();

    expect(result, isA<ClockAnchorReset>());
    expect((result as ClockAnchorReset).anchor, anchor());
    expect(await anchors.get(), anchor());
  });

  test('matching wall/monotonic advance is trusted and refreshes the anchor', () async {
    await anchors.save(anchor());
    source.reading = const MonotonicReading(
      uptimeMs: baseMono + 60 * minuteMs,
      bootSessionId: 'boot-A',
    );
    nowMs = baseUtc + 60 * minuteMs;

    final result = await service.checkNow();

    expect(result, isA<ClockTrusted>());
    expect(
      await anchors.get(),
      anchor(utc: baseUtc + 60 * minuteMs, mono: baseMono + 60 * minuteMs),
    );
  });

  test('6-minute wall jump within one boot is tampering; stored anchor untouched', () async {
    await anchors.save(anchor());
    source.reading = const MonotonicReading(
      uptimeMs: baseMono + 60 * minuteMs,
      bootSessionId: 'boot-A',
    );
    nowMs = baseUtc + 66 * minuteMs;

    final result = await service.checkNow();

    expect(result, isA<ClockTampered>());
    expect((result as ClockTampered).skewMs, 6 * minuteMs);
    // Never advance trust to a rejected reading.
    expect(await anchors.get(), anchor());
  });

  test('reboot (new boot session) resets instead of alarming', () async {
    await anchors.save(anchor());
    source.reading = const MonotonicReading(uptimeMs: 42000, bootSessionId: 'boot-B');
    nowMs = baseUtc + 66 * minuteMs;

    final result = await service.checkNow();

    expect(result, isA<ClockAnchorReset>());
    expect(await anchors.get(), anchor(utc: baseUtc + 66 * minuteMs, mono: 42000, boot: 'boot-B'));
  });

  test('empty boot session id is always a reset, never a tamper verdict', () async {
    await anchors.save(anchor());
    source.reading = const MonotonicReading(uptimeMs: baseMono + 60 * minuteMs, bootSessionId: '');
    nowMs = baseUtc + 66 * minuteMs; // Would be +6m tampering with a real boot id.

    final first = await service.checkNow();
    expect(first, isA<ClockAnchorReset>());
    expect((await anchors.get())!.bootSessionId, '');

    // Even anchor-to-anchor with empty ids never performs skew math.
    nowMs = baseUtc + 3 * 60 * minuteMs;
    source.reading = const MonotonicReading(uptimeMs: baseMono + 10 * minuteMs, bootSessionId: '');
    final second = await service.checkNow();
    expect(second, isA<ClockAnchorReset>());
  });

  test('evaluateClockAnchor also treats an empty incoming boot id as reset (pure)', () {
    final result = evaluateClockAnchor(
      anchor: anchor(),
      nowUtcMs: baseUtc + 66 * minuteMs,
      nowMonoMs: baseMono + 60 * minuteMs,
      bootSessionId: '',
    );
    expect(result, isA<ClockAnchorReset>());
  });

  test('unavailable monotonic channel yields Unavailable and writes nothing', () async {
    await anchors.save(anchor());
    source.error = MissingPluginException('no clock channel');
    nowMs = baseUtc + 60 * minuteMs;

    expect(await service.checkNow(), isA<ClockGuardUnavailable>());
    expect(await anchors.get(), anchor());

    source.error = PlatformException(code: 'CLOCK_ERROR', message: 'boom');
    expect(await service.checkNow(), isA<ClockGuardUnavailable>());
    expect(await anchors.get(), anchor());
  });

  group('MethodChannelMonotonicClockSource', () {
    const channel = MethodChannel(clockChannelName);
    const source = MethodChannelMonotonicClockSource();

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });

    test('parses uptimeMs/bootSessionId from the native map', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          expect(call.method, 'getMonotonic');
          return <String, Object?>{'uptimeMs': 123456, 'bootSessionId': 'boot-7'};
        },
      );

      final reading = await source.readMonotonic();

      expect(reading.uptimeMs, 123456);
      expect(reading.bootSessionId, 'boot-7');
    });

    test('malformed native payloads fail loudly with FormatException', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          return const <String, Object?>{'uptimeMs': 'soon', 'bootSessionId': 'boot-7'};
        },
      );
      await expectLater(source.readMonotonic(), throwsFormatException);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => null,
      );
      await expectLater(source.readMonotonic(), throwsFormatException);
    });
  });
}
