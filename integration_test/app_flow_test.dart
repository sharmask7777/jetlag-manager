// Full-journey integration test (Task 14): real app, real on-disk databases
// (encrypted via the platform key provider on device), real bundled airport
// seed, real circadian engine isolate — no network.
//
// Finder approach (verified empirically on the API 37 emulator): the app
// exposes `Semantics(identifier:)` ids (the Maestro contract). In
// integration_test those widgets are matched reliably with
// `find.byWidgetPredicate` on the Semantics widget's `identifier` property
// (the same `byId` helper the widget tests use). `find.bySemanticsLabel(id)`
// does NOT match identifiers (it matches the semantics label), so it is only
// probed below (printed, not asserted) to document the choice on-device.
//
// The harness mirrors `main()`'s bootstrap (`openDatabases` under a fresh
// documents subdirectory) but mounts its own ProviderScope so the injectable
// clock (`nowUtcMsProvider`) can be pinned/advanced deterministically while
// every other provider keeps its production wiring. Leg dates are computed
// relative to the run date so the journey stays in the future whenever it
// runs; December-style offsets are avoided by construction (no DST gap or
// overlap for Asia/Kolkata / America/Los_Angeles at the chosen walls).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/main.dart' as app_main;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Matches any widget carrying `Semantics(identifier: id)` — the app's
/// Maestro-facing id contract (see file header for why not bySemanticsLabel).
Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

/// Asserts no framework exception (e.g. a layout overflow at phone width) was
/// reported during the named phase; consumes the pending exception so the
/// binding does not also fail the test at teardown.
void expectNoFrameworkError(WidgetTester tester, String phase) {
  final error = tester.takeException();
  if (error != null) {
    fail('framework exception during $phase: $error');
  }
}

/// Pumps (real time) until the finder matches or the timeout elapses. The live
/// integration binding runs real async, so engine-isolate latency shows up
/// as real delay rather than fake-time ticks.
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final stopwatch = Stopwatch()..start();
  while (finder.evaluate().isEmpty) {
    if (stopwatch.elapsed > timeout) {
      fail('timed out after $timeout waiting for $finder');
    }
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await settle(tester);
}

/// Pumps (real time) until the finder no longer matches (modal dismissed,
/// sheet closed) or the timeout elapses.
Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final stopwatch = Stopwatch()..start();
  while (finder.evaluate().isNotEmpty) {
    if (stopwatch.elapsed > timeout) {
      fail('timed out after $timeout waiting for $finder to disappear');
    }
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await settle(tester);
}

/// Bounded settle: unbounded pumpAndSettle can hang on device animations.
Future<void> settle(WidgetTester tester) {
  return tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 30),
  );
}

/// Drags the first scrollable up until the finder matches (bounded). ListView
/// children below the fold are offstage-skipped by finders, so below-fold
/// targets need scrolling before they exist for the finder at all.
Future<void> scrollUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final stopwatch = Stopwatch()..start();
  var drags = 0;
  while (finder.evaluate().isEmpty) {
    if (stopwatch.elapsed > timeout) {
      fail('timed out after $timeout scrolling for $finder');
    }
    // Mostly scroll down-list; every fourth drag goes the other way in case
    // the target sits above the fold (e.g. after the keyboard shrank the
    // viewport mid-form).
    final dy = drags++ % 4 == 3 ? 250.0 : -250.0;
    await tester.drag(find.byType(Scrollable).first, Offset(0, dy));
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await settle(tester);
}

/// Scrolls the target into view (ticker-driven; pump while it animates), then taps.
Future<void> tapId(WidgetTester tester, String id) async {
  final finder = byId(id);
  await scrollUntilFound(tester, finder);
  final visible = tester.ensureVisible(finder);
  await settle(tester);
  await visible;
  await pumpUntilFound(tester, finder, timeout: const Duration(seconds: 30));
  await tester.tap(finder);
  await settle(tester);
}

/// Tolerates the v1.0.1 notification-permission explainer when it
/// intercepts the first generate on a non-pre-granted device: if the
/// explainer's Allow appears shortly after generate_confirm is tapped,
/// tap it (the run then proceeds exactly as on a pre-granted device — the
/// e2e scripts pm-grant Android up front, so this is a no-op there). Also
/// taps the iOS system prompt's Allow if it surfaces. Bounded and
/// best-effort: absence is the normal pre-granted case.
Future<void> dismissExplainerIfPresent(WidgetTester tester) async {
  final explainerAllow = byId('notification_explainer_allow');
  final stopwatch = Stopwatch()..start();
  while (explainerAllow.evaluate().isEmpty && stopwatch.elapsed < const Duration(seconds: 10)) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (explainerAllow.evaluate().isEmpty) {
    return;
  }
  await tester.tap(explainerAllow.first);
  await settle(tester);
  // iOS only: the OS authorization prompt follows the explainer's Allow.
  final osAllow = find.text('Allow');
  final promptWatch = Stopwatch()..start();
  while (osAllow.evaluate().isEmpty && promptWatch.elapsed < const Duration(seconds: 5)) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (osAllow.evaluate().isNotEmpty) {
    await tester.tap(osAllow.first);
    await settle(tester);
  }
}

/// Waits for the plan to render, then ensures List mode: the plan opens in
/// Visual mode by default (v1.0.1) and `timeline_list` only exists in List
/// mode, so switch via the view toggle when the visual grid is showing.
Future<void> ensureListView(WidgetTester tester) async {
  final stopwatch = Stopwatch()..start();
  while (byId('timeline_list').evaluate().isEmpty && byId('plan_visual_grid').evaluate().isEmpty) {
    if (stopwatch.elapsed > const Duration(seconds: 120)) {
      fail('timed out waiting for plan (visual grid or timeline list)');
    }
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (byId('timeline_list').evaluate().isEmpty) {
    await tapId(tester, 'plan_view_toggle_list');
  }
  await pumpUntilFound(tester, byId('timeline_list'), timeout: const Duration(seconds: 60));
}

/// Types into the (keyed) text field carrying [key] = [text].
Future<void> enterByKey(WidgetTester tester, String key, String text) async {
  final finder = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(EditableText),
  );
  await scrollUntilFound(tester, finder);
  final visible = tester.ensureVisible(finder);
  await settle(tester);
  await visible;
  await pumpUntilFound(tester, finder, timeout: const Duration(seconds: 30));
  await tester.enterText(finder, text);
  await settle(tester);
}

/// Formats a wall-clock `YYYY-MM-DDTHH:mm` string the given days after the
/// base date at hour:minute (all local wall arithmetic, no TZ math).
String wallAt(DateTime base, int addDays, int hour, int minute) {
  final date = DateTime(base.year, base.month, base.day + addDays);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${date.year.toString().padLeft(4, '0')}-${two(date.month)}-${two(date.day)}'
      'T${two(hour)}:${two(minute)}';
}

/// Shifts a `YYYY-MM-DDTHH:mm` wall string by whole hours (date-safe).
String wallPlusHours(String wall, int hours) {
  final date = DateTime.parse(wall);
  final shifted = date.add(Duration(hours: hours));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${shifted.year.toString().padLeft(4, '0')}-${two(shifted.month)}-'
      '${two(shifted.day)}T${two(shifted.hour)}:${two(shifted.minute)}';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Mutable harness clock: starts 12 h before the first departure (inside
  // the pre-travel horizon, so a primary block is current and adherence is
  // enabled) and is advanced past final-arrival + 48 h for the survey leg.
  var harnessNowMs = 0;

  setUpAll(() async {
    initializeTzResolver();
  });

  testWidgets('full journey: onboarding -> 2-leg trip -> plan -> Now -> disruption '
      '-> adherence -> survey (offline, real engine/DBs)', (tester) async {
    final base = DateTime.now();
    final dep1Wall = wallAt(base, 6, 22, 15); // BLR evening
    final arr1Wall = wallAt(base, 7, 1, 45); // SFO early morning (~17 h flight)
    final dep2Wall = wallAt(base, 13, 14, 5); // SFO afternoon (~1 week later)
    final arr2Wall = wallAt(base, 14, 22, 35); // BLR late night (~19 h flight)

    // dep1 UTC instant (Asia/Kolkata is UTC+05:30 year-round).
    final dep1UtcMs = DateTime.utc(
      base.year,
      base.month,
      base.day + 6,
      22,
      15,
    ).subtract(const Duration(hours: 5, minutes: 30)).millisecondsSinceEpoch;
    // Final arrival UTC instant (BLR wall minus 05:30, day +14).
    final finalArrUtcMs = DateTime.utc(
      base.year,
      base.month,
      base.day + 14,
      22,
      35,
    ).subtract(const Duration(hours: 5, minutes: 30)).millisecondsSinceEpoch;
    harnessNowMs = dep1UtcMs - const Duration(hours: 12).inMilliseconds;

    // Real bootstrap: fresh documents subdir -> real file DBs + bundled seed.
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory('${documents.path}/integration_test_harness')
      ..createSync(recursive: true);
    final databases = await app_main.openDatabases(directory: directory, bundle: rootBundle);
    addTearDown(databases.appDb.close);
    addTearDown(databases.airportDb.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(databases.appDb),
          airportDatabaseProvider.overrideWithValue(databases.airportDb),
          nowUtcMsProvider.overrideWithValue(() => harnessNowMs),
        ],
        child: const JetlagManagerApp(),
      ),
    );
    // Drain pending stream timers before the binding's invariant check at
    // teardown: unmount the tree, then advance a beat (widget-test pattern).
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
    await settle(tester);

    // Finder probe (documented approach, see file header): printed on-device.
    debugPrint(
      'PROBE bySemanticsLabel(onboarding_age)='
      '${find.bySemanticsLabel('onboarding_age').evaluate().length} '
      'byId(onboarding_age)=${byId('onboarding_age').evaluate().length}',
    );

    // ---- Onboarding -----------------------------------------------------
    expectNoFrameworkError(tester, 'initial pump');
    await pumpUntilFound(tester, byId('onboarding_age'));
    await enterByKey(tester, 'onboarding_sleep_start', '23:00');
    await enterByKey(tester, 'onboarding_sleep_end', '07:00');
    await enterByKey(tester, 'onboarding_age', '34');
    await tapId(tester, 'chronotype_intermediate');
    await tapId(tester, 'sex_female');
    // Melatonin on -> contraindication sheet -> acknowledge (FR-12).
    await tapId(tester, 'melatonin_toggle');
    await pumpUntilFound(tester, byId('consent_acknowledge'));
    await tapId(tester, 'consent_acknowledge');
    await tapId(tester, 'onboarding_save');
    await pumpUntilFound(tester, byId('trips_create'));

    expectNoFrameworkError(tester, 'onboarding');
    // ---- Trip: title + home TZ + two legs BLR<->SFO ----------------------
    await tapId(tester, 'trips_create');
    await pumpUntilFound(tester, byId('trip_title'));
    await enterByKey(tester, 'trip_title', 'BLR to SFO integration');
    final homeTzDropdown = find.byKey(const ValueKey('trip_home_tz'));
    await scrollUntilFound(tester, homeTzDropdown);
    await tester.tap(homeTzDropdown);
    await settle(tester);
    final kolkataOption = find.text('Asia/Kolkata');
    await tester.scrollUntilVisible(kolkataOption, -400, scrollable: find.byType(Scrollable).last);
    await settle(tester);
    await tester.tap(kolkataOption.last);
    await settle(tester);

    Future<void> addLeg(String origin, String dest, String dep, String arr) async {
      await tapId(tester, 'trip_add_leg');
      await pumpUntilFound(tester, byId('leg_origin'));
      await enterByKey(tester, 'leg_origin', origin);
      await enterByKey(tester, 'leg_dest', dest);
      await enterByKey(tester, 'leg_dep_wall', dep);
      await enterByKey(tester, 'leg_arr_wall', arr);
      await tapId(tester, 'leg_save');
      await pumpUntilFound(tester, byId('trip_add_leg'));
    }

    await addLeg('BLR', 'SFO', dep1Wall, arr1Wall);
    await addLeg('SFO', 'BLR', dep2Wall, arr2Wall);
    await tapId(tester, 'trip_save');
    await pumpUntilFound(tester, find.text('BLR to SFO integration'));

    // ---- Generate (real engine) -----------------------------------------
    await tester.tap(find.text('BLR to SFO integration'));
    await settle(tester);
    await tapId(tester, 'trip_generate_plan');
    // The plan screen auto-presents the generate sheet when no plan exists.
    await pumpUntilFound(tester, byId('generate_confirm'));
    await tapId(tester, 'generate_confirm');
    // Fresh installs without a pre-grant intercept here with the
    // notification-permission explainer (v1.0.1); no-op when pre-granted.
    await dismissExplainerIfPresent(tester);
    await ensureListView(tester);
    expect(
      find.descendant(of: byId('now_current_action'), matching: find.textContaining('·')),
      findsOneWidget,
    );
    expect(byId('now_next_action').evaluate(), isNotEmpty);
    expect(byId('timeline_block_0').evaluate(), isNotEmpty);

    expectNoFrameworkError(tester, 'generate');
    // ---- Adherence log on the current block ------------------------------
    await _logAdherenceOnFirstStartedBlock(tester);

    // ---- Disruption: delay leg 1 by +3 h and replan -----------------------
    await tapId(tester, 'disruption_open');
    await pumpUntilFound(tester, byId('disruption_modal'));
    await tapId(tester, 'disruption_leg_0');
    await tapId(tester, 'disruption_edit_leg');
    await pumpUntilFound(tester, byId('leg_dep_wall'));
    await enterByKey(tester, 'leg_dep_wall', wallPlusHours(dep1Wall, 3));
    await enterByKey(tester, 'leg_arr_wall', wallPlusHours(arr1Wall, 3));
    await tapId(tester, 'disruption_save_leg');
    await tapId(tester, 'disruption_apply');
    // Replan runs the real engine; the modal stays up until it completes.
    // (timeline_list already exists beneath the modal, so wait on the modal.)
    await pumpUntilGone(tester, byId('disruption_modal'), timeout: const Duration(seconds: 180));
    await pumpUntilFound(tester, byId('timeline_list'), timeout: const Duration(seconds: 60));
    expect(byId('disruption_error').evaluate(), isEmpty);

    expectNoFrameworkError(tester, 'adherence+disruption');
    // ---- Survey due (advance clock past final arrival + 48 h) -------------
    harnessNowMs = finalArrUtcMs + const Duration(hours: 49).inMilliseconds;
    await _reopenPlanScreen(tester);
    expectNoFrameworkError(tester, 'timeline reopen (survey due button)');
    await pumpUntilFound(tester, byId('timeline_survey_open'));
    await tapId(tester, 'timeline_survey_open');
    await pumpUntilFound(tester, byId('survey_severity_3'));
    await tapId(tester, 'survey_severity_3');
    await pumpUntilFound(tester, byId('survey_adherence'));
    await enterByKey(tester, 'survey_adherence', '80');
    await tapId(tester, 'survey_submit');
    // A successful submit persists the row and navigates straight to /trips
    // (the `survey_submitted` state is only a transient flash); on failure
    // the screen stays put with `survey_error`. Wait on the trips list.
    expectNoFrameworkError(tester, 'survey');
    expectNoFrameworkError(tester, 'survey screen');
    await _pumpUntilTripsAfterSurvey(tester);
  });
}

/// Waits until the post-submit navigation to the trips list lands; on timeout
/// dumps every visible Text so the failure is diagnosable from CI logs alone.
Future<void> _pumpUntilTripsAfterSurvey(WidgetTester tester) async {
  final stopwatch = Stopwatch()..start();
  final tripsList = find.text('BLR to SFO integration');
  while (tripsList.evaluate().isEmpty) {
    if (stopwatch.elapsed > const Duration(seconds: 30)) {
      final texts = <String?>[];
      for (final element in find.byType(Text).evaluate()) {
        texts.add((element.widget as Text).data);
      }
      fail('survey submit did not navigate to trips; visible texts: $texts');
    }
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await settle(tester);
}

/// Logs FOLLOWED on the first timeline block whose adherence buttons are
/// enabled (block already started at the harness clock), then asserts the
/// persisted status renders.
Future<void> _logAdherenceOnFirstStartedBlock(WidgetTester tester) async {
  var index = 0;
  var drags = 0;
  while (index < 60 && drags < 40) {
    final followed = find.descendant(
      of: byId('timeline_block_$index'),
      matching: byId('adherence_followed'),
    );
    if (followed.evaluate().isEmpty) {
      // Beyond the ListView cache extent: drag the timeline up and retry.
      await tester.drag(byId('timeline_list'), const Offset(0, -300));
      await settle(tester);
      drags++;
      continue;
    }
    final visible = tester.ensureVisible(followed.first);
    await settle(tester);
    await visible;
    final button = find.descendant(of: followed.first, matching: find.byType(FilledButton));
    final widget = tester.widget<FilledButton>(button.first);
    if (widget.onPressed == null) {
      index++; // future block: adherence unlocks at block start
      continue;
    }
    await tester.tap(followed.first);
    await pumpUntilFound(tester, find.text('Adherence: FOLLOWED'));
    return;
  }
  fail('no started block with enabled adherence controls found');
}

/// Navigates back to the trips list and reopens the plan screen so the
/// timeline reloads under the advanced harness clock (survey-due entry).
Future<void> _reopenPlanScreen(WidgetTester tester) async {
  final element = tester.element(byId('timeline_list'));
  GoRouter.of(element).go('/trips');
  await settle(tester);
  await pumpUntilFound(tester, find.text('BLR to SFO integration'));
  await tester.tap(find.text('BLR to SFO integration'));
  await settle(tester);
  await tapId(tester, 'trip_generate_plan');
  await ensureListView(tester);
}
