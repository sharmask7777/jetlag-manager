import Foundation
import Security

/// Task 12 native channels for NFR-05 (clock-skew guard) and NFR-06
/// (encryption at rest):
///
/// - `jetlag_manager/clock` — `getMonotonic` → `{uptimeMs, bootSessionId}`:
///   `ProcessInfo.systemUptime` plus a per-boot token from `kern.boottime`
///   (stable within a boot, changes at every reboot).
/// - `jetlag_manager/db_key` — `getDatabaseKey` → hex SQLCipher passphrase
///   held in the Keychain (generic password, service
///   `jetlag_manager.db_key`, accessible after first unlock on this device
///   only — the same protection class as the DB files). Generated once
///   with `SecRandomCopyBytes` (32 bytes) and returned to Dart only at
///   DB-open time.
/// - `jetlag_manager/file_protection` — `protectFile {path}` applies
///   `NSFileProtectionCompleteUntilFirstUserAuthentication` via
///   `FileManager.setAttributes`. Missing paths resolve successfully
///   (nothing to protect yet; bootstrap re-applies after first open).
enum JetlagPlatformChannels {
  static func register(with pluginRegistry: FlutterPluginRegistry) {
    guard let registrar = pluginRegistry.registrar(forPlugin: "JetlagPlatformChannels") else {
      return
    }
    let messenger = registrar.messenger()
    registerClockChannel(messenger: messenger)
    registerDbKeyChannel(messenger: messenger)
    registerFileProtectionChannel(messenger: messenger)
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
    // sysctl failed (should not happen): a per-process token that still
    // changes across launches, so the guard resets rather than alarms.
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
      result(databaseKeyHex())
    }
  }

  private static func databaseKeyHex() -> String? {
    if let existing = readKeychainKey() {
      return existing
    }
    var bytes = [UInt8](repeating: 0, count: 32)
    let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    guard randomStatus == errSecSuccess else {
      return nil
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
      // Another call (or the background isolate) won the race; read back.
      return readKeychainKey()
    }
    guard addStatus == errSecSuccess else {
      return nil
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
}
