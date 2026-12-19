import 'dart:math' as math;

import 'package:circadian_engine/src/clinical_gates.dart';
import 'package:circadian_engine/src/context_mask.dart';
import 'package:circadian_engine/src/jfk_oscillator.dart';
import 'package:circadian_engine/src/melatonin_pk.dart';
import 'package:circadian_engine/src/models.dart';
import 'package:circadian_engine/src/phase_estimator.dart';
import 'package:circadian_engine/src/post_pass.dart';
import 'package:circadian_engine/src/sleep_caffeine.dart';
import 'package:circadian_engine/src/sleep_policy.dart';
import 'package:circadian_engine/src/solar_ephemeris.dart';
import 'package:circadian_engine/src/trip_segments.dart';

const _slotMs = 900000;
const _hourMs = 3600000;
const _dayMs = 86400000;

/// Literal physics sub-step (0.05 h = 3 min).
const _stepH = 0.05;

/// 0.05 h sub-steps per 15-minute slot.
const _subStepsPerSlot = 5;
const _spinUpDays = 14;
const _horizonPostArrivalDays = 7;
const _rampCompletionDaysAfterArrival = 2;
const int _melatoninMinIntervalMs = 24 * _hourMs;
const int _melatoninDoseCapMs = 2 * _hourMs;
const _melatonin = MelatoninPk();

/// 48-bit mask per word (two words cover the 96-slot trailing 24 h window).
const int _mask48 = (1 << 48) - 1;

/// Core-sleep threshold in 15-minute slots (3 h), matching [PostPass].
const int _coreSleepMinSlots = 12;

/// Which `φ_target` trajectory the beam tracks (spec §2.5 plans).
enum SolverTargetMode {
  /// Ramp from home to the final leg's arrival offset (Task 4 behaviour,
  /// the default; one-way and ending-away trips).
  finalDestination,

  /// Stay on the home schedule (`φ_target = φ_home`) and hard-exclude
  /// SLEEP/NAP during destination business hours 09:00–18:00 while at the
  /// destination (§2.5 Plan B, Home-Anchor; design §5.7).
  homeAnchor,

  /// Excursion: ramp home -> destination (the turnaround destination),
  /// hold, then ramp back home after the return departure (§2.5 Plan A,
  /// Full Shift). Requires a described round-trip turnaround; solving a
  /// trip without one in this mode throws [ArgumentError].
  shiftExcursion,
}

/// Ground coordinates (and elevation) of one airport, supplied by the caller
/// (airport reference DB in the app layer).
///
/// [elevationM] is nullable at this level only so that "unknown elevation"
/// is representable; [SolverInput] rejects null/non-finite elevations with
/// an [ArgumentError] rather than silently defaulting to 0 (Task 3/4
/// hardening). Coordinates themselves are validated at the same boundary.
class AirportLocation {
  const new({required this.lat, required this.lon, this.elevationM});

  final double lat;
  final double lon;
  final double? elevationM;
}

/// Cost weights for the beam-search objective
/// `J = wφ·angdist² + wr·max(0, 0.6−r)² + ws·SleepDebt² + wc·ContextPenalty
/// + wsw·SwitchPenalty` (spec §2.4).
///
/// The spec fixes the five terms but not the weights (design §9a gap-filler).
/// Defaults are calibrated so per-slot magnitudes are commensurate:
/// * [phase] = 1.0 is the reference scale: a 1 h phase error costs
///   (2π/24)² ≈ 0.069/slot, a 12 h error ≈ 9.9/slot, so misalignment
///   dominates switch/context costs whenever it exceeds ~2 h.
/// * [amplitude] = 1000: soft quadratic guard, exactly 0 for r ≥ 0.6. At
///   r = 0.65 the shortfall is 0.10 and the cost is 1000·0.01 = 10/slot —
///   above the maximum possible phase term (~9.9/slot) — and at r = 0.5 it
///   is 62.5/slot, so deep amplitude collapse is never worth a phase gain.
///   (The Task 4 original weight of 25 cost only ~0.055/slot at the flagship
///   fixture's measured r = 0.703 dip — negligible steering; 1000 was
///   calibrated against that measurement: BLR→SFO hourly-checkpoint min
///   r = 0.771 ≥ the 0.6 safety barrier, with adaptation −10.33 h vs the
///   −10.5 h target, inside the tested band. The guard remains a penalty,
///   not a hard constraint: per-slot states between hourly checkpoints can
///   dip modestly below checkpoint minima.)
/// * [sleepDebt] = 4: SleepDebt = max(0, S_eff − 0.65) (builder definition,
///   §2.4 leaves it open; 0.65 matches the FR-11/FR-13 high-pressure
///   threshold). At S = 1 awake the cost is 4·0.35² ≈ 0.49/slot, comparable
///   to a ~2.7 h phase error.
/// * [context] = 1.0 scales the dimensionless context-penalty table in
///   `_contextPenalty` (0..1 per slot).
/// * [switchPenalty] = 0.5 per regime change: flickering every slot costs
///   0.5/slot, but a switch that pays back within ~1 h of phase improvement
///   is still taken, consolidating blocks into >=1 h (post-pass >=60 min)
///   windows.
/// * [wakeInOpportunity] = 0.5 per wake action in a permitted
///   sleep-opportunity slot: equal to the switch penalty, so a single-slot
///   sleep inside an otherwise awake opportunity pays back its entry switch
///   and the optimizer actively schedules bounded sleep in the shifted
///   window instead of relying on ties. Zero where sleep is forbidden.
/// * [oversleep] = 4.0 per hour of rolling 24 h sleep above the target:
///   at an 8 h target each extra 15-min slot costs 2.0, dwarfing the 0.5
///   wake-in-opportunity saving, so the objective never prefers sleeping
///   past target even before the hard caps bind.
class SolverWeights {
  const new({
    this.phase = 1.0,
    this.amplitude = 1000.0,
    this.sleepDebt = 4.0,
    this.context = 1.0,
    this.switchPenalty = 0.5,
    this.wakeInOpportunity = 0.5,
    this.oversleep = 4.0,
  });

  final double phase;
  final double amplitude;
  final double sleepDebt;
  final double context;
  final double switchPenalty;
  final double wakeInOpportunity;
  final double oversleep;
}

/// Immutable solver input (FR-02 snapshot + UTC legs + FR-07 replan data).
///
/// [airportLocations] must contain an [AirportLocation] with a known
/// (non-null, finite) elevation for every leg origin/destination; the
/// solver throws [ArgumentError] otherwise and for any non-finite
/// coordinate/weight. Ground slots before the first departure use the
/// first origin, ground slots after the final arrival the final
/// destination, layovers the arrival airport of the previous leg, and
/// in-flight slots a linear origin→destination interpolation (only the
/// flight-window contexts depend on it, via mask validation).
///
/// Horizon: starts [preTravelDays] days before the first departure when
/// `profile.usePreTravel` is true (0 days when false), clamped forward to
/// `ceilSlot(nowUtcMs)` for a fresh generation (see
/// [effectiveHorizonStartMs]), and ends 7 days after the final arrival
/// (FR-08). `φ_target` is the phase trajectory of a clock whose CBTmin
/// falls at the same destination-local clock time as the habitual CBTmin at
/// home, reaching that shift along a linear ramp that starts at the
/// pre-travel start (or at the effective horizon when clamped) and completes
/// [_rampCompletionDaysAfterArrival] days after final arrival; the signed
/// shift is the shortest angular path (normalized to (−12 h, 12 h]).
///
/// [targetMode] selects the `φ_target` trajectory (see [SolverTargetMode]).
/// The default [SolverTargetMode.finalDestination] is the Task 4 behaviour.
/// [quickTurnaroundOverride] is consumed only by the comparator/facade
/// layer (`compareQuickTurnaround`, `solveTrip`), never by [CircadianBeamSolver]
/// itself — the beam is a primitive that solves exactly the target mode it
/// is given. All fields are plain immutable data (enums, numbers, strings,
/// lists/maps of the same), so a [SolverInput] is sendable to a background
/// isolate together with an optional plain [priorPlan] (no closures,
/// streams, or platform objects); see `solver_facade.dart`.
///
/// Replan (FR-07): with [replanFromNow] and a [priorPlan], primary blocks
/// before `nowUtcMs` are frozen (the boundary extends to the end of a
/// straddling prior block), their actions are replayed from the spin-up
/// state to reconstruct the state at the boundary, and only slots at or
/// after the boundary are re-optimized. The prior plan must cover the new
/// horizon from its start up to the freeze boundary; if the new horizon
/// predates prior coverage (e.g. an earlier-departure reroute shifting
/// the horizon start before the prior plan's first block) or the boundary
/// extends past the new horizon, `solve` throws [PriorPlanMismatchError]
/// instead of silently abandoning preservation. Without a prior plan the
/// solver falls back to a full deterministic resolve; because the beam is
/// causal the prefix is still preserved whenever inputs before
/// `nowUtcMs` are unchanged.
class SolverInput {
  new({
    required this.profile,
    required this.legs,
    required this.nowUtcMs,
    required this.replanFromNow,
    required this.airportLocations,
    this.priorPlan,
    this.weights = const SolverWeights(),
    this.preTravelDays = 3,
    this.targetMode = SolverTargetMode.finalDestination,
    this.quickTurnaroundOverride = QuickTurnaroundOverride.auto,
    this.complianceConfirmed = true,
  }) {
    _validateSolverInput(this);
  }

  final ProfileSnapshot profile;
  final List<FlightLegUtc> legs;
  final int nowUtcMs;
  final bool replanFromNow;
  final Map<String, AirportLocation> airportLocations;
  final PlanResult? priorPlan;
  final SolverWeights weights;

  /// `φ_target` trajectory for the beam (see [SolverTargetMode]).
  final SolverTargetMode targetMode;

  /// Quick-turnaround user override (FR-14), consumed by the
  /// comparator/facade layer; ignored by the beam primitive itself.
  final QuickTurnaroundOverride quickTurnaroundOverride;

  /// Whether prior-plan compliance is confirmed during open-loop replanning.
  final bool complianceConfirmed;

  /// Pre-travel shift window when `profile.usePreTravel` is true (FR-02:
  /// 0–3 days). Ignored (treated as 0) when the toggle is off.
  final int preTravelDays;
}

/// Thrown by `solve` when a replan's prior plan does not cover the new
/// horizon up to the freeze boundary (see [SolverInput] replan contract).
/// Typed so callers can distinguish "regenerate from scratch" from other
/// solver failures instead of silently losing FR-07 preservation.
class PriorPlanMismatchError extends StateError {
  new(super.message);
}

/// Thrown by [validatePlanResult] when a plan violates a hard plan invariant
/// (sleep policy/caps, horizon tiling, context uniformity, or overlay
/// legality). `solve` fails closed on a fresh solve rather than returning an
/// unsafe plan; a replan whose frozen prior prefix violates the sleep policy
/// throws [PriorPlanMismatchError] from expansion so callers can regenerate
/// fresh from now (design §5.5–5.6, §9).
class PlanInvariantError extends StateError {
  new(super.message);
}

/// Copy of [input] with a different [SolverTargetMode] (used by the
/// quick-turnaround comparator to run the Shift and Home-Anchor plans
/// from one identical snapshot; everything else — profile, legs, replan
/// data, weights — is shared unchanged).
SolverInput solverInputWithTargetMode(SolverInput input, SolverTargetMode mode) {
  return SolverInput(
    profile: input.profile,
    legs: input.legs,
    nowUtcMs: input.nowUtcMs,
    replanFromNow: input.replanFromNow,
    airportLocations: input.airportLocations,
    priorPlan: input.priorPlan,
    weights: input.weights,
    preTravelDays: input.preTravelDays,
    targetMode: mode,
    quickTurnaroundOverride: input.quickTurnaroundOverride,
    complianceConfirmed: input.complianceConfirmed,
  );
}

/// 14-day habitual spin-up (spec §2.4 step 2): advances the coupled
/// JFK + melatonin + Process S system through 14 simulated habitual days
/// (500 lux wake / dark sleep, anchored to [profile]'s sleep window in
/// [homeOffsetMin]) ending at [horizonStartMs], from the fixed seed
/// `(x: 0.5, xc: 0, n: 0, s: 0.3)` in literal 0.1 h sub-steps.
///
/// Returns the entrained state at [horizonStartMs] and the oscillator
/// phase at the most recent sleep onset of the final spin-up day
/// (`bedPhase`, used for melatonin dose sizing). This is the single
/// implementation shared by the solver and the §2.5 misalignment
/// integral (which needs the entrained home phase `φ0`), so the two can
/// never drift apart.
({EngineState state, double bedPhase}) spinUpCircadian({
  required ProfileSnapshot profile,
  required int homeOffsetMin,
  required int horizonStartMs,
}) {
  final osc = JfkOscillator(tauXh: estimateTauC(profile));
  final wakeLux = profile.clinicalScreen.lightPerception
      ? CircadianOscillator.effectiveMelanopicLux(
          ambientLux: 500,
          asleep: false,
          etaAge: estimateEtaAge(profile.ageYears),
        )
      : 0.0;
  var state = const EngineState(x: 0.5, xc: 0, n: 0, s: 0.3);
  final spinStartMs = horizonStartMs - _spinUpDays * _dayMs;
  final lastDayStartMs = horizonStartMs - _dayMs;
  var bedPhase = math.pi;
  var wasAsleep = false;
  const totalSteps = _spinUpDays * 24 * 20;
  const stepMs = 180000;
  for (var i = 0; i < totalSteps; i++) {
    final utcMs = spinStartMs + i * stepMs;
    final minute = _localMinuteOfDay(utcMs, homeOffsetMin);
    final asleep = _inSleepWindow(minute, profile);
    if (asleep && !wasAsleep && utcMs >= lastDayStartMs) {
      bedPhase = state.phaseRad;
    }
    wasAsleep = asleep;
    state = _advanceSpinStep(state, osc, asleep ? 0.0 : wakeLux, asleep);
  }
  return (state: state, bedPhase: bedPhase);
}

/// Module 1 baseline initialization: runs steady-state spin-up then rotates
/// `(x, xc)` on the limit cycle so its calibrated CBTmin angle at
/// [horizonStartMs] matches `estimateBaselinePhase(profile).cbtMin0H`.
({EngineState state, BaselinePhaseEstimate baseline}) baselineInitialState({
  required ProfileSnapshot profile,
  required int homeOffsetMin,
  required int horizonStartMs,
}) {
  final baseline = estimateBaselinePhase(profile);
  final spin = spinUpCircadian(
    profile: profile,
    homeOffsetMin: homeOffsetMin,
    horizonStartMs: horizonStartMs,
  );
  final localHour = _localMinuteOfDay(horizonStartMs, homeOffsetMin) / 60.0;
  final targetPhase = _wrapPi(math.pi - 2.0 * math.pi * (localHour - baseline.cbtMin0H) / 24.0);
  final r = spin.state.r;
  final rotated = spin.state.copyWith(
    x: r * math.cos(targetPhase),
    xc: r * math.sin(targetPhase),
    phaseSigmaH: baseline.sigmaPhi0H,
  );
  return (state: rotated, baseline: baseline);
}

EngineState _advanceSpinStep(EngineState state, JfkOscillator osc, double lux, bool asleep) {
  final drive = JfkOscillator.lightDrive(state, lux);
  final withPk = _melatonin.step(state, dtH: _stepH, lightDrive: drive);
  final next = osc.step(withPk, lux, _stepH, _melatonin.effect(withPk.melatoninH2), asleep: asleep);
  return next.copyWith(s: SleepCaffeine.advanceS(next.s, asleep, _stepH));
}

void _validateSolverInput(SolverInput input) {
  _validateProfile(input.profile);
  _validateLegs(input.legs);
  _validateWeights(input.weights);
  _validateAirports(input);
  if (input.preTravelDays < 0 || input.preTravelDays > 3) {
    throw ArgumentError.value(input.preTravelDays, 'preTravelDays', 'must be in [0, 3]');
  }
  final horizonEndMs = effectiveHorizonEndMs(input);
  if (input.nowUtcMs >= horizonEndMs) {
    throw ArgumentError.value(
      input.nowUtcMs,
      'nowUtcMs',
      'must be before the horizon end $horizonEndMs',
    );
  }
  if (effectiveHorizonStartMs(input) >= horizonEndMs) {
    throw ArgumentError.value(
      input.nowUtcMs,
      'nowUtcMs',
      'leaves no complete slot before the horizon end $horizonEndMs',
    );
  }
}

void _validateProfile(ProfileSnapshot p) {
  _validateSleepPair('sleepStartMin', 'sleepEndMin', p.sleepStartMin, p.sleepEndMin);
  _validateSleepPair(
    'workSleepStartMin',
    'workSleepEndMin',
    p.workSleepStartMin,
    p.workSleepEndMin,
  );
  _validateSleepPair(
    'freeSleepStartMin',
    'freeSleepEndMin',
    p.freeSleepStartMin,
    p.freeSleepEndMin,
  );
  sleepBudgetForWindow(sleepStartMin: p.sleepStartMin, sleepEndMin: p.sleepEndMin);
  if (!isValidSleepWindow(p.workSleepStartMin, p.workSleepEndMin)) {
    throw ArgumentError(
      'invalid work sleep window [${p.workSleepStartMin}, ${p.workSleepEndMin}): '
      'duration must be 4-12 h',
    );
  }
  if (!isValidSleepWindow(p.freeSleepStartMin, p.freeSleepEndMin)) {
    throw ArgumentError(
      'invalid free sleep window [${p.freeSleepStartMin}, ${p.freeSleepEndMin}): '
      'duration must be 4-12 h',
    );
  }
  if (p.meqScore != null && (p.meqScore! < 16 || p.meqScore! > 86)) {
    throw ArgumentError.value(p.meqScore, 'meqScore', 'must be in [16, 86]');
  }
  if (p.ageYears < 18 || p.ageYears > 100) {
    throw ArgumentError.value(p.ageYears, 'ageYears', 'must be in [18, 100]');
  }
  if (!p.bodyWeightKg.isFinite || p.bodyWeightKg <= 0) {
    throw ArgumentError.value(p.bodyWeightKg, 'bodyWeightKg', 'must be finite and positive');
  }
  if (!p.habitualCaffeineMg.isFinite || p.habitualCaffeineMg < 0) {
    throw ArgumentError.value(
      p.habitualCaffeineMg,
      'habitualCaffeineMg',
      'must be finite and >= 0',
    );
  }
}

void _validateSleepPair(String startName, String endName, int startMin, int endMin) {
  if (startMin < 0 || startMin > 1439) {
    throw ArgumentError.value(startMin, startName, 'must be in [0, 1439]');
  }
  if (endMin < 0 || endMin > 1439) {
    throw ArgumentError.value(endMin, endName, 'must be in [0, 1439]');
  }
  if (startMin == endMin) {
    throw ArgumentError('$startName must differ from $endName (zero-length sleep)');
  }
}

void _validateLegs(List<FlightLegUtc> legs) {
  if (legs.isEmpty) {
    throw ArgumentError.value(legs, 'legs', 'at least one flight leg is required');
  }
  var previousArrMs = -1;
  for (final leg in legs) {
    if (leg.arrUtcMs <= leg.depUtcMs) {
      throw ArgumentError('leg ${leg.originIata}->${leg.destIata} arrives before it departs');
    }
    if (leg.depUtcMs < previousArrMs) {
      throw ArgumentError('legs must be sorted and non-overlapping');
    }
    if (leg.depTzOffsetMin < -720 || leg.depTzOffsetMin > 840) {
      throw ArgumentError.value(leg.depTzOffsetMin, 'depTzOffsetMin', 'outside [-720, 840]');
    }
    if (leg.arrTzOffsetMin < -720 || leg.arrTzOffsetMin > 840) {
      throw ArgumentError.value(leg.arrTzOffsetMin, 'arrTzOffsetMin', 'outside [-720, 840]');
    }
    previousArrMs = leg.arrUtcMs;
  }
}

void _validateWeights(SolverWeights w) {
  final values = <String, double>{
    'phase': w.phase,
    'amplitude': w.amplitude,
    'sleepDebt': w.sleepDebt,
    'context': w.context,
    'switchPenalty': w.switchPenalty,
    'wakeInOpportunity': w.wakeInOpportunity,
    'oversleep': w.oversleep,
  };
  for (final entry in values.entries) {
    if (!entry.value.isFinite || entry.value < 0) {
      throw ArgumentError.value(entry.value, entry.key, 'weights must be finite and >= 0');
    }
  }
  if (w.phase <= 0) {
    throw ArgumentError.value(w.phase, 'phase', 'phase weight must be > 0');
  }
}

void _validateAirports(SolverInput input) {
  for (final leg in input.legs) {
    for (final iata in [leg.originIata, leg.destIata]) {
      final loc = input.airportLocations[iata];
      if (loc == null) {
        throw ArgumentError.value(iata, 'airportLocations', 'missing location for airport');
      }
      _validateLocation(iata, loc);
    }
  }
}

void _validateLocation(String iata, AirportLocation loc) {
  if (!loc.lat.isFinite || loc.lat < -90 || loc.lat > 90) {
    throw ArgumentError.value(loc.lat, 'lat', 'airport $iata lat must be finite in [-90, 90]');
  }
  if (!loc.lon.isFinite || loc.lon < -180 || loc.lon > 180) {
    throw ArgumentError.value(loc.lon, 'lon', 'airport $iata lon must be finite in [-180, 180]');
  }
  final elevation = loc.elevationM;
  if (elevation == null || !elevation.isFinite) {
    throw ArgumentError.value(
      elevation,
      'elevationM',
      'airport $iata elevation must be known (finite); refusing to default to 0',
    );
  }
}

class _Slot {
  const new({
    required this.startMs,
    required this.env,
    required this.seekLux,
    required this.avoidLux,
    required this.avoidFloorLux,
    required this.neutralLux,
    required this.targetPhaseStart,
    required this.targetPhaseEnd,
    required this.doseMg,
    required this.inSleepOpportunity,
    required this.sleepAllowed,
    this.anchorBusinessWake = false,
    this.photicEnabled = true,
    this.allowPhaseAdvanceLight = true,
    this.melatoninClinicallyAllowed = true,
  });

  final int startMs;
  final ContextEnv env;
  final double seekLux;
  final double avoidLux;
  final double avoidFloorLux;
  final double neutralLux;
  final double targetPhaseStart;
  final double targetPhaseEnd;

  /// Melatonin dose simulated if this slot takes the dose branch: 3 mg when
  /// the target bedtime is <=2 h away (FR-12 cap headroom), else 0.5 mg.
  final double doseMg;

  /// True when the slot midpoint lies inside the shifted target sleep
  /// opportunity (design §5.2, deterministic midpoint membership).
  final bool inSleepOpportunity;

  /// Whether core SLEEP is permitted by slot policy: inside the target sleep
  /// opportunity or in flight, excluding sleep-forbidden contexts.
  final bool sleepAllowed;

  /// True only in home-anchor mode for slots at the destination during
  /// 09:00–18:00 destination-local time (§2.5, design §5.7): SLEEP/NAP are
  /// hard-excluded in the beam (even inside sleep opportunity), rejected by
  /// [validatePlanResult], and blocked in the post-pass as defense in depth.
  final bool anchorBusinessWake;
  final bool photicEnabled;
  final bool allowPhaseAdvanceLight;
  final bool melatoninClinicallyAllowed;
}

class _TargetSpec {
  const new({
    required this.phi0,
    required this.horizonStartMs,
    required this.shiftStartMs,
    required this.departureMs,
    required this.rampEndMs,
    required this.deltaPhi,
    required this.bedPhase,
    required this.mode,
    required this.turnaround,
  });

  final double phi0;
  final int horizonStartMs;
  final int shiftStartMs;
  final int departureMs;

  /// Ramp completion for the finalDestination mode, and the return-ramp
  /// completion (back home) for the shiftExcursion mode: final arrival + 2 d.
  final int rampEndMs;

  /// Strategy delta: the signed shift the shipped strategy reports
  /// (final-destination delta, or turnaround destination delta). For the
  /// homeAnchor mode this is informational only — the target stays home
  /// and the comparator relabels the winning candidate plan.
  final double deltaPhi;
  final double bedPhase;
  final SolverTargetMode mode;
  final TurnaroundShape? turnaround;

  /// Excursion up-ramp completion: destination arrival + 2 d (same
  /// convention as the finalDestination ramp end).
  int get excursionRampUpEndMs =>
      turnaround!.outboundArrivalMs + _rampCompletionDaysAfterArrival * _dayMs;
}

class _FrozenPrefix {
  const new({
    required this.actions,
    required this.doses,
    required this.count,
    required this.boundaryMs,
  });

  final List<ActionType> actions;
  final List<double> doses;
  final int count;
  final int boundaryMs;
}

class _BeamNode {
  const new({
    required this.state,
    required this.cost,
    required this.parent,
    required this.action,
    required this.doseMg,
    required this.lastDoseMs,
    required this.seq,
    required this.sleepRunSlots,
    required this.rollingSleepSlots,
    required this.recentSleepMask,
    this.recentSleepMaskHi = 0,
  });

  final EngineState state;
  final double cost;
  final _BeamNode? parent;
  final ActionType action;
  final double doseMg;
  final int? lastDoseMs;
  final int seq;

  /// Current consecutive core-SLEEP slot run ending at this slot (design §5.3).
  final int sleepRunSlots;

  /// Number of SLEEP slots in the trailing 96-slot (24 h) history.
  final int rollingSleepSlots;

  /// Low 48 bits of trailing SLEEP slots (bits 0..47); bit 0 is newest.
  final int recentSleepMask;

  /// High 48 bits of trailing SLEEP slots (bits 48..95).
  final int recentSleepMaskHi;
}

/// Context-constrained receding-horizon beam search (spec §2.4:
/// 15-minute decision steps, beam width 32).
///
/// Each slot branches over feasible photic regimes from the context mask
/// ({SEEK_LIGHT, AVOID_LIGHT, SLEEP, NEUTRAL}, SLEEP excluded where the
/// mask forbids it) times an optional melatonin dose branch (0.5/3 mg,
/// only when [PostPass]-independent eligibility says the model's own PRC
/// is productive — see `_melatoninEligible`). Physics advances in
/// 0.05 h sub-steps (5 per slot): melatonin PK first, then the JFK RK4 step
/// driven by post-dose `M`, then Process S. Caffeine is not simulated in
/// the beam (caffeineMgL stays 0); FR-13 markers are layered by the
/// post-pass with their own PK check.
///
/// Beam pruning keeps the cheapest candidate per quantized state bucket
/// (phase/radius/S/action/dose) up to width 32, preserving phase diversity
/// instead of 32 near-identical states (documented pruning for NFR-02).
class CircadianBeamSolver {
  const new();

  /// Beam width W (spec §2.4).
  static const int beamWidth = 32;

  /// Solves [input] into a complete plan (FR-08 horizon, FR-09 primaries,
  /// FR-10 sleep guidance, FR-11..13 post-pass overlays).
  PlanResult solve(SolverInput input) {
    _validateSolverInput(input);
    final specs = _Prepared.from(input);
    final path = _runBeam(input, specs);
    final plan = _assemble(input, specs, path);
    _validatePlanResultForMode(plan, input, input.targetMode);
    return plan;
  }

  PlanResult _assemble(SolverInput input, _Prepared specs, _BeamPath path) {
    final actions = _postActions(input, specs, path);
    final primary = _primaryBlocks(actions, specs);
    final overlays = _overlays(input, specs, path, actions);
    final blocks = <ActionBlock>[...primary, ...overlays]..sort(_compareBlocks);
    final gates = evaluateClinicalGates(input.profile);
    return PlanResult(
      blocks: blocks,
      checkpoints: _checkpoints(specs, path),
      strategy: _strategyFor(specs.target.deltaPhi),
      clinicalWarnings: gates.warnings,
      requestedHorizonStartUtcMs: requestedHorizonStartMs(input),
    );
  }

  int _compareBlocks(ActionBlock a, ActionBlock b) {
    final byStart = a.startUtcMs.compareTo(b.startUtcMs);
    if (byStart != 0) {
      return byStart;
    }
    final byPriority = a.priority.compareTo(b.priority);
    return byPriority != 0 ? byPriority : a.type.index.compareTo(b.type.index);
  }

  List<ActionType> _postActions(SolverInput input, _Prepared specs, _BeamPath path) {
    final contexts = [for (final s in specs.slots) s.env];
    // The beam hard-excludes SLEEP in anchor business-hours slots; block them
    // in the post-pass too so smoothing/NAP insertion cannot reintroduce sleep.
    final sleepBlockedSlots = <int>{
      for (var i = 0; i < specs.slots.length; i++)
        if (specs.slots[i].anchorBusinessWake) i,
    };
    final sleepAllowed = [for (final s in specs.slots) s.sleepAllowed];
    final inSleepOpportunity = [for (final s in specs.slots) s.inSleepOpportunity];
    final smoothed = PostPass.smoothPrimary(
      actions: path.actions,
      contexts: contexts,
      sleepAllowed: sleepAllowed,
      inSleepOpportunity: inSleepOpportunity,
      sleepBudget: specs.budget,
      lockedPrefixSlots: specs.frozen.count,
      sleepBlockedSlots: sleepBlockedSlots,
    );
    final actions = input.profile.useNaps
        ? PostPass.insertNaps(
            actions: smoothed,
            contexts: contexts,
            slotStartsMs: specs.slotStarts,
            sleepPressureAtSlotStart: path.sAtSlotStart,
            sleepAllowed: sleepAllowed,
            inSleepOpportunity: inSleepOpportunity,
            sleepBudget: specs.budget,
            lockedPrefixSlots: specs.frozen.count,
            sleepBlockedSlots: sleepBlockedSlots,
          )
        : smoothed;
    final guarded = _guardBipolarSeekLight(specs, path, actions);
    if (guarded.changed) {
      return PostPass.smoothPrimary(
        actions: guarded.actions,
        contexts: contexts,
        sleepAllowed: sleepAllowed,
        inSleepOpportunity: inSleepOpportunity,
        sleepBudget: specs.budget,
        lockedPrefixSlots: specs.frozen.count,
        sleepBlockedSlots: sleepBlockedSlots,
        protectedSlots: guarded.protectedSlots,
      );
    }
    return guarded.actions;
  }

  ({List<ActionType> actions, bool changed, Set<int> protectedSlots}) _guardBipolarSeekLight(
    _Prepared specs,
    _BeamPath path,
    List<ActionType> actions,
  ) {
    if (specs.slots.every((slot) => slot.allowPhaseAdvanceLight)) {
      return (actions: actions, changed: false, protectedSlots: const {});
    }
    final result = List<ActionType>.of(actions);
    final protectedSlots = <int>{};
    var changed = false;
    for (var i = specs.frozen.count; i < result.length; i++) {
      if (result[i] == ActionType.nap) {
        protectedSlots.add(i);
        continue;
      }
      if (result[i] != ActionType.seekLight) continue;
      final startState = i == 0 ? specs.initialState : path.statesAfter[i - 1];
      if (_stateInAdvanceZone(startState) || _stateInAdvanceZone(path.statesAfter[i])) {
        result[i] = ActionType.avoidLight;
        protectedSlots.add(i);
        changed = true;
      }
    }
    return (actions: result, changed: changed, protectedSlots: protectedSlots);
  }

  List<ActionBlock> _overlays(
    SolverInput input,
    _Prepared specs,
    _BeamPath path,
    List<ActionType> finalActions,
  ) {
    final blocks = <ActionBlock>[];
    final boundary = specs.frozen.count > 0 ? specs.frozen.boundaryMs : specs.horizonStartMs;
    if (specs.frozen.count > 0) {
      blocks.addAll(_priorOverlays(input, specs, boundary));
    }
    if (input.profile.useMelatonin && evaluateClinicalGates(input.profile).effectiveUseMelatonin) {
      blocks.addAll(
        _melatoninOverlays(specs, path, finalActions).where((b) => b.startUtcMs >= boundary),
      );
    }
    if (input.profile.useCaffeine) {
      blocks.addAll(
        _caffeineOverlays(input, specs, path, finalActions).where((b) => b.startUtcMs >= boundary),
      );
    }
    return blocks;
  }

  /// Prior overlay markers carried through a replan's frozen prefix.
  ///
  /// Markers are clipped to `[horizonStart, boundary)` (intervals that span
  /// either edge are trimmed), so a horizon-start shift from an earlier
  /// departure or a new freeze boundary cannot leak stale placements into
  /// the new plan. Retained markers whose context no longer matches the new
  /// timeline route through [PriorPlanMismatchError]; an interval whose
  /// clipped start moves re-labels its context to the new start slot.
  List<ActionBlock> _priorOverlays(SolverInput input, _Prepared specs, int boundaryMs) {
    final horizonStartMs = specs.horizonStartMs;
    final horizonEndMs = specs.slotStarts.last + _slotMs;
    final overlays = <ActionBlock>[];
    final gates = evaluateClinicalGates(input.profile);
    for (final block in input.priorPlan!.blocks.where((b) => b.priority == 2)) {
      final clipped = _clipPriorOverlay(block, horizonStartMs, boundaryMs, horizonEndMs);
      if (clipped == null) {
        continue;
      }
      _ensurePriorOverlayLegal(input, gates, specs.target, block);
      overlays.add(_resolvePriorOverlayContext(input, block, clipped));
    }
    if (input.profile.useCaffeine &&
        caffeineRollingCapExceeded(
          blocks: input.priorPlan!.blocks,
          boundaryMs: boundaryMs,
          capMg: gates.dailyCaffeineCapMg,
          fallbackDoseMg: SleepCaffeine.recommendedDoseMg(input.profile.bodyWeightKg),
        )) {
      throw PriorPlanMismatchError(
        'prior frozen CAFFEINE_OK prefix exceeds the current '
        '${gates.dailyCaffeineCapMg} mg rolling 24h cap; regenerate the plan from scratch',
      );
    }
    return overlays;
  }

  void _ensurePriorOverlayLegal(
    SolverInput input,
    ClinicalGateResult gates,
    _TargetSpec target,
    ActionBlock block,
  ) {
    if (block.type == ActionType.melatonin) {
      _ensurePriorMelatoninLegal(input, gates, target, block);
    }
    if ((block.type == ActionType.caffeineOk || block.type == ActionType.caffeineCutoff) &&
        !input.profile.useCaffeine) {
      throw PriorPlanMismatchError(
        'prior frozen ${block.type.dbValue} at ${block.startUtcMs} conflicts with '
        'useCaffeine=false; regenerate the plan from scratch',
      );
    }
    if (block.type == ActionType.nap && !input.profile.useNaps) {
      throw PriorPlanMismatchError(
        'prior frozen NAP at ${block.startUtcMs} conflicts with useNaps=false; '
        'regenerate the plan from scratch',
      );
    }
    if (block.type == ActionType.seekLight) {
      _ensurePriorSeekLightLegal(gates, block);
    }
  }

  void _ensurePriorMelatoninLegal(
    SolverInput input,
    ClinicalGateResult gates,
    _TargetSpec target,
    ActionBlock block,
  ) {
    if (!gates.effectiveUseMelatonin || !input.profile.useMelatonin) {
      throw PriorPlanMismatchError(
        'prior frozen MELATONIN at ${block.startUtcMs} conflicts with current melatonin '
        'safety gates; regenerate the plan from scratch',
      );
    }
    final mode = block.melatoninMode;
    if (mode == null) {
      throw PriorPlanMismatchError(
        'prior frozen MELATONIN at ${block.startUtcMs} is missing its dosing mode; '
        'regenerate the plan from scratch',
      );
    }
    if (target.mode == SolverTargetMode.homeAnchor || target.deltaPhi.abs() < 1e-9) {
      return;
    }
    final expectSoporific = target.deltaPhi > 0;
    if (expectSoporific && mode != MelatoninMode.soporific) {
      throw PriorPlanMismatchError(
        'prior frozen MELATONIN at ${block.startUtcMs} is not soporific for the current '
        'westward direction; regenerate the plan from scratch',
      );
    }
    if (!expectSoporific && mode == MelatoninMode.soporific) {
      throw PriorPlanMismatchError(
        'prior frozen SOPORIFIC MELATONIN at ${block.startUtcMs} conflicts with the '
        'current eastward direction; regenerate the plan from scratch',
      );
    }
  }

  void _ensurePriorSeekLightLegal(ClinicalGateResult gates, ActionBlock block) {
    if (!gates.photicEntrainmentEnabled) {
      throw PriorPlanMismatchError(
        'prior frozen SEEK_LIGHT at ${block.startUtcMs} conflicts with '
        'lightPerception=false; regenerate the plan from scratch',
      );
    }
    if (!gates.allowPhaseAdvanceLight) {
      throw PriorPlanMismatchError(
        'prior frozen SEEK_LIGHT at ${block.startUtcMs} conflicts with bipolar '
        'phase-advance restriction; regenerate the plan from scratch',
      );
    }
    if (block.targetLuxMax != null && block.targetLuxMax! > gates.maxPrescribedLux) {
      throw PriorPlanMismatchError(
        'prior frozen SEEK_LIGHT lux ${block.targetLuxMax} exceeds clinical cap '
        '${gates.maxPrescribedLux}; regenerate the plan from scratch',
      );
    }
  }

  ActionBlock _resolvePriorOverlayContext(
    SolverInput input,
    ActionBlock block,
    ActionBlock clipped,
  ) {
    final expectedEnv = _expectedSlotEnv(input, clipped.startUtcMs);
    if (!clipped.isPointInTime) {
      for (var t = clipped.startUtcMs + _slotMs; t < clipped.endUtcMs; t += _slotMs) {
        if (_expectedSlotEnv(input, t) != expectedEnv) {
          throw PriorPlanMismatchError(
            'prior interval overlay ${block.type.dbValue} at ${block.startUtcMs} spans '
            'multiple contexts; regenerate the plan from scratch',
          );
        }
      }
    }
    if (clipped.contextEnv == expectedEnv) {
      return clipped;
    }
    if (clipped.startUtcMs == block.startUtcMs) {
      throw PriorPlanMismatchError(
        'prior plan overlay ${block.type.dbValue} at ${block.startUtcMs} context '
        '${block.contextEnv.dbValue} mismatches new timeline ${expectedEnv.dbValue}; '
        'regenerate the plan from scratch',
      );
    }
    return _copyOverlay(clipped, contextEnv: expectedEnv);
  }

  static ActionBlock? _clipPriorOverlay(
    ActionBlock block,
    int horizonStartMs,
    int boundaryMs,
    int horizonEndMs,
  ) {
    final maxEndMs = math.min(boundaryMs, horizonEndMs);
    if (block.isPointInTime) {
      return block.startUtcMs >= horizonStartMs && block.startUtcMs < maxEndMs ? block : null;
    }
    final startMs = math.max(block.startUtcMs, horizonStartMs);
    final endMs = math.min(block.endUtcMs, maxEndMs);
    if (startMs >= endMs) {
      return null;
    }
    if (startMs == block.startUtcMs && endMs == block.endUtcMs) {
      return block;
    }
    return _copyOverlay(block, startUtcMs: startMs, endUtcMs: endMs);
  }

  static ActionBlock _copyOverlay(
    ActionBlock block, {
    int? startUtcMs,
    int? endUtcMs,
    ContextEnv? contextEnv,
  }) {
    return ActionBlock(
      startUtcMs: startUtcMs ?? block.startUtcMs,
      endUtcMs: endUtcMs ?? block.endUtcMs,
      type: block.type,
      contextEnv: contextEnv ?? block.contextEnv,
      guidanceCode: block.guidanceCode,
      priority: block.priority,
      targetLuxMin: block.targetLuxMin,
      targetLuxMax: block.targetLuxMax,
      doseMgMin: block.doseMgMin,
      doseMgMax: block.doseMgMax,
      eyewearMode: block.eyewearMode,
      melatoninMode: block.melatoninMode,
      napTier: block.napTier,
    );
  }

  List<ActionBlock> _melatoninOverlays(
    _Prepared specs,
    _BeamPath path,
    List<ActionType> finalActions,
  ) {
    final doses = <MelatoninDosePlacement>[
      for (var i = 0; i < path.doses.length; i++)
        if (path.doses[i] > 0) MelatoninDosePlacement(slotIndex: i, doseMg: path.doses[i]),
    ];
    return PostPass.melatoninBlocks(
      doses: doses,
      actions: finalActions,
      contexts: specs.contexts,
      slotStartsMs: specs.slotStarts,
      isAdvance: specs.target.deltaPhi <= 0,
    );
  }

  List<ActionBlock> _caffeineOverlays(
    SolverInput input,
    _Prepared specs,
    _BeamPath path,
    List<ActionType> finalActions,
  ) {
    final gates = evaluateClinicalGates(input.profile);
    return PostPass.caffeineBlocks(
      actions: finalActions,
      contexts: specs.contexts,
      slotStartsMs: specs.slotStarts,
      sleepPressureAtSlotStart: path.sAtSlotStart,
      metabolism: input.profile.caffeineMetabolism,
      bodyWeightKg: input.profile.bodyWeightKg,
      dailyCaffeineCapMg: gates.dailyCaffeineCapMg,
      pregnantOrNursing: input.profile.clinicalScreen.pregnantOrNursing,
    );
  }

  List<ActionBlock> _primaryBlocks(List<ActionType> actions, _Prepared specs) {
    final blocks = <ActionBlock>[];
    var i = 0;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length &&
          actions[j] == actions[i] &&
          specs.contexts[j] == specs.contexts[i] &&
          j != specs.frozen.count) {
        j++;
      }
      blocks.add(_primaryBlock(actions[i], i, j, specs, actions));
      i = j;
    }
    return blocks;
  }

  ActionBlock _primaryBlock(
    ActionType action,
    int startSlot,
    int endSlotExclusive,
    _Prepared specs,
    List<ActionType> actions,
  ) {
    var luxMin = 1 << 30;
    var luxMax = 0;
    for (var i = startSlot; i < endSlotExclusive; i++) {
      final (lo, hi) = _luxTarget(action, specs.slots[i]);
      luxMin = math.min(luxMin, lo);
      luxMax = math.max(luxMax, hi);
    }
    final env = specs.slots[startSlot].env;
    return ActionBlock(
      startUtcMs: specs.slots[startSlot].startMs,
      endUtcMs: specs.slots[endSlotExclusive - 1].startMs + _slotMs,
      type: action,
      contextEnv: env,
      guidanceCode: _guidanceFor(action),
      targetLuxMin: luxMin,
      targetLuxMax: luxMax,
      eyewearMode: _eyewearFor(action, env),
      napTier: action == ActionType.nap
          ? (_napRunLength(actions, startSlot) >= PostPass.recoveryNapSlots
                ? NapTier.recovery75Min
                : NapTier.power15Min)
          : null,
    );
  }

  int _napRunLength(List<ActionType> actions, int index) {
    var start = index;
    while (start > 0 && actions[start - 1] == ActionType.nap) {
      start--;
    }
    var end = index + 1;
    while (end < actions.length && actions[end] == ActionType.nap) {
      end++;
    }
    return end - start;
  }

  EyewearMode _eyewearFor(ActionType act, ContextEnv env) {
    if (act == ActionType.sleep) {
      return env == ContextEnv.inFlight ? EyewearMode.blackoutMask : EyewearMode.none;
    }
    if (act == ActionType.avoidLight) {
      return EyewearMode.amberIndoor530nm;
    }
    return EyewearMode.none;
  }

  (int, int) _luxTarget(ActionType action, _Slot slot) {
    final (lo, hi) = switch (action) {
      ActionType.seekLight => ((slot.seekLux * 0.8).round(), slot.seekLux.round()),
      ActionType.avoidLight => (slot.avoidFloorLux.round(), slot.avoidLux.round()),
      ActionType.neutral => (slot.neutralLux.round(), slot.neutralLux.round()),
      _ => (0, 0),
    };
    return (math.min(lo, hi), hi);
  }

  String _guidanceFor(ActionType action) {
    return switch (action) {
      ActionType.seekLight => 'seek_light',
      ActionType.avoidLight => 'avoid_light',
      ActionType.neutral => 'neutral',
      ActionType.sleep => sleepDarkFallbackGuidance,
      ActionType.nap => napGuidance,
      ActionType.melatonin => melatoninGuidance,
      ActionType.caffeineOk => caffeineOkGuidance,
      ActionType.caffeineCutoff => caffeineCutoffGuidance,
      ActionType.peakFatigue => 'peak_fatigue',
    };
  }

  List<StateCheckpoint> _checkpoints(_Prepared specs, _BeamPath path) {
    final fresh = <StateCheckpoint>[];
    for (var i = 0; i < path.statesAfter.length; i++) {
      if ((i + 1) % 4 != 0 && i != path.statesAfter.length - 1) {
        continue;
      }
      final ts = specs.slots[i].startMs + _slotMs;
      fresh.add(
        StateCheckpoint(
          timestampUtcMs: ts,
          state: path.statesAfter[i],
          predictedCbtminMs: _predictedCbtminMs(ts, path.statesAfter[i]),
        ),
      );
    }
    if (specs.frozen.count == 0) {
      return fresh;
    }
    final prior = specs.input.priorPlan!.checkpoints.where(
      (c) => c.timestampUtcMs <= specs.frozen.boundaryMs,
    );
    final future = fresh.where((c) => c.timestampUtcMs > specs.frozen.boundaryMs);
    return [...prior, ...future];
  }

  int _predictedCbtminMs(int tsMs, EngineState state) {
    final hours = _hoursUntilPhase(state.phaseRad, math.pi);
    return tsMs + (hours * _hourMs).round();
  }

  Strategy _strategyFor(double deltaPhi) {
    return deltaPhi > 0 ? Strategy.shiftDelay : Strategy.shiftAdvance;
  }

  _BeamPath _runBeam(SolverInput input, _Prepared specs) {
    final osc = JfkOscillator(tauXh: estimateTauC(input.profile));
    var beam = <_BeamNode>[
      _BeamNode(
        state: specs.initialState,
        cost: 0,
        parent: null,
        action: specs.initialPrevAction,
        doseMg: 0,
        lastDoseMs: null,
        seq: 0,
        sleepRunSlots: 0,
        rollingSleepSlots: 0,
        recentSleepMask: 0,
      ),
    ];
    var seq = 1;
    for (var i = 0; i < specs.slots.length; i++) {
      seq = _advanceSlotIntoBeam(input, specs, osc, i, beam, seq);
      beam = specs.lastBeam;
    }
    return _BeamPath.from(beam.first, specs.initialState);
  }

  /// Advances [beam] through one slot; returns the next seq counter.
  /// The resulting beam is stored on [specs] to keep this helper's returns
  /// small (single-threaded, deterministic).
  int _advanceSlotIntoBeam(
    SolverInput input,
    _Prepared specs,
    JfkOscillator osc,
    int slotIndex,
    List<_BeamNode> beam,
    int seq,
  ) {
    final slot = specs.slots[slotIndex];
    if (slotIndex < specs.frozen.count) {
      final node = _expand(
        input,
        specs,
        osc,
        beam.single,
        slot,
        specs.frozen.actions[slotIndex],
        specs.frozen.doses[slotIndex],
        seq,
        frozen: true,
      );
      if (node == null) {
        throw StateError('frozen replay produced a non-finite state at slot $slotIndex');
      }
      specs.lastBeam = [node];
      return seq + 1;
    }
    final candidates = <_BeamNode>[];
    var nextSeq = seq;
    for (final parent in beam) {
      nextSeq = _expandParent(input, specs, osc, parent, slot, candidates, nextSeq);
    }
    if (candidates.isEmpty) {
      throw StateError('beam emptied at slot $slotIndex (all candidates non-finite)');
    }
    specs.lastBeam = _prune(candidates, specs.budget);
    return nextSeq;
  }

  int _expandParent(
    SolverInput input,
    _Prepared specs,
    JfkOscillator osc,
    _BeamNode parent,
    _Slot slot,
    List<_BeamNode> candidates,
    int seq,
  ) {
    var nextSeq = seq;
    for (final action in _allowedActions(parent, slot)) {
      for (final dose in _doseOptions(input, specs.target.deltaPhi, parent, slot, action)) {
        final node = _expand(input, specs, osc, parent, slot, action, dose, nextSeq);
        if (node != null) {
          candidates.add(node);
        }
        nextSeq++;
      }
    }
    return nextSeq;
  }

  _BeamNode? _expand(
    SolverInput input,
    _Prepared specs,
    JfkOscillator osc,
    _BeamNode parent,
    _Slot slot,
    ActionType action,
    double doseMg,
    int seq, {
    bool frozen = false,
  }) {
    final sleepState = _nextSleepState(parent, action, slot, specs.budget, frozen);
    if (sleepState == null) {
      return null;
    }
    final asleep = _isSleepingAction(action);
    final next = _advanceBeamPhysics(input, parent, osc, slot, action, doseMg, asleep);
    if (!_isFiniteState(next) || next.r < 0.45) {
      return null;
    }
    if (action == ActionType.seekLight &&
        !slot.allowPhaseAdvanceLight &&
        (_stateInAdvanceZone(parent.state) || _stateInAdvanceZone(next))) {
      return null;
    }
    final extra = frozen
        ? 0.0
        : _slotCost(input.weights, parent, next, action, slot, specs.budget, sleepState.rolling);
    return _BeamNode(
      state: next,
      cost: parent.cost + extra,
      parent: parent,
      action: action,
      doseMg: doseMg,
      lastDoseMs: doseMg > 0 ? slot.startMs : parent.lastDoseMs,
      seq: seq,
      sleepRunSlots: sleepState.run,
      rollingSleepSlots: sleepState.rolling,
      recentSleepMask: sleepState.mask,
      recentSleepMaskHi: sleepState.maskHi,
    );
  }

  ({int run, int rolling, int mask, int maskHi})? _nextSleepState(
    _BeamNode parent,
    ActionType action,
    _Slot slot,
    SleepBudget budget,
    bool frozen,
  ) {
    final isSleep = action == ActionType.sleep;
    final asleep = isSleep || action == ActionType.nap;
    final sleepBit = asleep ? 1 : 0;
    final exiting = (parent.recentSleepMaskHi >> 47) & 1;
    final carry = (parent.recentSleepMask >> 47) & 1;
    final maskHi = ((parent.recentSleepMaskHi << 1) | carry) & _mask48;
    final mask = ((parent.recentSleepMask << 1) | sleepBit) & _mask48;
    final rolling = parent.rollingSleepSlots + sleepBit - exiting;
    final run = isSleep ? parent.sleepRunSlots + 1 : 0;
    final violation = asleep
        ? _sleepPolicyViolation(
            action: action,
            slot: slot,
            nextRunSlots: run,
            nextRollingSlots: rolling,
            budget: budget,
          )
        : null;
    if (violation == null) {
      return (run: run, rolling: rolling, mask: mask, maskHi: maskHi);
    }
    if (frozen) {
      throw PriorPlanMismatchError(
        'prior plan frozen prefix action ${action.dbValue} at slot ${slot.startMs} '
        'violates the hard sleep policy ($violation); regenerate the plan from scratch',
      );
    }
    return null;
  }

  EngineState _advanceBeamPhysics(
    SolverInput input,
    _BeamNode parent,
    JfkOscillator osc,
    _Slot slot,
    ActionType action,
    double doseMg,
    bool asleep,
  ) {
    final effectiveLux = CircadianOscillator.effectiveMelanopicLux(
      ambientLux: _luxFor(action, slot),
      asleep: asleep,
      etaAge: estimateEtaAge(input.profile.ageYears),
      etaLens: action == ActionType.avoidLight ? 0.12 : 1.0,
      kappaSpec: _kappaForEnv(slot.env),
    );
    final justWokeLong = !asleep && parent.action == ActionType.sleep && parent.sleepRunSlots >= 2;
    return _advanceSlot(
      parent.state,
      osc,
      effectiveLux,
      asleep,
      doseMg,
      justWokeLong: justWokeLong,
    );
  }

  double _kappaForEnv(ContextEnv env) =>
      (env == ContextEnv.groundDay || env == ContextEnv.airportTransit) ? 0.95 : 0.45;

  List<ActionType> _allowedActions(_BeamNode parent, _Slot slot) {
    final inAdvanceZone = _stateInAdvanceZone(parent.state);
    final seekAllowed = slot.photicEnabled && (slot.allowPhaseAdvanceLight || !inAdvanceZone);
    if (!slot.sleepAllowed || slot.anchorBusinessWake) {
      return seekAllowed
          ? const [ActionType.seekLight, ActionType.avoidLight, ActionType.neutral]
          : const [ActionType.avoidLight, ActionType.neutral];
    }
    return seekAllowed
        ? const [ActionType.seekLight, ActionType.avoidLight, ActionType.sleep, ActionType.neutral]
        : const [ActionType.avoidLight, ActionType.sleep, ActionType.neutral];
  }

  List<double> _doseOptions(
    SolverInput input,
    double targetDeltaPhi,
    _BeamNode parent,
    _Slot slot,
    ActionType action,
  ) {
    if (!slot.melatoninClinicallyAllowed) {
      return const [0.0];
    }
    if (action == ActionType.sleep || action == ActionType.nap) {
      return const [0.0];
    }
    if (!_melatoninEligible(parent, slot, targetDeltaPhi)) {
      return const [0.0];
    }
    return [0.0, slot.doseMg];
  }

  /// Model-PRC eligibility (Task 2 calibration note: the model's own PRC,
  /// not published clock windows). A dose is productive only when the
  /// candidate phase is >1 h from target and the dose phase sits in the
  /// productive zone **for the needed direction**, where zones are hours
  /// until CBTmin (Δ, phase decreasing to π) measured by single-dose
  /// scans of this model: advance peak Δ≈14.4 h (−0.40 h shift at 3 mg),
  /// advance zone Δ∈[10.5, 17.5]; delay peak Δ≈2.3 h (+0.41 h), delay zone
  /// Δ∈[21.5, 24)∪[0, 6]. Signed error >0 means the phase must advance.
  bool _melatoninEligible(_BeamNode node, _Slot slot, double targetDeltaPhi) {
    if (ContextMask.melatoninForbidden(slot.env)) {
      return false;
    }
    final last = node.lastDoseMs;
    if (last != null && slot.startMs - last < _melatoninMinIntervalMs) {
      return false;
    }
    final signedError = _wrapPi(node.state.phaseRad - slot.targetPhaseStart);
    if (signedError.abs() < 2 * math.pi / 24) {
      return false;
    }
    final deltaH = _hoursUntilPhase(node.state.phaseRad, math.pi);
    if (signedError > 0) {
      // Advance: chronobiotic 0.5 mg is timed at DLMO-3.5 h, i.e. 10.5 h
      // before CBTmin (validator tolerance ±1 h). Near-bedtime combined dosing
      // is emitted only by the hierarchical production solver with exact core
      // timing; PostPass skips the 0-30 min pre-core gap.
      return deltaH >= 10.0 && deltaH <= 11.0;
    }
    // An eastward/advance plan must not fall through to the delay branch when
    // the free-running phase has crossed the target; PostPass would relabel
    // that dose as chronobiotic outside the DLMO-3.5 h window.
    if (targetDeltaPhi <= 0) return false;
    // Delay/westward: soporific-only shortly before target bedtime; no morning
    // or pre-wake phase-delay dosing.
    return slot.doseMg >= 3.0;
  }

  List<_BeamNode> _prune(List<_BeamNode> candidates, SleepBudget budget) {
    final sorted = List<_BeamNode>.of(candidates)
      ..sort((a, b) {
        final byCost = a.cost.compareTo(b.cost);
        return byCost != 0 ? byCost : a.seq.compareTo(b.seq);
      });
    final seen = <int>{};
    final beam = <_BeamNode>[];
    for (final node in sorted) {
      if (beam.length >= beamWidth || !seen.add(_bucketKey(node, budget))) {
        continue;
      }
      beam.add(node);
    }
    return beam;
  }

  int _bucketKey(_BeamNode node, SleepBudget budget) {
    final phaseBucket = ((node.state.phaseRad + math.pi) / 0.2).floor().clamp(0, 31);
    final rBucket = (node.state.r / 0.1).floor().clamp(0, 31);
    final sBucket = (node.state.s / 0.05).floor().clamp(0, 31);
    final doseFlag = node.doseMg > 0 ? 1 : 0;
    final key =
        (((phaseBucket * 32 + rBucket) * 32 + sBucket) * 8 + node.action.index) * 2 + doseFlag;
    final runBucket = _sleepStateBucket(node.sleepRunSlots, budget.maxContinuousSleepSlots);
    final rollingBucket = _sleepStateBucket(node.rollingSleepSlots, budget.maxRolling24hSleepSlots);
    return (key * 4 + runBucket) * 4 + rollingBucket;
  }

  double _slotCost(
    SolverWeights w,
    _BeamNode parent,
    EngineState after,
    ActionType action,
    _Slot slot,
    SleepBudget budget,
    int rollingSleepSlotsAfter,
  ) {
    final ang = _angDist(after.phaseRad, slot.targetPhaseEnd);
    final effectiveS = SleepCaffeine.effectiveSleepPressure(after.s, after.caffeineMgL);
    final debt = math.max(0, effectiveS - PostPass.highSleepPressureThreshold);
    final ampShort = math.max(0, 0.6 - after.r);
    final switchCost = action == parent.action ? 0.0 : w.switchPenalty;
    final wakeCost = _isWakeAction(action) && slot.inSleepOpportunity && slot.sleepAllowed
        ? w.wakeInOpportunity
        : 0.0;
    final rollingSleepH = rollingSleepSlotsAfter * 0.25;
    final targetSleepH = budget.targetSleepMin / 60;
    final oversleepCost = w.oversleep * math.max(0.0, rollingSleepH - targetSleepH);
    return w.phase * ang * ang +
        w.amplitude * ampShort * ampShort +
        w.sleepDebt * debt * debt +
        w.context * _contextPenalty(action, slot.env) +
        switchCost +
        wakeCost +
        oversleepCost;
  }

  /// Dimensionless per-slot context penalty table (× `w.context`).
  /// SLEEP carries only a mild in-flight discomfort penalty (spec §2.4);
  /// solar day/night no longer makes sleep free/penalized by itself — sleep
  /// eligibility is the shifted opportunity policy instead. SEEK at ground
  /// night (indoor 500 lux at best) is slightly discouraged; NEUTRAL carries
  /// a small baseline so decisive regimes win ties.
  double _contextPenalty(ActionType action, ContextEnv env) {
    return switch (action) {
      ActionType.sleep => env == ContextEnv.inFlight ? 0.25 : 0.0,
      ActionType.seekLight => env == ContextEnv.groundNight ? 0.1 : 0.0,
      ActionType.neutral => 0.02,
      _ => 0.0,
    };
  }

  double _luxFor(ActionType action, _Slot slot) {
    return switch (action) {
      ActionType.seekLight => slot.seekLux,
      ActionType.avoidLight => slot.avoidLux,
      ActionType.neutral => slot.neutralLux,
      _ => 0.0,
    };
  }

  /// Advances a full 15-min slot in five literal 0.05 h sub-steps:
  /// melatonin PK (dose on the first sub-step), then JFK RK4 with the
  /// post-dose receptor drive, then Process S.
  EngineState _advanceSlot(
    EngineState state,
    JfkOscillator osc,
    double lux,
    bool asleep,
    double doseMg, {
    bool justWokeLong = false,
  }) {
    var current = state;
    for (var i = 0; i < _subStepsPerSlot; i++) {
      current = _advanceStep(
        current,
        osc,
        lux,
        asleep,
        i == 0 ? doseMg : 0.0,
        justWokeLong: justWokeLong && i == 0,
      );
    }
    return current;
  }

  EngineState _advanceStep(
    EngineState state,
    JfkOscillator osc,
    double lux,
    bool asleep,
    double doseMg, {
    bool justWokeLong = false,
  }) {
    final drive = JfkOscillator.lightDrive(state, lux);
    final withPk = _melatonin.step(state, dtH: _stepH, lightDrive: drive, oralDoseMg: doseMg);
    final next = osc.step(
      withPk,
      lux,
      _stepH,
      _melatonin.effect(withPk.melatoninH2),
      asleep: asleep,
    );
    return next.copyWith(
      s: SleepCaffeine.advanceSModulated(
        next.s,
        asleep,
        _stepH,
        oscX: next.x,
        caffeineMgL: next.caffeineMgL,
      ),
      sleepInertiaW: SleepCaffeine.advanceSleepInertia(
        next.sleepInertiaW,
        asleep: asleep,
        justWokeFromLongSleep: justWokeLong,
        dtH: _stepH,
      ),
    );
  }

  bool _isFiniteState(EngineState s) =>
      s.x.isFinite &&
      s.xc.isFinite &&
      s.n.isFinite &&
      s.s.isFinite &&
      s.melatoninH1.isFinite &&
      s.melatoninH2.isFinite &&
      s.melatoninH3.isFinite;
}

bool _isWakeAction(ActionType action) =>
    action == ActionType.seekLight ||
    action == ActionType.avoidLight ||
    action == ActionType.neutral;

bool _isSleepingAction(ActionType action) => action == ActionType.sleep || action == ActionType.nap;

int _sleepStateBucket(int value, int cap) {
  if (value <= 0) {
    return 0;
  }
  if (cap <= 0) {
    return 3;
  }
  return ((value * 4) ~/ cap).clamp(1, 3);
}

String? _sleepPolicyViolation({
  required ActionType action,
  required _Slot slot,
  required int nextRunSlots,
  required int nextRollingSlots,
  required SleepBudget budget,
}) {
  if (ContextMask.sleepForbidden(slot.env)) {
    return 'context ${slot.env.dbValue} forbids sleep';
  }
  if (slot.anchorBusinessWake && (action == ActionType.sleep || action == ActionType.nap)) {
    return '${action.dbValue} in Home-Anchor destination business hours 09:00-18:00';
  }
  if (action == ActionType.sleep && !slot.sleepAllowed) {
    return 'SLEEP outside sleep opportunity and not in flight';
  }
  if (action == ActionType.sleep && nextRunSlots > budget.maxContinuousSleepSlots) {
    return 'continuous SLEEP $nextRunSlots slots exceeds cap '
        '${budget.maxContinuousSleepSlots} slots';
  }
  if (nextRollingSlots > budget.maxRolling24hSleepSlots) {
    return 'rolling 24 h sleep $nextRollingSlots slots exceeds cap '
        '${budget.maxRolling24hSleepSlots} slots';
  }
  return null;
}

double _deltaPhiForMode(SolverInput input, TurnaroundShape? turnaround, SolverTargetMode mode) {
  final homeOffsetMin = input.legs.first.depTzOffsetMin;
  if (mode == SolverTargetMode.finalDestination) {
    return shortestShiftDeltaPhi(homeOffsetMin, input.legs.last.arrTzOffsetMin);
  }
  if (turnaround != null) {
    return turnaround.destinationDeltaPhi;
  }
  if (mode == SolverTargetMode.shiftExcursion) {
    throw ArgumentError(
      'shiftExcursion target mode requires a round-trip turnaround '
      '(final arrival within +/-1 h of origin with a far destination); '
      'got a trip ending at ${input.legs.last.arrTzOffsetMin} from origin '
      'offset $homeOffsetMin',
    );
  }
  return shortestShiftDeltaPhi(homeOffsetMin, input.legs.last.arrTzOffsetMin);
}

double _wrapPi(double angleRad) {
  final wrapped = angleRad % (2 * math.pi);
  return wrapped > math.pi ? wrapped - 2 * math.pi : wrapped;
}

double _angDist(double a, double b) => _wrapPi(a - b).abs();

/// Hours in [0, 24) until phase decreases to [targetPhase] at the entrained
/// 24 h/day rate.
double _hoursUntilPhase(double phaseRad, double targetPhase) {
  final delta = (phaseRad - targetPhase) % (2 * math.pi);
  return delta * 24 / (2 * math.pi);
}

bool _stateInAdvanceZone(EngineState state) {
  final hUntilCbt = ((state.phaseRad - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
  return hUntilCbt >= 18.0;
}

int _localMinuteOfDay(int utcMs, int offsetMin) {
  final m = ((utcMs + offsetMin * 60000) ~/ 60000) % 1440;
  return m < 0 ? m + 1440 : m;
}

int _sleepDurationMin(ProfileSnapshot p) => (p.sleepEndMin - p.sleepStartMin) % 1440;

bool _inSleepWindow(int minuteOfDay, ProfileSnapshot p) {
  return ((minuteOfDay - p.sleepStartMin) % 1440) < _sleepDurationMin(p);
}

int _floorSlot(int ms) => ms - (ms % _slotMs);

int _ceilSlot(int ms) {
  final remainder = ms % _slotMs;
  return remainder == 0 ? ms : ms + (_slotMs - remainder);
}

/// Desired (unclamped) horizon start: `floorSlot(firstDep - preDays)`.
int requestedHorizonStartMs(SolverInput input) {
  final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
  return _floorSlot(input.legs.first.depUtcMs - preDays * _dayMs);
}

/// First slot of the effective solve horizon, shared by the solver and the
/// quick-turnaround comparator (design §5.8).
///
/// A fresh generation (including `replanFromNow` without a prior plan) never
/// emits primary blocks in the past: the horizon starts at
/// `max(floorSlot(firstDep - preDays), ceilSlot(nowUtcMs))`. A replan carrying
/// a prior plan normally keeps the desired pre-travel start so the prior-plan
/// freeze boundary and mismatch validation still cover the same horizon as
/// before — except when the prior plan itself was short-notice-clamped to its
/// generation wall-clock (`priorActual > priorRequested`); then the prior
/// actual start is reused instead of demanding past coverage that never
/// existed.
int effectiveHorizonStartMs(SolverInput input) {
  final desired = requestedHorizonStartMs(input);
  if (input.replanFromNow && input.priorPlan != null) {
    final prior = input.priorPlan!;
    final priorRequested = prior.requestedHorizonStartUtcMs;
    final priorActual = _priorActualHorizonStartMs(prior);
    if (priorActual != null &&
        priorRequested != null &&
        priorActual > priorRequested &&
        desired >= priorRequested &&
        priorActual > desired) {
      return priorActual;
    }
    return desired;
  }
  return math.max(desired, _ceilSlot(input.nowUtcMs));
}

int? _priorActualHorizonStartMs(PlanResult prior) {
  int? earliest;
  for (final block in prior.blocks) {
    if (block.priority != 1) continue;
    if (earliest == null || block.startUtcMs < earliest) {
      earliest = block.startUtcMs;
    }
  }
  return earliest;
}

/// Exclusive end of the effective solve horizon: seven days after the final
/// arrival, rounded up to the 15-minute slot grid (design §5.8).
///
/// An input whose `nowUtcMs` is at or after this end has no planning horizon
/// left (a fresh clamp would produce zero slots) and is rejected with
/// [ArgumentError] at the [SolverInput] boundary.
int effectiveHorizonEndMs(SolverInput input) {
  return _ceilSlot(input.legs.last.arrUtcMs + _horizonPostArrivalDays * _dayMs);
}

/// Everything derived once per solve before the beam runs.
class _Prepared {
  factory from(SolverInput input) {
    final legs = input.legs;
    final homeOffsetMin = legs.first.depTzOffsetMin;
    final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
    final originalShiftStartMs = legs.first.depUtcMs - preDays * _dayMs;
    final horizonStartMs = effectiveHorizonStartMs(input);
    final horizonEndMs = effectiveHorizonEndMs(input);
    // A clamped horizon restarts the target ramp at the effective horizon
    // rather than treating unexecuted pre-travel as already complete.
    final shiftStartMs = math.max(originalShiftStartMs, horizonStartMs);
    final spin = _spinUp(input.profile, homeOffsetMin, horizonStartMs);
    final baselineInit = baselineInitialState(
      profile: input.profile,
      homeOffsetMin: homeOffsetMin,
      horizonStartMs: horizonStartMs,
    );
    final rotation = _wrapPi(baselineInit.state.phaseRad - spin.state.phaseRad);
    final rotatedBedPhase = _wrapPi(spin.bedPhase + rotation);
    final target = _targetSpec(
      input,
      horizonStartMs,
      shiftStartMs,
      rotatedBedPhase,
      baselineInit.state.phaseRad,
    );
    final budget = sleepBudgetForWindow(
      sleepStartMin: input.profile.sleepStartMin,
      sleepEndMin: input.profile.sleepEndMin,
    );
    final slots = _buildSlots(input, target, horizonStartMs, horizonEndMs, budget);
    final frozen = _frozenPrefix(input, slots, horizonStartMs);
    return _Prepared._(
      input: input,
      slots: slots,
      slotStarts: [for (final s in slots) s.startMs],
      contexts: [for (final s in slots) s.env],
      initialState: baselineInit.state,
      initialPrevAction:
          _inSleepWindow(_localMinuteOfDay(horizonStartMs, homeOffsetMin), input.profile)
          ? ActionType.sleep
          : ActionType.neutral,
      target: target,
      frozen: frozen,
      horizonStartMs: horizonStartMs,
      budget: budget,
    );
  }

  new _({
    required this.input,
    required this.slots,
    required this.slotStarts,
    required this.contexts,
    required this.initialState,
    required this.initialPrevAction,
    required this.target,
    required this.frozen,
    required this.horizonStartMs,
    required this.budget,
  });

  final SolverInput input;
  final List<_Slot> slots;
  final List<int> slotStarts;
  final List<ContextEnv> contexts;
  final EngineState initialState;
  final ActionType initialPrevAction;
  final _TargetSpec target;
  final _FrozenPrefix frozen;
  final int horizonStartMs;
  final SleepBudget budget;

  /// Scratch holder for the beam loop (single-threaded solver instance).
  List<_BeamNode> lastBeam = const [];

  static ({EngineState state, double bedPhase}) _spinUp(
    ProfileSnapshot profile,
    int homeOffsetMin,
    int horizonStartMs,
  ) {
    return spinUpCircadian(
      profile: profile,
      homeOffsetMin: homeOffsetMin,
      horizonStartMs: horizonStartMs,
    );
  }

  static _TargetSpec _targetSpec(
    SolverInput input,
    int horizonStartMs,
    int shiftStartMs,
    double bedPhase,
    double phi0,
  ) {
    final turnaround = describeTurnaround(input.legs);
    final deltaPhi = _deltaPhiForMode(input, turnaround, input.targetMode);
    return _TargetSpec(
      phi0: phi0,
      horizonStartMs: horizonStartMs,
      shiftStartMs: shiftStartMs,
      departureMs: input.legs.first.depUtcMs,
      rampEndMs: input.legs.last.arrUtcMs + _rampCompletionDaysAfterArrival * _dayMs,
      deltaPhi: deltaPhi,
      bedPhase: bedPhase,
      mode: input.targetMode,
      turnaround: turnaround,
    );
  }

  static List<_Slot> _buildSlots(
    SolverInput input,
    _TargetSpec target,
    int horizonStartMs,
    int horizonEndMs,
    SleepBudget budget,
  ) {
    final slots = <_Slot>[];
    for (var startMs = horizonStartMs; startMs < horizonEndMs; startMs += _slotMs) {
      slots.add(_buildSlot(input, target, startMs, budget));
    }
    return slots;
  }

  static _Slot _buildSlot(SolverInput input, _TargetSpec target, int startMs, SleepBudget budget) {
    final (lat, lon) = _groundCoords(input, startMs);
    final slotUtc = DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true);
    final env = ContextMask.forSlot(slotUtc: slotUtc, legs: input.legs, lat: lat, lon: lon);
    final elevationDeg = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: startMs);
    final bounds = ContextMask.luxBounds(env, elevationDeg: elevationDeg);
    final targetStart = _targetPhaseAt(target, startMs);
    final hoursToBed = _hoursUntilPhase(targetStart, target.bedPhase);
    final deltaH = _targetDeltaAt(target, startMs) * 12 / math.pi;
    final inOpportunity = isInSleepOpportunity(
      slotMidMs: startMs + _slotMs ~/ 2,
      homeOffsetMin: input.legs.first.depTzOffsetMin,
      sleepStartMin: input.profile.sleepStartMin,
      targetSleepMin: budget.targetSleepMin,
      targetDeltaH: deltaH,
    );
    final anchorBusinessWake = _isAnchorBusinessWake(target, startMs);
    final sleepAllowed =
        !ContextMask.sleepForbidden(env) &&
        !anchorBusinessWake &&
        (inOpportunity || env == ContextEnv.inFlight);
    final gates = evaluateClinicalGates(input.profile);
    final neutralRaw = math.min<double>(
      math.max<double>(bounds.minLux, 100),
      math.min(bounds.maxLux, gates.maxPrescribedLux),
    );
    return _Slot(
      startMs: startMs,
      env: env,
      seekLux: gates.photicEntrainmentEnabled
          ? math.min(bounds.maxLux, gates.maxPrescribedLux)
          : 0.0,
      avoidLux: gates.photicEntrainmentEnabled
          ? (bounds.avoidLightFloorLux > 0 ? bounds.avoidLightFloorLux : bounds.minLux)
          : 0.0,
      avoidFloorLux: gates.photicEntrainmentEnabled ? bounds.avoidLightFloorLux : 0.0,
      neutralLux: gates.photicEntrainmentEnabled ? neutralRaw : 0.0,
      targetPhaseStart: targetStart,
      targetPhaseEnd: _targetPhaseAt(target, startMs + _slotMs),
      doseMg: hoursToBed * _hourMs <= _melatoninDoseCapMs ? 3.0 : 0.5,
      inSleepOpportunity: inOpportunity,
      sleepAllowed: sleepAllowed,
      anchorBusinessWake: anchorBusinessWake,
      photicEnabled: gates.photicEntrainmentEnabled,
      allowPhaseAdvanceLight: gates.allowPhaseAdvanceLight,
      melatoninClinicallyAllowed: gates.effectiveUseMelatonin,
    );
  }

  /// §2.5 Plan B wakefulness window: home-anchor mode only, while ground
  /// time at the destination (outbound arrival -> return departure), the
  /// destination-local clock reads 09:00-18:00.
  static bool _isAnchorBusinessWake(_TargetSpec target, int startMs) {
    final shape = target.turnaround;
    if (target.mode != SolverTargetMode.homeAnchor || shape == null) {
      return false;
    }
    if (startMs < shape.outboundArrivalMs || startMs >= shape.returnDepartureMs) {
      return false;
    }
    final localMinute = _localMinuteOfDay(startMs, shape.destinationOffsetMin);
    return localMinute >= 540 && localMinute < 1080;
  }

  static double _targetPhaseAt(_TargetSpec target, int tMs) {
    final home = target.phi0 - 2 * math.pi * (tMs - target.horizonStartMs) / _dayMs;
    return _wrapPi(home + _targetDeltaAt(target, tMs));
  }

  /// Signed target-phase offset from the home schedule at [tMs].
  ///
  /// * finalDestination: linear ramp shiftStart -> rampEnd (Task 4 formula,
  ///   unchanged arithmetic).
  /// * homeAnchor: identically zero (φ_target locked to home, §2.5 Plan B).
  /// * shiftExcursion: `delta * (up - down)` where up ramps
  ///   shiftStart -> destination arrival + 2 d and down ramps return
  ///   departure -> final arrival + 2 d. Formulated as a difference of
  ///   independent [0,1] ramps so very short stays peak below the full
  ///   destination shift instead of requiring monotonic waypoints.
  static double _targetDeltaAt(_TargetSpec target, int tMs) {
    if (target.mode == SolverTargetMode.homeAnchor) {
      return 0;
    }
    final deltaH = target.deltaPhi.abs() * 12.0 / math.pi;
    if (deltaH < 1e-9) {
      return 0;
    }
    if (target.mode == SolverTargetMode.shiftExcursion) {
      final turnaround = target.turnaround!;
      final returnDep = turnaround.returnDepartureMs;
      if (tMs <= returnDep) {
        final upH = cumulativeAllowedShiftH(
          tMs: tMs,
          startMs: target.shiftStartMs,
          departureMs: target.departureMs,
        );
        return target.deltaPhi * (upH / deltaH).clamp(0.0, 1.0);
      }
      final peakH = cumulativeAllowedShiftH(
        tMs: returnDep,
        startMs: target.shiftStartMs,
        departureMs: target.departureMs,
      );
      final upPeak = (peakH / deltaH).clamp(0.0, 1.0);
      final downH = cumulativeAllowedShiftH(tMs: tMs, startMs: returnDep, departureMs: returnDep);
      final down = (downH / deltaH).clamp(0.0, upPeak);
      return target.deltaPhi * (upPeak - down);
    }
    final allowedH = cumulativeAllowedShiftH(
      tMs: tMs,
      startMs: target.shiftStartMs,
      departureMs: target.departureMs,
    );
    return target.deltaPhi * (allowedH / deltaH).clamp(0.0, 1.0);
  }

  /// Slot-appropriate ground coordinates: origin before departure,
  /// previous-leg destination during layovers, final destination after
  /// arrival, linear interpolation (shortest-path longitude) in flight.
  static (double, double) _groundCoords(SolverInput input, int startMs) {
    final legs = input.legs;
    AirportLocation locOf(String iata) => input.airportLocations[iata]!;
    if (startMs < legs.first.depUtcMs) {
      final origin = locOf(legs.first.originIata);
      return (origin.lat, origin.lon);
    }
    for (var i = 0; i < legs.length; i++) {
      final leg = legs[i];
      if (startMs < leg.depUtcMs) {
        final dest = locOf(legs[i - 1].destIata);
        return (dest.lat, dest.lon);
      }
      if (startMs < leg.arrUtcMs) {
        return _interpolateCoords(locOf(leg.originIata), locOf(leg.destIata), leg, startMs);
      }
    }
    final dest = locOf(legs.last.destIata);
    return (dest.lat, dest.lon);
  }

  static (double, double) _interpolateCoords(
    AirportLocation origin,
    AirportLocation dest,
    FlightLegUtc leg,
    int startMs,
  ) {
    final frac = (startMs - leg.depUtcMs) / (leg.arrUtcMs - leg.depUtcMs);
    final lat = origin.lat + (dest.lat - origin.lat) * frac;
    final dLon = ((dest.lon - origin.lon + 540) % 360) - 180;
    final lon = ((origin.lon + dLon * frac + 540) % 360) - 180;
    return (lat, lon);
  }

  static _FrozenPrefix _frozenPrefix(SolverInput input, List<_Slot> slots, int horizonStartMs) {
    final empty = _FrozenPrefix(
      actions: List.filled(slots.length, ActionType.neutral),
      doses: List.filled(slots.length, 0),
      count: 0,
      boundaryMs: horizonStartMs,
    );
    if (!input.replanFromNow || input.priorPlan == null) {
      return empty;
    }
    final priorPrimaries = input.priorPlan!.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
    var boundaryMs = horizonStartMs + slots.length * _slotMs;
    for (final slot in slots) {
      if (slot.startMs >= input.nowUtcMs) {
        boundaryMs = slot.startMs;
        break;
      }
    }
    for (final block in priorPrimaries) {
      if (block.startUtcMs < boundaryMs && block.endUtcMs > boundaryMs) {
        boundaryMs = block.endUtcMs;
        break;
      }
    }
    return _freezeFromPrior(input, slots, priorPrimaries, boundaryMs, empty);
  }

  static _FrozenPrefix _freezeFromPrior(
    SolverInput input,
    List<_Slot> slots,
    List<ActionBlock> priorPrimaries,
    int boundaryMs,
    _FrozenPrefix empty,
  ) {
    final count = (boundaryMs - slots.first.startMs) ~/ _slotMs;
    if (count <= 0) {
      return empty;
    }
    if (count > slots.length) {
      throw PriorPlanMismatchError(
        'prior plan freeze boundary $boundaryMs lies past the new horizon end '
        '${slots.last.startMs + _slotMs}; regenerate the plan from scratch',
      );
    }
    final actions = List<ActionType>.of(empty.actions);
    final doses = List<double>.of(empty.doses);
    final gates = evaluateClinicalGates(input.profile);
    var p = 0;
    for (var i = 0; i < count; i++) {
      final slotStart = slots[i].startMs;
      while (p < priorPrimaries.length && priorPrimaries[p].endUtcMs <= slotStart) {
        p++;
      }
      _ensurePriorCoverage(priorPrimaries, p, slotStart);
      final priorBlock = priorPrimaries[p];
      final action = priorBlock.type;
      _ensureFrozenPrimaryLegal(input, gates, action, priorBlock, slotStart);
      actions[i] = action;
      doses[i] = _priorDoseAt(input.priorPlan!, slotStart);
    }
    return _FrozenPrefix(actions: actions, doses: doses, count: count, boundaryMs: boundaryMs);
  }

  static void _ensurePriorCoverage(List<ActionBlock> priorPrimaries, int p, int slotStart) {
    if (p >= priorPrimaries.length || priorPrimaries[p].startUtcMs > slotStart) {
      throw PriorPlanMismatchError(
        'prior plan does not cover slot starting $slotStart (new horizon predates '
        'prior coverage or has a gap); regenerate the plan from scratch',
      );
    }
  }

  static void _ensureFrozenPrimaryLegal(
    SolverInput input,
    ClinicalGateResult gates,
    ActionType action,
    ActionBlock priorBlock,
    int slotStart,
  ) {
    if (action == ActionType.nap && !input.profile.useNaps) {
      throw PriorPlanMismatchError(
        'prior frozen NAP at $slotStart conflicts with useNaps=false; '
        'regenerate the plan from scratch',
      );
    }
    if (action == ActionType.seekLight && !gates.photicEntrainmentEnabled) {
      throw PriorPlanMismatchError(
        'prior frozen SEEK_LIGHT at $slotStart conflicts with lightPerception=false; '
        'regenerate the plan from scratch',
      );
    }
    if (action == ActionType.seekLight && !gates.allowPhaseAdvanceLight) {
      throw PriorPlanMismatchError(
        'prior frozen SEEK_LIGHT at $slotStart conflicts with bipolar phase-advance '
        'restriction; regenerate the plan from scratch',
      );
    }
    if (action == ActionType.seekLight &&
        priorBlock.targetLuxMax != null &&
        priorBlock.targetLuxMax! > gates.maxPrescribedLux) {
      throw PriorPlanMismatchError(
        'prior frozen SEEK_LIGHT lux ${priorBlock.targetLuxMax} exceeds clinical cap '
        '${gates.maxPrescribedLux}; regenerate the plan from scratch',
      );
    }
  }

  static double _priorDoseAt(PlanResult prior, int slotStartMs) {
    for (final block in prior.blocks) {
      if (block.type == ActionType.melatonin && block.startUtcMs == slotStartMs) {
        return block.doseMgMax ?? block.doseMgMin ?? 0;
      }
    }
    return 0;
  }
}

/// The winning beam path: per-slot actions, melatonin doses, slot-end
/// states, and Process S at each slot start (for post-pass rules).
class _BeamPath {
  factory from(_BeamNode best, EngineState initialState) {
    final reversedNodes = <_BeamNode>[];
    var cursor = best;
    while (cursor.parent != null) {
      reversedNodes.add(cursor);
      cursor = cursor.parent!;
    }
    final nodes = reversedNodes.reversed.toList();
    final statesAfter = [for (final n in nodes) n.state];
    return _BeamPath._(
      actions: [for (final n in nodes) n.action],
      doses: [for (final n in nodes) n.doseMg],
      statesAfter: statesAfter,
      sAtSlotStart: [
        initialState.s,
        for (var i = 0; i + 1 < statesAfter.length; i++) statesAfter[i].s,
      ],
    );
  }

  new _({
    required this.actions,
    required this.doses,
    required this.statesAfter,
    required this.sAtSlotStart,
  });

  final List<ActionType> actions;
  final List<double> doses;
  final List<EngineState> statesAfter;
  final List<double> sAtSlotStart;
}

/// Slot-appropriate ground coordinates shared by solvers and validator.
(double, double) groundCoordsAt(SolverInput input, int startMs) =>
    _Prepared._groundCoords(input, startMs);

/// Validates [plan] against the hard plan invariants (design §5.6): full

void validatePlanResult(PlanResult plan, SolverInput input, {SolverTargetMode? overrideMode}) {
  final initialMode = overrideMode ?? input.targetMode;
  final error = _tryValidatePlanResult(plan, input, initialMode);
  if (error == null) {
    return;
  }
  if (overrideMode != null) {
    throw error;
  }
  final inferred = _inferValidationMode(input, plan);
  if (inferred != initialMode && _tryValidatePlanResult(plan, input, inferred) == null) {
    return;
  }
  throw error;
}

PlanInvariantError? _tryValidatePlanResult(
  PlanResult plan,
  SolverInput input,
  SolverTargetMode mode,
) {
  try {
    _validatePlanResultForMode(plan, input, mode);
    return null;
    // PlanInvariantError extends StateError by public contract; catch it here
    // only to try the facade-inferred target mode before rethrowing.
    // ignore: avoid_catching_errors
  } on PlanInvariantError catch (error) {
    return error;
  }
}

SolverTargetMode _inferValidationMode(SolverInput input, PlanResult plan) {
  if (input.targetMode != SolverTargetMode.finalDestination) {
    return input.targetMode;
  }
  final turnaround = describeTurnaround(input.legs);
  if (turnaround == null) {
    return SolverTargetMode.finalDestination;
  }
  if (plan.strategy == Strategy.quickTurnaroundAnchor) {
    return isQuickTurnaroundCandidate(input.legs)
        ? SolverTargetMode.homeAnchor
        : SolverTargetMode.finalDestination;
  }
  return SolverTargetMode.shiftExcursion;
}

class _PlanValidationContext {
  factory from(SolverInput input, SolverTargetMode mode, {double? solvedDeltaPhiRad}) {
    final horizonStartMs = effectiveHorizonStartMs(input);
    final horizonEndMs = effectiveHorizonEndMs(input);
    final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
    final originalShiftStartMs = input.legs.first.depUtcMs - preDays * _dayMs;
    final shiftStartMs = math.max(originalShiftStartMs, horizonStartMs);
    final turnaround = describeTurnaround(input.legs);
    final target = _TargetSpec(
      phi0: 0,
      horizonStartMs: horizonStartMs,
      shiftStartMs: shiftStartMs,
      departureMs: input.legs.first.depUtcMs,
      rampEndMs: input.legs.last.arrUtcMs + _rampCompletionDaysAfterArrival * _dayMs,
      deltaPhi: mode == SolverTargetMode.finalDestination
          ? (solvedDeltaPhiRad ?? _deltaPhiForMode(input, turnaround, mode))
          : _deltaPhiForMode(input, turnaround, mode),
      bedPhase: 0,
      mode: mode,
      turnaround: turnaround,
    );
    return _PlanValidationContext._(
      input: input,
      horizonStartMs: horizonStartMs,
      horizonEndMs: horizonEndMs,
      budget: sleepBudgetForWindow(
        sleepStartMin: input.profile.sleepStartMin,
        sleepEndMin: input.profile.sleepEndMin,
      ),
      target: target,
      homeOffsetMin: input.legs.first.depTzOffsetMin,
    );
  }

  new _({
    required this.input,
    required this.horizonStartMs,
    required this.horizonEndMs,
    required this.budget,
    required this.target,
    required this.homeOffsetMin,
  });

  final SolverInput input;
  final int horizonStartMs;
  final int horizonEndMs;
  final SleepBudget budget;
  final _TargetSpec target;
  final int homeOffsetMin;

  double deltaHAt(int tMs) => _Prepared._targetDeltaAt(target, tMs) * 12 / math.pi;
}

const Set<ActionType> _primaryActionTypes = {
  ActionType.seekLight,
  ActionType.avoidLight,
  ActionType.sleep,
  ActionType.neutral,
  ActionType.nap,
};

const Set<ActionType> _overlayActionTypes = {
  ActionType.melatonin,
  ActionType.caffeineOk,
  ActionType.caffeineCutoff,
  ActionType.peakFatigue,
};

void _validatePlanResultForMode(PlanResult plan, SolverInput input, SolverTargetMode mode) {
  final ctx = _PlanValidationContext.from(input, mode, solvedDeltaPhiRad: plan.solvedDeltaPhiRad);
  _validateBlockPriorities(plan.blocks);
  final primaries = plan.blocks.where((b) => b.priority == 1).toList()
    ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  final overlays = plan.blocks.where((b) => b.priority == 2).toList();
  _validatePrimaryTiling(primaries, ctx);
  final slotActions = <ActionType>[];
  for (final block in primaries) {
    _validatePrimaryBlock(block, ctx, slotActions);
  }
  _validateSleepCaps(slotActions, ctx);
  _validateNapTiers(primaries);
  for (final cp in plan.checkpoints) {
    if (cp.state.r < 0.45) {
      throw PlanInvariantError(
        'oscillator amplitude r=${cp.state.r.toStringAsFixed(3)} at '
        '${cp.timestampUtcMs} is below the hard safety floor 0.45',
      );
    }
  }
  _validateOverlays(overlays, slotActions, ctx, plan.strategy, plan.checkpoints);
  _validateClinicalInvariants(plan, ctx.input, evaluateClinicalGates(ctx.input.profile));
}

void _validateClinicalInvariants(PlanResult plan, SolverInput input, ClinicalGateResult gates) {
  final rollingCaf = <({int ms, double mg})>[];
  final sorted = List<ActionBlock>.of(plan.blocks)
    ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  for (final block in sorted) {
    _validateBlockClinicalGate(block, input, gates, plan.checkpoints, rollingCaf);
  }
}

void _validateBlockClinicalGate(
  ActionBlock block,
  SolverInput input,
  ClinicalGateResult gates,
  List<StateCheckpoint> checkpoints,
  List<({int ms, double mg})> rollingCaf,
) {
  if (!gates.effectiveUseMelatonin && block.type == ActionType.melatonin) {
    throw PlanInvariantError('MELATONIN at ${block.startUtcMs} is clinically contraindicated');
  }
  if (!input.profile.useNaps && block.type == ActionType.nap) {
    throw PlanInvariantError('NAP at ${block.startUtcMs} emitted while useNaps is false');
  }
  if (!input.profile.useCaffeine &&
      (block.type == ActionType.caffeineOk || block.type == ActionType.caffeineCutoff)) {
    throw PlanInvariantError('${block.type.dbValue} emitted while useCaffeine is false');
  }
  if (block.type == ActionType.seekLight) {
    _validateSeekLightGates(block, gates, checkpoints);
  } else if (block.type == ActionType.caffeineOk) {
    _validateCaffeineRollingCap(block, input, gates, rollingCaf);
  }
}

void _validateSeekLightGates(
  ActionBlock block,
  ClinicalGateResult gates,
  List<StateCheckpoint> checkpoints,
) {
  if (!gates.photicEntrainmentEnabled) {
    throw PlanInvariantError(
      'SEEK_LIGHT at ${block.startUtcMs} is disabled when lightPerception is false',
    );
  }
  if (block.targetLuxMax != null && block.targetLuxMax! > gates.maxPrescribedLux) {
    throw PlanInvariantError(
      'SEEK_LIGHT lux ${block.targetLuxMax} exceeds clinical cap ${gates.maxPrescribedLux}',
    );
  }
  if (!gates.allowPhaseAdvanceLight && _hasCheckpointInAdvanceZone(block, checkpoints)) {
    throw PlanInvariantError('SEEK_LIGHT at ${block.startUtcMs} in bipolar phase-advance zone');
  }
}

bool _hasCheckpointInAdvanceZone(ActionBlock block, List<StateCheckpoint> checkpoints) {
  for (final cp in checkpoints) {
    if (cp.timestampUtcMs < block.startUtcMs || cp.timestampUtcMs > block.endUtcMs) {
      continue;
    }
    final hUntilCbt = ((cp.state.phaseRad - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
    if (hUntilCbt >= 18.0) {
      return true;
    }
  }
  return false;
}

void _validateCaffeineRollingCap(
  ActionBlock block,
  SolverInput input,
  ClinicalGateResult gates,
  List<({int ms, double mg})> rollingCaf,
) {
  const stepMs = 2 * _hourMs;
  final fallbackDose = SleepCaffeine.recommendedDoseMg(input.profile.bodyWeightKg);
  final perDose = block.doseMgMax ?? block.doseMgMin ?? fallbackDose;
  for (var t = block.startUtcMs; t < block.endUtcMs; t += stepMs) {
    rollingCaf.removeWhere((d) => t - d.ms >= _dayMs);
    final used = rollingCaf.fold<double>(0, (sum, d) => sum + d.mg);
    if (used + perDose > gates.dailyCaffeineCapMg + 1e-6) {
      throw PlanInvariantError(
        'rolling 24h caffeine ${(used + perDose).toStringAsFixed(1)} mg exceeds cap '
        '${gates.dailyCaffeineCapMg} mg at $t',
      );
    }
    rollingCaf.add((ms: t, mg: perDose));
  }
}

void _validateBlockPriorities(List<ActionBlock> blocks) {
  for (final block in blocks) {
    if (block.priority != 1 && block.priority != 2) {
      throw PlanInvariantError(
        'block ${block.type.dbValue} at ${block.startUtcMs} has invalid priority '
        '${block.priority} (expected 1 = primary or 2 = overlay)',
      );
    }
  }
}

void _validatePrimaryTiling(List<ActionBlock> primaries, _PlanValidationContext ctx) {
  if (primaries.isEmpty) {
    throw PlanInvariantError('plan has no primary blocks');
  }
  var cursor = ctx.horizonStartMs;
  for (final block in primaries) {
    if (block.startUtcMs != cursor) {
      throw PlanInvariantError(
        'primary tiling gap/overlap at ${block.startUtcMs} (expected $cursor); '
        'horizon starts ${ctx.horizonStartMs} and ends ${ctx.horizonEndMs}',
      );
    }
    final durationMs = block.endUtcMs - block.startUtcMs;
    if (durationMs <= 0 || durationMs % _slotMs != 0) {
      throw PlanInvariantError(
        'primary block at ${block.startUtcMs} has duration $durationMs ms, not a positive '
        'multiple of the 15-minute slot',
      );
    }
    cursor = block.endUtcMs;
  }
  if (cursor != ctx.horizonEndMs) {
    throw PlanInvariantError(
      'primary tiling ends at $cursor but effective horizon end is ${ctx.horizonEndMs}',
    );
  }
}

void _validatePrimaryBlock(
  ActionBlock block,
  _PlanValidationContext ctx,
  List<ActionType> slotActions,
) {
  if (!_primaryActionTypes.contains(block.type)) {
    throw PlanInvariantError(
      'priority-1 block at ${block.startUtcMs} has non-primary type ${block.type.dbValue}',
    );
  }
  _validatePrimaryLux(block);
  for (var t = block.startUtcMs; t < block.endUtcMs; t += _slotMs) {
    _validatePrimarySlot(block, t, ctx);
    slotActions.add(block.type);
  }
}

void _validatePrimaryLux(ActionBlock block) {
  final luxMin = block.targetLuxMin;
  final luxMax = block.targetLuxMax;
  if (luxMin == null || luxMax == null) {
    if (_isWakeAction(block.type)) {
      throw PlanInvariantError(
        '${block.type.dbValue} block at ${block.startUtcMs} is missing target lux bounds',
      );
    }
    if (luxMin != null || luxMax != null) {
      throw PlanInvariantError(
        'primary block at ${block.startUtcMs} has incomplete target lux bounds',
      );
    }
  } else if (luxMin < 0 || luxMax < 0 || luxMin > luxMax) {
    throw PlanInvariantError(
      'primary block at ${block.startUtcMs} has invalid target lux bounds '
      '[$luxMin, $luxMax]',
    );
  }
  if (block.doseMgMin != null || block.doseMgMax != null) {
    throw PlanInvariantError(
      'primary block at ${block.startUtcMs} must not carry melatonin dose fields',
    );
  }
}

void _validatePrimarySlot(ActionBlock block, int slotStartMs, _PlanValidationContext ctx) {
  final env = _expectedSlotEnv(ctx.input, slotStartMs);
  if (env != block.contextEnv) {
    throw PlanInvariantError(
      'primary ${block.type.dbValue} block at ${block.startUtcMs} is not single-context: '
      'slot $slotStartMs is ${env.dbValue} but block context is ${block.contextEnv.dbValue}',
    );
  }
  _rejectAnchorBusinessSleep(block.type, slotStartMs, ctx);
  if (block.type == ActionType.sleep) {
    _validateSleepSlot(slotStartMs, env, ctx);
  } else if (block.type == ActionType.nap && ContextMask.sleepForbidden(env)) {
    throw PlanInvariantError('NAP in sleep-forbidden context ${env.dbValue} at slot $slotStartMs');
  }
}

void _rejectAnchorBusinessSleep(ActionType type, int slotStartMs, _PlanValidationContext ctx) {
  if (type != ActionType.sleep && type != ActionType.nap) {
    return;
  }
  if (!_Prepared._isAnchorBusinessWake(ctx.target, slotStartMs)) {
    return;
  }
  throw PlanInvariantError(
    '${type.dbValue} at slot $slotStartMs lies in Home-Anchor destination business hours '
    '(09:00-18:00)',
  );
}

void _validateSleepSlot(int slotStartMs, ContextEnv env, _PlanValidationContext ctx) {
  if (ContextMask.sleepForbidden(env)) {
    throw PlanInvariantError(
      'SLEEP in sleep-forbidden context ${env.dbValue} at slot $slotStartMs',
    );
  }
  if (env == ContextEnv.inFlight) {
    return;
  }
  final inOpportunity = isInSleepOpportunity(
    slotMidMs: slotStartMs + _slotMs ~/ 2,
    homeOffsetMin: ctx.homeOffsetMin,
    sleepStartMin: ctx.input.profile.sleepStartMin,
    targetSleepMin: ctx.budget.targetSleepMin,
    targetDeltaH: ctx.deltaHAt(slotStartMs),
  );
  if (!inOpportunity) {
    throw PlanInvariantError(
      'SLEEP at slot $slotStartMs lies outside the target sleep opportunity '
      '(context ${env.dbValue})',
    );
  }
}

void _validateSleepCaps(List<ActionType> slotActions, _PlanValidationContext ctx) {
  _validateContinuousSleepCap(slotActions, ctx);
  _validateRollingSleepCap(slotActions, ctx);
}

void _validateContinuousSleepCap(List<ActionType> slotActions, _PlanValidationContext ctx) {
  final budget = ctx.budget;
  var continuous = 0;
  for (var i = 0; i < slotActions.length; i++) {
    continuous = slotActions[i] == ActionType.sleep ? continuous + 1 : 0;
    if (continuous > budget.maxContinuousSleepSlots) {
      throw PlanInvariantError(
        'continuous SLEEP run $continuous slots exceeds cap '
        '${budget.maxContinuousSleepSlots} slots (${budget.maxContinuousSleepMs} ms) '
        'ending at ${ctx.horizonStartMs + i * _slotMs}',
      );
    }
  }
}

void _validateRollingSleepCap(List<ActionType> slotActions, _PlanValidationContext ctx) {
  final budget = ctx.budget;
  var rolling = 0;
  for (var i = 0; i < slotActions.length; i++) {
    rolling += _isSleepingAction(slotActions[i]) ? 1 : 0;
    final exiting =
        i >= rollingSleepWindowSlots && _isSleepingAction(slotActions[i - rollingSleepWindowSlots]);
    rolling -= exiting ? 1 : 0;
    if (rolling > budget.maxRolling24hSleepSlots) {
      throw PlanInvariantError(
        'rolling 24 h sleep $rolling slots exceeds cap '
        '${budget.maxRolling24hSleepSlots} slots (${budget.maxRolling24hSleepMs} ms) '
        'at ${ctx.horizonStartMs + i * _slotMs}',
      );
    }
  }
}

ContextEnv _expectedSlotEnv(SolverInput input, int startMs) {
  final (lat, lon) = _Prepared._groundCoords(input, startMs);
  return ContextMask.forSlot(
    slotUtc: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
    legs: input.legs,
    lat: lat,
    lon: lon,
  );
}

void _validateOverlays(
  List<ActionBlock> overlays,
  List<ActionType> slotActions,
  _PlanValidationContext ctx,
  Strategy strategy,
  List<StateCheckpoint> checkpoints,
) {
  final melatonins = <ActionBlock>[];
  for (final block in overlays) {
    if (!_overlayActionTypes.contains(block.type)) {
      throw PlanInvariantError(
        'priority-2 block at ${block.startUtcMs} has non-overlay type ${block.type.dbValue}',
      );
    }
    _validateOverlayPlacement(block, ctx);
    if (block.type == ActionType.melatonin) {
      melatonins.add(block);
    } else if (block.type == ActionType.caffeineOk || block.type == ActionType.peakFatigue) {
      _validateWakeOverlay(block, slotActions, ctx);
    }
  }
  _validateMelatoninOverlays(melatonins, slotActions, ctx, strategy, checkpoints);
}

void _validateOverlayPlacement(ActionBlock block, _PlanValidationContext ctx) {
  final startMs = block.startUtcMs;
  if (startMs < ctx.horizonStartMs || startMs >= ctx.horizonEndMs) {
    throw PlanInvariantError(
      'overlay ${block.type.dbValue} at $startMs lies outside the effective horizon '
      '[${ctx.horizonStartMs}, ${ctx.horizonEndMs})',
    );
  }
  if ((startMs - ctx.horizonStartMs) % _slotMs != 0) {
    throw PlanInvariantError(
      'overlay ${block.type.dbValue} at $startMs is not aligned to a 15-minute slot start',
    );
  }
  _validateOverlaySpan(block, ctx);
  final expectedEnv = _expectedSlotEnv(ctx.input, startMs);
  if (expectedEnv != block.contextEnv) {
    throw PlanInvariantError(
      'overlay ${block.type.dbValue} at $startMs context ${block.contextEnv.dbValue} '
      'mismatches slot context ${expectedEnv.dbValue}',
    );
  }
  if (!block.isPointInTime) {
    for (var t = startMs + _slotMs; t < block.endUtcMs; t += _slotMs) {
      if (_expectedSlotEnv(ctx.input, t) != expectedEnv) {
        throw PlanInvariantError(
          'overlay interval ${block.type.dbValue} [${block.startUtcMs}, ${block.endUtcMs}) '
          'spans multiple contexts at $t',
        );
      }
    }
  }
}

void _validateOverlaySpan(ActionBlock block, _PlanValidationContext ctx) {
  if (block.isPointInTime) {
    if (block.endUtcMs != block.startUtcMs) {
      throw PlanInvariantError(
        'point marker ${block.type.dbValue} at ${block.startUtcMs} must have end == start',
      );
    }
    return;
  }
  final endMs = block.endUtcMs;
  if (endMs <= block.startUtcMs ||
      endMs > ctx.horizonEndMs ||
      (endMs - ctx.horizonStartMs) % _slotMs != 0) {
    throw PlanInvariantError(
      'overlay interval ${block.type.dbValue} [${block.startUtcMs}, $endMs) is not a valid '
      'slot-aligned interval inside the effective horizon',
    );
  }
}

void _validateWakeOverlay(
  ActionBlock block,
  List<ActionType> slotActions,
  _PlanValidationContext ctx,
) {
  final firstIdx = (block.startUtcMs - ctx.horizonStartMs) ~/ _slotMs;
  final endIdx = (block.endUtcMs - ctx.horizonStartMs) ~/ _slotMs;
  for (var i = firstIdx; i < endIdx && i < slotActions.length; i++) {
    if (!_isWakeAction(slotActions[i])) {
      throw PlanInvariantError(
        '${block.type.dbValue} overlay [${block.startUtcMs}, ${block.endUtcMs}) covers non-wake '
        'primary ${slotActions[i].dbValue} at ${ctx.horizonStartMs + i * _slotMs}',
      );
    }
  }
}

void _validateMelatoninOverlays(
  List<ActionBlock> melatonins,
  List<ActionType> slotActions,
  _PlanValidationContext ctx,
  Strategy strategy,
  List<StateCheckpoint> checkpoints,
) {
  melatonins.sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  final cores = _coreSleepStartInstants(slotActions, ctx.horizonStartMs);
  int? previousStartMs;
  for (final block in melatonins) {
    _validateMelatoninBlock(block, cores, previousStartMs, slotActions, ctx, strategy, checkpoints);
    previousStartMs = block.startUtcMs;
  }
}

void _validateMelatoninBlock(
  ActionBlock block,
  List<int> coreStarts,
  int? previousStartMs,
  List<ActionType> slotActions,
  _PlanValidationContext ctx,
  Strategy strategy,
  List<StateCheckpoint> checkpoints,
) {
  _validateMelatoninPlacement(block, slotActions, ctx);
  if (previousStartMs != null && block.startUtcMs - previousStartMs < _melatoninMinIntervalMs) {
    throw PlanInvariantError(
      'MELATONIN markers at $previousStartMs and ${block.startUtcMs} are closer than 24 h',
    );
  }
  final nextCore = _nextCoreStartAfter(coreStarts, block.startUtcMs);
  _validateMelatoninDoseCap(block, nextCore);
  _validateMelatoninMode(block, nextCore, strategy, checkpoints);
}

void _validateNapTiers(List<ActionBlock> primaries) {
  var i = 0;
  while (i < primaries.length) {
    if (primaries[i].type != ActionType.nap) {
      i++;
      continue;
    }
    final run = _napRunAt(primaries, i);
    _validateNapRun(run);
    i = run.next;
  }
}

({int next, int startMs, int endMs, List<ActionBlock> blocks}) _napRunAt(
  List<ActionBlock> primaries,
  int index,
) {
  final blocks = <ActionBlock>[primaries[index]];
  final startMs = primaries[index].startUtcMs;
  var endMs = primaries[index].endUtcMs;
  var j = index + 1;
  while (j < primaries.length &&
      primaries[j].type == ActionType.nap &&
      primaries[j].startUtcMs == endMs) {
    endMs = primaries[j].endUtcMs;
    blocks.add(primaries[j]);
    j++;
  }
  return (next: j, startMs: startMs, endMs: endMs, blocks: blocks);
}

void _validateNapRun(({int next, int startMs, int endMs, List<ActionBlock> blocks}) run) {
  final durMin = (run.endMs - run.startMs) ~/ 60000;
  final expected = _expectedNapTier(run.startMs, durMin);
  for (final block in run.blocks) {
    if (block.napTier == null) {
      throw PlanInvariantError(
        'NAP at ${block.startUtcMs} is missing its tier (${expected.dbValue})',
      );
    }
    if (block.napTier != expected) {
      throw PlanInvariantError(
        'NAP at ${block.startUtcMs} is labelled ${block.napTier!.dbValue} but its '
        'contiguous run is $durMin min (${expected.dbValue})',
      );
    }
  }
}

NapTier _expectedNapTier(int startMs, int durMin) {
  if (durMin >= 1 && durMin <= 20) return NapTier.power15Min;
  if (durMin >= 60 && durMin <= 90) return NapTier.recovery75Min;
  throw PlanInvariantError(
    'NAP run at $startMs has duration $durMin min (expected <=20 min power or 60-90 min recovery)',
  );
}

void _validateMelatoninPlacement(
  ActionBlock block,
  List<ActionType> slotActions,
  _PlanValidationContext ctx,
) {
  if (ContextMask.melatoninForbidden(block.contextEnv)) {
    throw PlanInvariantError(
      'MELATONIN at ${block.startUtcMs} is forbidden in context ${block.contextEnv.dbValue}',
    );
  }
  _validateMelatoninDose(block);
  final slotIdx = (block.startUtcMs - ctx.horizonStartMs) ~/ _slotMs;
  if (slotIdx < 0 || slotIdx >= slotActions.length) {
    return;
  }
  final action = slotActions[slotIdx];
  if (action == ActionType.sleep || action == ActionType.nap) {
    throw PlanInvariantError(
      'MELATONIN at ${block.startUtcMs} fell inside a ${action.dbValue} primary slot',
    );
  }
}

void _validateMelatoninDoseCap(ActionBlock block, int? nextCore) {
  if (block.doseMgMax! > 0.5 &&
      nextCore != null &&
      nextCore - block.startUtcMs > _melatoninDoseCapMs) {
    throw PlanInvariantError(
      'MELATONIN dose ${block.doseMgMax} mg at ${block.startUtcMs} is more than 2 h before '
      'the next core SLEEP at $nextCore; dose must be capped at 0.5 mg',
    );
  }
}

void _validateMelatoninMode(
  ActionBlock block,
  int? nextCore,
  Strategy strategy,
  List<StateCheckpoint> checkpoints,
) {
  final mode = block.melatoninMode;
  if (mode == null) {
    throw PlanInvariantError(
      'MELATONIN at ${block.startUtcMs} is missing its dosing mode (chronobiotic/combined/soporific)',
    );
  }
  if (strategy == Strategy.shiftDelay && mode != MelatoninMode.soporific) {
    throw PlanInvariantError(
      'MELATONIN at ${block.startUtcMs} must be soporific-only on a westward/delay plan',
    );
  }
  if (strategy == Strategy.shiftAdvance && mode == MelatoninMode.soporific) {
    throw PlanInvariantError(
      'soporific MELATONIN at ${block.startUtcMs} is not allowed on an eastward/advance plan',
    );
  }
  if (mode == MelatoninMode.chronobiotic) {
    _validateChronobioticMelatonin(block, nextCore, checkpoints);
    return;
  }
  _validateNearSleepMelatonin(block, mode, nextCore);
}

void _validateChronobioticMelatonin(
  ActionBlock block,
  int? nextCore,
  List<StateCheckpoint> checkpoints,
) {
  if (block.doseMgMax! > 0.5 + 1e-9) {
    throw PlanInvariantError('chronobiotic MELATONIN at ${block.startUtcMs} must be 0.5 mg IR');
  }
  if (nextCore != null && nextCore - block.startUtcMs <= _hourMs) {
    throw PlanInvariantError(
      'chronobiotic MELATONIN at ${block.startUtcMs} lies within 1 h of core SLEEP',
    );
  }
  if (checkpoints.isEmpty) {
    return;
  }
  var nearest = checkpoints.first;
  for (final cp in checkpoints) {
    if ((cp.timestampUtcMs - block.startUtcMs).abs() <
        (nearest.timestampUtcMs - block.startUtcMs).abs()) {
      nearest = cp;
    }
  }
  final dtH = (block.startUtcMs - nearest.timestampUtcMs) / _hourMs;
  final phase = nearest.state.phaseRad - 2 * math.pi * dtH / 24.0;
  final hUntilCbt = ((phase - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
  final dist = ((hUntilCbt - 10.5) % 24.0).abs();
  final circularDist = dist > 12 ? 24 - dist : dist;
  if (circularDist > 1.0) {
    throw PlanInvariantError(
      'chronobiotic MELATONIN at ${block.startUtcMs} is not in the DLMO-3.5h window '
      '(hUntilCbt=${hUntilCbt.toStringAsFixed(2)})',
    );
  }
}

void _validateNearSleepMelatonin(ActionBlock block, MelatoninMode mode, int? nextCore) {
  if (nextCore == null) {
    throw PlanInvariantError(
      '${mode.dbValue} MELATONIN at ${block.startUtcMs} must be near a core SLEEP block',
    );
  }
  final untilCoreMs = nextCore - block.startUtcMs;
  if (mode == MelatoninMode.combined) {
    if (untilCoreMs < 30 * 60000 || untilCoreMs > _hourMs) {
      throw PlanInvariantError(
        'combined MELATONIN at ${block.startUtcMs} must be 30-60 min before core SLEEP',
      );
    }
    return;
  }
  if (untilCoreMs <= 0 || untilCoreMs > _hourMs) {
    throw PlanInvariantError(
      'soporific MELATONIN at ${block.startUtcMs} must be at bedtime (<=1 h before core SLEEP)',
    );
  }
}

void _validateMelatoninDose(ActionBlock block) {
  final minMg = block.doseMgMin;
  final maxMg = block.doseMgMax;
  final valid =
      minMg != null &&
      maxMg != null &&
      minMg.isFinite &&
      maxMg.isFinite &&
      minMg >= 0.5 &&
      maxMg <= 3.0 &&
      minMg <= maxMg;
  if (!valid) {
    throw PlanInvariantError(
      'MELATONIN at ${block.startUtcMs} has invalid dose bounds '
      '[$minMg, $maxMg] mg (must be finite within 0.5-3.0 mg)',
    );
  }
}

List<int> _coreSleepStartInstants(List<ActionType> actions, int horizonStartMs) {
  final starts = <int>[];
  var i = 0;
  while (i < actions.length) {
    if (actions[i] != ActionType.sleep) {
      i++;
      continue;
    }
    final start = i;
    while (i < actions.length && actions[i] == ActionType.sleep) {
      i++;
    }
    if (i - start >= _coreSleepMinSlots) {
      starts.add(horizonStartMs + start * _slotMs);
    }
  }
  return starts;
}

int? _nextCoreStartAfter(List<int> coreStarts, int fromMs) {
  for (final start in coreStarts) {
    if (start > fromMs) {
      return start;
    }
  }
  return null;
}
