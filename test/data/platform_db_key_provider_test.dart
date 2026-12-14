import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/data/db/db_key_provider.dart';
import 'package:jetlag_manager/data/db/platform_db_key_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(dbKeyChannelName);
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() async {
    messenger
      ..setMockMethodCallHandler(channel, null)
      ..setMockMethodCallHandler(const MethodChannel('jetlag_manager/file_protection'), null);
  });

  test('returns the native-held key and asks for getDatabaseKey', () async {
    String? seenMethod;
    messenger.setMockMethodCallHandler(channel, (call) async {
      seenMethod = call.method;
      return 'aabbccdd' * 8;
    });

    final key = await const PlatformDbKeyProvider().databaseKey();

    expect(key, 'aabbccdd' * 8);
    expect(seenMethod, 'getDatabaseKey');
  });

  test('missing native channel falls back to the plaintext seam (null)', () async {
    // No handler registered: invokeMethod throws MissingPluginException.
    expect(await const PlatformDbKeyProvider().databaseKey(), isNull);
  });

  test('native failures propagate loudly instead of downgrading to plaintext', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'KEYSTORE_ERROR', message: 'key locked');
    });

    await expectLater(
      const PlatformDbKeyProvider().databaseKey(),
      throwsA(isA<PlatformException>()),
    );
  });

  test('iOS file-protection hook forwards protectFile with the path', () async {
    const protectionChannel = MethodChannel('jetlag_manager/file_protection');
    Object? seenArgs;
    messenger.setMockMethodCallHandler(protectionChannel, (call) async {
      expect(call.method, 'protectFile');
      seenArgs = call.arguments;
      return null;
    });

    await applyIosFileProtection(File('/data/user_app.sqlite'));

    expect(seenArgs, {'path': '/data/user_app.sqlite'});
  });
}
