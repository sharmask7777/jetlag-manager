import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_ocr_service.dart';
import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';

/// Channel whose invocation throws a non-platform error, to exercise the
/// service's catch-all failure mapping.
final class _ThrowingTicketOcrChannel extends MethodChannel {
  const new() : super(jetlagTicketOcrChannel);

  @override
  Future<T?> invokeMethod<T>(String method, [Object? arguments]) async {
    throw StateError('unexpected failure');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(jetlagTicketOcrChannel);
  const service = MethodChannelTicketOcrService();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  void respondWith(Object? payload) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, jetlagTicketOcrMethod);
      return payload;
    });
  }

  group('MethodChannelTicketOcrService payload mapping', () {
    test('maps ok payload with text and lines', () async {
      respondWith(<String, Object?>{
        'status': 'ok',
        'text': 'BLR to LHR\nAI 101',
        'lines': <String>['BLR to LHR', 'AI 101'],
      });

      final result = await service.captureAndRecognize();

      expect(result, isA<TicketOcrSuccess>());
      final success = result as TicketOcrSuccess;
      expect(success.rawText, 'BLR to LHR\nAI 101');
      expect(success.lines, ['BLR to LHR', 'AI 101']);
    });

    test('ok without lines splits raw text on newlines', () async {
      respondWith(<String, Object?>{'status': 'ok', 'text': 'Line one\nLine two'});

      final success = await service.captureAndRecognize() as TicketOcrSuccess;

      expect(success.rawText, 'Line one\nLine two');
      expect(success.lines, ['Line one', 'Line two']);
    });

    test('ok with invalid lines type falls back to splitting raw text', () async {
      respondWith(<String, Object?>{'status': 'ok', 'text': 'A\nB', 'lines': 'not-a-list'});

      final success = await service.captureAndRecognize() as TicketOcrSuccess;

      expect(success.lines, ['A', 'B']);
    });

    test('ok with empty lines list falls back to splitting raw text', () async {
      respondWith(<String, Object?>{'status': 'ok', 'text': 'A\nB', 'lines': <Object?>[]});

      final success = await service.captureAndRecognize() as TicketOcrSuccess;

      expect(success.lines, ['A', 'B']);
    });

    test('ok without text falls back to joined lines', () async {
      respondWith(<String, Object?>{
        'status': 'ok',
        'lines': <Object?>['BLR → LHR', 'AI 101'],
      });

      final success = await service.captureAndRecognize() as TicketOcrSuccess;

      expect(success.rawText, 'BLR → LHR\nAI 101');
      expect(success.lines, ['BLR → LHR', 'AI 101']);
    });

    test('ok with non-string text falls back to joined lines', () async {
      respondWith(<String, Object?>{
        'status': 'ok',
        'text': 42,
        'lines': <Object?>['first', 'second'],
      });

      final success = await service.captureAndRecognize() as TicketOcrSuccess;

      expect(success.rawText, 'first\nsecond');
      expect(success.lines, ['first', 'second']);
    });

    test('ok coerces non-string line entries and drops nulls', () async {
      respondWith(<String, Object?>{
        'status': 'ok',
        'text': 7,
        'lines': <Object?>['first', 2, null, 'third'],
      });

      final success = await service.captureAndRecognize() as TicketOcrSuccess;

      expect(success.lines, ['first', '2', 'third']);
      expect(success.rawText, 'first\n2\nthird');
    });

    test('ok with no text and no lines returns empty success', () async {
      respondWith(<String, Object?>{'status': 'ok', 'text': 'ignored', 'lines': <Object?>[]});
      // Text present but empty lines: lines derive from text.
      final fromText = await service.captureAndRecognize() as TicketOcrSuccess;
      expect(fromText.rawText, 'ignored');
      expect(fromText.lines, ['ignored']);

      respondWith(<String, Object?>{'status': 'ok'});
      final empty = await service.captureAndRecognize() as TicketOcrSuccess;
      expect(empty.rawText, '');
      expect(empty.lines, isEmpty);
    });

    test('maps cancelled status', () async {
      respondWith(<String, Object?>{'status': 'cancelled'});

      expect(await service.captureAndRecognize(), isA<TicketOcrCancelled>());
    });

    test('maps denied status', () async {
      respondWith(<String, Object?>{'status': 'denied'});

      expect(await service.captureAndRecognize(), isA<TicketOcrPermissionDenied>());
    });

    test('maps unavailable status with reason', () async {
      respondWith(<String, Object?>{'status': 'unavailable', 'reason': 'no camera on simulator'});

      final result = await service.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, 'no camera on simulator');
      expect(result.toString(), 'TicketOcrUnavailable: no camera on simulator');
    });

    test('maps unavailable status without reason', () async {
      respondWith(<String, Object?>{'status': 'unavailable'});

      final withMissingReason = await service.captureAndRecognize() as TicketOcrUnavailable;
      expect(withMissingReason.reason, isNull);
      expect(withMissingReason.toString(), 'TicketOcrUnavailable');

      respondWith(<String, Object?>{'status': 'unavailable', 'reason': '   '});
      final withBlankReason = await service.captureAndRecognize() as TicketOcrUnavailable;
      expect(withBlankReason.reason, isNull);

      respondWith(<String, Object?>{'status': 'unavailable', 'reason': 9});
      final withNonStringReason = await service.captureAndRecognize() as TicketOcrUnavailable;
      expect(withNonStringReason.reason, isNull);
    });

    test('non-map payload maps to unavailable', () async {
      respondWith('not a map');

      final result = await service.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, contains('malformed'));
    });

    test('missing status maps to unavailable', () async {
      respondWith(<String, Object?>{'status': null});

      final result = await service.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, contains('malformed'));
    });

    test('unknown status maps to unavailable', () async {
      respondWith(<String, Object?>{'status': 'weird'});

      final result = await service.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, contains('weird'));
    });
  });

  group('MethodChannelTicketOcrService error handling', () {
    test('missing native plugin maps to unavailable', () async {
      // No mock handler registered: invokeMethod throws MissingPluginException.
      final result = await service.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, contains('not available'));
    });

    test('PlatformException maps to unavailable with its message', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'CAMERA_ERROR', message: 'camera exploded');
      });

      final result = await service.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, 'camera exploded');
    });

    test('PlatformException without message falls back to its code', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'CAMERA_ERROR');
      });

      final result = await service.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, contains('CAMERA_ERROR'));
    });

    test('unexpected error maps to unavailable instead of throwing', () async {
      const throwingService = MethodChannelTicketOcrService(channel: _ThrowingTicketOcrChannel());

      final result = await throwingService.captureAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, contains('unexpected failure'));
    });
  });

  group('FakeTicketOcrService', () {
    test('defaults to cancelled and counts calls', () async {
      final fake = FakeTicketOcrService();

      expect(await fake.captureAndRecognize(), isA<TicketOcrCancelled>());
      expect(fake.callCount, 1);

      await fake.captureAndRecognize();
      expect(fake.callCount, 2);
    });

    test('returns configured result', () async {
      const configured = TicketOcrSuccess(rawText: 'hello', lines: ['hello']);
      final fake = FakeTicketOcrService(result: configured);

      expect(await fake.captureAndRecognize(), same(configured));
    });

    test('honors configured delay', () async {
      const delay = Duration(milliseconds: 20);
      final fake = FakeTicketOcrService(delay: delay);
      final stopwatch = Stopwatch()..start();

      await fake.captureAndRecognize();
      stopwatch.stop();

      expect(stopwatch.elapsed, greaterThanOrEqualTo(delay));
    });

    test('throws configured error', () async {
      final fake = FakeTicketOcrService(
        error: PlatformException(code: 'BOOM', message: 'fail'),
      );

      await expectLater(fake.captureAndRecognize(), throwsA(isA<PlatformException>()));
      expect(fake.callCount, 1);
    });
  });

  group('upload and file methods', () {
    test('pickAndRecognize invokes pickAndScanFile and maps ok payload', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, jetlagTicketOcrUploadMethod);
        return <String, Object?>{
          'status': 'ok',
          'text': 'DEL → SFO',
          'lines': <String>['DEL → SFO'],
        };
      });

      final success = await service.pickAndRecognize() as TicketOcrSuccess;

      expect(success.rawText, 'DEL → SFO');
      expect(success.lines, ['DEL → SFO']);
    });

    test('recognizeFile sends the path and maps cancelled', () async {
      Object? sentPath;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, jetlagTicketOcrFileMethod);
        sentPath = (call.arguments as Map<Object?, Object?>)['path'];
        return <String, Object?>{'status': 'cancelled'};
      });

      expect(await service.recognizeFile('/tmp/ticket.pdf'), isA<TicketOcrCancelled>());
      expect(sentPath, '/tmp/ticket.pdf');
    });

    test('upload PlatformException maps to unavailable', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'OCR_BUSY', message: 'A ticket scan is already in progress');
      });

      final result = await service.pickAndRecognize() as TicketOcrUnavailable;

      expect(result.reason, 'A ticket scan is already in progress');
    });

    test('fake tracks camera, upload and file calls separately', () async {
      final fake = FakeTicketOcrService(
        uploadResult: const TicketOcrUnavailable('no picker'),
        fileResult: const TicketOcrSuccess(rawText: 'ok', lines: ['ok']),
      );

      await fake.captureAndRecognize();
      await fake.pickAndRecognize();
      await fake.recognizeFile('/tmp/a.pdf');

      expect(fake.callCount, 1);
      expect(fake.uploadCallCount, 1);
      expect(fake.fileCallCount, 1);
      expect(fake.lastFilePath, '/tmp/a.pdf');
    });
  });

  test('ticketOcrServiceProvider defaults to MethodChannelTicketOcrService', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(ticketOcrServiceProvider), isA<MethodChannelTicketOcrService>());
  });
}
