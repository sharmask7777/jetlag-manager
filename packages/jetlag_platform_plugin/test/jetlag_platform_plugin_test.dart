import 'package:jetlag_platform_plugin/jetlag_platform_plugin.dart';
import 'package:test/test.dart';

void main() {
  test('channel names match the native registrations (Android + iOS)', () {
    expect(jetlagClockChannel, 'jetlag_manager/clock');
    expect(jetlagDbKeyChannel, 'jetlag_manager/db_key');
    expect(jetlagFileProtectionChannel, 'jetlag_manager/file_protection');
    expect(jetlagNotificationSettingsChannel, 'jetlag_manager/notification_settings');
    expect(jetlagTicketOcrChannel, 'jetlag_manager/ticket_ocr');
  });

  test('method names match the native handlers', () {
    expect(jetlagClockMethod, 'getMonotonic');
    expect(jetlagDbKeyMethod, 'getDatabaseKey');
    expect(jetlagFileProtectionMethod, 'protectFile');
    expect(jetlagNotificationSettingsMethod, 'openNotificationSettings');
    expect(jetlagTicketOcrMethod, 'captureAndScanText');
    expect(jetlagTicketOcrUploadMethod, 'pickAndScanFile');
    expect(jetlagTicketOcrFileMethod, 'recognizeFile');
  });

  test('jetlagChannelNames lists exactly the five registered channels', () {
    expect(jetlagChannelNames(), [
      jetlagClockChannel,
      jetlagDbKeyChannel,
      jetlagFileProtectionChannel,
      jetlagNotificationSettingsChannel,
      jetlagTicketOcrChannel,
    ]);
  });
}
