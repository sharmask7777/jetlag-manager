import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/features/onboarding/melatonin_consent.dart';
import 'package:jetlag_manager/features/timeline/generate_plan_sheet.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sheet scroll safety at 320dp / 1.5x text', () {
    late AppDatabase db;
    late UserProfile profile;
    late int depMs;

    setUp(() async {
      db = AppDatabase.memory();
      addTearDown(db.close);
      depMs = DateTime.utc(2026, 12, 20, 16, 45).millisecondsSinceEpoch;
      profile = await ProfileRepository(db).upsert(
        const ProfileUpsert(
          sleepStartMin: 1380,
          sleepEndMin: 420,
          chronotype: 'INTERMEDIATE',
          ageYears: 30,
          sex: 'FEMALE',
        ),
      );
    });

    Future<void> pumpAt320(WidgetTester tester, Widget sheet) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: Scaffold(body: sheet),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('generate sheet scrolls instead of overflowing at 320dp / 1.5x text', (
      tester,
    ) async {
      await pumpAt320(
        tester,
        GeneratePlanSheet(
          profile: profile,
          nowUtcMs: () => depMs,
          onConsentGranted: (_) async {},
          onGenerate: (_) async => null,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(GeneratePlanSheet),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
    });

    testWidgets('consent sheet scrolls instead of overflowing at 320dp / 1.5x text', (
      tester,
    ) async {
      await pumpAt320(tester, const MelatoninConsentSheet());
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(MelatoninConsentSheet),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
    });
  });
}
