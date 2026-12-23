# Ticket OCR File Upload (PDF / Image) + Sample-Pool Maestro Validation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a second input path to the existing ticket OCR pipeline - picking a PDF or image file - and validate real on-device OCR over a committed pool of sample tickets with an opt-in Maestro e2e suite.

**Architecture:** The native plugin (`packages/jetlag_platform_plugin`) gains two methods on the existing `jetlag_manager/ticket_ocr` channel: `pickAndScanFile` (system document picker → PDFKit/`PdfRenderer` page rendering → the existing Apple Vision / ML Kit recognition → one combined text payload) and `recognizeFile` (same recognition, no UI, used by the debug sample entry). The Dart `TicketOcrService` exposes both and the trip builder gets an "Upload ticket" button plus a debug-only sample menu. A manifest-driven sample pool feeds both host tests and the Maestro flows.

**Tech Stack:** Flutter 3.50 / Dart 3.14, Swift (PDFKit + Vision, `UIDocumentPickerViewController`), Kotlin (`PdfRenderer` + ML Kit, `ACTION_OPEN_DOCUMENT`), Maestro, Riverpod.

**Spec:** `docs/superpowers/specs/2026-12-23-ticket-ocr-file-upload-design.md`

## Global Constraints

- No new third-party dependencies (no `file_picker`, no Dart PDF renderer).
- Fully on-device and offline; never persist the picked ticket. iOS deletes its `asCopy` temp file unconditionally after OCR; Android reads the content URI in place.
- Shared caps: 10 PDF pages, 2000 px max raster dimension, 200k-char combined text.
- Channel payload shape is unchanged: `{status: ok, text, lines}` | `{status: cancelled}` | `{status: unavailable, reason}`. `denied` is unused for file input (no runtime permission).
- Semantics ids are the Maestro contract; every existing id must keep working.
- `dart format --line-length 100`; `flutter analyze --fatal-infos`; app coverage gate ≥90%; `scripts/package_gate.sh` (≥95%) for the plugin package.
- Verification commands need the toolchain: `export PATH="$HOME/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"`.

## Review Focus

Most likely inputs/failure modes a user will hit, in order:

1. **Corrupt or password-protected PDF** - a reasonable user expects a clear "could not read" message, not a hang or crash. Owned by Tasks 2-3 (manual checklist) and Task 1 (unavailable mapping).
2. **Multi-page PDF where a later page has the leg** - every page must be OCR'd in order; silently dropping pages loses the leg. Owned by Tasks 2-3 (manual checklist) and Task 5 (manifest multi-page sample + parser test).
3. **Picked file with no or odd extension** (downloaded "ticket") - PDF detection must sniff `%PDF`, not trust the extension. Owned by Tasks 2-3 (manual checklist).
4. **iOS `asCopy` temp file left behind when OCR fails** - a privacy regression. Owned by Task 2 (manual checklist: inspect tmp dir after a failed scan).
5. **Second scan while one is running / busy channel** - the pending result must complete exactly once and the button must re-enable. Owned by Task 4 (widget test with a throwing fake) and Task 1 (`OCR_BUSY` mapping).

---

## Task 1: Channel contract + Dart OCR service (upload/file) + fake

**Files:**
- Modify: `packages/jetlag_platform_plugin/lib/jetlag_platform_plugin.dart`
- Modify: `packages/jetlag_platform_plugin/test/jetlag_platform_plugin_test.dart`
- Modify: `lib/features/trip_builder/ticket_ocr_service.dart`
- Test: `test/trip_builder/ticket_ocr_service_test.dart`

**Interfaces:**
- Consumes: existing `jetlagTicketOcrChannel`, `MethodChannelTicketOcrService._mapPayload`.
- Produces (used by Tasks 2-4 and 6):
  - `const String jetlagTicketOcrUploadMethod = 'pickAndScanFile';`
  - `const String jetlagTicketOcrFileMethod = 'recognizeFile';`
  - `TicketOcrService.pickAndRecognize()`, `TicketOcrService.recognizeFile(String path)` → `Future<TicketOcrResult>`
  - `FakeTicketOcrService({TicketOcrResult result, TicketOcrResult uploadResult, TicketOcrResult fileResult, Duration delay, Object? error})` with `int callCount` (camera), `int uploadCallCount`, `int fileCallCount`, `String? lastFilePath`.

- [ ] **Step 1: Write the failing tests**

Append to `test/trip_builder/ticket_ocr_service_test.dart`:

```dart
group('upload and file methods', () {
  test('pickAndRecognize invokes pickAndScanFile and maps ok payload', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, jetlagTicketOcrUploadMethod);
      return <String, Object?>{
        'status': 'ok',
        'text': 'DEL → SFO',
        'lines': <String>['DEL → SFO'],
      };
    });

    final success = await service.pickAndRecognize() as TicketOcrSuccess;

    expect(success.rawText, 'DEL → SFO');
    expect(success.lines, ['DEL → SFO']);
  });

  test('recognizeFile sends the path and maps cancelled', () async {
    Object? sentPath;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, jetlagTicketOcrFileMethod);
      sentPath = (call.arguments as Map<Object?, Object?>)['path'];
      return <String, Object?>{'status': 'cancelled'};
    });

    expect(await service.recognizeFile('/tmp/ticket.pdf'), isA<TicketOcrCancelled>());
    expect(sentPath, '/tmp/ticket.pdf');
  });

  test('upload PlatformException maps to unavailable', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'OCR_BUSY', message: 'A ticket scan is already in progress');
    });

    final result = await service.pickAndRecognize() as TicketOcrUnavailable;

    expect(result.reason, 'A ticket scan is already in progress');
  });

  test('fake tracks camera, upload and file calls separately', () async {
    final fake = FakeTicketOcrService(
      uploadResult: const TicketOcrUnavailable('no picker'),
      fileResult: const TicketOcrSuccess(rawText: 'ok', lines: ['ok']),
    );

    await fake.captureAndRecognize();
    await fake.pickAndRecognize();
    await fake.recognizeFile('/tmp/a.pdf');

    expect(fake.callCount, 1);
    expect(fake.uploadCallCount, 1);
    expect(fake.fileCallCount, 1);
    expect(fake.lastFilePath, '/tmp/a.pdf');
  });
});
```

Extend the plugin test's method-name test with:

```dart
expect(jetlagTicketOcrUploadMethod, 'pickAndScanFile');
expect(jetlagTicketOcrFileMethod, 'recognizeFile');
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/trip_builder/ticket_ocr_service_test.dart`
Run: `cd packages/jetlag_platform_plugin && flutter test`
Expected: FAIL to compile - `pickAndRecognize` / `jetlagTicketOcrUploadMethod` are undefined.

- [ ] **Step 3: Implement the contract**

In `packages/jetlag_platform_plugin/lib/jetlag_platform_plugin.dart` next to `jetlagTicketOcrMethod`:

```dart
/// Method name of the document-picker (PDF / image upload) OCR request.
const String jetlagTicketOcrUploadMethod = 'pickAndScanFile';

/// Method name of the no-UI file OCR request: `{path: String}` → same payload.
const String jetlagTicketOcrFileMethod = 'recognizeFile';
```

In `lib/features/trip_builder/ticket_ocr_service.dart`, add both methods to the interface, refactor `captureAndRecognize`'s body into a private `_invoke(String method, [Object? arguments])` that all three methods share, and extend the fake:

```dart
abstract interface class TicketOcrService {
  Future<TicketOcrResult> captureAndRecognize();
  Future<TicketOcrResult> pickAndRecognize();
  Future<TicketOcrResult> recognizeFile(String path);
}
```

```dart
final class FakeTicketOcrService implements TicketOcrService {
  FakeTicketOcrService({
    this.result = const TicketOcrCancelled(),
    this.uploadResult = const TicketOcrCancelled(),
    this.fileResult = const TicketOcrCancelled(),
    this.delay = Duration.zero,
    this.error,
  });
  // ... callCount unchanged (camera); add uploadCallCount, fileCallCount, lastFilePath
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/trip_builder/ticket_ocr_service_test.dart`
Run: `cd packages/jetlag_platform_plugin && flutter test`
Expected: PASS for both.

- [ ] **Step 5: Commit**

```bash
git add packages/jetlag_platform_plugin/lib/jetlag_platform_plugin.dart \
  packages/jetlag_platform_plugin/test/jetlag_platform_plugin_test.dart \
  lib/features/trip_builder/ticket_ocr_service.dart \
  test/trip_builder/ticket_ocr_service_test.dart
git commit -m "feat(ticket-ocr): add upload and file recognition to the OCR service contract"
```

---

## Task 2: iOS - document picker + PDF/image file recognition

There are no native unit tests in this repo (the plugin has Dart tests only); the native work is verified by a simulator build plus the manual checklist in Step 5, and end-to-end by Task 7.

**Files:**
- Modify: `packages/jetlag_platform_plugin/ios/Classes/JetlagPlatformPlugin.swift`

**Interfaces:**
- Consumes: channel method names `pickAndScanFile` / `recognizeFile` from Task 1; existing `TicketOcrCoordinator`, `activeTicketOcr`, `topViewController()`, `recognizeText(cgImage:orientation:)`.
- Produces: native handling of both methods returning the standard payload maps.

- [ ] **Step 1: Extend the channel dispatch**

Replace the single-method guard in `registerTicketOcrChannel` with:

```swift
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
      result(FlutterError(code: "BAD_ARGS", message: "recognizeFile needs a path", details: nil))
      return
    }
    startTicketFileRecognize(path: path, result: result)
  default:
    result(FlutterMethodNotImplemented)
  }
}
```

- [ ] **Step 2: Add the picker and file entry points**

Add `import PDFKit` and `import UniformTypeIdentifiers` at the top. New statics, all reusing the single `activeTicketOcr` busy slot (same `OCR_BUSY` error as the camera path):

```swift
private static func startTicketFilePick(result: @escaping FlutterResult) {
  // main.async, busy guard, topViewController() guard like startTicketOcr
  // coordinator + UIDocumentPickerViewController(forOpeningContentTypes:
  //   [.pdf, .png, .jpeg, .heic, .tiff], asCopy: true), delegate = coordinator,
  //   coordinator.documentPicker = picker, presenter.present(...)
}

private static func startTicketFileRecognize(path: String, result: @escaping FlutterResult) {
  // main.async, busy guard, coordinator, activeTicketOcr = coordinator,
  // coordinator.recognizeFile(at: URL(fileURLWithPath: path))
}
```

- [ ] **Step 3: Teach `TicketOcrCoordinator` the file path**

- Conform to `UIDocumentPickerDelegate`, add `var documentPicker: UIDocumentPickerViewController?`, and dismiss whichever picker is presented in `complete()`.
- `documentPickerWasCancelled` → `finish(["status": "cancelled"])`.
- `didPickDocumentsAt urls` → dismiss, take `urls.first`, record it for deletion, `startAccessingSecurityScopedResource()` around reading, then `recognizeFile(at:)`.
- `recognizeFile(at url: URL)`: read the first 5 bytes; `%PDF-` (or `.pdf` extension) → PDF path; otherwise image path. Unreadable file → `unavailable` with reason.
- Image path: `UIImage(contentsOfFile:)` → reuse the existing `recognizeText(cgImage:orientation:)`.
- PDF path: `PDFDocument(url:)`; `isLocked` → `unavailable` ("PDF is password protected"); `pageCount == 0` → `unavailable`; render at most 10 pages, each at ≤2000 px max side (cap scale-up at 3x) with `UIGraphicsImageRenderer` + `page.draw(with: .mediaBox, ...)`, on a white background.
- OCR each rendered page sequentially on a background queue with the same `VNRecognizeTextRequest` settings and the same top-to-bottom/left-to-right sort as the camera path; append lines in page order; truncate to 200k chars; finish once with `{status: ok, text, lines}`. Any page failure → `unavailable` with the page number in the reason.
- In `complete()`, after `result(value)`, delete the recorded picked temp URL with `try? FileManager.default.removeItem(at:)` - on success, cancel and failure alike.

- [ ] **Step 4: Verify the plugin compiles for the simulator**

Run: `export PATH="$HOME/flutter/bin:$PATH" && flutter build ios --simulator --debug`
Expected: build succeeds (no Swift errors).

- [ ] **Step 5: Manual device checklist (record results in the PR)**

On the iOS simulator with the app built in Step 4:
- Upload a single-leg PDF → review sheet shows the leg.
- Upload the multi-page PDF → the leg on page 2 is found.
- Upload a PNG and a JPEG → legs found.
- Upload a corrupt/renamed file → inline "unavailable" message, no crash.
- Cancel the picker → silent, existing legs untouched.
- After each scan, the app tmp dir contains no leftover picked copy (especially after the corrupt-file case).

- [ ] **Step 6: Commit**

```bash
git add packages/jetlag_platform_plugin/ios/Classes/JetlagPlatformPlugin.swift
git commit -m "feat(ticket-ocr-ios): document picker and PDF/image file recognition"
```

---

## Task 3: Android - document picker + PDF/image file recognition

Verified by an APK build plus the manual checklist (no native test harness in this repo).

**Files:**
- Modify: `packages/jetlag_platform_plugin/android/src/main/kotlin/com/jetlagmanager/jetlag_platform_plugin/JetlagPlatformPlugin.kt`

**Interfaces:**
- Consumes: `pickAndScanFile` / `recognizeFile` method names; existing `TicketOcrHandler` state (`active`, `pendingResult`, `finish`, `finishOnMain`, `finishUnavailable`), `ActivityAware` binding listeners.
- Produces: native handling of both methods with the standard payload maps.

- [ ] **Step 1: Extend the method dispatch**

```kotlin
override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
        METHOD_CAPTURE -> captureAndScanText(result)
        METHOD_PICK_FILE -> pickAndScanFile(result)
        METHOD_RECOGNIZE_FILE -> {
            val path = call.argument<String>("path")
            if (path.isNullOrBlank()) {
                result.error("BAD_ARGS", "recognizeFile needs a path", null)
            } else {
                recognizeFile(File(path), result)
            }
        }
        else -> result.notImplemented()
    }
}
```

- [ ] **Step 2: Picker launch + activity result**

- `pickAndScanFile(result)`: same busy/`pendingResult` bookkeeping as `captureAndScanText`; needs `activity` (else `finishUnavailable("No activity available to open the file picker")`). Launch:

```kotlin
val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
    addCategory(Intent.CATEGORY_OPENABLE)
    type = "*/*"
    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/pdf", "image/*"))
}
currentActivity.startActivityForResult(intent, REQUEST_PICK_FILE)
```

- In `onActivityResult`, handle `REQUEST_PICK_FILE` (new constant `7303`): null `pendingResult` → ignore; `RESULT_OK` with `data?.data` → `recognizeUri(uri)`; otherwise `finish(mapOf("status" to "cancelled"))`.

- [ ] **Step 3: Recognise the picked file**

- `recognizeFile(file: File, result)`: same busy bookkeeping, then `recognizeUri(Uri.fromFile(file))`.
- `recognizeUri(uri)`: `appContext.contentResolver.getType(uri)`; when null, guess from the path extension (`.pdf` → PDF, else image). `application/pdf` → PDF path; `image/*` → image path; anything else → `finishUnavailable("Unsupported file type")`.
- Image path: `InputImage.fromFilePath(appContext, uri)` → existing ML Kit completion pattern (recognizer closed, payload finished on main).
- PDF path: `contentResolver.openFileDescriptor(uri, "r")` → `PdfRenderer`; for `min(pageCount, 10)` pages render each page to an `ARGB_8888` bitmap scaled to ≤2000 px max side (`PdfRenderer.Page.render`), feed `InputImage.fromBitmap(bitmap, 0)` through one `TextRecognizer` **sequentially**, accumulate lines in page order. Close renderer + descriptor, recycle bitmaps and close the recognizer through an idempotent `AtomicBoolean` cleanup on every path (success, failure, exception), mirroring `runTextRecognition`. Any page failure → `unavailable` with the page number.
- Truncate combined text to 200k chars; finish once.

- [ ] **Step 4: Verify the APK builds**

Run: `export PATH="$HOME/flutter/bin:$HOME/Library/Android/sdk/platform-tools:$PATH" && flutter build apk --debug`
Expected: build succeeds.

- [ ] **Step 5: Manual device checklist (record results in the PR)**

Same list as Task 2 Step 5 on the Android emulator; additionally confirm no temp files are created at all for picked files (content URIs are read in place).

- [ ] **Step 6: Commit**

```bash
git add packages/jetlag_platform_plugin/android/src/main/kotlin/com/jetlagmanager/jetlag_platform_plugin/JetlagPlatformPlugin.kt
git commit -m "feat(ticket-ocr-android): document picker and PDF/image file recognition"
```

---

## Task 4: "Upload ticket" button in the trip builder

**Files:**
- Modify: `lib/features/trip_builder/trip_builder_screen.dart`
- Test: `test/trip_builder_test.dart`

**Interfaces:**
- Consumes: `TicketOcrService.pickAndRecognize()` from Task 1; existing `_openScanReview`, `_unavailableScanMessage`, `_scanning`, `scanOverrides` test helper.
- Produces: semantics id `trip_upload_ticket` (Maestro contract); `_uploadTicket()` shares the result switch with `_scanTicket()`.

- [ ] **Step 1: Write the failing widget tests**

Add to the `ticket scan (Task 7)` group in `test/trip_builder_test.dart`:

```dart
testWidgets('upload success opens review and adds legs', (tester) async {
  final ocr = FakeTicketOcrService(
    uploadResult: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
  );
  await pumpApp(tester, extraOverrides: scanOverrides(ocr));

  await tapId(tester, 'trip_upload_ticket');
  expect(ocr.uploadCallCount, 1);
  expect(byId('scan_review_leg_0'), findsOneWidget);

  await tapId(tester, 'scan_review_add');
  expect(byId('saved_leg_0'), findsOneWidget);
  expect(byId('saved_leg_1'), findsOneWidget);
});

testWidgets('upload unavailable shows inline and keeps legs', (tester) async {
  final ocr = FakeTicketOcrService(uploadResult: const TicketOcrUnavailable('no picker'));
  await pumpApp(tester, extraOverrides: scanOverrides(ocr));
  await enterDefaultLeg(tester);

  await tapId(tester, 'trip_upload_ticket');
  expect(byId('scan_review_leg_0'), findsNothing);
  expect(byId('trip_save_error'), findsOneWidget);
  expect(saveErrorText(tester), contains('no picker'));
  expect(byId('saved_leg_0'), findsOneWidget);
});

testWidgets('upload busy error re-enables the button', (tester) async {
  final ocr = FakeTicketOcrService(error: PlatformException(code: 'OCR_BUSY'));
  await pumpApp(tester, extraOverrides: scanOverrides(ocr));

  await tapId(tester, 'trip_upload_ticket');

  final button = tester.widget<FilledButton>(
    find.descendant(of: byId('trip_upload_ticket'), matching: find.byType(FilledButton)),
  );
  expect(button.onPressed, isNotNull);
  expect(byId('trip_save_error'), findsOneWidget);
});
```

(Add `import 'package:flutter/services.dart';` next to the other imports in `test/trip_builder_test.dart` - it is not imported yet and `PlatformException` comes from there.)

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/trip_builder_test.dart --plain-name 'upload'`
Expected: FAIL - `trip_upload_ticket` not found.

- [ ] **Step 3: Implement**

Refactor `_scanTicket` into `_runOcr(Future<TicketOcrResult> Function() request)` holding the existing switch/error handling, then:

```dart
Future<void> _scanTicket() => _runOcr(() => ref.read(ticketOcrServiceProvider).captureAndRecognize());
Future<void> _uploadTicket() => _runOcr(() => ref.read(ticketOcrServiceProvider).pickAndRecognize());
```

Replace the two-button `Row` with a `Wrap(spacing: 8, runSpacing: 8)` containing the existing Add leg and Scan ticket buttons plus:

```dart
Semantics(
  identifier: 'trip_upload_ticket',
  child: FilledButton(
    onPressed: canScan ? () => unawaited(_uploadTicket()) : null,
    child: const Text('Upload ticket'),
  ),
),
```

Keep every existing semantics id and the `canScan` gating rules identical.

- [ ] **Step 4: Run the whole suite**

Run: `flutter test test/trip_builder_test.dart`
Expected: PASS (all existing scan tests unchanged).

- [ ] **Step 5: Commit**

```bash
git add lib/features/trip_builder/trip_builder_screen.dart test/trip_builder_test.dart
git commit -m "feat(trip-builder): upload a ticket PDF or image through the existing OCR review"
```

---

## Task 5: Sample pool - manifest, generator, fixtures, host test

**Files:**
- Create: `assets/ocr_samples/manifest.json`
- Create: `tool/ocr_samples/generate_ocr_samples.dart`
- Create (generated, committed): `assets/ocr_samples/single_leg.pdf`, `multi_leg.pdf`, `multi_page.pdf`, `noise_only.pdf`, `single_leg.png`, `multi_leg.jpg`
- Modify: `pubspec.yaml` (assets)
- Test: `test/trip_builder/ocr_samples_manifest_test.dart`

**Interfaces:**
- Consumes: `parseTicketText` + `AirportRepository` (same in-memory airport DB pattern as `test/trip_builder/ticket_text_parser_test.dart`).
- Produces (used by Tasks 6-7): `assets/ocr_samples/manifest.json` with `{"version": 1, "samples": [{"file", "mime", "pages": [[line, ...], ...], "legs": [{"origin", "dest", "carrier", "flightNumber", "depWall", "arrWall"}]}]}`.

- [ ] **Step 1: Write the manifest**

```json
{
  "version": 1,
  "samples": [
    {
      "file": "single_leg.pdf",
      "mime": "application/pdf",
      "pages": [["BOARDING PASS", "AIR INDIA", "AI 173", "DEL → SFO", "24 Dec 2031", "02:15 09:55", "SEAT 32A GATE 14"]],
      "legs": [{"origin": "DEL", "dest": "SFO", "carrier": "AI", "flightNumber": "173", "depWall": "2031-12-24T02:15", "arrWall": "2031-12-24T09:55"}]
    },
    {
      "file": "multi_leg.pdf",
      "mime": "application/pdf",
      "pages": [["E-TICKET ITINERARY", "AI 101", "BLR → LHR", "24 Dec 2031 09:30 14:00", "BA 118", "LHR → JFK", "24 Dec 2031 18:00 21:00"]],
      "legs": [
        {"origin": "BLR", "dest": "LHR", "carrier": "AI", "flightNumber": "101", "depWall": "2031-12-24T09:30", "arrWall": "2031-12-24T14:00"},
        {"origin": "LHR", "dest": "JFK", "carrier": "BA", "flightNumber": "118", "depWall": "2031-12-24T18:00", "arrWall": "2031-12-24T21:00"}
      ]
    },
    {
      "file": "multi_page.pdf",
      "mime": "application/pdf",
      "pages": [["JETLAG AIR", "E-TICKET RECEIPT"], ["JL 42", "DEL → BLR", "26 Dec 2031 10:00 12:30"]],
      "legs": [{"origin": "DEL", "dest": "BLR", "carrier": "JL", "flightNumber": "42", "depWall": "2031-12-26T10:00", "arrWall": "2031-12-26T12:30"}]
    },
    {
      "file": "single_leg.png",
      "mime": "image/png",
      "source": "single_leg.pdf",
      "pages": [["BOARDING PASS", "AIR INDIA", "AI 173", "DEL → SFO", "24 Dec 2031", "02:15 09:55", "SEAT 32A GATE 14"]],
      "legs": [{"origin": "DEL", "dest": "SFO", "carrier": "AI", "flightNumber": "173", "depWall": "2031-12-24T02:15", "arrWall": "2031-12-24T09:55"}]
    },
    {
      "file": "multi_leg.jpg",
      "mime": "image/jpeg",
      "source": "multi_leg.pdf",
      "pages": [["E-TICKET ITINERARY", "AI 101", "BLR → LHR", "24 Dec 2031 09:30 14:00", "BA 118", "LHR → JFK", "24 Dec 2031 18:00 21:00"]],
      "legs": [
        {"origin": "BLR", "dest": "LHR", "carrier": "AI", "flightNumber": "101", "depWall": "2031-12-24T09:30", "arrWall": "2031-12-24T14:00"},
        {"origin": "LHR", "dest": "JFK", "carrier": "BA", "flightNumber": "118", "depWall": "2031-12-24T18:00", "arrWall": "2031-12-24T21:00"}
      ]
    },
    {
      "file": "noise_only.pdf",
      "mime": "application/pdf",
      "pages": [["TRAVEL NEWSLETTER", "Winter deals for members", "Visit our blog for tips"]],
      "legs": []
    }
  ]
}
```

- [ ] **Step 2: Write the generator**

`tool/ocr_samples/generate_ocr_samples.dart` - a pure-Dart CLI (no Flutter imports) that reads the manifest and renders each PDF sample, deterministically:

- Minimal PDF writer: `%PDF-1.4` header; objects for catalog, pages tree, one page object per manifest page (`MediaBox [0 0 595 842]`), one shared Helvetica font object, and one content stream per page; a correct xref table and trailer.
- Content stream per page: `BT /F1 20 Tf 60 780 Td 28 TL` then for each line `(escaped) Tj T*`, then `ET`; escape `\`, `(`, `)`.
- Skip samples whose `mime` is not `application/pdf` (they are rasterised from their `source` in Step 3).
- No timestamps or ordering nondeterminism: running it twice produces byte-identical PDFs.

Run it: `dart run tool/ocr_samples/generate_ocr_samples.dart`
Expected: the four PDFs appear under `assets/ocr_samples/`.

- [ ] **Step 3: Rasterise the image samples (macOS tooling, outputs committed)**

```bash
sips -s format png -Z 2000 assets/ocr_samples/single_leg.pdf --out assets/ocr_samples/single_leg.png
sips -s format jpeg -Z 2000 assets/ocr_samples/multi_leg.pdf --out assets/ocr_samples/multi_leg.jpg
```

If `sips` refuses PDF input, use `qlmanage -t -s 2000 -o /tmp assets/ocr_samples/single_leg.pdf` and rename the produced `single_leg.pdf.png`. Check both outputs are legible (open them once).

- [ ] **Step 4: Register the assets**

In `pubspec.yaml` under `flutter: assets:` add `- assets/ocr_samples/` (whole folder, so the manifest ships too).

- [ ] **Step 5: Write the failing manifest test**

`test/trip_builder/ocr_samples_manifest_test.dart`:

```dart
List<dynamic> loadSamples() {
  final manifest = jsonDecode(File('assets/ocr_samples/manifest.json').readAsStringSync());
  return manifest['samples'] as List<dynamic>;
}

test('every sample exists with a signature matching its mime', () async {
  for (final sample in loadSamples()) {
    final file = File('assets/ocr_samples/${sample['file']}');
    expect(file.existsSync(), isTrue, reason: sample['file']);
    final header = await file.openRead(0, 8).expand((b) => b).toList();
    final expected = switch (sample['mime']) {
      'application/pdf' => '%PDF'.codeUnits,
      'image/png' => [0x89, 0x50, 0x4E, 0x47],
      'image/jpeg' => [0xFF, 0xD8],
      _ => fail('unknown mime ${sample['mime']}'),
    };
    expect(header.take(expected.length), expected, reason: sample['file']);
  }
});

test('ideal OCR text parses to exactly the manifest legs', () async {
  // makeAirportDb() with DEL, SFO, BLR, LHR, JFK (+ existing rows).
  for (final sample in loadSamples()) {
    final text = (sample['pages'] as List).expand((p) => p as List).cast<String>().join('\n');
    final candidates = await parseTicketText(text, airportRepository, DateTime(2026, 12, 23));
    expect(candidates.length, (sample['legs'] as List).length, reason: sample['file']);
    for (var i = 0; i < candidates.length; i++) {
      final leg = sample['legs'][i];
      expect(candidates[i].originIata, leg['origin']);
      expect(candidates[i].destIata, leg['dest']);
      expect(candidates[i].carrierIata, leg['carrier']);
      expect(candidates[i].flightNumber, leg['flightNumber']);
      expect(candidates[i].depLocalWall, leg['depWall']);
      expect(candidates[i].arrLocalWall, leg['arrWall']);
    }
  }
});
```

- [ ] **Step 6: Run the test; fix the manifest or sample text until it passes**

Run: `flutter test test/trip_builder/ocr_samples_manifest_test.dart`
Expected: PASS. If a leg parses differently, adjust the manifest's page text (and regenerate the PDFs) - the parser is the source of truth and is not changed by this plan.

- [ ] **Step 7: Commit**

```bash
git add pubspec.yaml assets/ocr_samples tool/ocr_samples test/trip_builder/ocr_samples_manifest_test.dart
git commit -m "feat(ocr-samples): manifest-driven sample ticket pool with a host validation test"
```

---

## Task 6: Debug-only sample menu in the trip builder

**Files:**
- Create: `lib/features/trip_builder/ocr_sample_pool.dart`
- Modify: `lib/features/trip_builder/trip_builder_screen.dart`
- Test: `test/trip_builder/ocr_sample_pool_test.dart`, `test/trip_builder_test.dart`

**Interfaces:**
- Consumes: manifest from Task 5; `TicketOcrService.recognizeFile(String path)` from Task 1; `_runOcr` from Task 4.
- Produces:
  - `final class OcrSample { final String file; final String mime; String get id => 'ocr_sample_${file.replaceAll('.', '_')}'; }` (e.g. `multi_leg.pdf` → `ocr_sample_multi_leg_pdf`)
  - `Future<List<OcrSample>> loadOcrSamples({AssetBundle bundle = rootBundle})`
  - `Future<File> materializeOcrSample(OcrSample sample, {AssetBundle bundle = rootBundle, Directory? directory})` - writes `assets/ocr_samples/<file>` to a temp file and returns it.

- [ ] **Step 1: Write the failing pool test**

`test/trip_builder/ocr_sample_pool_test.dart`:

```dart
testWidgets('loads every sample from the manifest', (tester) async {
  final samples = await loadOcrSamples();
  expect(samples, isNotEmpty);
  expect(samples.map((s) => s.file), containsAll(['single_leg.pdf', 'multi_leg.jpg']));
  expect(samples.first.id, startsWith('ocr_sample_'));
});

testWidgets('materializes a sample to a real temp file', (tester) async {
  final samples = await loadOcrSamples();
  final file = await materializeOcrSample(samples.first);
  addTearDown(() => file.deleteSync());
  expect(file.existsSync(), isTrue);
  expect(await file.readAsBytes(), isNotEmpty);
});
```

- [ ] **Step 2: Run it to verify it fails**

Run: `flutter test test/trip_builder/ocr_sample_pool_test.dart`
Expected: FAIL - `loadOcrSamples` undefined.

- [ ] **Step 3: Implement the pool loader**

`lib/features/trip_builder/ocr_sample_pool.dart`: parse `assets/ocr_samples/manifest.json` with `dart:convert`, map to the immutable `OcrSample` list, and write sample bytes with `dart:io` into `Directory.systemTemp.createTempSync('ocr_sample_')`.

- [ ] **Step 4: Write the failing widget test**

Add to `test/trip_builder_test.dart`:

```dart
testWidgets('debug sample menu runs a bundled sample through recognizeFile', (tester) async {
  final ocr = FakeTicketOcrService(
    fileResult: const TicketOcrSuccess(rawText: _twoLegOcrText, lines: _twoLegOcrLines),
  );
  await pumpApp(tester, extraOverrides: scanOverrides(ocr));

  await tapId(tester, 'ocr_samples_menu');
  await tapId(tester, 'ocr_sample_multi_leg_pdf');

  expect(ocr.fileCallCount, 1);
  expect(ocr.lastFilePath, endsWith('.pdf'));
  expect(byId('scan_review_leg_0'), findsOneWidget);
  expect(File(ocr.lastFilePath!).existsSync(), isFalse);
});
```

(Add `dart:io` import if missing.)

- [ ] **Step 5: Implement the menu**

In the `AppBar` of `TripBuilderScreen`:

```dart
actions: [
  if (kDebugMode)
    IconButton(
      key: const ValueKey('ocr_samples_menu'),
      tooltip: 'OCR samples',
      icon: const Icon(Icons.science_outlined),
      onPressed: () => unawaited(_openOcrSamples()),
    ),
],
```

`_openOcrSamples()` loads the pool and shows a modal bottom sheet of `ListTile`s with `Semantics(identifier: sample.id)`. Tapping one pops the sheet and calls `_runOcr(() async { final file = await materializeOcrSample(sample); try { return await ref.read(ticketOcrServiceProvider).recognizeFile(file.path); } finally { if (file.existsSync()) file.deleteSync(); } })`. Wrap loading/materialize failures into `TicketOcrUnavailable` so `_saveError` gets a message. `kDebugMode` comes from `foundation`.

- [ ] **Step 6: Run the tests**

Run: `flutter test test/trip_builder_test.dart test/trip_builder/ocr_sample_pool_test.dart`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add lib/features/trip_builder/ocr_sample_pool.dart lib/features/trip_builder/trip_builder_screen.dart \
  test/trip_builder/ocr_sample_pool_test.dart test/trip_builder_test.dart
git commit -m "feat(trip-builder): debug-only OCR sample menu backed by the bundled pool"
```

---

## Task 7: Maestro `ocr` suite + e2e script wiring

**Files:**
- Create: `.maestro/ocr_samples.yaml`
- Create: `.maestro/subflows/ocr_sample_legs.yaml`
- Modify: `scripts/e2e_ios.sh`, `scripts/e2e_android.sh`

**Interfaces:**
- Consumes: semantics ids `trip_upload_ticket` (Task 4), `ocr_samples_menu` / `ocr_sample_<base>` (Task 6), existing `subflows/onboarding.yaml`, `subflows/create_trip.yaml`, review-sheet ids `scan_review_leg_0`, `scan_review_cancel`.
- Produces: `E2E_SUITE=ocr` on both runners.

- [ ] **Step 1: Write the reusable sample subflow**

`.maestro/subflows/ocr_sample_legs.yaml`:

```yaml
# Drives one bundled OCR sample through the real native OCR path and checks the
# review sheet. Params: SAMPLE (id suffix), ROUTE (expected route text).
appId: com.jetlagmanager.jetlag_manager
---
- tapOn:
    id: "ocr_samples_menu"
- tapOn:
    id: "ocr_sample_${SAMPLE}"
- extendedWaitUntil:
    visible:
      id: "scan_review_leg_0"
    timeout: 90000
- assertVisible: "${ROUTE}"
- tapOn:
    id: "scan_review_cancel"
```

- [ ] **Step 2: Write the suite flow**

`.maestro/ocr_samples.yaml` (shared by both platforms - it uses no keyboard):

```yaml
# Opt-in OCR sample pool (E2E_SUITE=ocr): every bundled sample runs through the
# real on-device OCR (Vision / ML Kit) and the review sheet asserts the parsed
# route. Not tagged smoke; not part of E2E_SUITE=all.
appId: com.jetlagmanager.jetlag_manager
name: Ticket OCR sample pool
---
- launchApp:
    clearState: true
- tapOn:
    text: "Allow"
    optional: true
- waitForAnimationToEnd:
    timeout: 10000
- runFlow: subflows/onboarding.yaml
- runFlow: subflows/create_trip.yaml
# Re-open the saved trip in the builder.
- tapOn: "BLR to SFO trip.*"
- extendedWaitUntil:
    visible:
      id: "trip_upload_ticket"
    timeout: 30000
- runFlow:
    file: subflows/ocr_sample_legs.yaml
    env:
      SAMPLE: single_leg_pdf
      ROUTE: "DEL → SFO"
- runFlow:
    file: subflows/ocr_sample_legs.yaml
    env:
      SAMPLE: multi_page_pdf
      ROUTE: "DEL → BLR"
- runFlow:
    file: subflows/ocr_sample_legs.yaml
    env:
      SAMPLE: single_leg_png
      ROUTE: "DEL → SFO"
# Noise-only sample: OCR succeeds but no leg parses -> empty state.
- tapOn:
    id: "ocr_samples_menu"
- tapOn:
    id: "ocr_sample_noise_only_pdf"
- extendedWaitUntil:
    visible: "No flight legs were detected in the scanned text."
    timeout: 90000
- tapOn:
    id: "scan_review_cancel"
```

Sample ids are `ocr_sample_<file with dots replaced by underscores>` (Task 6), e.g. `ocr_sample_single_leg_pdf`, `ocr_sample_single_leg_png`, `ocr_sample_noise_only_pdf`.

- [ ] **Step 3: Wire the scripts**

In both `scripts/e2e_ios.sh` and `scripts/e2e_android.sh`:

- Skip the integration leg for this suite unless explicitly requested: right after `RUN_INTEGRATION=...` is set, add

```bash
# The OCR suite is about native OCR on the simulator/emulator; the Dart
# integration journey is not part of it unless explicitly asked for.
if [[ "${SUITE}" == "ocr" && -z "${E2E_INTEGRATION:-}" ]]; then
  RUN_INTEGRATION=0
fi
```

- Add to the `case "${SUITE}"` block (iOS example, same shape on Android):

```bash
ocr)
  run_flow .maestro/ocr_samples.yaml \
    build/e2e/maestro-ocr-ios.xml build/e2e/maestro-ocr-ios
  ;;
```

- Update the `E2E_SUITE` usage comment in both headers.

- [ ] **Step 4: Verify on a simulator (device-dependent; manual step)**

Run: `export PATH="$HOME/flutter/bin:$PATH" && E2E_SUITE=ocr bash scripts/e2e_ios.sh`
Expected: Maestro flow passes; artifacts in `build/e2e/`. Then the same on Android:
`E2E_SUITE=ocr bash scripts/e2e_android.sh`
If OCR text differs from the fixture (blurry raster), fix the fixture rendering (larger font / higher raster) in Task 5's generator - do not weaken the assertion.

- [ ] **Step 5: Run the full guardrail check**

Run: `bash scripts/check.sh`
Expected: all P0 gates pass.

- [ ] **Step 6: Commit**

```bash
git add .maestro/ocr_samples.yaml .maestro/subflows/ocr_sample_legs.yaml scripts/e2e_ios.sh scripts/e2e_android.sh
git commit -m "test(e2e): opt-in Maestro OCR sample-pool suite"
```
