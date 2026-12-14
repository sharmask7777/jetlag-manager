import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:timezone/timezone.dart' as tz;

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
final class PluginNotificationGateway implements NotificationGateway {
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
      onDidReceiveNotificationResponse: (_) {},
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );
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
}

// coverage:ignore-end
