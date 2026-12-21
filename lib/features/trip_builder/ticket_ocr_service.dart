/// On-device flight-ticket capture + OCR seam.
///
/// Production talks to the `jetlag_manager/ticket_ocr` channel implemented in
/// `jetlag_platform_plugin` (Apple Vision on iOS, ML Kit on Android). The
/// captured photo never leaves the device and is discarded by the native
/// side after recognition; this layer only receives text.
library;

import 'package:flutter/services.dart';
import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';

/// Outcome of [TicketOcrService.captureAndRecognize].
sealed class TicketOcrResult {
  const new();
}

/// The camera capture produced text (possibly empty when nothing legible was
/// found). [rawText] is the full recognized text; [lines] preserves the
/// native top-to-bottom line order for the parser.
final class TicketOcrSuccess extends TicketOcrResult {
  const new({required this.rawText, required this.lines});

  final String rawText;
  final List<String> lines;
}

/// The user dismissed the camera without taking a photo.
final class TicketOcrCancelled extends TicketOcrResult {
  const new();
}

/// Camera permission was denied; manual leg entry remains available.
final class TicketOcrPermissionDenied extends TicketOcrResult {
  const new();
}

/// OCR could not run (no camera, simulator, missing plugin, malformed native
/// payload, or a platform error). [reason] is an optional human-readable
/// explanation for the UI.
final class TicketOcrUnavailable extends TicketOcrResult {
  const new([this.reason]);

  final String? reason;

  @override
  String toString() => reason == null ? 'TicketOcrUnavailable' : 'TicketOcrUnavailable: $reason';
}

/// Ticket capture + on-device text recognition seam. Implementations never
/// throw: every failure maps to a typed [TicketOcrResult].
abstract interface class TicketOcrService {
  Future<TicketOcrResult> captureAndRecognize();
}

/// Production implementation over the native
/// [jetlagTicketOcrChannel] `captureAndScanText` method.
final class MethodChannelTicketOcrService implements TicketOcrService {
  const new({this.channel = const MethodChannel(jetlagTicketOcrChannel)});

  final MethodChannel channel;

  @override
  Future<TicketOcrResult> captureAndRecognize() async {
    final Object? payload;
    try {
      payload = await channel.invokeMethod<Object?>(jetlagTicketOcrMethod);
    } on MissingPluginException {
      return const TicketOcrUnavailable('ticket OCR is not available on this platform');
    } on PlatformException catch (error) {
      return TicketOcrUnavailable(_platformErrorMessage(error));
    } on Object catch (error) {
      return TicketOcrUnavailable('ticket OCR failed: $error');
    }
    return _mapPayload(payload);
  }

  TicketOcrResult _mapPayload(Object? payload) {
    if (payload is! Map<Object?, Object?>) {
      return const TicketOcrUnavailable('malformed ticket OCR response');
    }
    final status = payload['status'];
    if (status is! String) {
      return const TicketOcrUnavailable('malformed ticket OCR response');
    }
    return switch (status) {
      'ok' => _mapSuccess(payload),
      'cancelled' => const TicketOcrCancelled(),
      'denied' => const TicketOcrPermissionDenied(),
      'unavailable' => _mapUnavailable(payload['reason']),
      _ => TicketOcrUnavailable('unknown ticket OCR status: $status'),
    };
  }

  TicketOcrResult _mapSuccess(Map<Object?, Object?> payload) {
    final text = payload['text'];
    final rawText = text is String ? text : '';
    final lines = _parseLines(payload['lines'], rawText);
    return TicketOcrSuccess(rawText: text is String ? text : lines.join('\n'), lines: lines);
  }

  List<String> _parseLines(Object? value, String rawText) {
    if (value is List<Object?>) {
      final lines = <String>[];
      for (final entry in value) {
        if (entry is String) {
          lines.add(entry);
        } else if (entry != null) {
          lines.add(entry.toString());
        }
      }
      if (lines.isNotEmpty) {
        return List<String>.unmodifiable(lines);
      }
    }
    if (rawText.isEmpty) {
      return const [];
    }
    return List<String>.unmodifiable(rawText.split('\n'));
  }

  TicketOcrUnavailable _mapUnavailable(Object? reason) {
    if (reason is String && reason.trim().isNotEmpty) {
      return TicketOcrUnavailable(reason);
    }
    return const TicketOcrUnavailable();
  }

  String _platformErrorMessage(PlatformException error) {
    final message = error.message;
    if (message != null && message.trim().isNotEmpty) {
      return message;
    }
    return 'ticket OCR failed (${error.code})';
  }
}

/// Deterministic test double for [TicketOcrService].
///
/// Returns [result] after [delay]; when [error] is set, throws it instead.
/// [callCount] tracks how many scans were requested.
final class FakeTicketOcrService implements TicketOcrService {
  new({this.result = const TicketOcrCancelled(), this.delay = Duration.zero, this.error});

  final TicketOcrResult result;
  final Duration delay;
  final Object? error;
  int callCount = 0;

  @override
  Future<TicketOcrResult> captureAndRecognize() async {
    callCount += 1;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    final failure = error;
    if (failure != null) {
      // Test doubles rethrow whatever the test configured, mirroring the real
      // channel's failure path even when the configured value is not an Error.
      // ignore: only_throw_errors
      throw failure;
    }
    return result;
  }
}
