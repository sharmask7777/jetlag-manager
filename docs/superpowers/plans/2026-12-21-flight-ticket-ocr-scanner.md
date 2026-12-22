# Flight Ticket OCR Scanner Implementation Plan

**Date:** 2026-12-21
**Branch:** `flight_ticket_ocr_scanner`
**Goal:** Simplify multi-leg flight entry by letting users snap a photo of a paper ticket or screen from `TripBuilderScreen`, run on-device OCR (Apple Vision on iOS, ML Kit on Android), parse one or more candidate legs using the bundled airport database, review/edit them, and add selected legs to the trip — all offline with zero photo retention.

---

## Agreed Design Decisions

1. **Strategy:** Build on-device OCR now; keep `FlightLookupService` / `FlightLookupField` unchanged so a real flight lookup API can be wired up later.
2. **Input source:** Camera photo only (paper ticket or laptop/phone screen) for this iteration.
3. **OCR engine:** Native on-device APIs — Apple Vision (`VNRecognizeTextRequest`) on iOS and Google ML Kit Text Recognition on Android.
4. **Native bridge:** Extend local `packages/jetlag_platform_plugin` instead of adding third-party Flutter camera/OCR plugins (avoids Flutter 3.50 compatibility churn and uses Vision natively on iOS).
5. **Entry point & scope:** Multi-leg scan from `TripBuilderScreen` (1–12 candidate legs per trip).
6. **Review UX:** Modal review sheet/screen with checkboxes per extracted leg, inline validation status (via `validateLeg`), tap-to-edit via the existing `LegForm`, and "Add selected legs".
7. **Parser behavior:** Deterministic smart inference + review flags:
   - Missing year → next upcoming occurrence relative to injected `now`.
   - `+1` / `+2` arrival day markers → add days to departure date.
   - Candidate 3-letter codes validated against bundled `airports_ref_v1.sqlite` to reject noise words.
   - Inferred/uncertain fields are explicitly flagged for user verification.
8. **Privacy & debugging:** Discard the captured photo immediately after OCR (never save to gallery or persistent storage); include a collapsible "View detected text" toggle on the review screen.

---

## Architecture & Data Flow

```text
TripBuilderScreen ("Scan ticket" button)
   │
   ▼
TicketOcrService.captureAndRecognize()   [Riverpod: ticketOcrServiceProvider]
   │  └─ MethodChannel('jetlag_manager/ticket_ocr')
   │       ├─ iOS: UIImagePickerController (.camera) → VNRecognizeTextRequest (.accurate)
   │       └─ Android: ACTION_IMAGE_CAPTURE (temp cache file) → ML Kit TextRecognition → delete temp file in finally
   │  returns: OcrCaptureSuccess(lines, fullText) | OcrCaptureCancelled | OcrCaptureDenied | OcrCaptureUnavailable
   ▼
parseTicketText(rawText, airportLookup, now)   [pure Dart, unit-testable]
   │  returns: List<ParsedLegCandidate> (fields + inferredFlags + confidence hints)
   ▼
TicketScanReviewSheet
   ├─ Displays candidate legs with checkboxes + inferred/error badges
   ├─ Tap leg → opens existing LegForm prefilled with candidate values
   ├─ Collapsible "View detected text" panel showing raw OCR text
   └─ "Add selected legs" → appends valid selected legs to TripBuilderScreen._savedLegs (capped at 12)
```

---

## File Map

### Modify
- `packages/jetlag_platform_plugin/lib/jetlag_platform_plugin.dart` — add channel & method constants (`jetlagTicketOcrChannel`, `jetlagTicketOcrMethod`).
- `packages/jetlag_platform_plugin/ios/Classes/JetlagPlatformPlugin.swift` — register `jetlag_manager/ticket_ocr`, present `UIImagePickerController`, run `VNRecognizeTextRequest`.
- `packages/jetlag_platform_plugin/android/build.gradle` — add `com.google.mlkit:text-recognition` dependency.
- `packages/jetlag_platform_plugin/android/src/main/kotlin/.../JetlagPlatformPlugin.kt` — register `jetlag_manager/ticket_ocr`, implement `ActivityAware`, launch camera capture to temp cache file, run ML Kit, delete temp file unconditionally.
- `ios/Runner/Info.plist` — add `NSCameraUsageDescription`.
- `android/app/src/main/AndroidManifest.xml` — add `android.permission.CAMERA` (and `uses-feature android.hardware.camera` with `required="false"`).
- `lib/core/providers.dart` — add `ticketOcrServiceProvider`.
- `lib/features/trip_builder/trip_builder_screen.dart` — add "Scan ticket" button, invoke scan flow, open `TicketScanReviewSheet`, append selected legs (respecting `_maxLegs = 12`).

### Create
- `lib/features/trip_builder/ticket_ocr_service.dart` — sealed result types, `TicketOcrService` interface, `MethodChannelTicketOcrService`, `FakeTicketOcrService`.
- `lib/features/trip_builder/ticket_text_parser.dart` — pure-Dart multi-leg OCR parser with `ParsedLegCandidate`, `InferredField` flags, date/time normalization, IATA verification, and `+1`/`+2` handling.
- `lib/features/trip_builder/ticket_scan_review_sheet.dart` — review sheet/screen reusing `LegForm` and `validateLeg`, with checkboxes, inferred badges, and collapsible raw text viewer.
- `test/trip_builder/ticket_text_parser_test.dart` — unit tests for single-leg, multi-leg, missing year, `+1`/`+2` overnight, noise 3-letter words, weird spacing/casing, and empty/unparseable OCR text.
- `test/trip_builder/ticket_scan_review_sheet_test.dart` — widget tests for selection, inline validation, editing via `LegForm`, raw text toggle, and max-12-leg enforcement.
- `test/trip_builder_test.dart` (extend) — widget tests for "Scan ticket" success, cancel, permission denied, and unavailable paths.
- `packages/jetlag_platform_plugin/test/jetlag_platform_plugin_test.dart` (extend) — verify `jetlagTicketOcrChannel` is in `jetlagChannelNames()`.

---

## Tasks

### Task 1: Channel Contract in `jetlag_platform_plugin`
- Add constants to `packages/jetlag_platform_plugin/lib/jetlag_platform_plugin.dart`:
  - `jetlagTicketOcrChannel = 'jetlag_manager/ticket_ocr'`
  - `jetlagTicketOcrMethod = 'captureAndScanText'`
  - Append `jetlagTicketOcrChannel` to `jetlagChannelNames()`.
- Return payload shape (map):
  - Success: `{'status': 'ok', 'text': String, 'lines': List<String>}`
  - Cancelled: `{'status': 'cancelled'}`
  - Permission denied: `{'status': 'denied'}`
  - No camera / unavailable (e.g., simulator): `{'status': 'unavailable', 'reason': String}`
- **Verify:** Update and run `packages/jetlag_platform_plugin/test/jetlag_platform_plugin_test.dart`.

### Task 2: iOS Camera Capture + Apple Vision OCR
- Add `NSCameraUsageDescription` to `ios/Runner/Info.plist` (explaining photos are processed on-device to read flight details and discarded immediately).
- In `JetlagPlatformPlugin.swift`:
  - Register `jetlag_manager/ticket_ocr` on the plugin registrar's messenger.
  - Check `UIImagePickerController.isSourceTypeAvailable(.camera)` → return `unavailable` if missing (e.g., iOS Simulator).
  - Check/request `AVCaptureDevice.authorizationStatus(for: .video)` → return `denied` if not authorized.
  - Present `UIImagePickerController` (`.camera`, `allowsEditing = false`) on the root view controller.
  - Guard against concurrent calls (return error if a scan is already active).
  - In `didFinishPickingMediaWithInfo`: extract `UIImage` in memory (do not save to disk or Photos), run `VNRecognizeTextRequest` with `recognitionLevel = .accurate` and `usesLanguageCorrection = false` (critical so IATA codes and flight numbers are not autocorrected into English words!).
  - Join top-candidate line strings in top-to-bottom visual order; return `{'status': 'ok', 'text': ..., 'lines': ...}`.
  - In `imagePickerControllerDidCancel`: return `{'status': 'cancelled'}`.
- **Verify:** Ensure `pod install` / iOS build compiles cleanly on simulator (or `flutter build ios --no-codesign` if toolchain available).

### Task 3: Android Camera Capture + ML Kit OCR
- Read the existing `JetlagPlatformPlugin.kt` before editing to match its exact style and package name.
- Add `implementation 'com.google.mlkit:text-recognition:16.0.1'` (or latest compatible bundled/unbundled artifact) to `packages/jetlag_platform_plugin/android/build.gradle`.
- Add `<uses-permission android:name="android.permission.CAMERA"/>` and `<uses-feature android:name="android.hardware.camera" android:required="false"/>` to `android/app/src/main/AndroidManifest.xml`.
- Configure a `FileProvider` scoped strictly to `cacheDir/ocr_tmp/` so the camera intent writes a single temporary JPEG.
- Implement `ActivityAware`, `PluginRegistry.ActivityResultListener`, and `PluginRegistry.RequestPermissionsResultListener` in `JetlagPlatformPlugin.kt`:
  - Handle runtime `CAMERA` permission request → return `denied` if declined.
  - Launch `MediaStore.ACTION_IMAGE_CAPTURE` with the temp `content://` URI.
  - On `RESULT_CANCELED` → delete temp file (if created) and return `cancelled`.
  - On `RESULT_OK` → run `TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS).process(InputImage.fromFilePath(...))`, extract `lines` and `text`, and **delete the temp file in `addOnCompleteListener` / `finally`**.
  - On missing camera activity / exception → return `unavailable`.
- **Verify:** Run Android compile check (`flutter build apk --debug` if SDK/toolchain available).

### Task 4: Dart `TicketOcrService` Seam + Riverpod Provider
- Create `lib/features/trip_builder/ticket_ocr_service.dart`:
  - Sealed class `TicketOcrResult`:
    - `TicketOcrSuccess({required String rawText, required List<String> lines})`
    - `TicketOcrCancelled()`
    - `TicketOcrPermissionDenied()`
    - `TicketOcrUnavailable([String? reason])`
  - Abstract interface `TicketOcrService` with `Future<TicketOcrResult> captureAndRecognize()`.
  - `MethodChannelTicketOcrService`: invokes `jetlagTicketOcrMethod` on `jetlagTicketOcrChannel`, maps payload maps safely, catches `MissingPluginException` / `PlatformException` as `TicketOcrUnavailable`.
  - `FakeTicketOcrService`: deterministic test double returning a configured `TicketOcrResult`.
- Add `ticketOcrServiceProvider` to `lib/core/providers.dart` defaulting to `const MethodChannelTicketOcrService()`.
- **Verify:** Write quick unit test covering payload mapping (ok, cancelled, denied, unavailable, `MissingPluginException`).

### Task 5: Pure-Dart Multi-Leg Ticket Parser
- Create `lib/features/trip_builder/ticket_text_parser.dart`.
- Data model:
  ```dart
  enum InferredField { depYear, arrYear, arrDateOffset, carrierOrFlight, route }

  final class ParsedLegCandidate {
    const ParsedLegCandidate({
      this.carrierIata,
      this.flightNumber,
      this.originIata,
      this.destIata,
      this.depLocalWall,
      this.arrLocalWall,
      this.inferredFields = const {},
      this.sourceSnippet,
    });
    ...
  }
  ```
- Parsing strategy (deterministic, zero ML/LLM dependencies):
  1. **Normalize** OCR text lines (trim, collapse repeated whitespace, standardize OCR confusables in numeric contexts where safe, e.g., `O`→`0` inside `HH:MM` only).
  2. **Flight header detection** — match patterns like `AI 101`, `6E-2045`, `LH 755`, `BA118`, `EK 569`.
  3. **Route pair detection** — find uppercase 3-letter tokens (`\b[A-Z]{3}\b`) paired on the same/nearby line (e.g., `BLR → LHR`, `BLR - LHR`, `BLR to LHR`, `BLR  LHR`), validating every candidate token against `AirportRepository.byIata(code)` so English words (`THE`, `DEP`, `ARR`, `PNR`, `BAG`, `UTC`, `MON`) are filtered out.
  4. **Time & date extraction** — support common ticket formats:
     - ISO dates: `2026-12-24`
     - Day-Month(-Year): `24 Dec 2026`, `24 DEC 26`, `24 Dec`, `24DEC`
     - Month-Day(-Year): `Dec 24, 2026`, `DEC 24`
     - Times: 24-hour (`09:30`, `21:45`, `0930`) and 12-hour (`9:30 PM`, `12:15 AM`)
     - Overnight markers: `+1`, `+2`, `(+1)`, `next day`
  5. **Smart inference + flags**:
     - If year is absent, choose the next upcoming date `>= now` (roll year forward if month/day already passed) and add `InferredField.depYear` / `InferredField.arrYear`.
     - If arrival has no explicit date, default to departure date + any `+1`/`+2` offset (or `+1` if arrival time < departure time with a note/flag `InferredField.arrDateOffset`).
  6. **Segment grouping** — walk text top-to-bottom emitting one `ParsedLegCandidate` per distinct route pair (preserving order, deduplicating identical consecutive matches).
- **Verify:** Create `test/trip_builder/ticket_text_parser_test.dart` covering:
  - Single-leg boarding pass text
  - Multi-leg email itinerary (e.g., `BLR → FRA` then `FRA → JFK`)
  - Missing year rollover (e.g., scanning `10 Jan` in December infers next year)
  - `+1` and `+2` arrival offsets
  - 12-hour AM/PM and 24-hour times
  - Noise 3-letter words ignored because not in airport DB
  - Unparseable/empty text returns empty list cleanly

### Task 6: `TicketScanReviewSheet` UI
- Create `lib/features/trip_builder/ticket_scan_review_sheet.dart`:
  - Accepts `rawText`, `initialCandidates`, `maxSelectableCount` (`_maxLegs - _savedLegs.length`), and `onAddLegs(List<({ResolvedLeg resolved, String? carrierIata, String? flightNumber})>)`.
  - On load, validate each candidate through `AirportRepository.byIata` + `validateLeg` so every row immediately shows its real status:
    - **Ready** (valid & checked by default)
    - **Needs review** (valid, but has `inferredFields` badge chips, e.g., `"Year inferred"`, `"+1 day inferred"`)
    - **Incomplete / Invalid** (unchecked & disabled from bulk-add until edited, with specific reason)
  - Tapping a candidate opens the existing `LegForm` prefilled with that candidate's values (`initialOriginIata`, `initialDestIata`, `initialDepWall`, `initialArrWall`, `initialCarrierIata`, `initialFlightNumber`). Saving replaces the candidate with its `ResolvedLeg` and marks it checked/ready.
  - Collapsible `ExpansionTile` labeled **"View detected text"** displaying `rawText` in a selectable monospace block.
  - Bottom action bar: **"Cancel"** and **"Add selected legs (N)"** (enforces `maxSelectableCount`).
  - Clear empty state if OCR found text but zero candidate legs: message + collapsible raw text + "Enter manually" button.
  - Semantics IDs matching repo convention (`scan_review_leg_$i`, `scan_review_edit_$i`, `scan_review_raw_text`, `scan_review_add`, `scan_review_cancel`).
- **Verify:** Create `test/trip_builder/ticket_scan_review_sheet_test.dart` covering selection toggling, inferred-field badges, editing a candidate through `LegForm`, raw text expansion, empty parse state, and max-selectable cap.

### Task 7: Wire into `TripBuilderScreen`
- In `lib/features/trip_builder/trip_builder_screen.dart`:
  - Add a **"Scan ticket"** button (`Semantics(identifier: 'trip_scan_ticket')`) next to **"Add leg"**, disabled when `_showLegForm` is open or `_savedLegs.length >= _maxLegs`.
  - On tap:
    1. Call `ref.read(ticketOcrServiceProvider).captureAndRecognize()`.
    2. Handle non-success states gracefully via existing `_saveError` / snackbar without losing any already-added legs:
       - `TicketOcrCancelled` → no-op.
       - `TicketOcrPermissionDenied` → clear inline message explaining camera permission is needed (manual entry still works).
       - `TicketOcrUnavailable` → clear inline message (e.g., simulator/no camera; manual entry still works).
    3. On `TicketOcrSuccess`: call `parseTicketText(...)` using `ref.read(airportRepositoryProvider)` and `ref.read(nowUtcMsProvider)()`.
    4. Open `TicketScanReviewSheet` (as a modal bottom sheet or pushed route).
    5. Append returned legs to `_savedLegs` (capped at `_maxLegs`).
- **Verify:** Extend `test/trip_builder_test.dart` with tests using `FakeTicketOcrService` for multi-leg add, cancel, denied, and unavailable paths.

### Task 8: Verification & Device Smoke Check
- Run automated checks:
  - `flutter test`
  - `scripts/check.sh` (analyzer, complexity gate, coverage gate if configured)
- Manual device checklist (camera/OCR cannot run on headless CI):
  - iOS device: grant camera permission → scan paper ticket & laptop screen → verify OCR text + parsed legs + photo not in Photos app.
  - Android device: grant camera permission → scan multi-leg itinerary screenshot on another screen → verify temp cache file deleted after OCR.
  - Deny camera permission on both platforms → confirm clear fallback message and working manual entry.
