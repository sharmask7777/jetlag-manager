import 'package:circadian_engine/circadian_engine.dart';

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
  'LAX': const AirportLocation(lat: 33.9416, lon: -118.4085, elevationM: 38),
  'SYD': const AirportLocation(lat: -33.9399, lon: 151.1753, elevationM: 6),
  'NRT': const AirportLocation(lat: 35.772, lon: 140.3929, elevationM: 43),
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

SolverInput _input(List<FlightLegUtc> legs, DateTime nowUtc, {ProfileSnapshot? profile}) =>
    SolverInput(
      profile: profile ?? goldenProfile(),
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
  GoldenFixture(
    name: 'syd_lhr_antipodal_long_haul',
    description: 'SYD->LHR ultra-long-haul southern-to-northern hemisphere westward delay (+11 h).',
    buildInput: () => _input([
      goldenLeg('SYD', 'LHR', DateTime.utc(2026, 12, 20, 6), DateTime.utc(2026, 12, 21, 4), 660, 0),
    ], DateTime.utc(2026, 12, 17, 6)),
  ),
  GoldenFixture(
    name: 'nrt_sfo_dateline_eastbound',
    description: 'NRT->SFO eastbound across International Date Line (+9 -> -8, shortest +7 h).',
    buildInput: () => _input([
      goldenLeg(
        'NRT',
        'SFO',
        DateTime.utc(2026, 12, 20, 8),
        DateTime.utc(2026, 12, 20, 17, 30),
        540,
        -480,
      ),
    ], DateTime.utc(2026, 12, 17, 8)),
  ),
  GoldenFixture(
    name: 'jfk_lhr_redeye_overnight',
    description:
        'JFK->LHR classic overnight transatlantic eastbound red-eye (-5 -> 0, +5 h advance).',
    buildInput: () => _input([
      goldenLeg(
        'JFK',
        'LHR',
        DateTime.utc(2026, 12, 20, 23),
        DateTime.utc(2026, 12, 21, 6),
        -300,
        0,
      ),
    ], DateTime.utc(2026, 12, 17, 23)),
  ),
  GoldenFixture(
    name: 'lhr_jfk_pregnancy_clinical',
    description:
        'LHR->JFK with pregnantOrNursing + pregnancy caffeine metabolism (12 h half-life, '
        '200 mg cap, melatonin blocked despite useMelatonin=true).',
    buildInput: () => _input(
      [
        goldenLeg(
          'LHR',
          'JFK',
          DateTime.utc(2026, 12, 20, 8),
          DateTime.utc(2026, 12, 20, 16),
          0,
          -300,
        ),
      ],
      DateTime.utc(2026, 12, 17, 8),
      profile: const ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 31,
        sex: Sex.female,
        useMelatonin: true,
        caffeineMetabolism: CaffeineMetabolism.pregnancy,
        clinicalScreen: ClinicalScreen(pregnantOrNursing: true),
      ),
    ),
  ),
  GoldenFixture(
    name: 'blr_sfo_bipolar_photosensitive',
    description:
        'BLR->SFO with bipolarHistory + retinalDisease + age 68: no advance-zone SEEK_LIGHT, '
        '500 lux cap, 1.35x photic duration caution.',
    buildInput: () => _input(
      [
        goldenLeg(
          'BLR',
          'SFO',
          DateTime.utc(2026, 12, 20, 9, 30),
          DateTime.utc(2026, 12, 21, 1, 30),
          330,
          -480,
        ),
      ],
      DateTime.utc(2026, 12, 17, 9, 30),
      profile: const ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.moderateMorning,
        ageYears: 68,
        sex: Sex.male,
        useMelatonin: true,
        clinicalScreen: ClinicalScreen(bipolarHistory: true, retinalDisease: true),
      ),
    ),
  ),
  GoldenFixture(
    name: 'lhr_jfk_blind_non24',
    description:
        'LHR->JFK with lightPerception=false: zero SEEK_LIGHT blocks, NON_24_SPECIALIST_REFERRAL '
        'warning, melatonin remains active.',
    buildInput: () => _input(
      [
        goldenLeg(
          'LHR',
          'JFK',
          DateTime.utc(2026, 12, 20, 8),
          DateTime.utc(2026, 12, 20, 16),
          0,
          -300,
        ),
      ],
      DateTime.utc(2026, 12, 17, 8),
      profile: const ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 42,
        sex: Sex.otherUnspecified,
        useMelatonin: true,
        clinicalScreen: ClinicalScreen(lightPerception: false),
      ),
    ),
  ),
  GoldenFixture(
    name: 'lhr_sfo_long_stay_round_trip',
    description:
        'LHR->SFO 5-day stay round trip (>72 h): ineligible for quick-turnaround anchor, '
        'uses SolverTargetMode.shiftExcursion (emits strategy SHIFT_DELAY).',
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
        DateTime.utc(2026, 12, 25, 21),
        DateTime.utc(2026, 12, 26, 8),
        -480,
        0,
      ),
    ], DateTime.utc(2026, 12, 17, 8)),
  ),
  GoldenFixture(
    name: 'blr_lhr_stopover_jfk_two_segment',
    description:
        'BLR->LHR->JFK with 48 h stopover (>36 h): splits into two chained segments with '
        'continuous trajectory.',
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
        DateTime.utc(2026, 12, 22, 9, 30),
        DateTime.utc(2026, 12, 22, 17, 30),
        0,
        -300,
      ),
    ], DateTime.utc(2026, 12, 17, 4)),
  ),
  GoldenFixture(
    name: 'jfk_lax_short_domestic_delay',
    description: 'JFK->LAX 3 h westward domestic flight, no melatonin.',
    buildInput: () => _input(
      [
        goldenLeg(
          'JFK',
          'LAX',
          DateTime.utc(2026, 12, 20, 14),
          DateTime.utc(2026, 12, 20, 20),
          -300,
          -480,
        ),
      ],
      DateTime.utc(2026, 12, 17, 14),
      profile: const ProfileSnapshot(
        sleepStartMin: 1380,
        sleepEndMin: 420,
        chronotype: Chronotype.intermediate,
        ageYears: 29,
        sex: Sex.male,
      ),
    ),
  ),
  GoldenFixture(
    name: 'lhr_sfo_cyp1a2_slow_elderly',
    description:
        'LHR->SFO with CYP1A2_INHIBITED metabolism (8 h half-life), age 65, extremeEvening '
        'chronotype, 52 kg body weight.',
    buildInput: () => _input(
      [
        goldenLeg(
          'LHR',
          'SFO',
          DateTime.utc(2026, 12, 20, 8),
          DateTime.utc(2026, 12, 20, 19),
          0,
          -480,
        ),
      ],
      DateTime.utc(2026, 12, 17, 8),
      profile: const ProfileSnapshot(
        sleepStartMin: 60,
        sleepEndMin: 510,
        chronotype: Chronotype.extremeEvening,
        ageYears: 65,
        sex: Sex.female,
        caffeineMetabolism: CaffeineMetabolism.cyp1a2Inhibited,
        bodyWeightKg: 52,
        useMelatonin: true,
      ),
    ),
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
  'clinicalWarnings': plan.clinicalWarnings,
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
  'eyewearMode': b.eyewearMode?.dbValue,
  'melatoninMode': b.melatoninMode?.dbValue,
  'napTier': b.napTier?.dbValue,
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
