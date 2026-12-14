import 'dart:io';

import 'package:flutter/services.dart';
import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';

/// Seam for obtaining the SQLCipher key for the user database (NFR-06).
///
/// Production implementations hold the key in the Android Keystore (enrolled
/// by a later task) and hand it to `AppDatabase.forFile` through this
/// interface, so no key material is ever hard-coded in the app. Returning
/// `null` means "open without encryption" — the plain-SQLite path used by
/// tests and by any build whose native library is not SQLCipher-backed.
///
/// Passing a non-null key while the linked native library is plain SQLite is
/// a loud [ArgumentError] (see `AppDatabase.forFile`): `PRAGMA key` on plain
/// SQLite silently does nothing, so pretending to encrypt there would be a
/// fake. The key is only applied when the caller asserts the SQLCipher build
/// (pubspec `hooks.user_defines.sqlite3.source: sqlcipher`) is linked.
abstract interface class DbKeyProvider {
  /// The database key, or null for the no-key (plaintext) path.
  Future<String?> databaseKey();
}

/// Always returns null: the unencrypted path used in tests/dev builds.
final class NoDbKeyProvider implements DbKeyProvider {
  const new();

  @override
  Future<String?> databaseKey() async => null;
}

/// Returns a fixed key (possibly null). For tests of the key seam only —
/// never ship a real key through this class.
final class StaticDbKeyProvider implements DbKeyProvider {
  const new(this._key);

  final String? _key;

  @override
  Future<String?> databaseKey() async => _key;
}

const _fileProtectionChannel = MethodChannel(jetlagFileProtectionChannel);

/// iOS hook: asks the native Runner to apply
/// `NSFileProtectionCompleteUntilFirstUserAuthentication` to [file]
/// (design §9a / NFR-06), so the user DB stays protected at rest until the
/// first unlock after boot.
///
/// Dart cannot set `NSFileProtection` itself; the native side of
/// `jetlag_manager/file_protection` is registered in `ios/Runner`
/// (`JetlagPlatformChannels`, Task 12) and resolves silently for paths
/// that do not exist yet (nothing to protect; bootstrap re-applies after
/// the first open). Where no handler is registered at all (desktops,
/// tests) this still fails loudly with a [StateError] instead of silently
/// pretending the file is protected.
Future<void> applyIosFileProtection(File file) async {
  try {
    await _fileProtectionChannel.invokeMethod<void>('protectFile', {'path': file.path});
  } on MissingPluginException {
    throw StateError(
      'iOS file protection is not registered on this platform; '
      'register the jetlag_manager/file_protection handler in ios/Runner '
      'before relying on NSFileProtectionCompleteUntilFirstUserAuthentication.',
    );
  }
}
