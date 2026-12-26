import AVFoundation
import Flutter
import Foundation
import ImageIO
import Security
import UIKit
import Vision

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
    registerTicketOcrChannel(messenger: messenger)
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

  // MARK: - Ticket OCR (camera capture + Apple Vision)

  /// Retained strongly for the lifetime of an in-flight scan so the picker
  /// delegate does not deallocate (important for background engines too,
  /// where there may be no window to present on).
  private static var activeTicketOcr: TicketOcrCoordinator?

  private static func registerTicketOcrChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "jetlag_manager/ticket_ocr",
      binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "captureAndScanText" else {
        result(FlutterMethodNotImplemented)
        return
      }
      startTicketOcr(result: result)
    }
  }

  private static func startTicketOcr(result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard activeTicketOcr == nil else {
        result(FlutterError(
          code: "OCR_BUSY",
          message: "A ticket scan is already in progress",
          details: nil))
        return
      }
      guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
        result([
          "status": "unavailable",
          "reason": "Camera is not available on this device",
        ])
        return
      }
      let coordinator = TicketOcrCoordinator(result: result)
      activeTicketOcr = coordinator
      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized:
        presentTicketOcrPicker(coordinator)
      case .notDetermined:
        AVCaptureDevice.requestAccess(for: .video) { granted in
          DispatchQueue.main.async {
            guard !coordinator.isFinished else { return }
            if granted {
              presentTicketOcrPicker(coordinator)
            } else {
              coordinator.finish(["status": "denied"])
            }
          }
        }
      case .denied, .restricted:
        coordinator.finish(["status": "denied"])
      @unknown default:
        coordinator.finish(["status": "denied"])
      }
    }
  }

  private static func presentTicketOcrPicker(_ coordinator: TicketOcrCoordinator) {
    guard let presenter = topViewController() else {
      coordinator.finish([
        "status": "unavailable",
        "reason": "No view controller available to present the camera",
      ])
      return
    }
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.allowsEditing = false
    picker.delegate = coordinator
    coordinator.picker = picker
    presenter.present(picker, animated: true)
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap {
      $0 as? UIWindowScene
    }
    let windows = scenes.flatMap { $0.windows }
    let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  fileprivate static func releaseTicketOcr(_ coordinator: TicketOcrCoordinator) {
    if activeTicketOcr === coordinator {
      activeTicketOcr = nil
    }
  }
}

/// Drives one camera capture + Vision OCR pass and guarantees the Flutter
/// result is completed exactly once on the main thread. The captured image
/// lives only in memory: it is never written to disk or to Photos.
private final class TicketOcrCoordinator: NSObject, UIImagePickerControllerDelegate,
  UINavigationControllerDelegate
{
  private let result: FlutterResult
  private var _finished = false
  var picker: UIImagePickerController?

  /// Accessed on the main thread only.
  var isFinished: Bool { _finished }

  init(result: @escaping FlutterResult) {
    self.result = result
  }

  func finish(_ value: Any?) {
    if Thread.isMainThread {
      complete(value)
    } else {
      DispatchQueue.main.async { [weak self] in
        self?.complete(value)
      }
    }
  }

  private func complete(_ value: Any?) {
    guard !_finished else { return }
    _finished = true
    if let picker = picker,
      picker.presentingViewController != nil,
      !picker.isBeingDismissed
    {
      picker.dismiss(animated: true)
    }
    picker = nil
    JetlagPlatformPlugin.releaseTicketOcr(self)
    result(value)
  }

  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    finish(["status": "cancelled"])
  }

  func imagePickerController(
    _ picker: UIImagePickerController,
    didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
  ) {
    guard let image = info[.originalImage] as? UIImage else {
      finish(["status": "unavailable", "reason": "No photo was captured"])
      return
    }
    let cgImage = image.cgImage
    let orientation = image.imageOrientation
    picker.dismiss(animated: true)
    guard let cgImage else {
      finish(["status": "unavailable", "reason": "Could not read captured image"])
      return
    }
    recognizeText(cgImage: cgImage, orientation: orientation)
  }

  private func recognizeText(cgImage: CGImage, orientation: UIImage.Orientation) {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    // Critical: keep flight numbers and IATA codes from being autocorrected
    // into dictionary words.
    request.usesLanguageCorrection = false
    let handler = VNImageRequestHandler(
      cgImage: cgImage,
      orientation: CGImagePropertyOrientation(orientation),
      options: [:])
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      do {
        try handler.perform([request])
        let observations = request.results ?? []
        // Vision's normalized bounding-box origin is bottom-left, so higher
        // midY means visually higher. Sort top-to-bottom, then left-to-right.
        let sorted = observations.sorted { lhs, rhs in
          let ly = lhs.boundingBox.midY
          let ry = rhs.boundingBox.midY
          if abs(ly - ry) > 0.01 {
            return ly > ry
          }
          return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        let lines = sorted.compactMap { $0.topCandidates(1).first?.string }
        self?.finish([
          "status": "ok",
          "text": lines.joined(separator: "\n"),
          "lines": lines,
        ])
      } catch {
        self?.finish([
          "status": "unavailable",
          "reason": "Text recognition failed: \(error.localizedDescription)",
        ])
      }
    }
  }
}

private extension CGImagePropertyOrientation {
  init(_ orientation: UIImage.Orientation) {
    switch orientation {
    case .up: self = .up
    case .upMirrored: self = .upMirrored
    case .down: self = .down
    case .downMirrored: self = .downMirrored
    case .left: self = .left
    case .leftMirrored: self = .leftMirrored
    case .right: self = .right
    case .rightMirrored: self = .rightMirrored
    @unknown default: self = .up
    }
  }
}
