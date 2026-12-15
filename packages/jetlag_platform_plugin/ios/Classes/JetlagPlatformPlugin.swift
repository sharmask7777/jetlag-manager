import Flutter
import Foundation
import Security
import UIKit

/// Registers the `jetlag_manager/*` channels on every Flutter engine —
/// main and workmanager background engines alike — via
/// GeneratedPluginRegistrant. This is what lets the 12 h background top-up
/// open the encrypted DB (key retrieval must work in the bg isolate too).
@objc public class JetlagPlatformPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let messenger = registrar.messenger()
    registerClockChannel(messenger: messenger)
    registerDbKeyChannel(messenger: messenger)
    registerFileProtectionChannel(messenger: messenger)
    registerNotificationSettingsChannel(messenger: messenger)
  }

  // MARK: - Clock (NFR-05)

  private static func registerClockChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "jetlag_manager/clock",
      binaryMessenger: messenger)
    channel.setMethodCallHandler { _, result in
      result([
        "uptimeMs": Int(ProcessInfo.processInfo.systemUptime * 1000),
        "bootSessionId": bootSessionId(),
      ])
    }
  }

  private static func bootSessionId() -> String {
    var bootTime = timeval()
    var size = MemoryLayout<timeval>.size
    var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
    let status = sysctl(&mib, 2, &bootTime, &size, nil, 0)
    if status == 0 {
      return "boot-\(bootTime.tv_sec)"
    }
    // sysctl failed (should not happen): a token that still changes across
    // launches, so the guard resets rather than alarms.
    return "uptime-\(Int(ProcessInfo.processInfo.systemUptime * 1000))"
  }

  // MARK: - DB key (NFR-06)

  private static let keychainService = "jetlag_manager.db_key"
  private static let keychainAccount = "user_app_sqlcipher"

  private static func registerDbKeyChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "jetlag_manager/db_key",
      binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "getDatabaseKey" else {
        result(FlutterMethodNotImplemented)
        return
      }
      do {
        result(try databaseKeyHex())
      } catch let error as DbKeyError {
        // Loud failure: a nil here would silently downgrade Dart to a
        // plaintext DB beside the encrypted one. PlatformException in Dart
        // propagates and blocks the open instead.
        result(FlutterError(
          code: "DB_KEY_ERROR",
          message: "\(error) status=\(dbKeyErrorStatus(error))",
          details: nil))
      } catch {
        result(FlutterError(
          code: "DB_KEY_ERROR",
          message: error.localizedDescription,
          details: nil))
      }
    }
  }

  private static func dbKeyErrorStatus(_ error: DbKeyError) -> OSStatus {
    switch error {
    case .randomGenerationFailed(let status),
         .keychainAddFailed(let status),
         .keychainReadFailed(let status):
      return status
    }
  }

  private enum DbKeyError: Error {
    case randomGenerationFailed(OSStatus)
    case keychainAddFailed(OSStatus)
    case keychainReadFailed(OSStatus)
  }

  private static func databaseKeyHex() throws -> String {
    if let existing = readKeychainKey() {
      return existing
    }
    var bytes = [UInt8](repeating: 0, count: 32)
    let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    guard randomStatus == errSecSuccess else {
      throw DbKeyError.randomGenerationFailed(randomStatus)
    }
    let attributes: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      kSecValueData as String: Data(bytes),
    ]
    let addStatus = SecItemAdd(attributes as CFDictionary, nil)
    if addStatus == errSecDuplicateItem {
      // Another engine/call (e.g. the background isolate) won the race.
      if let winner = readKeychainKey() {
        return winner
      }
      throw DbKeyError.keychainReadFailed(addStatus)
    }
    guard addStatus == errSecSuccess else {
      throw DbKeyError.keychainAddFailed(addStatus)
    }
    return hexString(bytes)
  }

  private static func readKeychainKey() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data else {
      return nil
    }
    return hexString([UInt8](data))
  }

  private static func hexString(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
  }

  // MARK: - File protection (NFR-06)

  private static func registerFileProtectionChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "jetlag_manager/file_protection",
      binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "protectFile",
            let args = call.arguments as? [String: Any],
            let path = args["path"] as? String
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      let fileManager = FileManager.default
      guard fileManager.fileExists(atPath: path) else {
        // Nothing to protect yet (bootstrap re-applies after first open).
        result(nil)
        return
      }
      do {
        try fileManager.setAttributes(
          [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
          ofItemAtPath: path)
        result(nil)
      } catch {
        result(FlutterError(
          code: "FILE_PROTECT_ERROR",
          message: error.localizedDescription,
          details: nil))
      }
    }
  }

  // MARK: - Notification settings (permission-denied banner remediation)

  private static func registerNotificationSettingsChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "jetlag_manager/notification_settings",
      binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "openNotificationSettings" else {
        result(FlutterMethodNotImplemented)
        return
      }
      // Best-effort: iOS exposes only the app's general Settings page via
      // openSettingsURLString (no per-permission deep link); the user
      // navigates to Notifications from there.
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(FlutterError(
          code: "OPEN_NOTIFICATION_SETTINGS_ERROR",
          message: "openSettingsURLString unavailable",
          details: nil))
        return
      }
      UIApplication.shared.open(url, options: [:], completionHandler: nil)
      result(nil)
    }
  }
}
