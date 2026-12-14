import 'package:flutter/services.dart';
import 'package:jetlag_manager/data/db/db_key_provider.dart';
import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';

/// Method channel whose native sides own DB key material (NFR-06):
///
/// - Android: generates a per-install random SQLCipher passphrase once,
///   wraps it with an AndroidKeyStore AES-GCM key, stores only the wrapped
///   blob in SharedPreferences, and unwraps it in memory at DB-open time.
/// - iOS: stores the same passphrase as a Keychain generic password
///   (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, matching the
///   file-protection class applied to the DB files).
///
/// The passphrase (64 hex chars) crosses the channel only when the DB is
/// opened; Dart never persists key material itself.
const String dbKeyChannelName = jetlagDbKeyChannel;

/// Production [DbKeyProvider] backed by [dbKeyChannelName].
///
/// A missing channel (desktop, tests) returns null — the documented
/// plaintext seam ([NoDbKeyProvider] behavior) — so widget/unit tests keep
/// working without native handlers. Real channel failures
/// ([PlatformException]) propagate loudly instead of silently downgrading
/// an encrypted install to plaintext.
final class PlatformDbKeyProvider implements DbKeyProvider {
  const new({this.channel = const MethodChannel(dbKeyChannelName)});

  final MethodChannel channel;

  @override
  Future<String?> databaseKey() async {
    try {
      return await channel.invokeMethod<String>('getDatabaseKey');
    } on MissingPluginException {
      return null;
    }
  }
}
