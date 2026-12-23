/// Shared channel contract between the app's Dart code and this package's
/// native implementations (Android `JetlagPlatformPlugin.kt`, iOS
/// `JetlagPlatformPlugin.swift`). Keeping the names here gives both sides a
/// single source of truth; the app re-exports them under its existing
/// constant names so its Dart APIs did not change when the handlers moved
/// from the app shell into this plugin (Task 12 fix round 1, C1).
library;

/// Monotonic-clock channel (NFR-05): `getMonotonic` →
/// `{uptimeMs: int, bootSessionId: String}`.
const String jetlagClockChannel = 'jetlag_manager/clock';

/// DB-key custody channel (NFR-06): `getDatabaseKey` → hex passphrase.
const String jetlagDbKeyChannel = 'jetlag_manager/db_key';

/// iOS file-protection channel (NFR-06):
/// `protectFile {path}` → applies NSFileProtectionCompleteUntilFirstUserAuthentication.
const String jetlagFileProtectionChannel = 'jetlag_manager/file_protection';

/// Notification-settings channel (permission-denied banner remediation):
/// `openNotificationSettings` → opens this app's system notification
/// settings (Android app-notification-settings intent; iOS
/// `UIApplication.openSettingsURLString`, best-effort).
const String jetlagNotificationSettingsChannel = 'jetlag_manager/notification_settings';

/// Ticket OCR channel (on-device camera capture, document upload + text
/// recognition): `captureAndScanText` / `pickAndScanFile` →
/// `{status: ok, text: String, lines: List<String>}` | `{status: cancelled}`
/// | `{status: denied}` | `{status: unavailable, reason: String}`;
/// `recognizeFile` with `{path: String}` → the same payload.
/// `denied` is camera-only: `captureAndScanText` can return it when camera
/// permission is refused; `pickAndScanFile` and `recognizeFile` cannot.
const String jetlagTicketOcrChannel = 'jetlag_manager/ticket_ocr';

/// Method name of the monotonic-clock read.
const String jetlagClockMethod = 'getMonotonic';

/// Method name of the DB-key read.
const String jetlagDbKeyMethod = 'getDatabaseKey';

/// Method name of the file-protection request.
const String jetlagFileProtectionMethod = 'protectFile';

/// Method name of the notification-settings open request.
const String jetlagNotificationSettingsMethod = 'openNotificationSettings';

/// Method name of the camera capture + on-device OCR request.
const String jetlagTicketOcrMethod = 'captureAndScanText';

/// Method name of the document-picker (PDF / image upload) OCR request.
const String jetlagTicketOcrUploadMethod = 'pickAndScanFile';

/// Method name of the no-UI file OCR request: `{path: String}` → same payload.
const String jetlagTicketOcrFileMethod = 'recognizeFile';

/// Every channel this plugin registers, for diagnostics and tests.
List<String> jetlagChannelNames() => [
  jetlagClockChannel,
  jetlagDbKeyChannel,
  jetlagFileProtectionChannel,
  jetlagNotificationSettingsChannel,
  jetlagTicketOcrChannel,
];
