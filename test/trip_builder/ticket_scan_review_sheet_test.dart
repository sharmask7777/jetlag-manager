import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_scan_review_sheet.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_text_parser.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

Finder byId(String id) =>
    find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.identifier == id);

Future<void> settle(WidgetTester tester) {
  return tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 30),
  );
}

Future<void> ensureVisibleSlow(WidgetTester tester, Finder finder) async {
  final visible = tester.ensureVisible(finder);
  await settle(tester);
  await visible;
}

Future<void> tapId(WidgetTester tester, String id) async {
  final finder = byId(id);
  await ensureVisibleSlow(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

Future<void> enterByKey(WidgetTester tester, String key, String text) async {
  final finder = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(EditableText),
  );
  await ensureVisibleSlow(tester, finder);
  await tester.enterText(finder, text);
  await settle(tester);
}

String fieldText(WidgetTester tester, String key) {
  return tester
      .widget<EditableText>(
        find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText)),
      )
      .controller
      .text;
}

Finder rowFinder(int index) => byId('scan_review_leg_$index');

Checkbox checkboxAt(WidgetTester tester, int index) {
  return tester.widget<Checkbox>(
    find.descendant(of: rowFinder(index), matching: find.byType(Checkbox)),
  );
}

Future<void> tapCheckbox(WidgetTester tester, int index) async {
  final finder = find.descendant(of: rowFinder(index), matching: find.byType(Checkbox));
  await ensureVisibleSlow(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

FilledButton addButton(WidgetTester tester) {
  return tester.widget<FilledButton>(
    find.descendant(of: byId('scan_review_add'), matching: find.byType(FilledButton)),
  );
}

AirportDatabase makeAirportDb() {
  final raw = sqlite3pkg.sqlite3.openInMemory()
    ..execute('''
    CREATE TABLE airports (
      iata_code TEXT PRIMARY KEY CHECK (length(iata_code) = 3),
      icao_code TEXT,
      name TEXT NOT NULL,
      city TEXT NOT NULL,
      country_iso2 TEXT NOT NULL,
      latitude REAL NOT NULL CHECK (latitude BETWEEN -90.0 AND 90.0),
      longitude REAL NOT NULL CHECK (longitude BETWEEN -180.0 AND 180.0),
      iana_timezone TEXT NOT NULL,
      data_version INTEGER NOT NULL
    );
    ''')
    ..execute(
      'INSERT INTO airports VALUES '
      " ('BLR','VOBL','Kempegowda International Airport','Bengaluru','IN',13.1986,77.7066,'Asia/Kolkata',1),"
      " ('SFO','KSFO','San Francisco International','San Francisco','US',37.6213,-122.379,'America/Los_Angeles',1),"
      " ('JFK','KJFK','John F. Kennedy International','New York','US',40.6413,-73.7781,'America/New_York',1),"
      " ('LHR','EGLL','London Heathrow','London','GB',51.47,-0.4543,'Europe/London',1),"
      " ('FRA','EDDF','Frankfurt Airport','Frankfurt','DE',50.0379,8.5622,'Europe/Berlin',1),"
      " ('NRT','RJAA','Narita International','Narita','JP',35.772,140.3929,'Asia/Tokyo',1);",
    );
  return AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
}

final class _ThrowingAirportRepository extends AirportRepository {
  new(super._db);

  @override
  Future<Airport?> byIata(String iata) async {
    throw StateError('airport database unavailable');
  }
}

void main() {
  late AirportDatabase airportDb;

  setUp(() {
    airportDb = makeAirportDb();
    addTearDown(airportDb.close);
  });

  Future<void> pumpSheet(
    WidgetTester tester, {
    required String rawText,
    required List<ParsedLegCandidate> candidates,
    int maxSelectableCount = 12,
    void Function(List<ScannedLegSelection> legs)? onAddLegs,
    VoidCallback? onEnterManually,
    Size surfaceSize = const Size(1080, 2400),
    double textScaleFactor = 1,
    List<Override> extraOverrides = const [],
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [airportDatabaseProvider.overrideWithValue(airportDb), ...extraOverrides],
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: surfaceSize, textScaler: TextScaler.linear(textScaleFactor)),
            child: Scaffold(
              body: TicketScanReviewSheet(
                rawText: rawText,
                initialCandidates: candidates,
                maxSelectableCount: maxSelectableCount,
                onAddLegs: onAddLegs ?? (legs) {},
                onEnterManually: onEnterManually,
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  const validBlrSfo = ParsedLegCandidate(
    carrierIata: 'AI',
    flightNumber: '101',
    originIata: 'BLR',
    destIata: 'SFO',
    depLocalWall: '2026-12-20T22:15',
    arrLocalWall: '2026-12-21T01:45',
  );

  const validLhrJfk = ParsedLegCandidate(
    carrierIata: 'BA',
    flightNumber: '118',
    originIata: 'LHR',
    destIata: 'JFK',
    depLocalWall: '2026-12-24T10:00',
    arrLocalWall: '2026-12-24T13:30',
  );

  const validFraNrt = ParsedLegCandidate(
    carrierIata: 'LH',
    flightNumber: '755',
    originIata: 'FRA',
    destIata: 'NRT',
    depLocalWall: '2026-12-25T10:00',
    arrLocalWall: '2026-12-26T06:00',
  );

  test('inferredFieldLabel describes arrival offsets with and without walls', () {
    expect(
      inferredFieldLabel(
        InferredField.arrDateOffset,
        depLocalWall: '2026-12-20T22:15',
        arrLocalWall: '2026-12-21T01:45',
      ),
      '+1 day inferred',
    );
    expect(
      inferredFieldLabel(
        InferredField.arrDateOffset,
        depLocalWall: '2026-12-20T22:15',
        arrLocalWall: '2026-12-22T01:45',
      ),
      '+2 days inferred',
    );
    expect(inferredFieldLabel(InferredField.arrDateOffset), 'Arrival date inferred');
  });

  testWidgets('valid candidates default checked and add returns selected legs in order', (
    tester,
  ) async {
    final added = <List<ScannedLegSelection>>[];
    await pumpSheet(
      tester,
      rawText: 'BLR SFO\nLHR JFK',
      candidates: const [validBlrSfo, validLhrJfk],
      onAddLegs: added.add,
    );

    expect(find.text('Ready'), findsNWidgets(2));
    expect(find.text('Needs review'), findsNothing);
    expect(find.text('Add selected legs (2)'), findsOneWidget);
    expect(checkboxAt(tester, 0).value, isTrue);
    expect(checkboxAt(tester, 1).value, isTrue);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Select BLR → SFO',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Select LHR → JFK',
      ),
      findsOneWidget,
    );
    expect(addButton(tester).onPressed, isNotNull);

    await tapId(tester, 'scan_review_add');

    expect(added, hasLength(1));
    final legs = added.single;
    expect(legs, hasLength(2));
    expect(legs[0].resolved.originIata, 'BLR');
    expect(legs[0].resolved.destIata, 'SFO');
    expect(legs[0].resolved.depWall, '2026-12-20T22:15');
    expect(legs[0].carrierIata, 'AI');
    expect(legs[0].flightNumber, '101');
    expect(legs[1].resolved.originIata, 'LHR');
    expect(legs[1].resolved.destIata, 'JFK');
    expect(legs[1].resolved.depWall, '2026-12-24T10:00');
    expect(legs[1].carrierIata, 'BA');
    expect(legs[1].flightNumber, '118');
  });

  testWidgets('inferred fields show badges and Needs review while staying selectable', (
    tester,
  ) async {
    await pumpSheet(
      tester,
      rawText: 'BLR SFO\n20 Dec 22:15',
      candidates: const [
        ParsedLegCandidate(
          originIata: 'BLR',
          destIata: 'SFO',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-21T01:45',
          inferredFields: {
            InferredField.depYear,
            InferredField.arrYear,
            InferredField.arrDateOffset,
            InferredField.carrierOrFlight,
            InferredField.route,
          },
        ),
      ],
    );

    expect(find.text('Needs review'), findsOneWidget);
    expect(find.text('Ready'), findsNothing);
    expect(find.text('Year inferred'), findsOneWidget);
    expect(find.text('Arrival year inferred'), findsOneWidget);
    expect(find.text('+1 day inferred'), findsOneWidget);
    expect(find.text('Flight check'), findsOneWidget);
    expect(find.text('Route check'), findsOneWidget);
    expect(find.text('Add selected legs (1)'), findsOneWidget);
    expect(checkboxAt(tester, 0).value, isTrue);
    expect(checkboxAt(tester, 0).onChanged, isNotNull);
  });

  testWidgets('invalid and incomplete candidates are disabled and excluded from add', (
    tester,
  ) async {
    final added = <List<ScannedLegSelection>>[];
    await pumpSheet(
      tester,
      rawText: 'garbled candidate rows',
      candidates: const [
        validBlrSfo,
        ParsedLegCandidate(
          carrierIata: 'BA',
          flightNumber: '118',
          originIata: 'LHR',
          destIata: 'JFK',
          arrLocalWall: '2026-12-24T13:30',
        ),
        ParsedLegCandidate(
          originIata: 'BLR',
          destIata: 'ZZZ',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-21T01:45',
        ),
        ParsedLegCandidate(
          originIata: 'BLR',
          destIata: 'SFO',
          depLocalWall: 'not-a-wall',
          arrLocalWall: '2026-12-21T01:45',
        ),
        ParsedLegCandidate(
          originIata: 'BLR',
          destIata: 'SFO',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-20T05:00',
        ),
        ParsedLegCandidate(
          destIata: 'SFO',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-21T01:45',
        ),
      ],
      onAddLegs: added.add,
    );

    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Incomplete / Invalid'), findsNWidgets(5));
    expect(find.text('Missing departure date/time'), findsOneWidget);
    expect(find.text('Unknown destination airport ZZZ'), findsOneWidget);
    expect(find.text('Invalid departure date/time'), findsOneWidget);
    expect(find.text('Arrival must be after departure'), findsOneWidget);
    expect(find.text('Missing origin airport'), findsOneWidget);
    expect(find.text('Add selected legs (1)'), findsOneWidget);
    expect(checkboxAt(tester, 0).value, isTrue);
    for (var i = 1; i < 6; i++) {
      expect(checkboxAt(tester, i).value, isFalse);
      expect(checkboxAt(tester, i).onChanged, isNull);
    }

    await tapCheckbox(tester, 1);
    expect(checkboxAt(tester, 1).value, isFalse);
    expect(find.text('Add selected legs (1)'), findsOneWidget);

    await tapCheckbox(tester, 0);
    expect(checkboxAt(tester, 0).value, isFalse);
    expect(find.text('Add selected legs (0)'), findsOneWidget);
    expect(addButton(tester).onPressed, isNull);

    await tapCheckbox(tester, 0);
    expect(checkboxAt(tester, 0).value, isTrue);
    expect(find.text('Add selected legs (1)'), findsOneWidget);
    expect(addButton(tester).onPressed, isNotNull);

    await tapId(tester, 'scan_review_add');
    expect(added, hasLength(1));
    expect(added.single, hasLength(1));
    expect(added.single.single.resolved.originIata, 'BLR');
    expect(added.single.single.resolved.destIata, 'SFO');
  });

  testWidgets('editing a candidate through LegForm prefills, cancels, and saves updates', (
    tester,
  ) async {
    final added = <List<ScannedLegSelection>>[];
    await pumpSheet(
      tester,
      rawText: 'BLR ZZZ AI 101',
      candidates: const [
        ParsedLegCandidate(
          carrierIata: 'AI',
          flightNumber: '101',
          originIata: 'BLR',
          destIata: 'ZZZ',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-21T01:45',
          inferredFields: {InferredField.route},
        ),
      ],
      onAddLegs: added.add,
    );

    expect(find.text('Incomplete / Invalid'), findsOneWidget);
    expect(find.text('Unknown destination airport ZZZ'), findsOneWidget);
    expect(find.text('Add selected legs (0)'), findsOneWidget);
    expect(checkboxAt(tester, 0).onChanged, isNull);

    await tapId(tester, 'scan_review_edit_0');

    expect(find.text('Edit leg 1'), findsOneWidget);
    expect(fieldText(tester, 'leg_origin'), 'BLR');
    expect(fieldText(tester, 'leg_dest'), 'ZZZ');
    expect(fieldText(tester, 'leg_dep_wall'), '2026-12-20T22:15');
    expect(fieldText(tester, 'leg_arr_wall'), '2026-12-21T01:45');
    expect(fieldText(tester, 'lookup_carrier'), 'AI');
    expect(fieldText(tester, 'lookup_number'), '101');

    await tapId(tester, 'leg_cancel');
    expect(rowFinder(0), findsOneWidget);
    expect(find.text('Edit leg 1'), findsNothing);
    expect(find.text('Add selected legs (0)'), findsOneWidget);

    await tapId(tester, 'scan_review_edit_0');
    await enterByKey(tester, 'leg_dest', 'SFO');
    await enterByKey(tester, 'lookup_carrier', 'LH');
    await enterByKey(tester, 'lookup_number', '755');
    await tapId(tester, 'leg_save');

    expect(find.text('Edit leg 1'), findsNothing);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Incomplete / Invalid'), findsNothing);
    expect(find.text('Route check'), findsNothing);
    expect(checkboxAt(tester, 0).value, isTrue);
    expect(find.text('Add selected legs (1)'), findsOneWidget);

    await tapId(tester, 'scan_review_add');
    expect(added, hasLength(1));
    final selection = added.single.single;
    expect(selection.resolved.originIata, 'BLR');
    expect(selection.resolved.destIata, 'SFO');
    expect(selection.resolved.depWall, '2026-12-20T22:15');
    expect(selection.resolved.arrWall, '2026-12-21T01:45');
    expect(selection.carrierIata, 'LH');
    expect(selection.flightNumber, '755');
  });

  testWidgets('raw detected text expands and collapses', (tester) async {
    const rawText = 'BLR → SFO\nAI 101\n20 Dec 22:15';
    await pumpSheet(tester, rawText: rawText, candidates: const [validBlrSfo]);

    expect(find.text('View detected text'), findsOneWidget);
    expect(byId('scan_review_raw_text'), findsNothing);
    expect(find.byType(SelectableText), findsNothing);

    await tester.tap(find.text('View detected text'));
    await settle(tester);

    expect(byId('scan_review_raw_text'), findsOneWidget);
    final selectable = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(selectable.data, rawText);
    expect(selectable.style?.fontFamily, 'monospace');

    await tester.tap(find.text('View detected text'));
    await settle(tester);

    expect(byId('scan_review_raw_text'), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('empty parse state shows message, raw text, and manual entry', (tester) async {
    final added = <List<ScannedLegSelection>>[];
    var manualCalls = 0;
    await pumpSheet(
      tester,
      rawText: 'nothing useful here',
      candidates: const [],
      onAddLegs: added.add,
      onEnterManually: () => manualCalls++,
    );

    expect(find.text('No flight legs were detected in the scanned text.'), findsOneWidget);
    expect(find.text('Add selected legs (0)'), findsOneWidget);
    expect(addButton(tester).onPressed, isNull);
    expect(byId('scan_review_manual'), findsOneWidget);
    expect(byId('scan_review_raw_text'), findsNothing);

    await tester.tap(find.text('View detected text'));
    await settle(tester);
    expect(byId('scan_review_raw_text'), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);

    await tapId(tester, 'scan_review_manual');
    expect(manualCalls, 1);
    expect(added, isEmpty);
  });

  testWidgets('cancel closes the modal bottom sheet', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [airportDatabaseProvider.overrideWithValue(airportDb)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => TicketScanReviewSheet(
                      rawText: 'nothing useful here',
                      initialCandidates: const [],
                      maxSelectableCount: 5,
                      onAddLegs: (legs) {},
                    ),
                  ).ignore();
                },
                child: const Text('open sheet'),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('open sheet'));
    await settle(tester);
    expect(find.text('No flight legs were detected in the scanned text.'), findsOneWidget);

    await tapId(tester, 'scan_review_cancel');
    expect(find.text('No flight legs were detected in the scanned text.'), findsNothing);
    expect(find.text('open sheet'), findsOneWidget);
  });

  testWidgets('maxSelectableCount limits initial selection and later toggles', (tester) async {
    final added = <List<ScannedLegSelection>>[];
    await pumpSheet(
      tester,
      rawText: 'BLR SFO\nLHR JFK\nFRA NRT',
      candidates: const [validBlrSfo, validLhrJfk, validFraNrt],
      maxSelectableCount: 2,
      onAddLegs: added.add,
    );

    expect(checkboxAt(tester, 0).value, isTrue);
    expect(checkboxAt(tester, 1).value, isTrue);
    expect(checkboxAt(tester, 2).value, isFalse);
    expect(checkboxAt(tester, 2).onChanged, isNull);
    expect(find.text('Add selected legs (2)'), findsOneWidget);
    expect(find.text('Maximum 2 legs selected. Uncheck one to choose another.'), findsOneWidget);

    await tapCheckbox(tester, 2);
    expect(checkboxAt(tester, 2).value, isFalse);
    expect(find.text('Add selected legs (2)'), findsOneWidget);

    await tapCheckbox(tester, 0);
    expect(checkboxAt(tester, 0).value, isFalse);
    expect(find.text('Add selected legs (1)'), findsOneWidget);
    expect(checkboxAt(tester, 2).onChanged, isNotNull);

    await tapCheckbox(tester, 2);
    expect(checkboxAt(tester, 2).value, isTrue);
    expect(find.text('Add selected legs (2)'), findsOneWidget);
    expect(checkboxAt(tester, 0).onChanged, isNull);

    await tapId(tester, 'scan_review_add');
    expect(added, hasLength(1));
    expect(added.single.map((leg) => leg.resolved.originIata).toList(), ['LHR', 'FRA']);
  });

  testWidgets('editing an invalid row when cap is full keeps selection within cap', (tester) async {
    final added = <List<ScannedLegSelection>>[];
    await pumpSheet(
      tester,
      rawText: 'BLR SFO\nLHR JFK\nFRA NRT',
      candidates: const [
        validBlrSfo,
        validLhrJfk,
        ParsedLegCandidate(
          carrierIata: 'LH',
          flightNumber: '755',
          originIata: 'FRA',
          destIata: 'NRT',
          arrLocalWall: '2026-12-26T06:00',
        ),
      ],
      maxSelectableCount: 2,
      onAddLegs: added.add,
    );

    expect(checkboxAt(tester, 0).value, isTrue);
    expect(checkboxAt(tester, 1).value, isTrue);
    expect(checkboxAt(tester, 2).value, isFalse);
    expect(checkboxAt(tester, 2).onChanged, isNull);
    expect(find.text('Missing departure date/time'), findsOneWidget);
    expect(find.text('Add selected legs (2)'), findsOneWidget);

    await tapId(tester, 'scan_review_edit_2');
    expect(find.text('Edit leg 3'), findsOneWidget);
    expect(fieldText(tester, 'leg_origin'), 'FRA');
    expect(fieldText(tester, 'leg_dest'), 'NRT');
    await enterByKey(tester, 'leg_dep_wall', '2026-12-25T10:00');
    await tapId(tester, 'leg_save');

    expect(find.text('Ready'), findsNWidgets(3));
    expect(find.text('Incomplete / Invalid'), findsNothing);
    expect(checkboxAt(tester, 2).value, isFalse);
    expect(checkboxAt(tester, 2).onChanged, isNull);
    expect(find.text('Add selected legs (2)'), findsOneWidget);

    await tapId(tester, 'scan_review_add');
    expect(added, hasLength(1));
    expect(added.single.map((leg) => leg.resolved.originIata).toList(), ['BLR', 'LHR']);
    expect(added.single.map((leg) => leg.resolved.destIata).toList(), ['SFO', 'JFK']);
  });

  testWidgets('double-tapping Add invokes callback once and dismisses the modal sheet', (
    tester,
  ) async {
    final added = <List<ScannedLegSelection>>[];
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [airportDatabaseProvider.overrideWithValue(airportDb)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => TicketScanReviewSheet(
                      rawText: 'BLR SFO',
                      initialCandidates: const [validBlrSfo],
                      maxSelectableCount: 5,
                      onAddLegs: added.add,
                    ),
                  ).ignore();
                },
                child: const Text('open sheet'),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('open sheet'));
    await settle(tester);
    expect(find.text('Ready'), findsOneWidget);

    final addFinder = byId('scan_review_add');
    await ensureVisibleSlow(tester, addFinder);
    await tester.tap(addFinder);
    await tester.tap(addFinder, warnIfMissed: false);
    await settle(tester);

    expect(added, hasLength(1));
    expect(added.single, hasLength(1));
    expect(added.single.single.resolved.originIata, 'BLR');
    expect(added.single.single.carrierIata, 'AI');
    expect(find.text('Ready'), findsNothing);
    expect(find.text('open sheet'), findsOneWidget);
  });

  testWidgets('non-positive maxSelectableCount leaves rows unchecked and add disabled', (
    tester,
  ) async {
    final added = <List<ScannedLegSelection>>[];
    await pumpSheet(
      tester,
      rawText: 'BLR SFO\nLHR JFK',
      candidates: const [validBlrSfo, validLhrJfk],
      maxSelectableCount: 0,
      onAddLegs: added.add,
    );

    expect(find.text('Ready'), findsNWidgets(2));
    expect(find.text('This trip cannot accept more legs.'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      expect(checkboxAt(tester, i).value, isFalse);
      expect(checkboxAt(tester, i).onChanged, isNull);
    }
    expect(find.text('Add selected legs (0)'), findsOneWidget);
    expect(addButton(tester).onPressed, isNull);

    await tapCheckbox(tester, 0);
    expect(checkboxAt(tester, 0).value, isFalse);
    expect(find.text('Add selected legs (0)'), findsOneWidget);
    expect(added, isEmpty);
  });

  testWidgets('tapping the row body opens the editor', (tester) async {
    await pumpSheet(tester, rawText: 'BLR SFO', candidates: const [validBlrSfo]);

    await tester.tap(find.text('BLR → SFO'));
    await settle(tester);

    expect(find.text('Edit leg 1'), findsOneWidget);
    expect(fieldText(tester, 'leg_origin'), 'BLR');
    expect(fieldText(tester, 'leg_dest'), 'SFO');

    await tapId(tester, 'leg_cancel');
    expect(rowFinder(0), findsOneWidget);
    expect(find.text('Edit leg 1'), findsNothing);
  });

  testWidgets('repository failure during validation shows fallback reason instead of hanging', (
    tester,
  ) async {
    final added = <List<ScannedLegSelection>>[];
    await pumpSheet(
      tester,
      rawText: 'BLR SFO',
      candidates: const [validBlrSfo],
      onAddLegs: added.add,
      extraOverrides: [
        airportRepositoryProvider.overrideWithValue(_ThrowingAirportRepository(airportDb)),
      ],
    );

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Incomplete / Invalid'), findsOneWidget);
    expect(find.text('Validation failed. Try again or enter this leg manually.'), findsOneWidget);
    expect(find.text('Add selected legs (0)'), findsOneWidget);
    expect(checkboxAt(tester, 0).value, isFalse);
    expect(checkboxAt(tester, 0).onChanged, isNull);
    expect(added, isEmpty);
  });

  testWidgets('narrow viewport with large text scale does not overflow', (tester) async {
    await pumpSheet(
      tester,
      rawText: 'BLR SFO\nLHR JFK',
      candidates: const [
        ParsedLegCandidate(
          originIata: 'BLR',
          destIata: 'SFO',
          depLocalWall: '2026-12-20T22:15',
          arrLocalWall: '2026-12-21T01:45',
          inferredFields: {
            InferredField.depYear,
            InferredField.arrYear,
            InferredField.arrDateOffset,
            InferredField.carrierOrFlight,
            InferredField.route,
          },
        ),
        validLhrJfk,
      ],
      surfaceSize: const Size(320, 640),
      textScaleFactor: 2,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('View detected text'), findsOneWidget);
    await ensureVisibleSlow(tester, byId('scan_review_add'));
    expect(byId('scan_review_add'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
