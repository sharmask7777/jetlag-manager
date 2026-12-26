import 'package:circadian_engine_dart_ref/circadian_engine.dart';

/// Golden-fixture definitions shared by `golden_trips_test.dart` (asserts)
/// and `tool/generate_goldens.dart` (deliberate regeneration).
///
/// Fixture inputs are built here so the golden files under `test/fixtures/`
/// and the solver runs can never drift apart: regenerating goldens always
/// re-solves exactly these inputs with the current engine.

int _ms(DateTime t) => t.millisecondsSinceEpoch;

ProfileSnapshot goldenProfile() => const ProfileSnapshot(
  sleepStartMin: 1380,
  sleepEndMin: 420,
  chronotype: Chronotype.intermediate,
  ageYears: 35,
  sex: Sex.female,
  useMelatonin: true,
);

Map<String, AirportLocation> goldenLocations() => {
  'BLR': const AirportLocation(lat: 13.1986, lon: 77.7066, elevationM: 915),
  'SFO': const AirportLocation(lat: 37.6213, lon: -122.379, elevationM: 4),
  'LHR': const AirportLocation(lat: 51.4706, lon: -0.4619, elevationM: 25),
  'JFK': const AirportLocation(lat: 40.6413, lon: -73.7781, elevationM: 4),
};

FlightLegUtc goldenLeg(
  String origin,
  String dest,
  DateTime depUtc,
  DateTime arrUtc,
  int depOffsetMin,
  int arrOffsetMin,
) => FlightLegUtc(
  originIata: origin,
  destIata: dest,
  depUtcMs: _ms(depUtc),
  arrUtcMs: _ms(arrUtc),
  depTzOffsetMin: depOffsetMin,
  arrTzOffsetMin: arrOffsetMin,
  tzdataVersion: '2026a',
);

SolverInput _input(List<FlightLegUtc> legs, DateTime nowUtc) => SolverInput(
  profile: goldenProfile(),
  legs: legs,
  nowUtcMs: _ms(nowUtc),
  replanFromNow: false,
  airportLocations: goldenLocations(),
);

/// One named golden trip: [buildInput] is the exact solver input whose
/// current calibrated output is frozen in `test/fixtures/<name>.json`.
class GoldenFixture {
  const new({required this.name, required this.description, required this.buildInput});

  final String name;
  final String description;
  final SolverInput Function() buildInput;
}

/// The frozen golden trips (design §9a: exact schedule + 1e-9 floats).
final goldenFixtures = <GoldenFixture>[
  GoldenFixture(
    name: 'blr_sfo_advance',
    description: 'BLR->SFO eastward advance (shortest path -10.5 h), flagship Task 4 trip.',
    buildInput: () => _input([
      goldenLeg(
        'BLR',
        'SFO',
        DateTime.utc(2026, 12, 20, 9, 30),
        DateTime.utc(2026, 12, 21, 1, 30),
        330,
        -480,
      ),
    ], DateTime.utc(2026, 12, 17, 9, 30)),
  ),
  GoldenFixture(
    name: 'lhr_jfk_delay',
    description: 'LHR->JFK westward delay (+5 h), one-way.',
    buildInput: () => _input([
      goldenLeg(
        'LHR',
        'JFK',
        DateTime.utc(2026, 12, 20, 8),
        DateTime.utc(2026, 12, 20, 16),
        0,
        -300,
      ),
    ], DateTime.utc(2026, 12, 17, 8)),
  ),
  GoldenFixture(
    name: 'lhr_jfk_dst_spring_forward',
    description:
        'LHR->JFK across the US spring-forward instant (2026-03-08 07:00 UTC '
        'falls inside the flight window). The time layer resolves the arrival '
        'offset to EDT (-240) while departure is GMT (0); the engine consumes '
        'only resolved UTC + offsets, so this pins the DST-crossing shape.',
    buildInput: () => _input([
      goldenLeg('LHR', 'JFK', DateTime.utc(2026, 3, 8, 1), DateTime.utc(2026, 3, 8, 9), 0, -240),
    ], DateTime.utc(2026, 3, 5, 1)),
  ),
  GoldenFixture(
    name: 'blr_lhr_jfk_multi_leg',
    description: 'BLR->LHR->JFK two-leg itinerary with a 3 h layover (single segment).',
    buildInput: () => _input([
      goldenLeg(
        'BLR',
        'LHR',
        DateTime.utc(2026, 12, 20, 4),
        DateTime.utc(2026, 12, 20, 9, 30),
        330,
        0,
      ),
      goldenLeg(
        'LHR',
        'JFK',
        DateTime.utc(2026, 12, 20, 12, 30),
        DateTime.utc(2026, 12, 20, 20, 30),
        0,
        -300,
      ),
    ], DateTime.utc(2026, 12, 17, 4)),
  ),
  GoldenFixture(
    name: 'lhr_sfo_quick_turnaround_anchor',
    description:
        'LHR->SFO 48 h round trip (11 h out, 26 h stay, 11 h back): the '
        'quick-turnaround comparator ships the Home-Anchor plan '
        '(badge QUICK_TURNAROUND_ANCHOR, measured M ratio ~0.70).',
    buildInput: () => _input([
      goldenLeg(
        'LHR',
        'SFO',
        DateTime.utc(2026, 12, 20, 8),
        DateTime.utc(2026, 12, 20, 19),
        0,
        -480,
      ),
      goldenLeg(
        'SFO',
        'LHR',
        DateTime.utc(2026, 12, 21, 21),
        DateTime.utc(2026, 12, 22, 8),
        -480,
        0,
      ),
    ], DateTime.utc(2026, 12, 17, 8)),
  ),
];

/// Deterministic JSON-able encoding of a solved plan for golden files.
///
/// Blocks keep solver emission order (sorted by start, priority, type);
/// checkpoints keep chronological order. Floats are encoded by Dart's
/// shortest-round-trip `jsonEncode`, so regenerating on the same engine
/// reproduces the file byte-for-byte; the test compares parsed floats
/// within 1e-9 (design §9a) rather than raw text.
Map<String, Object?> encodeGoldenPlan(String name, String description, PlanResult plan) => {
  'fixture': name,
  'description': description,
  'strategy': plan.strategy.dbValue,
  'blocks': [for (final b in plan.blocks) _encodeBlock(b)],
  'checkpoints': [for (final c in plan.checkpoints) _encodeCheckpoint(c)],
};

Map<String, Object?> _encodeBlock(ActionBlock b) => {
  'type': b.type.dbValue,
  'startUtcMs': b.startUtcMs,
  'endUtcMs': b.endUtcMs,
  'priority': b.priority,
  'contextEnv': b.contextEnv.dbValue,
  'guidanceCode': b.guidanceCode,
  'targetLuxMin': b.targetLuxMin,
  'targetLuxMax': b.targetLuxMax,
  'doseMgMin': b.doseMgMin,
  'doseMgMax': b.doseMgMax,
};

Map<String, Object?> _encodeCheckpoint(StateCheckpoint c) => {
  'timestampUtcMs': c.timestampUtcMs,
  'x': c.state.x,
  'xc': c.state.xc,
  'n': c.state.n,
  's': c.state.s,
  'caffeineMgL': c.state.caffeineMgL,
  'melatoninH1': c.state.melatoninH1,
  'melatoninH2': c.state.melatoninH2,
  'melatoninH3': c.state.melatoninH3,
  'predictedCbtminMs': c.predictedCbtminMs,
};
