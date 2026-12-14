import Flutter
import UIKit
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // flutter_local_notifications setup (plugin 18): route UNUserNotificationCenter
    // callbacks through the Flutter engine so scheduled alerts present correctly.
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }
    // workmanager_apple 0.9.11: background tasks run on a separately spawned
    // engine. This callback registers ALL plugins on that engine — crucially
    // jetlag_platform_plugin (db_key/clock channels) and
    // flutter_local_notifications — so the 12 h top-up can open the
    // encrypted DB and schedule alerts from the background isolate.
    WorkmanagerPlugin.setPluginRegistrantCallback { (registry) in
      GeneratedPluginRegistrant.register(with: registry)
    }
    // UIScene lifecycle: plugins register after didFinishLaunching returns,
    // so persisted BGTask launch handlers must be re-registered here, before
    // this method returns, or iOS will never deliver deferred tasks.
    WorkmanagerPlugin.registerLaunchHandlers()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
