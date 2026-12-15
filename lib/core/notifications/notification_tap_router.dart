import 'dart:async';
import 'dart:convert';

import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';

/// A notification-tap handler receiving the raw OS payload string (the
/// plugin's `onDidReceiveNotificationResponse` payload). Set at app init
/// (see `app.dart`); the production gateway forwards every plugin response
/// through [notificationTapHandlerRegistry].
typedef NotificationTapHandler = void Function(String? payload);

/// Shared holder for the app-installed [NotificationTapHandler].
///
/// The plugin instance is a process singleton, but the app constructs
/// gateway instances in several places (`main` bootstrap, the
/// `notificationGatewayProvider`, the background isolate), each calling
/// `initialize()` with a callback bound to that instance. Routing taps
/// through this registry — instead of an instance field — guarantees the
/// one handler installed at app init receives taps regardless of which
/// instance registered the plugin callback.
final class NotificationTapHandlerRegistry {
  /// The currently installed handler, or null when none is set.
  NotificationTapHandler? handler;

  /// Clears [candidate] only when it is still the installed handler, so a
  /// disposing widget cannot remove a successor's handler.
  void clearHandler(NotificationTapHandler candidate) {
    if (identical(handler, candidate)) {
      handler = null;
    }
  }

  /// Forwards a plugin-delivered [payload] to the installed handler;
  /// a no-op while no handler is installed (background isolate, tests).
  void dispatch(String? payload) => handler?.call(payload);
}

/// The process-wide tap-handler registry (see its class docs).
final NotificationTapHandlerRegistry notificationTapHandlerRegistry =
    NotificationTapHandlerRegistry();

/// Notification tap payload (design §2): JSON `{"planId":"...","blockId":...}`
/// where `blockId` is null for the rolling-scheduler sentinel (a sentinel
/// tap opens the plan, no block). The scheduler encodes with [encode];
/// taps decode with `NotificationPayload.decode`, which also tolerates
/// every payload shape v1.0.0 could have left pending in the OS:
///
/// - plain `'sentinel'` → both ids null (legacy sentinel);
/// - a bare block id → `blockId` only (legacy START/PRE_ALERT payloads);
/// - null/empty or malformed JSON → both ids null (garbage).
///
/// Decoding never throws.
final class NotificationPayload {
  const new({this.planId, this.blockId});

  /// Decodes [payload] per the tolerance table in the class docs.
  factory decode(String? payload) {
    final trimmed = payload?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == 'sentinel') {
      return const NotificationPayload();
    }
    if (!trimmed.startsWith('{')) {
      // Legacy bare block id (or garbage shorthand, resolved later).
      return NotificationPayload(blockId: trimmed);
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) {
        return const NotificationPayload();
      }
      return NotificationPayload(
        planId: _stringOrNull(decoded['planId'] ?? decoded['plan_id']),
        blockId: _blockIdOrNull(decoded['blockId'] ?? decoded['block_id']),
      );
    } on Object {
      return const NotificationPayload();
    }
  }

  /// Owning plan id, or null for legacy payloads that predate plan ids.
  final String? planId;

  /// Block id to open, or null for sentinel/plan-only payloads.
  final String? blockId;

  /// Encodes as `{"planId":"...","blockId":"..."|null}`.
  String encode() => jsonEncode({'planId': planId, 'blockId': blockId});

  static String? _stringOrNull(Object? value) {
    if (value is! String || value.isEmpty) {
      return null;
    }
    return value;
  }

  static String? _blockIdOrNull(Object? value) {
    final blockId = _stringOrNull(value);
    // A JSON sentinel variant (`"blockId":"sentinel"`) is block-less.
    return blockId == 'sentinel' ? null : blockId;
  }
}

/// Resolves notification payloads to go_router locations:
///
/// - a resolvable plan (preferred) or block yields
///   `/trips/<tripId>/plan` plus `?block=<blockId>` when the payload
///   carries a block;
/// - anything unresolvable (legacy sentinel, garbage, deleted
///   plan/block/trip) yields the safe fallback `/trips`.
final class NotificationTapRouter {
  const new();

  /// Location for payloads that resolve to no live trip.
  static const String tripsFallback = '/trips';

  /// Synchronous resolution against in-memory lookups. Never throws on
  /// malformed payloads; lookup failures fall back to [tripsFallback].
  static String? routeForPayload(
    String? payload, {
    required String? Function(String blockId) tripIdForBlock,
    required String? Function(String planId) tripIdForPlan,
  }) {
    final decoded = NotificationPayload.decode(payload);
    var tripId = decoded.planId == null ? null : tripIdForPlan(decoded.planId!);
    tripId ??= decoded.blockId == null ? null : tripIdForBlock(decoded.blockId!);
    if (tripId == null || tripId.isEmpty) {
      return tripsFallback;
    }
    if (decoded.blockId == null) {
      return '/trips/$tripId/plan';
    }
    return '/trips/$tripId/plan?block=${Uri.encodeQueryComponent(decoded.blockId!)}';
  }

  /// Asynchronous variant of [routeForPayload] for repository lookups.
  static Future<String?> routeForPayloadAsync(
    String? payload, {
    required Future<String?> Function(String blockId) tripIdForBlock,
    required Future<String?> Function(String planId) tripIdForPlan,
  }) async {
    final decoded = NotificationPayload.decode(payload);
    var tripId = decoded.planId == null ? null : await tripIdForPlan(decoded.planId!);
    tripId ??= decoded.blockId == null ? null : await tripIdForBlock(decoded.blockId!);
    if (tripId == null || tripId.isEmpty) {
      return tripsFallback;
    }
    if (decoded.blockId == null) {
      return '/trips/$tripId/plan';
    }
    return '/trips/$tripId/plan?block=${Uri.encodeQueryComponent(decoded.blockId!)}';
  }

  /// Resolves [payload] against [planRepository] (plan→trip, then
  /// block→trip for legacy payloads). Always returns a location.
  static Future<String> resolveWithRepository(
    String? payload,
    PlanRepository planRepository,
  ) async {
    final route = await routeForPayloadAsync(
      payload,
      tripIdForBlock: planRepository.getTripIdForBlock,
      tripIdForPlan: planRepository.getTripIdForPlan,
    );
    return route ?? tripsFallback;
  }
}

/// Routes tap payloads to locations with double-delivery protection:
///
/// - foreground taps ([handlePayload]) resolve and route live, but the
///   same payload re-delivered within the dedup window (the plugin can fire
///   the callback for a cold-start tap that launch-details also reports)
///   is suppressed; a genuine later re-tap routes again;
/// - the cold-start launch payload ([handleLaunchPayload]) is consumed
///   exactly once per dispatcher, however often it is checked.
final class NotificationTapDispatcher {
  new({
    required this._resolveRoute,
    required this._onRoute,
    Duration dedupWindow = const Duration(seconds: 2),
    NowUtcMsProvider? nowUtcMs,
  }) : _dedupWindowMs = dedupWindow.inMilliseconds,
       _nowUtcMs = nowUtcMs ?? systemNowUtcMs;

  final Future<String?> Function(String? payload) _resolveRoute;
  final void Function(String route) _onRoute;
  final int _dedupWindowMs;
  final NowUtcMsProvider _nowUtcMs;

  bool _launchConsumed = false;
  String? _lastPayload;
  int? _lastHandledMs;

  /// Whether the cold-start launch payload has been consumed (once).
  bool get launchConsumed => _launchConsumed;

  /// Handles a foreground (or callback-delivered) tap [payload];
  /// null/empty payloads route nowhere.
  Future<void> handlePayload(String? payload) async {
    if (payload == null || payload.isEmpty) {
      return;
    }
    final now = _nowUtcMs();
    if (_lastPayload == payload &&
        _lastHandledMs != null &&
        now - _lastHandledMs! < _dedupWindowMs) {
      return;
    }
    _lastPayload = payload;
    _lastHandledMs = now;
    final route = await _resolveRoute(payload);
    if (route == null) {
      return;
    }
    _onRoute(route);
  }

  /// Handles the cold-start launch [payload] exactly once.
  Future<void> handleLaunchPayload(String? payload) async {
    if (_launchConsumed) {
      return;
    }
    _launchConsumed = true;
    await handlePayload(payload);
  }
}
