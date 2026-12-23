import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_text_parser.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3pkg;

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
      " ('NRT','RJAA','Narita International','Narita','JP',35.772,140.3929,'Asia/Tokyo',1),"
      " ('FRA','EDDF','Frankfurt Airport','Frankfurt','DE',50.0333,8.5706,'Europe/Berlin',1),"
      " ('CAN','ZGGG','Guangzhou Baiyun International','Guangzhou','CN',23.3924,113.2988,'Asia/Shanghai',1),"
      " ('FOR','SBFZ','Pinto Martins International','Fortaleza','BR',-3.7763,-38.5326,'America/Fortaleza',1),"
      " ('CHT',NULL,'Tuuta Airport','Chatham Islands','NZ',-43.8,-176.5,'Pacific/Chatham',1);",
    );
  return AirportDatabase(NativeDatabase.opened(raw, enableMigrations: false));
}

void main() {
  late AirportDatabase airportDb;
  late AirportRepository airportRepository;
  final defaultNow = DateTime(2026, 12, 21, 12);

  setUp(() {
    airportDb = makeAirportDb();
    airportRepository = AirportRepository(airportDb);
    addTearDown(airportDb.close);
  });

  Future<List<ParsedLegCandidate>> parse(String text, {DateTime? now}) {
    return parseTicketText(text, airportRepository, now ?? defaultNow);
  }

  group('single leg', () {
    test('boarding pass with header, day-month date and 24h times', () async {
      final result = await parse('''
BOARDING PASS
AI 101
BLR -> LHR
24 Dec 2026
09:30 21:45
Gate 12
''');

      expect(result, hasLength(1));
      final leg = result.single;
      expect(leg.carrierIata, 'AI');
      expect(leg.flightNumber, '101');
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'LHR');
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, isEmpty);
      expect(leg.sourceSnippet, contains('BLR -> LHR'));
    });

    test('ISO date on a single condensed line', () async {
      final result = await parse('AI101 BLR → FRA 2026-12-24 09:30 21:45');

      expect(result, hasLength(1));
      final leg = result.single;
      expect(leg.carrierIata, 'AI');
      expect(leg.flightNumber, '101');
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'FRA');
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, isEmpty);
    });

    test('month-day date with comma and two-digit year', () async {
      final result = await parse('''
BA118
BLR → LHR
Dec 24, 2026
09:30 21:45
''');
      expect(result.single.depLocalWall, '2026-12-24T09:30');

      final shortYear = await parse('''
BA118
BLR → LHR
24 Dec 26
09:30 21:45
''');
      expect(shortYear.single.depLocalWall, '2026-12-24T09:30');

      final fullMonth = await parse('''
BA118
BLR → LHR
24 December 2026
09:30 21:45
''');
      expect(fullMonth.single.depLocalWall, '2026-12-24T09:30');
    });

    test('no-year date followed by compact times on the same line keeps the date', () async {
      for (final dateText in ['24 Dec', 'Dec 24', '24DEC']) {
        final result = await parse('''
BLR → LHR
$dateText 0930 2145
''');
        final leg = result.single;
        expect(leg.depLocalWall, '2026-12-24T09:30', reason: dateText);
        expect(leg.arrLocalWall, '2026-12-24T21:45', reason: dateText);
        expect(leg.inferredFields, {InferredField.depYear}, reason: dateText);
      }
    });

    test('no-year date followed by colon times on the same line still works', () async {
      for (final dateText in ['24 Dec', 'Dec 24', '24DEC']) {
        final result = await parse('''
BLR → LHR
$dateText 09:30 21:45
''');
        final leg = result.single;
        expect(leg.depLocalWall, '2026-12-24T09:30', reason: dateText);
        expect(leg.arrLocalWall, '2026-12-24T21:45', reason: dateText);
        expect(leg.inferredFields, {InferredField.depYear}, reason: dateText);
      }
    });

    test('explicit year followed by compact times on the same line keeps the date', () async {
      for (final dateText in ['24 Dec 2026', 'Dec 24, 2026', '24DEC 2026', '24 Dec 26']) {
        final result = await parse('''
BLR → LHR
$dateText 0930 2145
''');
        final leg = result.single;
        expect(leg.depLocalWall, '2026-12-24T09:30', reason: dateText);
        expect(leg.arrLocalWall, '2026-12-24T21:45', reason: dateText);
        expect(leg.inferredFields, isEmpty, reason: dateText);
      }
    });

    test('month-day date without year infers upcoming year', () async {
      final result = await parse('''
BA118
BLR → LHR
Dec 24
09:30 21:45
''');
      expect(result.single.depLocalWall, '2026-12-24T09:30');
      expect(result.single.inferredFields, {InferredField.depYear});
    });

    test('only one time leaves arrival null', () async {
      final result = await parse('''
AI 101
BLR → LHR
2026-12-24
09:30
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, isNull);
      expect(leg.inferredFields, isEmpty);
    });

    test('date and times but no route returns empty', () async {
      expect(await parse('2026-12-24 09:30 21:45'), isEmpty);
    });
  });

  group('multi-leg', () {
    test('email itinerary emits both legs with the right headers and dates', () async {
      final result = await parse('''
AI 101
BLR → FRA
24 Dec 2026
09:30 21:45

LH 755
FRA → JFK
25 Dec 2026
10:00 13:15
''');

      expect(result, hasLength(2));
      final first = result[0];
      expect(first.carrierIata, 'AI');
      expect(first.flightNumber, '101');
      expect(first.originIata, 'BLR');
      expect(first.destIata, 'FRA');
      expect(first.depLocalWall, '2026-12-24T09:30');
      expect(first.arrLocalWall, '2026-12-24T21:45');
      expect(first.inferredFields, isEmpty);

      final second = result[1];
      expect(second.carrierIata, 'LH');
      expect(second.flightNumber, '755');
      expect(second.originIata, 'FRA');
      expect(second.destIata, 'JFK');
      expect(second.depLocalWall, '2026-12-25T10:00');
      expect(second.arrLocalWall, '2026-12-25T13:15');
      expect(second.inferredFields, isEmpty);
    });

    test('chain of three airport codes emits two legs in order', () async {
      final result = await parse('AI 101 BLR FRA JFK 2026-12-24 09:30 11:30 13:00 15:30');

      expect(result, hasLength(2));
      expect(result[0].originIata, 'BLR');
      expect(result[0].destIata, 'FRA');
      expect(result[0].depLocalWall, '2026-12-24T09:30');
      expect(result[0].arrLocalWall, '2026-12-24T11:30');
      expect(result[1].originIata, 'FRA');
      expect(result[1].destIata, 'JFK');
      expect(result[1].depLocalWall, '2026-12-24T13:00');
      expect(result[1].arrLocalWall, '2026-12-24T15:30');
    });

    test('same-line explicit pairs do not bridge into a phantom leg', () async {
      for (final routeLine in [
        'BLR → LHR   FRA → JFK',
        'BLR → LHR | FRA → JFK',
        'BLR → LHR, FRA → JFK',
      ]) {
        final result = await parse('$routeLine\n2026-12-24 09:30 11:30 13:00 15:30');
        expect(result.map((leg) => '${leg.originIata}-${leg.destIata}').toList(), [
          'BLR-LHR',
          'FRA-JFK',
        ], reason: routeLine);
        expect(result[0].depLocalWall, '2026-12-24T09:30');
        expect(result[1].arrLocalWall, '2026-12-24T15:30');
      }
    });

    test('details after a consecutive route list are assigned in order', () async {
      final result = await parse('''
BLR → FRA
FRA → JFK
24 Dec 2026 09:30 11:30
25 Dec 2026 13:00 15:30
''');
      expect(result, hasLength(2));
      expect(result[0].originIata, 'BLR');
      expect(result[0].destIata, 'FRA');
      expect(result[0].depLocalWall, '2026-12-24T09:30');
      expect(result[0].arrLocalWall, '2026-12-24T11:30');
      expect(result[0].inferredFields, isEmpty);
      expect(result[1].originIata, 'FRA');
      expect(result[1].destIata, 'JFK');
      expect(result[1].depLocalWall, '2026-12-25T13:00');
      expect(result[1].arrLocalWall, '2026-12-25T15:30');
      expect(result[1].inferredFields, isEmpty);
    });

    test('split date and time lines after a route list group per leg', () async {
      final result = await parse('''
BLR → FRA
FRA → JFK
24 Dec 2026
09:30 11:30
25 Dec 2026
13:00 15:30
''');
      expect(result, hasLength(2));
      expect(result[0].depLocalWall, '2026-12-24T09:30');
      expect(result[0].arrLocalWall, '2026-12-24T11:30');
      expect(result[1].depLocalWall, '2026-12-25T13:00');
      expect(result[1].arrLocalWall, '2026-12-25T15:30');
    });

    test('overnight marker attaches only to the nearby arrival in a chain', () async {
      final result = await parse('BLR → FRA → JFK 2026-12-24 09:30 11:30 13:00 15:30 +1');
      expect(result, hasLength(2));
      expect(result[0].depLocalWall, '2026-12-24T09:30');
      expect(result[0].arrLocalWall, '2026-12-24T11:30');
      expect(result[0].inferredFields, isEmpty);
      expect(result[1].depLocalWall, '2026-12-24T13:00');
      expect(result[1].arrLocalWall, '2026-12-25T15:30');
      expect(result[1].inferredFields, {InferredField.arrDateOffset});
    });

    test('trailing time-only line does not disrupt route-list detail grouping', () async {
      final result = await parse('''
BLR → FRA
FRA → JFK
24 Dec 2026 09:30 11:30
25 Dec 2026 13:00 15:30
Boarding 09:00
''');
      expect(result, hasLength(2));
      expect(result[0].depLocalWall, '2026-12-24T09:30');
      expect(result[0].arrLocalWall, '2026-12-24T11:30');
      expect(result[1].depLocalWall, '2026-12-25T13:00');
      expect(result[1].arrLocalWall, '2026-12-25T15:30');
    });

    test('time-only lines before date lines still group with the right leg', () async {
      final result = await parse('''
BLR → FRA
FRA → JFK
09:30 11:30
24 Dec 2026
13:00 15:30
25 Dec 2026
''');
      expect(result, hasLength(2));
      expect(result[0].originIata, 'BLR');
      expect(result[0].destIata, 'FRA');
      expect(result[0].depLocalWall, '2026-12-24T09:30');
      expect(result[0].arrLocalWall, '2026-12-24T11:30');
      expect(result[1].originIata, 'FRA');
      expect(result[1].destIata, 'JFK');
      expect(result[1].depLocalWall, '2026-12-25T13:00');
      expect(result[1].arrLocalWall, '2026-12-25T15:30');
    });

    test('consecutive duplicate route lines are deduplicated', () async {
      final result = await parse('''
BLR → LHR
2026-12-24 09:30 21:45
BLR → LHR
2026-12-24 09:30 21:45
''');
      expect(result, hasLength(1));
      expect(result.single.depLocalWall, '2026-12-24T09:30');

      final incompleteFirst = await parse('''
BLR → LHR
BLR → LHR
2026-12-24 09:30 21:45
''');
      expect(incompleteFirst, hasLength(1));
      expect(incompleteFirst.single.depLocalWall, '2026-12-24T09:30');
      expect(incompleteFirst.single.arrLocalWall, '2026-12-24T21:45');
    });
  });

  group('missing year inference', () {
    test('past date rolls to next year and future/today stay current year', () async {
      final past = await parse('''
BLR → LHR
10 Jan
09:30 21:45
''');
      expect(past.single.depLocalWall, '2027-01-10T09:30');
      expect(past.single.arrLocalWall, '2027-01-10T21:45');
      expect(past.single.inferredFields, {InferredField.depYear});

      final futureThisYear = await parse('''
BLR → LHR
22 Dec
09:30 21:45
''');
      expect(futureThisYear.single.depLocalWall, '2026-12-22T09:30');
      expect(futureThisYear.single.inferredFields, {InferredField.depYear});

      final today = await parse('''
BLR → LHR
21 Dec
09:30 21:45
''');
      expect(today.single.depLocalWall, '2026-12-21T09:30');
      expect(today.single.inferredFields, {InferredField.depYear});

      final pastYesterday = await parse('''
BLR → LHR
20 Dec
09:30 21:45
''');
      expect(pastYesterday.single.depLocalWall, '2027-12-20T09:30');
    });

    test('explicit arrival date without year rolls over from December to January', () async {
      final result = await parse('''
BLR → LHR
24 Dec
23:30 01:30
02 Jan
''');

      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T23:30');
      expect(leg.arrLocalWall, '2027-01-02T01:30');
      expect(leg.inferredFields, {InferredField.depYear, InferredField.arrYear});
    });

    test('two explicit dates with years need no inference', () async {
      final result = await parse('''
AI 101
BLR → LHR
2026-12-24 09:30
2026-12-25 01:30
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-25T01:30');
      expect(leg.inferredFields, isEmpty);
    });

    test('explicit arrival date with year but missing departure year only flags depYear', () async {
      final result = await parse('''
BLR → LHR
24 Dec 09:30
25 Dec 2026 01:30
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-25T01:30');
      expect(leg.inferredFields, {InferredField.depYear});
    });
  });

  group('arrival date offsets', () {
    test('explicit +1 marker with parentheses adds a day and flags offset', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
21:45 09:30 (+1)
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T21:45');
      expect(leg.arrLocalWall, '2026-12-25T09:30');
      expect(leg.inferredFields, {InferredField.arrDateOffset});
    });

    test('explicit +2 marker shifts by two days', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
09:30 10:15 +2
''');
      final leg = result.single;
      expect(leg.arrLocalWall, '2026-12-26T10:15');
      expect(leg.inferredFields, {InferredField.arrDateOffset});
    });

    test('next day text marker shifts by one day', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
09:30 10:15 next day
''');
      expect(result.single.arrLocalWall, '2026-12-25T10:15');
      expect(result.single.inferredFields, {InferredField.arrDateOffset});
    });

    test('earlier arrival time without marker infers next day across year boundary', () async {
      final result = await parse('''
BLR → LHR
2026-12-31
22:00 01:00
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-31T22:00');
      expect(leg.arrLocalWall, '2027-01-01T01:00');
      expect(leg.inferredFields, {InferredField.arrDateOffset});
    });

    test('timezone offsets are ignored when detecting times', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
09:30 +05:30 21:45
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, isEmpty);
    });

    test('attached +1 marker directly after arrival time is recognized', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
09:30 23:45+1
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-25T23:45');
      expect(leg.inferredFields, {InferredField.arrDateOffset});
    });
  });

  group('times', () {
    test('12-hour AM/PM including midnight and noon', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
12:15 AM 12:30 PM
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T00:15');
      expect(leg.arrLocalWall, '2026-12-24T12:30');
      expect(leg.inferredFields, isEmpty);
    });

    test('12-hour evening and overnight times with +1', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
9:30 PM 1:15 AM +1
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T21:30');
      expect(leg.arrLocalWall, '2026-12-25T01:15');
      expect(leg.inferredFields, {InferredField.arrDateOffset});
    });

    test('compact 24-hour times are parsed', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
0930 2145
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, isEmpty);
    });

    test('compact times roll over overnight when arrival is earlier', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
0930 0145
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-25T01:45');
      expect(leg.inferredFields, {InferredField.arrDateOffset});
    });

    test('OCR O-for-zero inside colon times is fixed', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
O9:3O 21:45
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
    });

    test('hyphen-separated time range is not treated as a timezone offset', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
09:30-21:45
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
    });

    test('24:00 is midnight at the end of the day', () async {
      final departureMidnight = await parse('''
BLR → LHR
2026-12-24
24:00 06:00
''');
      final firstLeg = departureMidnight.single;
      expect(firstLeg.depLocalWall, '2026-12-25T00:00');
      expect(firstLeg.arrLocalWall, '2026-12-25T06:00');
      expect(firstLeg.inferredFields, {InferredField.arrDateOffset});

      final arrivalMidnight = await parse('''
BLR → LHR
2026-12-24
18:00 24:00
''');
      final secondLeg = arrivalMidnight.single;
      expect(secondLeg.depLocalWall, '2026-12-24T18:00');
      expect(secondLeg.arrLocalWall, '2026-12-25T00:00');
      expect(secondLeg.inferredFields, {InferredField.arrDateOffset});
    });

    test('evening compact times in 1900-2199 are parsed as times', () async {
      final cases = <String, (String, String)>{
        '1930 2145': ('2026-12-24T19:30', '2026-12-24T21:45'),
        '2000 2145': ('2026-12-24T20:00', '2026-12-24T21:45'),
        '1920 2025': ('2026-12-24T19:20', '2026-12-24T20:25'),
        '2020 2025': ('2026-12-24T20:20', '2026-12-24T20:25'),
        '0930\n2145': ('2026-12-24T09:30', '2026-12-24T21:45'),
      };
      for (final entry in cases.entries) {
        final result = await parse('''
BLR → LHR
2026-12-24
${entry.key}
''');
        expect(result.single.depLocalWall, entry.value.$1, reason: entry.key);
        expect(result.single.arrLocalWall, entry.value.$2, reason: entry.key);
        expect(result.single.inferredFields, isEmpty, reason: entry.key);
      }

      final singleEveningTime = await parse('''
BLR → LHR
2026-12-24
2145
''');
      expect(singleEveningTime.single.depLocalWall, '2026-12-24T21:45');
      expect(singleEveningTime.single.arrLocalWall, isNull);
    });

    test('compact times in the near-year range parse when paired or single', () async {
      final cases = <String, (String, String?)>{
        '2025 2030': ('2026-12-24T20:25', '2026-12-24T20:30'),
        '2030 2045': ('2026-12-24T20:30', '2026-12-24T20:45'),
        '2026 2027': ('2026-12-24T20:26', '2026-12-24T20:27'),
        '2030': ('2026-12-24T20:30', null),
        '0930\n2030': ('2026-12-24T09:30', '2026-12-24T20:30'),
      };
      for (final entry in cases.entries) {
        final result = await parse('''
BLR → LHR
2026-12-24
${entry.key}
''');
        expect(result.single.depLocalWall, entry.value.$1, reason: entry.key);
        expect(result.single.arrLocalWall, entry.value.$2, reason: entry.key);
        expect(result.single.inferredFields, isEmpty, reason: entry.key);
      }
    });

    test('compact times on the same line as date are parsed', () async {
      final result = await parse('''
BLR → LHR
24 Dec 2026 2025 2030
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T20:25');
      expect(leg.arrLocalWall, '2026-12-24T20:30');
      expect(leg.inferredFields, isEmpty);
    });

    test('four compact times across a chain split into two legs', () async {
      final result = await parse('''
BLR → FRA → JFK
2026-12-24
1930 2145 2030 2230
''');
      expect(result, hasLength(2));
      expect(result[0].originIata, 'BLR');
      expect(result[0].destIata, 'FRA');
      expect(result[0].depLocalWall, '2026-12-24T19:30');
      expect(result[0].arrLocalWall, '2026-12-24T21:45');
      expect(result[1].originIata, 'FRA');
      expect(result[1].destIata, 'JFK');
      expect(result[1].depLocalWall, '2026-12-24T20:30');
      expect(result[1].arrLocalWall, '2026-12-24T22:30');
    });

    test('leading near-year token before one clear time is ignored', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
2027 0930
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, isNull);
      expect(leg.inferredFields, isEmpty);
    });

    test('12-hour suffix AM/PM is not misread as a carrier header', () async {
      for (final suffix in ['PM', 'pm', 'Pm', 'pM']) {
        final result = await parse('''
BLR → LHR
2026-12-24
9:30 $suffix 2145
''');
        final leg = result.single;
        expect(leg.carrierIata, isNull, reason: suffix);
        expect(leg.flightNumber, isNull, reason: suffix);
        expect(leg.depLocalWall, '2026-12-24T21:30', reason: suffix);
        expect(leg.arrLocalWall, '2026-12-24T21:45', reason: suffix);
        expect(leg.inferredFields, isEmpty, reason: suffix);
      }
    });

    test('compact year on a line with two unambiguous times is dropped', () async {
      final result = await parse('''
BLR → LHR
2026-12-24
2027 0930 2145
''');
      final leg = result.single;
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, isEmpty);

      final standaloneYear = await parse('''
BLR → LHR
2026-12-24
2027
''');
      expect(standaloneYear.single.depLocalWall, isNull);
      expect(standaloneYear.single.arrLocalWall, isNull);
    });

    test('mixed colon and compact times are all parsed', () async {
      final colonThenCompact = await parse('''
BLR → LHR
2026-12-24
09:30 2145
''');
      expect(colonThenCompact.single.depLocalWall, '2026-12-24T09:30');
      expect(colonThenCompact.single.arrLocalWall, '2026-12-24T21:45');

      final compactThenColon = await parse('''
BLR → LHR
2026-12-24
0930 21:45
''');
      expect(compactThenColon.single.depLocalWall, '2026-12-24T09:30');
      expect(compactThenColon.single.arrLocalWall, '2026-12-24T21:45');
    });

    test('standalone year and Flight numbers are not compact times', () async {
      final standaloneYear = await parse('''
BLR → LHR
2026-12-24
2027
0930 2145
''');
      expect(standaloneYear.single.depLocalWall, '2026-12-24T09:30');
      expect(standaloneYear.single.arrLocalWall, '2026-12-24T21:45');
      expect(standaloneYear.single.inferredFields, isEmpty);

      final yearWithColonTimes = await parse('''
BLR → LHR
2026-12-24
2027
09:30 21:45
''');
      expect(yearWithColonTimes.single.depLocalWall, '2026-12-24T09:30');
      expect(yearWithColonTimes.single.arrLocalWall, '2026-12-24T21:45');

      final flightNumber = await parse('''
Flight 2045
BLR → LHR
2026-12-24
0930 2145
''');
      final flightLeg = flightNumber.single;
      expect(flightLeg.carrierIata, isNull);
      expect(flightLeg.flightNumber, isNull);
      expect(flightLeg.depLocalWall, '2026-12-24T09:30');
      expect(flightLeg.arrLocalWall, '2026-12-24T21:45');
    });

    test('leap day dates are validated', () async {
      final leap = await parse('''
BLR → LHR
29 Feb 2028
09:30 21:45
''');
      expect(leap.single.depLocalWall, '2028-02-29T09:30');

      final nonLeap = await parse('''
BLR → LHR
29 Feb 2026
09:30 21:45
''');
      expect(nonLeap.single.depLocalWall, isNull);
    });

    test('malformed date and times are ignored without throwing', () async {
      final result = await parse('''
BLR → LHR
31 Feb 2026
09:30 21:45
''');
      final leg = result.single;
      expect(leg.depLocalWall, isNull);
      expect(leg.arrLocalWall, isNull);

      final badTimes = await parse('''
BLR → LHR
2026-12-24
25:99 09:75
''');
      expect(badTimes.single.depLocalWall, isNull);
      expect(badTimes.single.arrLocalWall, isNull);
    });
  });

  group('flight headers', () {
    test('6E-2045 is a flight header, not a compact time', () async {
      final result = await parse('''
6E-2045
BLR → LHR
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.carrierIata, '6E');
      expect(leg.flightNumber, '2045');
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, isEmpty);
    });

    test('mixed-case carrier and no-space header', () async {
      final result = await parse('''
lh755
blr → lhr
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.carrierIata, 'LH');
      expect(leg.flightNumber, '755');
      expect(leg.inferredFields, isEmpty);
    });

    test('multiple headers mark carrierOrFlight and pick nearest', () async {
      final result = await parse('''
AI 101
LH 755
BLR → LHR
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.carrierIata, 'LH');
      expect(leg.flightNumber, '755');
      expect(leg.inferredFields, {InferredField.carrierOrFlight});
    });

    test('distant header marks carrierOrFlight', () async {
      final result = await parse('''
AI 101
BOARDING PASS
PASSENGER NAME
BLR → LHR
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.carrierIata, 'AI');
      expect(leg.flightNumber, '101');
      expect(leg.inferredFields, {InferredField.carrierOrFlight});
    });

    test('real airline designators are not rejected as header noise', () async {
      for (final (carrier, number) in [('AS', '101'), ('AT', '2045'), ('AM', '12'), ('NO', '7')]) {
        final result = await parse('''
$carrier $number
BLR → LHR
2026-12-24
09:30 21:45
''');
        final leg = result.single;
        expect(leg.carrierIata, carrier, reason: carrier);
        expect(leg.flightNumber, number, reason: carrier);
        expect(leg.depLocalWall, '2026-12-24T09:30');
        expect(leg.arrLocalWall, '2026-12-24T21:45');
        expect(leg.inferredFields, isEmpty);
      }
    });

    test('gate and seat codes do not become flight headers', () async {
      final result = await parse('''
Gate B12
Seat A12
BLR → LHR
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.carrierIata, isNull);
      expect(leg.flightNumber, isNull);
      expect(leg.inferredFields, isEmpty);

      final bare = await parse('''
B12
BLR → LHR
2026-12-24
09:30 21:45
''');
      expect(bare.single.carrierIata, isNull);
      expect(bare.single.flightNumber, isNull);

      final bareLong = await parse('''
B123
BLR → LHR
2026-12-24
09:30 21:45
''');
      expect(bareLong.single.carrierIata, isNull);
      expect(bareLong.single.flightNumber, isNull);

      final spaced = await parse('''
B6 123
BLR → LHR
2026-12-24
09:30 21:45
''');
      expect(spaced.single.carrierIata, 'B6');
      expect(spaced.single.flightNumber, '123');
    });
  });

  group('routes and noise', () {
    test('noise 3-letter words are ignored because they are not airports', () async {
      final result = await parse('''
THE DEP ARR PNR BAG UTC MON
BLR → LHR
2026-12-24
09:30 21:45
''');
      expect(result, hasLength(1));
      expect(result.single.originIata, 'BLR');
      expect(result.single.destIata, 'LHR');
      expect(result.single.inferredFields, isEmpty);
    });

    test('valid airport codes CAN and FOR are not treated as noise words', () async {
      for (final code in ['CAN', 'FOR']) {
        final result = await parse('''
BLR → $code
2026-12-24
09:30 21:45
''');
        expect(result, hasLength(1), reason: code);
        expect(result.single.originIata, 'BLR');
        expect(result.single.destIata, code);
        expect(result.single.depLocalWall, '2026-12-24T09:30');
        expect(result.single.arrLocalWall, '2026-12-24T21:45');
      }
    });

    test('unknown airport codes produce no route', () async {
      expect(await parse('ZZZ → QQQ\n2026-12-24\n09:30 21:45'), isEmpty);
      expect(await parse('THE PNR BAG'), isEmpty);
    });

    test('all supported separators are recognized', () async {
      for (final separator in [' → ', ' -> ', ' - ', ' – ', ' to ', '/', ' ', ' | ', ' , ']) {
        final result = await parse('''
AIRLINE
BLR${separator}LHR
2026-12-24
09:30 21:45
''');
        expect(result, hasLength(1), reason: 'separator "$separator"');
        expect(result.single.originIata, 'BLR');
        expect(result.single.destIata, 'LHR');
      }
    });

    test('codes on separate lines infer route with flag', () async {
      final result = await parse('''
BLR
LHR
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'LHR');
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, {InferredField.route});
    });

    test('split From/To label lines still detect the route', () async {
      final result = await parse('''
From
BLR
To
LHR
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'LHR');
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, {InferredField.route});
    });

    test('labeled codes on separate lines infer route with flag', () async {
      final result = await parse('''
From: BLR
To: LHR
2026-12-24
09:30 21:45
''');
      final leg = result.single;
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'LHR');
      expect(leg.inferredFields, {InferredField.route});
    });

    test('weird spacing and casing with OCR O-for-zero and 24DEC', () async {
      final result = await parse('''
   ai   101
blr   to   lhr
24DEC 2026
09:3O   21:45
''');
      final leg = result.single;
      expect(leg.carrierIata, 'AI');
      expect(leg.flightNumber, '101');
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'LHR');
      expect(leg.depLocalWall, '2026-12-24T09:30');
      expect(leg.arrLocalWall, '2026-12-24T21:45');
      expect(leg.inferredFields, isEmpty);
    });
  });

  group('empty and incomplete text', () {
    test('empty or unparseable text returns an empty list', () async {
      expect(await parse(''), isEmpty);
      expect(await parse('   \n\n  '), isEmpty);
      expect(await parse('hello world, no flight here'), isEmpty);
      expect(await parse('12345 !!! ???'), isEmpty);
    });

    test('route-only text yields candidate with null times', () async {
      final result = await parse('BLR → LHR');
      expect(result, hasLength(1));
      final leg = result.single;
      expect(leg.originIata, 'BLR');
      expect(leg.destIata, 'LHR');
      expect(leg.depLocalWall, isNull);
      expect(leg.arrLocalWall, isNull);
      expect(leg.carrierIata, isNull);
      expect(leg.flightNumber, isNull);
      expect(leg.inferredFields, isEmpty);
      expect(leg.sourceSnippet, 'BLR → LHR');
    });

    test('candidate string form is descriptive', () async {
      final leg = (await parse('BLR → LHR')).single;
      expect(leg.toString(), contains('BLR-LHR'));
    });
  });
}
