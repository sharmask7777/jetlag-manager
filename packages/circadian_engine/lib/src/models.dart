import 'dart:math' as math;

/// Chronotype bands from spec §3.2 (`user_profiles.chronotype`).
///
/// The intrinsic period is nudged by ±0.15 h at the extremes (spec §2.1,
/// `tau_x = 24.2 h`); the three middle bands are linearly interpolated in
/// 0.075 h steps. The interpolation is a builder call (design §9a): the papers
/// publish only the 24.2 h reference period and the extreme-chronotype
/// deviation, so intermediate values are evenly spaced rather than fitted.
enum Chronotype {
  extremeMorning(dbValue: 'EXTREME_MORNING', tauOffsetH: -0.15),
  moderateMorning(dbValue: 'MODERATE_MORNING', tauOffsetH: -0.075),
  intermediate(dbValue: 'INTERMEDIATE', tauOffsetH: 0),
  moderateEvening(dbValue: 'MODERATE_EVENING', tauOffsetH: 0.075),
  extremeEvening(dbValue: 'EXTREME_EVENING', tauOffsetH: 0.15);

  new({required this.dbValue, required this.tauOffsetH});

  /// Value stored in `user_profiles.chronotype`.
  final String dbValue;

  /// Offset from the 24.2 h reference period, in hours.
  final double tauOffsetH;

  /// Intrinsic circadian period `tau_x` in hours.
  double get tauXh => 24.2 + tauOffsetH;
}

/// Biological sex, as stored in `user_profiles.sex`.
enum Sex {
  female(dbValue: 'FEMALE'),
  male(dbValue: 'MALE'),
  otherUnspecified(dbValue: 'OTHER_UNSPECIFIED');

  new({required this.dbValue});

  final String dbValue;
}

/// Caffeine metabolizer phenotype (spec §2.3 / FR-13 & v1.0 CYP1A2/pregnancy).
enum CaffeineMetabolism {
  fast(dbValue: 'FAST', halfLifeH: 3.5),
  normal(dbValue: 'NORMAL', halfLifeH: 4.5),
  slow(dbValue: 'SLOW', halfLifeH: 7),
  cyp1a2Inhibited(dbValue: 'CYP1A2_INHIBITED', halfLifeH: 8),
  pregnancy(dbValue: 'PREGNANCY', halfLifeH: 12);

  new({required this.dbValue, required this.halfLifeH});

  final String dbValue;

  /// Elimination half-life in hours.
  final double halfLifeH;
}

/// Hard clinical safety & contraindication screen (Module 7).
class ClinicalScreen {
  const new({
    this.bipolarHistory = false,
    this.retinalDisease = false,
    this.photosensitizingMeds = false,
    this.melatoninContraindications = false,
    this.lightPerception = true,
    this.caffeineSensitive = false,
    this.pregnantOrNursing = false,
  });

  final bool bipolarHistory;
  final bool retinalDisease;
  final bool photosensitizingMeds;
  final bool melatoninContraindications;
  final bool lightPerception;
  final bool caffeineSensitive;
  final bool pregnantOrNursing;
}

/// Eyewear recommendation attached to light-avoidance or sleep blocks.
enum EyewearMode {
  none(dbValue: 'NONE'),
  cat3Driving(dbValue: 'CAT3_DRIVING'),
  amberIndoor530nm(dbValue: 'AMBER_INDOOR_530NM'),
  blackoutMask(dbValue: 'BLACKOUT_MASK');

  new({required this.dbValue});

  final String dbValue;
}

/// Melatonin dosing mode (Module 4).
enum MelatoninMode {
  chronobiotic(dbValue: 'CHRONOBIOTIC'),
  combined(dbValue: 'COMBINED'),
  soporific(dbValue: 'SOPORIFIC');

  new({required this.dbValue});

  final String dbValue;
}

/// Nap tier (Module 4: 15-20 min power nap vs 60-90 min recovery nap).
enum NapTier {
  power15Min(dbValue: 'POWER_15_MIN'),
  recovery75Min(dbValue: 'RECOVERY_75_MIN');

  new({required this.dbValue});

  final String dbValue;
}

/// Immutable profile snapshot consumed by the engine (FR-02 / v1.0).
class ProfileSnapshot {
  const new({
    required this.sleepStartMin,
    required this.sleepEndMin,
    required this.chronotype,
    required this.ageYears,
    required this.sex,
    int? workSleepStartMin,
    int? workSleepEndMin,
    int? freeSleepStartMin,
    int? freeSleepEndMin,
    this.meqScore,
    this.caffeineMetabolism = CaffeineMetabolism.normal,
    this.useMelatonin = false,
    this.useCaffeine = true,
    this.usePreTravel = true,
    this.useNaps = true,
    this.bodyWeightKg = 70,
    this.habitualCaffeineMg = 0,
    this.clinicalScreen = const ClinicalScreen(),
  }) : workSleepStartMin = workSleepStartMin ?? sleepStartMin,
       workSleepEndMin = workSleepEndMin ?? sleepEndMin,
       freeSleepStartMin = freeSleepStartMin ?? sleepStartMin,
       freeSleepEndMin = freeSleepEndMin ?? sleepEndMin,
       assert(sleepStartMin >= 0 && sleepStartMin <= 1439, 'sleepStartMin must be 0-1439'),
       assert(sleepEndMin >= 0 && sleepEndMin <= 1439, 'sleepEndMin must be 0-1439'),
       assert(
         workSleepStartMin == null || (workSleepStartMin >= 0 && workSleepStartMin <= 1439),
         'workSleepStartMin must be 0-1439',
       ),
       assert(
         workSleepEndMin == null || (workSleepEndMin >= 0 && workSleepEndMin <= 1439),
         'workSleepEndMin must be 0-1439',
       ),
       assert(
         freeSleepStartMin == null || (freeSleepStartMin >= 0 && freeSleepStartMin <= 1439),
         'freeSleepStartMin must be 0-1439',
       ),
       assert(
         freeSleepEndMin == null || (freeSleepEndMin >= 0 && freeSleepEndMin <= 1439),
         'freeSleepEndMin must be 0-1439',
       ),
       assert(meqScore == null || (meqScore >= 16 && meqScore <= 86), 'meqScore must be 16-86'),
       assert(ageYears >= 18 && ageYears <= 100, 'ageYears must be 18-100'),
       assert(bodyWeightKg > 0 && bodyWeightKg < double.infinity, 'bodyWeightKg must be positive'),
       assert(
         habitualCaffeineMg >= 0 && habitualCaffeineMg < double.infinity,
         'habitualCaffeineMg must be >= 0',
       );

  final int sleepStartMin;
  final int sleepEndMin;
  final int workSleepStartMin;
  final int workSleepEndMin;
  final int freeSleepStartMin;
  final int freeSleepEndMin;
  final int? meqScore;
  final Chronotype chronotype;
  final int ageYears;
  final Sex sex;
  final CaffeineMetabolism caffeineMetabolism;
  final bool useMelatonin;
  final bool useCaffeine;
  final bool usePreTravel;
  final bool useNaps;
  final double bodyWeightKg;
  final double habitualCaffeineMg;
  final ClinicalScreen clinicalScreen;
}

/// One flight leg with authoritative UTC instants (spec §3.2 `flight_legs`).
///
/// Wall-clock strings and tz offsets are resolved by the time layer (Task 6);
/// the engine only consumes UTC epoch milliseconds so plans stay deterministic
/// across platforms (NFR-07).
class FlightLegUtc {
  const new({
    required this.originIata,
    required this.destIata,
    required this.depUtcMs,
    required this.arrUtcMs,
    required this.depTzOffsetMin,
    required this.arrTzOffsetMin,
    required this.tzdataVersion,
  }) : assert(arrUtcMs > depUtcMs, 'arrival must follow departure');

  final String originIata;
  final String destIata;
  final int depUtcMs;
  final int arrUtcMs;
  final int depTzOffsetMin;
  final int arrTzOffsetMin;
  final String tzdataVersion;

  double get durationH => (arrUtcMs - depUtcMs) / Duration.millisecondsPerHour;
}

/// Action kinds emitted in a plan (spec §3.2 `action_blocks.action_type`).
enum ActionType {
  seekLight(dbValue: 'SEEK_LIGHT'),
  avoidLight(dbValue: 'AVOID_LIGHT'),
  sleep(dbValue: 'SLEEP'),
  nap(dbValue: 'NAP'),
  melatonin(dbValue: 'MELATONIN'),
  caffeineOk(dbValue: 'CAFFEINE_OK'),
  caffeineCutoff(dbValue: 'CAFFEINE_CUTOFF'),
  peakFatigue(dbValue: 'PEAK_FATIGUE'),
  neutral(dbValue: 'NEUTRAL');

  new({required this.dbValue});

  final String dbValue;

  /// Point-in-time markers carry `end_utc_ms == start_utc_ms` in the schema.
  bool get isPointInTime => this == ActionType.melatonin || this == ActionType.caffeineCutoff;
}

/// Context environment attached to each block (spec §2.4 context mask).
enum ContextEnv {
  groundDay(dbValue: 'GROUND_DAY'),
  groundNight(dbValue: 'GROUND_NIGHT'),
  airportTransit(dbValue: 'AIRPORT_TRANSIT'),
  inFlight(dbValue: 'IN_FLIGHT'),
  takeoffLanding(dbValue: 'TAKEOFF_LANDING');

  new({required this.dbValue});

  final String dbValue;
}

/// A single scheduled intervention block (spec §3.2 `action_blocks`).
class ActionBlock {
  const new({
    required this.startUtcMs,
    required this.endUtcMs,
    required this.type,
    required this.contextEnv,
    required this.guidanceCode,
    this.priority = 1,
    this.targetLuxMin,
    this.targetLuxMax,
    this.doseMgMin,
    this.doseMgMax,
    this.eyewearMode,
    this.melatoninMode,
    this.napTier,
  }) : assert(endUtcMs >= startUtcMs, 'block end must not precede start');

  final int startUtcMs;
  final int endUtcMs;
  final ActionType type;
  final ContextEnv contextEnv;
  final String guidanceCode;

  /// 1 = primary photic/sleep layer, 2 = melatonin/caffeine/fatigue overlay.
  final int priority;
  final int? targetLuxMin;
  final int? targetLuxMax;
  final double? doseMgMin;
  final double? doseMgMax;
  final EyewearMode? eyewearMode;
  final MelatoninMode? melatoninMode;
  final NapTier? napTier;

  double get durationH => (endUtcMs - startUtcMs) / Duration.millisecondsPerHour;

  bool get isPointInTime => type.isPointInTime;
}

/// One physiological checkpoint of the solved trajectory (spec §3.2
/// `circadian_state_checkpoints`), enabling mid-trip replans from `now_utc`.
class StateCheckpoint {
  const new({required this.timestampUtcMs, required this.state, required this.predictedCbtminMs});

  final int timestampUtcMs;
  final EngineState state;
  final int predictedCbtminMs;
}

/// Strategy selected by the solver (spec §3.2 `circadian_plans.strategy`).
enum Strategy {
  shiftAdvance(dbValue: 'SHIFT_ADVANCE'),
  shiftDelay(dbValue: 'SHIFT_DELAY'),
  quickTurnaroundAnchor(dbValue: 'QUICK_TURNAROUND_ANCHOR');

  new({required this.dbValue});

  final String dbValue;
}

/// User override for the quick-turnaround comparator (FR-14; the UI toggle
/// is wired in the app layer, Task 10 — the engine only consumes this flag).
///
/// * [auto]: run the §2.5 dual-simulation comparator on eligible trips and
///   pick Home-Anchor iff `M_anchor < 0.85 * M_shift`.
/// * [forceShift]: on eligible trips ship the Shift plan even when Anchor
///   is cheaper (the comparator still runs and reports both costs).
/// * [forceAnchor]: on eligible trips ship the Home-Anchor plan even when
///   its integrated misalignment is not >=15% lower.
///
/// The override applies only to quick-turnaround-eligible trips (round
/// trip returning within ±1 h of origin with destination stay <=72 h);
/// on all other trips it is ignored and the trip ships its normal Shift
/// strategy. This keeps a stale toggle from anchoring a multi-week stay.
enum QuickTurnaroundOverride {
  auto(dbValue: 'AUTO'),
  forceShift(dbValue: 'FORCE_SHIFT'),
  forceAnchor(dbValue: 'FORCE_ANCHOR');

  new({required this.dbValue});

  /// Label persisted with the user toggle in the app layer.
  final String dbValue;
}

/// Result of one solver run.
class PlanResult {
  const new({
    required this.blocks,
    required this.checkpoints,
    required this.strategy,
    this.solvedDeltaPhiRad,
    this.clinicalWarnings = const [],
    this.requestedHorizonStartUtcMs,
  });

  final List<ActionBlock> blocks;
  final List<StateCheckpoint> checkpoints;
  final Strategy strategy;
  final double? solvedDeltaPhiRad;
  final List<String> clinicalWarnings;

  /// Unclamped desired horizon start (`floorSlot(dep - preDays)`) used when
  /// this plan was generated. Replan uses it with the prior actual start to
  /// distinguish a short-notice plan clamped to its generation wall-clock
  /// from a genuine earlier-departure coverage gap.
  final int? requestedHorizonStartUtcMs;
}

/// Complete physiological state at one instant.
///
/// The JFK oscillator (`x`, `xc`) and Process L (`n`) are advanced by
/// `JfkOscillator`; Process S, plasma caffeine and the melatonin compartments
/// are advanced by their respective models. Keeping them in one immutable
/// value lets the solver chain states across 15-minute decision slots without
/// hidden mutable caches (NFR-07 determinism).
class EngineState {
  const new({
    required this.x,
    required this.xc,
    required this.n,
    this.s = 0,
    this.caffeineMgL = 0,
    this.melatoninH1 = 0,
    this.melatoninH2 = 0,
    this.melatoninH3 = 0,
    this.sleepInertiaW = 0,
    this.phaseSigmaH = 1.5,
  });

  /// JFK pacemaker activity; CBTmin occurs at `x ≈ -1`, `xc = 0`.
  final double x;

  /// JFK complementary variable.
  final double xc;

  /// Fraction of activated retinal photoreceptors (Process L).
  final double n;

  /// Borbély Process S sleep pressure in [0, 1].
  final double s;

  /// Plasma caffeine concentration in mg/L.
  final double caffeineMgL;

  /// Pineal melatonin compartment (pmol/L).
  final double melatoninH1;

  /// Plasma melatonin compartment (pmol/L).
  final double melatoninH2;

  /// Oral absorption compartment (pmol/L).
  final double melatoninH3;

  /// Post-awakening sleep inertia W(t) in [0, 1].
  final double sleepInertiaW;

  /// Open-loop phase uncertainty standard deviation (hours).
  final double phaseSigmaH;

  /// Limit-cycle radius `sqrt(x^2 + xc^2)`; the solver guards `r >= 0.6`
  /// (soft barrier) and aborts below `r_min = 0.45`.
  double get r => math.sqrt(x * x + xc * xc);

  /// Phase `atan2(xc, x)` in radians; CBTmin sits at `pi` (spec §2.1).
  double get phaseRad => math.atan2(xc, x);

  EngineState copyWith({
    double? x,
    double? xc,
    double? n,
    double? s,
    double? caffeineMgL,
    double? melatoninH1,
    double? melatoninH2,
    double? melatoninH3,
    double? sleepInertiaW,
    double? phaseSigmaH,
  }) {
    return EngineState(
      x: x ?? this.x,
      xc: xc ?? this.xc,
      n: n ?? this.n,
      s: s ?? this.s,
      caffeineMgL: caffeineMgL ?? this.caffeineMgL,
      melatoninH1: melatoninH1 ?? this.melatoninH1,
      melatoninH2: melatoninH2 ?? this.melatoninH2,
      melatoninH3: melatoninH3 ?? this.melatoninH3,
      sleepInertiaW: sleepInertiaW ?? this.sleepInertiaW,
      phaseSigmaH: phaseSigmaH ?? this.phaseSigmaH,
    );
  }
}
