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

/// Method name of the monotonic-clock read.
const String jetlagClockMethod = 'getMonotonic';

/// Method name of the DB-key read.
const String jetlagDbKeyMethod = 'getDatabaseKey';

/// Method name of the file-protection request.
const String jetlagFileProtectionMethod = 'protectFile';

/// Every channel this plugin registers, for diagnostics and tests.
List<String> jetlagChannelNames() => [
  jetlagClockChannel,
  jetlagDbKeyChannel,
  jetlagFileProtectionChannel,
];
