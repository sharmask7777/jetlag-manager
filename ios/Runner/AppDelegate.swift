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
    // Pre-register THIS app's BGTask identifier with BGTaskScheduler (and
    // persist it for later launches). Required: workmanager_apple's Dart-side
    // registerPeriodicTask submits the BGAppRefreshTaskRequest before it
    // registers the launch handler, and iOS aborts a submission whose
    // identifier has no handler registered in-process
    // (_handleSubmissionWithoutRegistrationForTaskRequest — found by the
    // Task 14 Maestro iOS run as a first-launch SIGABRT). The identifier must
    // match Dart's `rollingTopUpTask` and Info.plist's
    // BGTaskSchedulerPermittedIdentifiers entry.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "jetlag.rolling_top_up",
      earliestBeginInSeconds: NSNumber(value: 12 * 60 * 60)
    )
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
