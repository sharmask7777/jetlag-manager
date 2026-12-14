import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';
import 'package:test/test.dart';

void main() {
  test('channel names match the native registrations (Android + iOS)', () {
    expect(jetlagClockChannel, 'jetlag_manager/clock');
    expect(jetlagDbKeyChannel, 'jetlag_manager/db_key');
    expect(jetlagFileProtectionChannel, 'jetlag_manager/file_protection');
  });

  test('method names match the native handlers', () {
    expect(jetlagClockMethod, 'getMonotonic');
    expect(jetlagDbKeyMethod, 'getDatabaseKey');
    expect(jetlagFileProtectionMethod, 'protectFile');
  });

  test('jetlagChannelNames lists exactly the three registered channels', () {
    expect(jetlagChannelNames(), [
      jetlagClockChannel,
      jetlagDbKeyChannel,
      jetlagFileProtectionChannel,
    ]);
  });
}
