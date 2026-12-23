# Ticket OCR File Upload (PDF / Image) + Sample-Pool Maestro Validation — Design

**Date:** 2026-12-23
**Branch:** `ticket_ocr_file_upload` (worktree off `flight_ticket_ocr_scanner`)
**Status:** awaiting approval

## 1. Intent

The ticket OCR scanner has exactly one input today: the camera. Users often receive
tickets as PDFs (email attachments) or screenshots, and retyping those legs is slow and
error-prone. This change adds a second input path — picking a PDF or image file — to the
existing OCR pipeline, and proves it works with a committed pool of sample tickets driven
by Maestro e2e flows.

The parser (`ticket_text_parser.dart`) and review sheet (`ticket_scan_review_sheet.dart`)
are input-agnostic: they consume raw text lines. The change is therefore confined to the
OCR seam (Dart service + native plugin), the trip-builder entry points, and the e2e
harness.

## 2. Goals / non-goals / anti-goals

**Goals**

- Upload a PDF or image ticket from the trip builder and land in the same review sheet.
- Multi-page PDFs: OCR every page (capped), preserving page order.
- Zero retention: picked files are read in place (or a temp copy on iOS) and never
  persisted; iOS temp copies are deleted unconditionally after OCR, like the camera path.
- A committed pool of sample tickets (PDF, PNG, JPEG, multi-page, noise-only) with a
  manifest of expected legs.
- Maestro e2e flows that run the whole pool through real on-device OCR on the iOS
  simulator and the Android emulator.
- Host tests for all Dart-side logic; a manual device checklist for the native pickers.

**Non-goals (deliberate, this pass)**

- No cloud OCR; still fully on-device and offline.
- No changes to the parser or the review sheet.
- No new third-party Flutter dependencies.
- No changes to the camera path.

**Anti-goals (would make this a failure even if it "works")**

- Saving or uploading the user's ticket anywhere (privacy regression).
- A sample pool that only exercises the fake OCR service instead of real Vision / ML Kit.
- A flaky Maestro flow that depends on navigating system file-picker UI.

## 3. Constraints

- Flutter 3.50 / Dart 3.14; `very_good_analysis`, 100-column format, ≥90% coverage gate.
- Native bits live in `packages/jetlag_platform_plugin` (repo precedent: the OCR plan
  avoided third-party camera/OCR plugins).
- Maestro flows follow the existing layout: `.maestro/*.yaml` (Android),
  `.maestro/ios/*.yaml` (iOS), shared `.maestro/subflows/`, semantics-id contract.
- e2e runners are `scripts/e2e_ios.sh` / `scripts/e2e_android.sh` with `E2E_SUITE`.

## 4. Approaches

### 4a. Where the file gets picked and PDFs rendered

- **A. Native in the plugin (chosen).** `UIDocumentPickerViewController` + PDFKit on iOS;
  `ACTION_OPEN_DOCUMENT` + `PdfRenderer` on Android; page images feed the existing
  Vision / ML Kit recognition. No new dependencies; file bytes never cross into Dart;
  consistent with the plugin precedent. Cost: more Swift/Kotlin, and the picker itself is
  device-only to test.
- **B. Dart-side picking/rendering.** `file_picker` + a Dart PDF renderer, then pass page
  images to a new native `recognizeImage` method. Less native code and a testable Dart
  layer, but adds two third-party deps the OCR plan explicitly avoided, and large PDFs get
  decoded in Dart memory.

### 4b. How Maestro drives the pool

- **A. Debug sample entry invoking the same native recognition path (chosen).** In debug
  builds the trip builder exposes the bundled sample pool; tapping a sample copies it from
  the asset bundle to a temp file and calls the native `recognizeFile` path — the same
  PDF-render + OCR code the picker uses. Deterministic on both platforms; validates real
  OCR, parser and review UI over the whole pool.
- **B. Drive the real system picker.** Seed files into Downloads (Android) / app Documents
  (iOS) and tap through DocumentsUI / Files in Maestro. The most "real", but the iOS Files
  picker is a stack of system sheets that Maestro cannot navigate reliably, and the flow
  would then depend on OS UI rather than on OCR quality.

The picker itself is covered by widget tests (fake channel) and the manual device
checklist, matching the repo's existing "camera/OCR cannot run on headless CI" stance.

## 5. Design

### 5.1 Channel contract (`packages/jetlag_platform_plugin/lib/jetlag_platform_plugin.dart`)

New methods on `jetlagTicketOcrChannel`:

- `pickAndScanFile` → opens the system document picker (PDF + image types) and OCRs the
  picked file. Same payload shape as `captureAndScanText`:
  `{status: ok, text, lines}` | `{status: cancelled}` | `{status: unavailable, reason}`.
  `denied` is unused: the document picker needs no runtime permission.
- `recognizeFile` (args `{path: String}`) → OCRs the file at `path` with no UI. Shared
  internal path used by the picker and by the debug sample entry.

### 5.2 Native

**iOS** (`JetlagPlatformPlugin.swift`):

- `pickAndScanFile`: present
  `UIDocumentPickerViewController(forOpeningContentTypes: [.pdf, .png, .jpeg, .heic, .tiff], asCopy: true)`
  from the existing presenter; cancel → cancelled; URL → `recognize(url)` with
  security-scoped access, then delete the temp copy unconditionally.
- `recognizeFile`: resolve `path` → `recognize(url)`.
- `recognize(url)`: PDF → `PDFDocument(url:)`; each page (cap 10) rendered at ≤2000 px max
  dimension, `VNRecognizeTextRequest` (accurate, no language correction), lines appended
  in page order. Image → Vision directly. Password-protected or corrupt PDF, unreadable
  file → `unavailable` with a reason.
- One scan at a time (existing busy semantics); result on the main thread.

**Android** (`JetlagPlatformPlugin.kt`, already `ActivityAware`):

- `pickAndScanFile`: `ACTION_OPEN_DOCUMENT`, `type: */*`,
  `EXTRA_MIME_TYPES: [application/pdf, image/*]` via the existing activity binding; result
  URI → `recognize(uri)`.
- `recognizeFile`: `Uri.fromFile(path)` → `recognize(uri)`.
- `recognize(uri)`: `contentResolver.getType`; PDF → `ParcelFileDescriptor` +
  `PdfRenderer`, page bitmaps (≤2000 px) → ML Kit per page in page order, renderer closed
  and bitmaps recycled on every path; image → `InputImage.fromFilePath` → ML Kit. Cap 10
  pages. Cleanup is idempotent, mirroring the camera path.

Shared limits: 10 pages, 2000 px raster, 200k-char combined text cap; every failure maps
to `{status: unavailable, reason}`.

### 5.3 Dart

`lib/features/trip_builder/ticket_ocr_service.dart`:

- `TicketOcrService` gains `Future<TicketOcrResult> pickAndRecognize()` and
  `Future<TicketOcrResult> recognizeFile(String path)`.
- `MethodChannelTicketOcrService` maps both through the existing `_mapPayload`.
- `FakeTicketOcrService` gains per-method results (`uploadResult`, `fileResult`) and call
  counters; existing camera tests stay unchanged.

### 5.4 UI (`lib/features/trip_builder/trip_builder_screen.dart`)

- Next to the existing `trip_scan_ticket` button, add `trip_upload_ticket`
  ("Upload ticket", `Icons.upload_file`) with the same enabled rules; both funnel into the
  shared review flow (`_openScanReview`).
- Debug-only (`kDebugMode`) overflow entry `ocr_samples_menu` listing the sample pool from
  the asset manifest; tapping `ocr_sample_<name>` copies the asset to a temp file, calls
  `recognizeFile`, and opens the review sheet. The menu entry never renders in release
  builds; the sample assets themselves stay in the bundle (synthetic, ~100 KB, no privacy
  risk) and `recognizeFile` stays exposed (no UI, sandbox-bounded) so no build-time
  asset-stripping mechanism is needed.
- Error copy: picker unavailable → the existing `_unavailableScanMessage`; cancelled →
  silent.

### 5.5 Sample pool (`assets/ocr_samples/`)

- `single_leg.pdf`, `multi_leg.pdf`, `multi_page.pdf` (legs on page 2), `single_leg.png`,
  `multi_leg.jpg`, `noise_only.pdf`.
- `manifest.json`: per fixture: file, mime, ideal OCR text, expected legs
  (origin/dest/carrier/number/dep/arr), note.
- Generator `tool/ocr_samples/generate_ocr_samples.dart`: PDFs from a tiny pure-Dart PDF
  writer (Helvetica text streams, no deps); PNGs rendered through Flutter `dart:ui` text
  painting in a `flutter test`-driven tool; the single JPEG is converted from its PNG with
  `sips` (macOS) once. Outputs are committed, so CI never needs the generator.
- Host test `test/trip_builder/ocr_samples_manifest_test.dart`: every fixture exists and
  has a valid signature (%PDF / PNG / JFIF); feeding each manifest's ideal OCR text
  through `parseTicketText` yields exactly the manifest's expected legs, keeping the
  expectations honest and parser-linked.

### 5.6 Maestro e2e

- Reuse `subflows/create_trip.yaml`, then re-open the saved trip into the builder
  (`subflows/open_trip_builder.yaml`, extracted from the existing flows if not present).
- `.maestro/ocr_samples.yaml` (Android) and `.maestro/ios/ocr_samples.yaml` (iOS):
  - launch with `clearState` → onboarding → create trip → open builder
  - open `ocr_samples_menu`; for each leg-bearing sample: tap `ocr_sample_<name>`,
    `extendedWaitUntil` `scan_review_leg_0`, assert the route text, cancel; for the noise
    sample: assert the empty state; cancel.
- `scripts/e2e_ios.sh` / `scripts/e2e_android.sh`: new `ocr` suite case; with
  `E2E_SUITE=ocr` the integration leg is skipped by default (native OCR is the point).
  The suite is **opt-in only**: it is deliberately not added to the `all` case, so the
  nightly e2e workflow keeps its current runtime and flake surface.

### 5.7 Testing

- Host: Dart service mapping tests (mock channel), widget tests for the upload button
  states with the fake, manifest↔parser test, and the existing suites.
- Device (manual checklist): real picker on both platforms (PDF + image, multi-page,
  cancel, corrupt file), no temp files left behind, Maestro `ocr` suite green on the iOS
  simulator and the Android emulator.

## 6. What's left to the builder

- Exact button arrangement for Scan + Upload (and where the debug overflow sits).
- PDF text layout of the generated fixtures (legibility at 2000 px raster).
- Android picker plumbing: activity-result API vs `startActivityForResult`, following
  what the plugin's camera path already does.

## 7. Calls made (correctable)

- Extend the local plugin natively instead of adding `file_picker` / a Dart PDF renderer.
- Debug sample seam for Maestro instead of driving the system file picker.
- Generated fixtures are committed; the generator is a dev tool, not a CI step.
