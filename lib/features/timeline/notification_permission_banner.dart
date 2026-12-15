import 'dart:async';

import 'package:flutter/services.dart';
import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';
import 'package:material_ui/material_ui.dart';

const _openSettingsChannel = MethodChannel(jetlagNotificationSettingsChannel);

/// Opens this app's system notification settings via the
/// `jetlag_manager/notification_settings` channel (`openNotificationSettings`):
/// Android fires `Settings.ACTION_APP_NOTIFICATION_SETTINGS` for this
/// package; iOS opens `UIApplication.openSettingsURLString` (best-effort —
/// the OS lands on the app's settings page where available). Failures are
/// swallowed: on target platforms the plugin registrant always installs
/// the handler, and elsewhere there is simply nowhere to go.
Future<void> openAppNotificationSettings() async {
  try {
    await _openSettingsChannel.invokeMethod<void>(jetlagNotificationSettingsMethod);
  } on Object {
    // No handler on this platform (desktop/tests): nothing to open.
  }
}

/// Persistent non-blocking banner shown when notification permission is
/// denied (design §2): plan alerts will not arrive until the user enables
/// them in system settings. Hidden when permission is not denied. The
/// denied state is driven by `notificationPermissionDeniedProvider`,
/// refreshed on resume and after generation.
class NotificationPermissionBanner extends StatelessWidget {
  const new({required this.denied, this.onOpenSettings, super.key});

  final bool denied;

  /// Settings opener override (tests); defaults to
  /// [openAppNotificationSettings] via the platform channel.
  final void Function()? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    if (!denied) {
      return const SizedBox.shrink();
    }
    return Semantics(
      identifier: 'notification_permission_banner',
      label: 'Notifications are off',
      child: Card(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Icon(Icons.notifications_off_outlined),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Notifications are off, so plan alerts will not arrive. '
                  'Turn them on in system settings.',
                ),
              ),
              Semantics(
                identifier: 'notification_permission_open_settings',
                child: TextButton(
                  onPressed: onOpenSettings ?? () => unawaited(openAppNotificationSettings()),
                  child: const Text('Open settings'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
