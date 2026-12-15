import 'package:jetlag_manager/core/notifications/notification_gateway.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistence for the "the explainer was already shown" flag (key
/// `notif_permission_asked_v1`). Abstracted so tests can substitute an
/// in-memory store; production uses [SharedPreferencesNotificationPermissionAskedStore].
abstract interface class NotificationPermissionAskedStore {
  /// Whether the explainer flow already ran on this install.
  Future<bool> asked();

  /// Persists that the explainer flow ran (either button, or dismiss).
  Future<void> markAsked();
}

/// [SharedPreferences]-backed asked-flag store. Fail-safe: where the
/// plugin is unavailable (desktop/tests) reads report `false` and writes
/// are dropped rather than throwing into the generate flow.
final class SharedPreferencesNotificationPermissionAskedStore
    implements NotificationPermissionAskedStore {
  const new();

  /// The persisted asked-flag key (v1 of the permission-explainer flow).
  static const String askedFlagKey = 'notif_permission_asked_v1';

  @override
  Future<bool> asked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(askedFlagKey) ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> markAsked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(askedFlagKey, true);
    } on Object {
      // Persistence unavailable (desktop/tests): the in-process flow still
      // behaves; the flag simply does not survive this process.
    }
  }
}

/// Called with the resolved denied state (`true` = banner should show).
typedef NotificationPermissionDeniedChanged = void Function(bool denied);

/// Notification-permission flow for plan generation (design §2/§5a.1):
/// at generate-confirm, BEFORE solving, show a one-time explainer iff the
/// user has not been asked yet in this flow and is not authorized, persist
/// the asked-flag on any explainer outcome, then run the OS prompt iff
/// the user tapped Allow. Declining/dismissing/failure never blocks
/// generation — the generate sheet ignores the returned bool.
///
/// Status resolution: the gateway reports authorized vs notDetermined on
/// Android/iOS (neither platform API distinguishes never-asked from
/// denied through the plugin). The asked-flag resolves the ambiguity:
/// not authorized + asked => denied (banner); not authorized + not asked
/// => explainer-eligible. A raw [NotificationPermissionStatus.denied]
/// (platforms that can report it, incl. fake gateways in tests) is treated
/// as denied for the banner immediately; production gateways never return
/// it today (both platforms collapse denied + never-asked into a raw
/// notDetermined). Consequently a v1.0.0 upgrader who denied the old
/// cold-launch prompt arrives indistinguishable from a fresh install
/// (notDetermined + no asked-flag): NO banner until the explainer runs at
/// the next generation, after whose decision (decline or OS denial) the
/// persisted flag resolves them to denied/banner (§5a.1, "banner at next
/// generate").
class NotificationPermissionService {
  new({required this.gateway, required this.askedStore, this.onDeniedChanged});

  final NotificationGateway gateway;
  final NotificationPermissionAskedStore askedStore;
  final NotificationPermissionDeniedChanged? onDeniedChanged;

  /// Resolves a raw gateway status against the asked-flag into the
  /// effective status the banner/explainer logic acts on.
  static NotificationPermissionStatus effectiveStatus({
    required NotificationPermissionStatus raw,
    required bool asked,
  }) {
    return switch (raw) {
      NotificationPermissionStatus.authorized => NotificationPermissionStatus.authorized,
      NotificationPermissionStatus.denied => NotificationPermissionStatus.denied,
      NotificationPermissionStatus.notDetermined =>
        asked ? NotificationPermissionStatus.denied : NotificationPermissionStatus.notDetermined,
    };
  }

  /// Re-queries the OS status, resolves it, reports the denied state via
  /// [onDeniedChanged], and returns the effective status. Returns null
  /// when the platform query is unavailable (plugin missing on
  /// desktop/tests): the denied state is then left untouched.
  Future<NotificationPermissionStatus?> refreshStatus() async {
    final raw = await _rawStatusOrNull();
    if (raw == null) {
      return null;
    }
    final effective = effectiveStatus(raw: raw, asked: await askedStore.asked());
    onDeniedChanged?.call(effective == NotificationPermissionStatus.denied);
    return effective;
  }

  /// Ensures permission at generation time: explainer (once) + OS prompt
  /// on Allow, asked-flag persisted on any explainer outcome. Returns the
  /// final authorized bool; returns false (never throws) when permission
  /// is unavailable or not granted — generation proceeds regardless.
  Future<bool> ensurePermissionForGeneration(BuildContext context) async {
    final raw = await _rawStatusOrNull();
    if (raw == null) {
      // No platform implementation (desktop/tests): fail open, no explainer.
      return false;
    }
    final asked = await askedStore.asked();
    final effective = effectiveStatus(raw: raw, asked: asked);
    if (effective == NotificationPermissionStatus.authorized) {
      onDeniedChanged?.call(false);
      return true;
    }
    if (asked) {
      // Already asked in this flow and still not authorized: banner path,
      // never re-ask (disruption replans land here too — they never ask).
      onDeniedChanged?.call(true);
      return false;
    }
    if (raw == NotificationPermissionStatus.denied) {
      // Raw-denied arm (unreachable with today's production gateways,
      // which collapse denied to notDetermined): a platform that CAN
      // report denied is banner-denied right away. The production
      // upgrader path is the collapsed notDetermined + !asked case
      // reaching the explainer below — no banner until this generation's
      // decision persists the asked-flag.
      onDeniedChanged?.call(true);
    }
    if (!context.mounted) {
      return false;
    }
    final allow = await _showExplainer(context);
    await askedStore.markAsked();
    if (!allow) {
      onDeniedChanged?.call(true);
      return false;
    }
    try {
      await gateway.requestNotificationsPermission();
    } on Object {
      onDeniedChanged?.call(true);
      return false;
    }
    final afterRaw = await _rawStatusOrNull();
    if (afterRaw == null) {
      onDeniedChanged?.call(true);
      return false;
    }
    final after = effectiveStatus(raw: afterRaw, asked: true);
    onDeniedChanged?.call(after == NotificationPermissionStatus.denied);
    return after == NotificationPermissionStatus.authorized;
  }

  Future<NotificationPermissionStatus?> _rawStatusOrNull() async {
    try {
      return await gateway.notificationPermissionStatus();
    } on Object {
      return null;
    }
  }

  /// Shows the explainer sheet; true on Allow, false on Not now/dismiss.
  Future<bool> _showExplainer(BuildContext context) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => const _NotificationPermissionExplainerSheet(),
    );
    return result ?? false;
  }
}

/// One-time permission explainer (design §2): what plan alerts are and
/// when they fire, shown at first generation before the OS prompt.
class _NotificationPermissionExplainerSheet extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            identifier: 'notification_explainer',
            child: const Text(
              'Get plan alerts — Timeshifter-style reminders fire at each '
              'light/sleep/caffeine transition, even with the app closed.',
              style: TextStyle(fontSize: 16),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Semantics(
                identifier: 'notification_explainer_not_now',
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Not now'),
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                identifier: 'notification_explainer_allow',
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Allow'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
