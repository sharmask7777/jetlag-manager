import AVFoundation
import Flutter
import Foundation
import ImageIO
import PDFKit
import Security
import UIKit
import UniformTypeIdentifiers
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
      switch call.method {
      case "captureAndScanText":
        startTicketOcr(result: result)
      case "pickAndScanFile":
        startTicketFilePick(result: result)
      case "recognizeFile":
        guard let args = call.arguments as? [String: Any],
          let path = args["path"] as? String, !path.isEmpty
        else {
          result(FlutterError(
            code: "BAD_ARGS",
            message: "recognizeFile needs a path",
            details: nil))
          return
        }
        startTicketFileRecognize(path: path, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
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

  private static func startTicketFilePick(result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard activeTicketOcr == nil else {
        result(FlutterError(
          code: "OCR_BUSY",
          message: "A ticket scan is already in progress",
          details: nil))
        return
      }
      guard let presenter = topViewController() else {
        result([
          "status": "unavailable",
          "reason": "No view controller available to present the document picker",
        ])
        return
      }
      let coordinator = TicketOcrCoordinator(result: result)
      activeTicketOcr = coordinator
      let picker = UIDocumentPickerViewController(
        forOpeningContentTypes: [.pdf, .png, .jpeg, .heic, .tiff],
        asCopy: true)
      picker.delegate = coordinator
      coordinator.documentPicker = picker
      presenter.present(picker, animated: true)
    }
  }

  private static func startTicketFileRecognize(path: String, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard activeTicketOcr == nil else {
        result(FlutterError(
          code: "OCR_BUSY",
          message: "A ticket scan is already in progress",
          details: nil))
        return
      }
      let coordinator = TicketOcrCoordinator(result: result)
      activeTicketOcr = coordinator
      coordinator.recognizeFile(at: URL(fileURLWithPath: path))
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

/// Drives one camera capture or picked-file Vision OCR pass and guarantees the
/// Flutter result is completed exactly once on the main thread. Captured
/// images live only in memory: they are never written to disk or to Photos. A
/// picked file's `asCopy` temp URL is deleted on every outcome.
private final class TicketOcrCoordinator: NSObject, UIImagePickerControllerDelegate,
  UINavigationControllerDelegate, UIDocumentPickerDelegate
{
  private static let maxPDFPages = 10
  private static let maxPDFPixelSide: CGFloat = 2000
  private static let maxPDFScale: CGFloat = 3
  private static let maxCombinedTextLength = 200_000

  private let result: FlutterResult
  private var _finished = false
  var picker: UIImagePickerController?
  var documentPicker: UIDocumentPickerViewController?
  private var pickedURL: URL?
  private var pickedScopedAccess = false
  private var documentPickerDismissed = false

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
    dismissDocumentPicker()
    documentPicker = nil
    JetlagPlatformPlugin.releaseTicketOcr(self)
    result(value)
    // The picker's asCopy file is private to this scan: remove it on every
    // outcome, including cancel and failure.
    if pickedScopedAccess {
      pickedURL?.stopAccessingSecurityScopedResource()
      pickedScopedAccess = false
    }
    if let pickedURL = pickedURL {
      try? FileManager.default.removeItem(at: pickedURL)
      self.pickedURL = nil
    }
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

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(["status": "cancelled"])
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    dismissDocumentPicker()
    guard let url = urls.first else {
      finish(["status": "unavailable", "reason": "No file was selected"])
      return
    }
    pickedURL = url
    pickedScopedAccess = url.startAccessingSecurityScopedResource()
    recognizeFile(at: url)
  }

  /// Dismisses the document picker at most once. `didPickDocumentsAt` closes it
  /// before OCR starts, so `complete()` must not dismiss it again when a fast
  /// failure lands while the first dismissal is still in flight.
  private func dismissDocumentPicker() {
    guard !documentPickerDismissed else { return }
    documentPickerDismissed = true
    if let documentPicker = documentPicker,
      documentPicker.presentingViewController != nil,
      !documentPicker.isBeingDismissed
    {
      documentPicker.dismiss(animated: true)
    }
  }

  private func recognizeText(cgImage: CGImage, orientation: UIImage.Orientation) {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      do {
        let lines = try Self.recognizeLines(cgImage: cgImage, orientation: orientation)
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

  func recognizeFile(at url: URL) {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self = self else { return }
      let header: Data
      do {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        header = try handle.read(upToCount: 5) ?? Data()
      } catch {
        self.finish([
          "status": "unavailable",
          "reason": "Could not read the file: \(error.localizedDescription)",
        ])
        return
      }
      let hasPDFMagic = header.starts(with: Data("%PDF-".utf8))
      let hasPDFExtension = url.pathExtension.lowercased() == "pdf"
      if hasPDFMagic || hasPDFExtension {
        self.recognizePDF(at: url)
      } else {
        self.recognizeImage(at: url)
      }
    }
  }

  private func recognizeImage(at url: URL) {
    guard let image = UIImage(contentsOfFile: url.path) else {
      finish(["status": "unavailable", "reason": "Could not read the image file"])
      return
    }
    guard let cgImage = image.cgImage else {
      finish(["status": "unavailable", "reason": "Could not decode the image file"])
      return
    }
    do {
      let lines = try Self.recognizeLines(cgImage: cgImage, orientation: image.imageOrientation)
      finishLines(lines)
    } catch {
      finish([
        "status": "unavailable",
        "reason": "Text recognition failed: \(error.localizedDescription)",
      ])
    }
  }

  private func recognizePDF(at url: URL) {
    guard let document = PDFDocument(url: url) else {
      finish(["status": "unavailable", "reason": "Could not open the PDF file"])
      return
    }
    if document.isLocked {
      finish(["status": "unavailable", "reason": "PDF is password protected"])
      return
    }
    let pageCount = document.pageCount
    guard pageCount > 0 else {
      finish(["status": "unavailable", "reason": "PDF has no pages"])
      return
    }
    let pagesToScan = min(pageCount, Self.maxPDFPages)
    var lines: [String] = []
    var totalChars = 0
    for index in 0..<pagesToScan {
      let outcome = autoreleasepool { () -> PageOutcome in
        guard let page = document.page(at: index) else {
          finish([
            "status": "unavailable",
            "reason": "Could not read page \(index + 1) of the PDF",
          ])
          return .failed
        }
        guard let cgImage = Self.renderPDFPage(page) else {
          finish([
            "status": "unavailable",
            "reason": "Could not render page \(index + 1) of the PDF",
          ])
          return .failed
        }
        let pageLines: [String]
        do {
          // Rendered pages are upright, so no orientation correction is needed.
          pageLines = try Self.recognizeLines(cgImage: cgImage, orientation: .up)
        } catch {
          let reason =
            "Text recognition failed on page \(index + 1): \(error.localizedDescription)"
          finish(["status": "unavailable", "reason": reason])
          return .failed
        }
        Self.appendCappedLines(pageLines, to: &lines, totalChars: &totalChars)
        return totalChars >= Self.maxCombinedTextLength ? .stop : .next
      }
      switch outcome {
      case .next:
        continue
      case .stop:
        finish([
          "status": "ok",
          "text": lines.joined(separator: "\n"),
          "lines": lines,
        ])
        return
      case .failed:
        return
      }
    }
    finish([
      "status": "ok",
      "text": lines.joined(separator: "\n"),
      "lines": lines,
    ])
  }

  private func finishLines(_ allLines: [String]) {
    var lines: [String] = []
    var totalChars = 0
    Self.appendCappedLines(allLines, to: &lines, totalChars: &totalChars)
    finish([
      "status": "ok",
      "text": lines.joined(separator: "\n"),
      "lines": lines,
    ])
  }

  private static func recognizeLines(
    cgImage: CGImage,
    orientation: UIImage.Orientation
  ) throws -> [String] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    // Critical: keep flight numbers and IATA codes from being autocorrected
    // into dictionary words.
    request.usesLanguageCorrection = false
    let handler = VNImageRequestHandler(
      cgImage: cgImage,
      orientation: CGImagePropertyOrientation(orientation),
      options: [:])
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
    return sorted.compactMap { $0.topCandidates(1).first?.string }
  }

  private enum PageOutcome {
    case next
    case stop
    case failed
  }

  /// Renders one PDF page on white at <= maxPDFPixelSide on its longest side,
  /// never scaling up by more than maxPDFScale, honoring `/Rotate` pages.
  private static func renderPDFPage(_ page: PDFPage) -> CGImage? {
    let bounds = page.bounds(for: .mediaBox)
    // /Rotate 90 and 270 swap the displayed width and height. PDFPage.draw
    // already applies the rotation itself, so only the target size changes.
    let rotation = ((page.rotation % 360) + 360) % 360
    let swapsAxes = rotation == 90 || rotation == 270
    let width = swapsAxes ? bounds.height : bounds.width
    let height = swapsAxes ? bounds.width : bounds.height
    let maxSide = max(width, height)
    guard width > 0, height > 0, maxSide > 0 else { return nil }
    let scale = min(maxPDFScale, maxPDFPixelSide / maxSide)
    let pixelWidth = min(
      Int(maxPDFPixelSide), max(1, Int((width * scale).rounded(.up))))
    let pixelHeight = min(
      Int(maxPDFPixelSide), max(1, Int((height * scale).rounded(.up))))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(
      size: CGSize(width: pixelWidth, height: pixelHeight),
      format: format)
    let image = renderer.image { context in
      let cgContext = context.cgContext
      UIColor.white.setFill()
      cgContext.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
      // Flip from UIKit's top-left space into PDF's bottom-left space.
      cgContext.translateBy(x: 0, y: CGFloat(pixelHeight))
      cgContext.scaleBy(x: scale, y: -scale)
      cgContext.translateBy(x: -bounds.minX, y: -bounds.minY)
      page.draw(with: .mediaBox, to: cgContext)
    }
    return image.cgImage
  }

  private static func appendCappedLines(
    _ newLines: [String],
    to lines: inout [String],
    totalChars: inout Int
  ) {
    for line in newLines {
      if totalChars >= maxCombinedTextLength { return }
      let separator = lines.isEmpty ? 0 : 1
      let remaining = maxCombinedTextLength - totalChars - separator
      if remaining <= 0 { return }
      if line.count <= remaining {
        lines.append(line)
        totalChars += separator + line.count
      } else {
        let truncated = String(line.prefix(remaining))
        if !truncated.isEmpty {
          lines.append(truncated)
          totalChars += separator + truncated.count
        }
        return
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
