import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:jetlag_manager/core/notifications/notification_tap_router.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:timezone/timezone.dart' as tz;

/// OS notification-permission state as the permission flow needs it.
///
/// The plugin APIs cannot always distinguish "never asked" from "denied"
/// (Android `areNotificationsEnabled()` is a bare bool; iOS
/// `checkPermissions()` collapses both to all-false), so the production
/// adapter reports only [authorized] vs [notDetermined] and the Dart
/// service layer resolves [denied] via the persisted asked-flag.
enum NotificationPermissionStatus { authorized, denied, notDetermined }

/// The slice of `flutter_local_notifications` the rolling scheduler needs,
/// behind an interface so scheduler logic is unit-testable with a fake
/// (Task 12): scheduling is UTC-anchored epoch milliseconds in, exactness
/// is a plain bool, and Android/iOS plugin specifics stay in the adapter.
abstract interface class NotificationGateway {
  /// Initializes the underlying plugin (icons, permission posture). Safe to
  /// call repeatedly (app start, every background top-up).
  Future<void> initialize();

  /// Whether exact alarm timing is available. Android reports the real
  /// `SCHEDULE_EXACT_ALARM` grant; iOS has no such gate and reports true.
  Future<bool> canScheduleExactNotifications();

  /// Schedules (or replaces) notification [id] for [triggerUtcMs].
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required int triggerUtcMs,
    required bool exact,
    String? payload,
  });

  /// Cancels notification [id] if still pending.
  Future<void> cancel(int id);

  /// OS-pending notification ids (with payloads) as the OS currently holds
  /// them — the scheduler diffs this against its ledger every pass and
  /// cancels orphans / reschedules missing rows (ledger↔OS convergence).
  Future<List<({int id, String? payload})>> pendingNotificationRequests();

  /// Asks the OS for notification permission (Android 13+ prompt, iOS
  /// authorization alert+badge+sound).
  Future<void> requestNotificationsPermission();

  /// Current OS permission status: Android via `areNotificationsEnabled()`,
  /// iOS via `checkPermissions()` (provisional counts as authorized — those
  /// alerts still deliver, quietly). Throws [StateError] where no platform
  /// implementation is available (desktop/tests); callers fail open.
  Future<NotificationPermissionStatus> notificationPermissionStatus();
}

/// Cold-start tap seam, implemented only by the production plugin gateway
/// (kept off [NotificationGateway] so existing gateway fakes stay valid).
/// The app layer checks it once after init when present.
abstract interface class NotificationLaunchPayloadGateway {
  /// Payload of the notification that launched the app, when the app was
  /// cold-started by a notification tap; otherwise null.
  Future<String?> getNotificationAppLaunchPayload();
}

// coverage:ignore-start
// Platform glue only: every line below forwards to the
// flutter_local_notifications MethodChannel, which has no implementation in
// the test VM. The scheduler logic above this adapter is fully covered
// through NotificationGateway fakes; the adapter itself is verified by the
// debug builds and the Task 14 device smoke.
/// Background tap entry point required by the plugin on iOS (notification
/// actions). The app registers no actions today, but the entry point must
/// exist so the plugin never fails to resolve a launch callback.
@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) {}

/// Production [NotificationGateway] over `flutter_local_notifications` 18.
///
/// Tap routing: the plugin's foreground-response callback forwards to
/// [notificationTapHandlerRegistry] (installed by the app layer at init),
/// so taps reach the app handler regardless of which gateway instance
/// called [initialize] — see the registry docs.
final class PluginNotificationGateway
    implements NotificationGateway, NotificationLaunchPayloadGateway {
  new([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  static const String _channelId = 'jetlag_alerts';
  static const String _channelName = 'Jet Lag Alerts';

  @override
  Future<void> initialize() async {
    initializeTzResolver();
    // Permissions are requested explicitly (main bootstrap / onboarding
    // moment), not implicitly during plugin init on iOS.
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: darwin,
      ),
      onDidReceiveNotificationResponse: handleNotificationResponse,
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );
  }

  /// The app-level notification tap handler currently installed in the
  /// shared registry the plugin callback forwards through.
  NotificationTapHandler? get tapHandler => notificationTapHandlerRegistry.handler;

  /// Installs the app-level notification tap handler (see [tapHandler]).
  set tapHandler(NotificationTapHandler? handler) {
    notificationTapHandlerRegistry.handler = handler;
  }

  /// Plugin foreground-response entry point: forwards the tap payload to
  /// the installed app handler, if any.
  void handleNotificationResponse(NotificationResponse response) {
    notificationTapHandlerRegistry.dispatch(response.payload);
  }

  @override
  Future<String?> getNotificationAppLaunchPayload() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) {
      return null;
    }
    return details.notificationResponse?.payload;
  }

  @override
  Future<bool> canScheduleExactNotifications() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return true;
    }
    final granted = await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.canScheduleExactNotifications();
    return granted ?? false;
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    required String title,
    required String body,
    required int triggerUtcMs,
    required bool exact,
    String? payload,
  }) async {
    initializeTzResolver();
    final scheduled = tz.TZDateTime.fromMillisecondsSinceEpoch(tz.UTC, triggerUtcMs);
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      scheduled,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: 'Plan transition and sleep-prep alerts',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id);

  @override
  Future<List<({int id, String? payload})>> pendingNotificationRequests() async {
    final pending = await _plugin.pendingNotificationRequests();
    return [for (final request in pending) (id: request.id, payload: request.payload)];
  }

  @override
  Future<void> requestNotificationsPermission() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
  }

  @override
  Future<NotificationPermissionStatus> notificationPermissionStatus() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) {
        throw StateError('Android notifications implementation unavailable');
      }
      final enabled = await android.areNotificationsEnabled();
      if (enabled == null) {
        throw StateError('areNotificationsEnabled returned no value');
      }
      // Android cannot distinguish never-asked from denied here; the
      // service layer resolves that ambiguity with the asked-flag.
      return enabled
          ? NotificationPermissionStatus.authorized
          : NotificationPermissionStatus.notDetermined;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final ios = _plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      if (ios == null) {
        throw StateError('iOS notifications implementation unavailable');
      }
      final options = await ios.checkPermissions();
      if (options == null) {
        throw StateError('checkPermissions returned no value');
      }
      // The plugin collapses notDetermined and denied to all-false, so a
      // non-authorized read is reported as notDetermined and resolved by
      // the service layer's asked-flag (same ambiguity as Android).
      return options.isEnabled || options.isProvisionalEnabled
          ? NotificationPermissionStatus.authorized
          : NotificationPermissionStatus.notDetermined;
    }
    throw StateError('notification permission status unavailable on this platform');
  }
}

// coverage:ignore-end
