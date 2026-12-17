import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/app.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/router.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/onboarding/onboarding_screen.dart';
import 'package:material_ui/material_ui.dart';

final int _fixedNowMs = DateTime.utc(2026, 12, 20, 12).millisecondsSinceEpoch;

/// Finds a widget wrapped in `Semantics(identifier: id)` (the Maestro contract).
Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

Future<void> tapId(WidgetTester tester, String id) async {
  final finder = byId(id);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> enterByKey(WidgetTester tester, String key, String text) async {
  final finder = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, text);
  await tester.pump();
}

bool switchValue(WidgetTester tester, String id) {
  final finder = find.descendant(of: byId(id), matching: find.byType(Switch));
  return tester.widget<Switch>(finder).value;
}

Future<void> pumpApp(WidgetTester tester, AppDatabase db, {String? initialLocation}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        nowUtcMsProvider.overrideWithValue(() => _fixedNowMs),
        if (initialLocation != null)
          routerProvider.overrideWithValue(
            createAppRouter(
              hasProfile: () async => await ProfileRepository(db).getSingle() != null,
              initialLocation: initialLocation,
            ),
          ),
      ],
      child: const JetlagManagerApp(),
    ),
  );
  await tester.pumpAndSettle();
  // Drain pending drift-stream timers before the binding's invariant
  // check: tests that end on the trips list (Task 9 watch stream) leave a
  // scheduled stream-dispatch timer unless the tree is unmounted and fake
  // time advanced past it.
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}

Future<UserProfile> seedProfile(AppDatabase db) {
  return ProfileRepository(db, nowUtcMs: () => _fixedNowMs).upsert(
    const ProfileUpsert(
      sleepStartMin: 1380,
      sleepEndMin: 420,
      chronotype: 'INTERMEDIATE',
      ageYears: 30,
      sex: 'FEMALE',
    ),
  );
}

Future<int> profileCount(AppDatabase db) async {
  final row = await db.customSelect('SELECT COUNT(*) AS n FROM user_profiles').getSingle();
  return row.read<int>('n');
}

void main() {
  group('onboarding (FR-01/FR-02/FR-12)', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.memory();
      addTearDown(db.close);
    });

    testWidgets('no profile redirects root to onboarding', (tester) async {
      await pumpApp(tester, db);

      expect(find.byKey(const ValueKey('onboarding_age')), findsOneWidget);
      expect(find.text('No trips yet'), findsNothing);
    });

    testWidgets('no profile redirects /trips to onboarding', (tester) async {
      await pumpApp(tester, db, initialLocation: '/trips');

      expect(find.byKey(const ValueKey('onboarding_age')), findsOneWidget);
    });

    testWidgets('existing profile redirects root to trips list', (tester) async {
      await seedProfile(db);
      await pumpApp(tester, db);

      expect(find.text('No trips yet'), findsOneWidget);
      expect(byId('trips_create'), findsOneWidget);
    });

    testWidgets('age validation: empty, non-numeric, over 100, and 17 blocked', (tester) async {
      await pumpApp(tester, db);
      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'sex_female');

      await tapId(tester, 'onboarding_save');
      expect(find.text('Enter your age'), findsOneWidget);

      await enterByKey(tester, 'onboarding_age', 'abc');
      await tapId(tester, 'onboarding_save');
      expect(find.text('Age must be between 18 and 100'), findsOneWidget);

      await enterByKey(tester, 'onboarding_age', '101');
      await tapId(tester, 'onboarding_save');
      expect(find.text('Age must be between 18 and 100'), findsOneWidget);

      await enterByKey(tester, 'onboarding_age', '17');
      await tester.pumpAndSettle();
      expect(find.textContaining('18 and over'), findsOneWidget);
      expect(find.text(under18NoticeText), findsOneWidget);
      expect(byId('onboarding_under18_notice'), findsOneWidget);

      await tapId(tester, 'onboarding_save');
      await tester.pumpAndSettle();
      expect(find.textContaining('18 and over'), findsWidgets);
      expect(await profileCount(db), 0);
      expect(find.byKey(const ValueKey('onboarding_age')), findsOneWidget);
    });

    testWidgets('valid baseline saves profile and navigates to trips', (tester) async {
      await pumpApp(tester, db);

      await enterByKey(tester, 'onboarding_sleep_start', '22:30');
      await enterByKey(tester, 'onboarding_sleep_end', '06:45');
      await enterByKey(tester, 'onboarding_age', '34');
      await tapId(tester, 'chronotype_moderate_evening');
      await tapId(tester, 'sex_female');
      await tapId(tester, 'caffeine_metabolism_slow');
      await tapId(tester, 'display_tz_destination');
      await tapId(tester, 'caffeine_toggle');
      await tapId(tester, 'naps_toggle');
      await tapId(tester, 'onboarding_save');

      expect(find.text('No trips yet'), findsOneWidget);
      final profile = await ProfileRepository(db).getSingle();
      expect(profile, isNotNull);
      expect(profile!.sleepStartMin, 1350);
      expect(profile.sleepEndMin, 405);
      expect(profile.chronotype, 'MODERATE_EVENING');
      expect(profile.ageYears, 34);
      expect(profile.sex, 'FEMALE');
      expect(profile.caffeineMetabolism, 'SLOW');
      expect(profile.displayTzMode, 'DESTINATION');
      expect(profile.defaultUseMelatonin, 0);
      expect(profile.melatoninConsentUtc, isNull);
      expect(profile.defaultUseCaffeine, 0);
      expect(profile.defaultUsePreTravel, 1);
      expect(profile.defaultUseNaps, 0);
    });

    testWidgets('chronotype and sex are required before save', (tester) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '30');

      await tapId(tester, 'onboarding_save');
      expect(find.text('Select a chronotype'), findsOneWidget);
      expect(await profileCount(db), 0);

      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'onboarding_save');
      expect(find.text('Select a sex'), findsOneWidget);
      expect(await profileCount(db), 0);

      await tapId(tester, 'sex_other_unspecified');
      await tapId(tester, 'onboarding_save');
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.chronotype, 'INTERMEDIATE');
      expect(profile.sex, 'OTHER_UNSPECIFIED');
    });

    testWidgets('sleep times validate HH:mm within 0-1439', (tester) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '40');
      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'sex_male');

      await enterByKey(tester, 'onboarding_sleep_start', '24:00');
      await tapId(tester, 'onboarding_save');
      expect(find.text('Enter time as HH:mm (00:00-23:59)'), findsOneWidget);

      await enterByKey(tester, 'onboarding_sleep_start', 'soon');
      await tapId(tester, 'onboarding_save');
      expect(find.text('Enter time as HH:mm (00:00-23:59)'), findsOneWidget);

      await enterByKey(tester, 'onboarding_sleep_start', '23:15');
      await enterByKey(tester, 'onboarding_sleep_end', '23:60');
      await tapId(tester, 'onboarding_save');
      expect(find.text('Enter time as HH:mm (00:00-23:59)'), findsOneWidget);

      await enterByKey(tester, 'onboarding_sleep_end', '07:15');
      await tapId(tester, 'onboarding_save');
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.sleepStartMin, 1395);
      expect(profile.sleepEndMin, 435);
    });

    testWidgets('sleep window outside 4-12 h blocks save with inline error', (tester) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '30');
      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'sex_female');

      // 3 h window: below the 4 h floor.
      await enterByKey(tester, 'onboarding_sleep_start', '23:00');
      await enterByKey(tester, 'onboarding_sleep_end', '02:00');
      await tapId(tester, 'onboarding_save');
      expect(byId('onboarding_sleep_window_error'), findsOneWidget);
      expect(find.textContaining('between 4 and 12 hours'), findsOneWidget);
      expect(await profileCount(db), 0);
      expect(find.byKey(const ValueKey('onboarding_age')), findsOneWidget);

      // 13 h window: above the 12 h ceiling.
      await enterByKey(tester, 'onboarding_sleep_start', '18:00');
      await enterByKey(tester, 'onboarding_sleep_end', '07:00');
      await tapId(tester, 'onboarding_save');
      expect(byId('onboarding_sleep_window_error'), findsOneWidget);
      expect(await profileCount(db), 0);

      // 12 h boundary is accepted.
      await enterByKey(tester, 'onboarding_sleep_start', '19:00');
      await enterByKey(tester, 'onboarding_sleep_end', '07:00');
      await tapId(tester, 'onboarding_save');
      expect(find.text('No trips yet'), findsOneWidget);
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.sleepStartMin, 1140);
      expect(profile.sleepEndMin, 420);
    });

    testWidgets('4 h boundary sleep window is accepted', (tester) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '30');
      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'sex_female');

      await enterByKey(tester, 'onboarding_sleep_start', '01:00');
      await enterByKey(tester, 'onboarding_sleep_end', '05:00');
      await tapId(tester, 'onboarding_save');

      expect(find.text('No trips yet'), findsOneWidget);
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.sleepStartMin, 60);
      expect(profile.sleepEndMin, 300);
    });

    testWidgets('sleep picker opens, cancels, and confirms', (tester) async {
      await pumpApp(tester, db);

      await tapId(tester, 'onboarding_sleep_start_picker');
      expect(find.text('Select time'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Select time'), findsNothing);

      await tapId(tester, 'onboarding_sleep_start_picker');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Select time'), findsNothing);
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('onboarding_sleep_start')),
          matching: find.byType(TextField),
        ),
      );
      expect(field.controller!.text, '23:00');
    });

    testWidgets(
      'pregnancy/nursing and contraindication toggles disable and persist melatonin gate',
      (tester) async {
        await pumpApp(tester, db);
        await enterByKey(tester, 'onboarding_age', '32');
        await tapId(tester, 'chronotype_intermediate');
        await tapId(tester, 'sex_female');

        // Enable melatonin with consent first.
        await tapId(tester, 'melatonin_toggle');
        await tapId(tester, 'consent_acknowledge');
        expect(switchValue(tester, 'melatonin_toggle'), isTrue);

        // Pregnancy/nursing must force melatonin off and prevent re-enable.
        await tapId(tester, 'clinical_pregnant_nursing_toggle');
        expect(switchValue(tester, 'melatonin_toggle'), isFalse);
        await tapId(tester, 'melatonin_toggle');
        expect(switchValue(tester, 'melatonin_toggle'), isFalse);
        expect(find.text('Melatonin safety check'), findsNothing);

        await tapId(tester, 'onboarding_save');
        final profile = await ProfileRepository(db).getSingle();
        expect(profile!.pregnantOrNursing, 1);
        expect(profile.defaultUseMelatonin, 0);
      },
    );

    testWidgets('melatonin contraindication toggle blocks melatonin and persists safety flag', (
      tester,
    ) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '32');
      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'sex_female');

      await tapId(tester, 'melatonin_toggle');
      await tapId(tester, 'consent_acknowledge');
      expect(switchValue(tester, 'melatonin_toggle'), isTrue);

      await tapId(tester, 'clinical_melatonin_contraindications_toggle');
      expect(switchValue(tester, 'melatonin_toggle'), isFalse);
      await tapId(tester, 'melatonin_toggle');
      expect(switchValue(tester, 'melatonin_toggle'), isFalse);
      await tapId(tester, 'onboarding_save');
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.pregnantOrNursing, 0);
      expect(profile.melatoninContraindicationsJson, isNot('[]'));
      expect(profile.defaultUseMelatonin, 0);
    });

    testWidgets('body weight and habitual caffeine validate positive/non-negative numbers', (
      tester,
    ) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '30');
      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'sex_female');

      await enterByKey(tester, 'onboarding_body_weight', '0');
      await tapId(tester, 'onboarding_save');
      expect(find.textContaining('Body weight must be a positive number'), findsOneWidget);
      expect(await profileCount(db), 0);

      await enterByKey(tester, 'onboarding_body_weight', '-5');
      await tapId(tester, 'onboarding_save');
      expect(await profileCount(db), 0);

      await enterByKey(tester, 'onboarding_body_weight', '72');
      await enterByKey(tester, 'onboarding_habitual_caffeine', '-1');
      await tapId(tester, 'onboarding_save');
      expect(find.textContaining('Habitual caffeine must be 0 or more'), findsOneWidget);
      expect(await profileCount(db), 0);

      await enterByKey(tester, 'onboarding_habitual_caffeine', '120');
      await tapId(tester, 'onboarding_save');
      expect(find.text('No trips yet'), findsOneWidget);
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.bodyWeightKg, 72);
      expect(profile.habitualCaffeineMg, 120);
    });

    testWidgets('work/free sleep windows and optional MEQ persist for MCTQ phase estimation', (
      tester,
    ) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '30');
      await tapId(tester, 'chronotype_moderate_evening');
      await tapId(tester, 'sex_female');

      await enterByKey(tester, 'onboarding_work_sleep_start', '22:30');
      await enterByKey(tester, 'onboarding_work_sleep_end', '06:00');
      await enterByKey(tester, 'onboarding_free_sleep_start', '01:00');
      await enterByKey(tester, 'onboarding_free_sleep_end', '09:00');
      await enterByKey(tester, 'onboarding_meq_score', '72');
      await tapId(tester, 'onboarding_save');

      expect(find.text('No trips yet'), findsOneWidget);
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.workSleepStartMin, 1350);
      expect(profile.workSleepEndMin, 360);
      expect(profile.freeSleepStartMin, 60);
      expect(profile.freeSleepEndMin, 540);
      expect(profile.meqScore, 72);
    });

    testWidgets('editing main sleep keeps untouched work/free windows linked', (tester) async {
      await pumpApp(tester, db);
      await enterByKey(tester, 'onboarding_age', '30');
      await tapId(tester, 'chronotype_intermediate');
      await tapId(tester, 'sex_female');
      await enterByKey(tester, 'onboarding_sleep_start', '22:30');
      await enterByKey(tester, 'onboarding_sleep_end', '06:45');
      await tapId(tester, 'onboarding_save');
      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.workSleepStartMin, 1350);
      expect(profile.workSleepEndMin, 405);
      expect(profile.freeSleepStartMin, 1350);
      expect(profile.freeSleepEndMin, 405);
    });

    testWidgets('melatonin enable requires consent; acknowledge sets timestamp', (tester) async {
      await pumpApp(tester, db);

      await tapId(tester, 'melatonin_toggle');
      expect(find.text('Melatonin safety check'), findsOneWidget);
      expect(find.textContaining('pregnancy'), findsOneWidget);
      expect(find.textContaining('anticoagulants'), findsOneWidget);
      expect(find.textContaining('SSRI'), findsOneWidget);
      expect(find.textContaining('8 hours'), findsOneWidget);
      expect(switchValue(tester, 'melatonin_toggle'), isFalse);

      await tapId(tester, 'consent_acknowledge');
      expect(find.text('Melatonin safety check'), findsNothing);
      expect(switchValue(tester, 'melatonin_toggle'), isTrue);

      // Consent remembered for the rest of the session: off/on needs no sheet.
      await tapId(tester, 'melatonin_toggle');
      expect(switchValue(tester, 'melatonin_toggle'), isFalse);
      await tapId(tester, 'melatonin_toggle');
      expect(find.text('Melatonin safety check'), findsNothing);
      expect(switchValue(tester, 'melatonin_toggle'), isTrue);

      await enterByKey(tester, 'onboarding_age', '29');
      await tapId(tester, 'chronotype_moderate_morning');
      await tapId(tester, 'sex_female');
      await tapId(tester, 'onboarding_save');

      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.defaultUseMelatonin, 1);
      expect(profile.melatoninConsentUtc, _fixedNowMs);
    });

    testWidgets('melatonin decline and barrier dismiss keep toggle off', (tester) async {
      await pumpApp(tester, db);

      await tapId(tester, 'melatonin_toggle');
      await tapId(tester, 'consent_decline');
      expect(find.text('Melatonin safety check'), findsNothing);
      expect(switchValue(tester, 'melatonin_toggle'), isFalse);

      await tapId(tester, 'melatonin_toggle');
      expect(find.text('Melatonin safety check'), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('Melatonin safety check'), findsNothing);
      expect(switchValue(tester, 'melatonin_toggle'), isFalse);

      await enterByKey(tester, 'onboarding_age', '31');
      await tapId(tester, 'chronotype_extreme_evening');
      await tapId(tester, 'sex_male');
      await tapId(tester, 'onboarding_save');

      final profile = await ProfileRepository(db).getSingle();
      expect(profile!.defaultUseMelatonin, 0);
      expect(profile.melatoninConsentUtc, isNull);
    });

    testWidgets('editing profile preloads, keeps prior consent, leaves plan snapshot', (
      tester,
    ) async {
      final profiles = ProfileRepository(db, nowUtcMs: () => _fixedNowMs);
      final seeded = await profiles.upsert(
        const ProfileUpsert(
          sleepStartMin: 1260,
          sleepEndMin: 360,
          chronotype: 'EXTREME_MORNING',
          ageYears: 45,
          sex: 'MALE',
          caffeineMetabolism: 'FAST',
          defaultUseMelatonin: true,
          melatoninConsentUtc: 111000111,
          displayTzMode: 'HOME',
        ),
      );
      final trip = await TripRepository(db, nowUtcMs: () => _fixedNowMs).createTrip(
        TripUpsert(
          profileId: seeded.id,
          title: 'BLR to SFO',
          status: 'ACTIVE',
          homeIanaTz: 'Asia/Kolkata',
        ),
      );
      final plan = await PlanRepository(db, nowUtcMs: () => _fixedNowMs).savePlan(
        PlanUpsert(
          tripId: trip.id,
          segmentType: 'OUTBOUND',
          strategy: 'SHIFT_ADVANCE',
          engineVersion: 'test-v1',
          profileSnapshotJson: '{"age_years":45}',
          horizonStartUtcMs: 0,
          horizonEndUtcMs: 1,
          settingsLocked: true,
        ),
      );

      await pumpApp(tester, db, initialLocation: '/onboarding');

      final ageField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('onboarding_age')),
          matching: find.byType(TextField),
        ),
      );
      expect(ageField.controller!.text, '45');
      final startField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('onboarding_sleep_start')),
          matching: find.byType(TextField),
        ),
      );
      expect(startField.controller!.text, '21:00');
      expect(switchValue(tester, 'melatonin_toggle'), isTrue);

      // Consent already on file: toggling off/on shows no sheet.
      await tapId(tester, 'melatonin_toggle');
      await tapId(tester, 'melatonin_toggle');
      expect(find.text('Melatonin safety check'), findsNothing);

      await enterByKey(tester, 'onboarding_age', '46');
      await tapId(tester, 'pre_travel_toggle');
      await tapId(tester, 'onboarding_save');

      final updated = await profiles.getSingle();
      expect(updated!.ageYears, 46);
      expect(updated.revision, seeded.revision + 1);
      expect(updated.melatoninConsentUtc, 111000111);
      expect(updated.sleepStartMin, 1260);
      expect(updated.defaultUsePreTravel, 0);

      final storedPlan = await PlanRepository(db).getPlan(plan.id);
      expect(storedPlan!.profileSnapshotJson, '{"age_years":45}');
      expect(storedPlan.settingsLocked, 1);
    });

    testWidgets('save stays inert until the profile preload settles (C1)', (tester) async {
      final seeded = await seedProfile(db);
      final completer = Completer<UserProfile?>();
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            nowUtcMsProvider.overrideWithValue(() => _fixedNowMs),
          ],
          child: MaterialApp(home: OnboardingScreen(profileLoader: () => completer.future)),
        ),
      );
      await tester.pump();

      expect(byId('onboarding_profile_loading'), findsOneWidget);
      FilledButton saveButton() => tester.widget<FilledButton>(
        find.descendant(of: byId('onboarding_save'), matching: find.byType(FilledButton)),
      );
      expect(saveButton().onPressed, isNull);

      completer.complete(seeded);
      await tester.pumpAndSettle();

      expect(byId('onboarding_profile_loading'), findsNothing);
      expect(saveButton().onPressed, isNotNull);
      final ageField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('onboarding_age')),
          matching: find.byType(TextField),
        ),
      );
      expect(ageField.controller!.text, '30');
    });

    testWidgets('preload failure disables save and offers a working retry (C1)', (tester) async {
      final seeded = await seedProfile(db);
      var attempts = 0;
      Future<UserProfile?> flakyLoader() async {
        attempts++;
        if (attempts == 1) {
          throw StateError('db locked');
        }
        return seeded;
      }

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            nowUtcMsProvider.overrideWithValue(() => _fixedNowMs),
          ],
          child: MaterialApp(home: OnboardingScreen(profileLoader: flakyLoader)),
        ),
      );
      await tester.pumpAndSettle();

      expect(byId('onboarding_profile_load_failed'), findsOneWidget);
      expect(byId('onboarding_profile_load_retry'), findsOneWidget);
      var saveButton = tester.widget<FilledButton>(
        find.descendant(of: byId('onboarding_save'), matching: find.byType(FilledButton)),
      );
      expect(saveButton.onPressed, isNull);

      await tapId(tester, 'onboarding_profile_load_retry');

      expect(attempts, 2);
      expect(byId('onboarding_profile_load_failed'), findsNothing);
      saveButton = tester.widget<FilledButton>(
        find.descendant(of: byId('onboarding_save'), matching: find.byType(FilledButton)),
      );
      expect(saveButton.onPressed, isNotNull);
      expect(await profileCount(db), 1);
    });

    testWidgets('save with melatonin ON and null consent requires consent sheet', (tester) async {
      // Inconsistent stored row: melatonin on, no consent timestamp. Editing
      // alone must never persist that state untouched (FR-12): the save
      // gate presents the sheet, decline blocks the save, acknowledge
      // stamps consent and only then saves.
      final profiles = ProfileRepository(db, nowUtcMs: () => _fixedNowMs);
      final seeded = await profiles.upsert(
        const ProfileUpsert(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
          defaultUseMelatonin: true,
        ),
      );
      expect(seeded.melatoninConsentUtc, isNull);

      await pumpApp(tester, db, initialLocation: '/onboarding');
      expect(switchValue(tester, 'melatonin_toggle'), isTrue);

      await tapId(tester, 'onboarding_save');
      expect(find.text('Melatonin safety check'), findsOneWidget);

      await tapId(tester, 'consent_decline');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('onboarding_age')), findsOneWidget);
      var stored = await profiles.getSingle();
      expect(stored!.revision, seeded.revision);
      expect(stored.melatoninConsentUtc, isNull);

      await tapId(tester, 'onboarding_save');
      expect(find.text('Melatonin safety check'), findsOneWidget);
      await tapId(tester, 'consent_acknowledge');

      expect(find.text('No trips yet'), findsOneWidget);
      stored = await profiles.getSingle();
      expect(stored!.defaultUseMelatonin, 1);
      expect(stored.melatoninConsentUtc, _fixedNowMs);
      expect(stored.revision, seeded.revision + 1);
    });
  });

  group('router routes (Task 9 builder, Task 10 plan, Task 13 survey)', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.memory();
      addTearDown(db.close);
    });

    testWidgets('unknown trip id shows trip not found in the builder', (tester) async {
      await seedProfile(db);
      await pumpApp(tester, db, initialLocation: '/trips/trip-123');

      expect(find.text('Trip not found'), findsOneWidget);
    });

    testWidgets('plan route shows trip not found for unknown trip', (tester) async {
      await seedProfile(db);
      await pumpApp(tester, db, initialLocation: '/trips/trip-123/plan');

      expect(find.text('Trip not found'), findsOneWidget);
    });

    testWidgets('survey route shows plan-not-found for an unknown plan id', (tester) async {
      await seedProfile(db);
      await pumpApp(tester, db, initialLocation: '/survey/plan-9');

      expect(find.text('Plan not found'), findsOneWidget);
    });

    testWidgets('unknown route shows not-found screen', (tester) async {
      await seedProfile(db);
      await pumpApp(tester, db, initialLocation: '/nope');

      expect(find.text('Page not found'), findsOneWidget);
    });
  });

  group('providers', () {
    test('database providers fail loudly without overrides', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(() => container.read(appDatabaseProvider), throwsStateError);
      expect(() => container.read(airportDatabaseProvider), throwsStateError);
    });

    test('providers wire repositories, clock, and the real clock guard', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final airportDb = AirportDatabase.forFile(File('assets/db/airports_ref_v1.sqlite'));
      addTearDown(airportDb.close);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          airportDatabaseProvider.overrideWithValue(airportDb),
          nowUtcMsProvider.overrideWithValue(() => _fixedNowMs),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(profileRepositoryProvider), isNotNull);
      expect(container.read(tripRepositoryProvider), isNotNull);
      expect(container.read(planRepositoryProvider), isNotNull);
      expect(container.read(airportRepositoryProvider), isNotNull);
      expect(container.read(nowUtcMsProvider)(), _fixedNowMs);
      // Task 12 wired the native monotonic channel; in the test VM there is
      // no handler, so the guard reports Unavailable (no evidence either
      // way) instead of the old stubbed Trusted.
      expect(await container.read(clockGuardProvider.future), isA<ClockGuardUnavailable>());
      expect(container.read(clockSkewServiceProvider), isNotNull);
      expect(container.read(notificationGatewayProvider), isNotNull);
      expect(container.read(rollingSchedulerProvider), isNotNull);
      expect(container.read(exactAlarmDeniedProvider), isFalse);
    });
  });
}
