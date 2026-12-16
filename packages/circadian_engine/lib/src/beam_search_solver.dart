import 'dart:math' as math;

import 'package:circadian_engine/src/context_mask.dart';
import 'package:circadian_engine/src/jfk_oscillator.dart';
import 'package:circadian_engine/src/melatonin_pk.dart';
import 'package:circadian_engine/src/models.dart';
import 'package:circadian_engine/src/post_pass.dart';
import 'package:circadian_engine/src/sleep_caffeine.dart';
import 'package:circadian_engine/src/sleep_policy.dart';
import 'package:circadian_engine/src/solar_ephemeris.dart';
import 'package:circadian_engine/src/trip_segments.dart';

const _slotMs = 1800000;
const _hourMs = 3600000;
const _dayMs = 86400000;

/// Literal physics sub-step (0.1 h, Task 2 contract). Every advance passes
/// this constant; slot durations are never derived by subtraction.
const _stepH = 0.1;

/// 0.1 h sub-steps per 30-minute slot.
const _subStepsPerSlot = 5;
const _spinUpDays = 14;
const _horizonPostArrivalDays = 7;
const _rampCompletionDaysAfterArrival = 2;
const int _melatoninMinIntervalMs = 24 * _hourMs;
const int _melatoninDoseCapMs = 2 * _hourMs;
const _melatonin = MelatoninPk();

/// Per-slot context-cost added when an anchor plan sleeps during protected
/// destination business hours (09:00–18:00 destination local time, §2.5
/// Plan B), multiplied by `SolverWeights.context`. Calibration: 2.0/slot
/// dwarfs the maximum sleep-debt relief (4·0.35² ≈ 0.49/slot) and the
/// NEUTRAL baseline, so the beam stays awake there unless phase error is
/// extreme; it does not override a >~6 h phase term (≈2.5/slot at 6 h).
const _anchorBusinessWakePenalty = 2.0;

/// Which `φ_target` trajectory the beam tracks (spec §2.5 plans).
enum SolverTargetMode {
  /// Ramp from home to the final leg's arrival offset (Task 4 behaviour,
  /// the default; one-way and ending-away trips).
  finalDestination,

  /// Stay on the home schedule (`φ_target = φ_home`) and penalize SLEEP
  /// during destination business hours 09:00–18:00 while at the
  /// destination (§2.5 Plan B, Home-Anchor).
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
/// `J = wφ·angdist² + wr·max(0, 0.75−r)² + ws·SleepDebt² + wc·ContextPenalty
/// + wsw·SwitchPenalty` (spec §2.4).
///
/// The spec fixes the five terms but not the weights (design §9a gap-filler).
/// Defaults are calibrated so per-slot magnitudes are commensurate:
/// * [phase] = 1.0 is the reference scale: a 1 h phase error costs
///   (2π/24)² ≈ 0.069/slot, a 12 h error ≈ 9.9/slot, so misalignment
///   dominates switch/context costs whenever it exceeds ~2 h.
/// * [amplitude] = 1000: soft quadratic guard, exactly 0 for r ≥ 0.75. At
///   r = 0.65 the shortfall is 0.10 and the cost is 1000·0.01 = 10/slot —
///   above the maximum possible phase term (~9.9/slot) — and at r = 0.5 it
///   is 62.5/slot, so deep amplitude collapse is never worth a phase gain.
///   (The Task 4 original weight of 25 cost only ~0.055/slot at the flagship
///   fixture's measured r = 0.703 dip — negligible steering; 1000 was
///   calibrated against that measurement: BLR→SFO hourly-checkpoint min
///   r = 0.771 ≥ the 0.75 spec floor, with adaptation −10.33 h vs the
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
class SolverWeights {
  const new({
    this.phase = 1.0,
    this.amplitude = 1000.0,
    this.sleepDebt = 4.0,
    this.context = 1.0,
    this.switchPenalty = 0.5,
  });

  final double phase;
  final double amplitude;
  final double sleepDebt;
  final double context;
  final double switchPenalty;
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
  final osc = JfkOscillator(tauXh: profile.chronotype.tauXh);
  var state = const EngineState(x: 0.5, xc: 0, n: 0, s: 0.3);
  final spinStartMs = horizonStartMs - _spinUpDays * _dayMs;
  final lastDayStartMs = horizonStartMs - _dayMs;
  var bedPhase = math.pi;
  var wasAsleep = false;
  const totalSteps = _spinUpDays * 24 * 10;
  const stepMs = 360000;
  for (var i = 0; i < totalSteps; i++) {
    final utcMs = spinStartMs + i * stepMs;
    final minute = _localMinuteOfDay(utcMs, homeOffsetMin);
    final asleep = _inSleepWindow(minute, profile);
    if (asleep && !wasAsleep && utcMs >= lastDayStartMs) {
      bedPhase = state.phaseRad;
    }
    wasAsleep = asleep;
    state = _advanceSpinStep(state, osc, asleep ? 0.0 : 500.0, asleep);
  }
  return (state: state, bedPhase: bedPhase);
}

EngineState _advanceSpinStep(EngineState state, JfkOscillator osc, double lux, bool asleep) {
  final drive = JfkOscillator.lightDrive(state, lux);
  final withPk = _melatonin.step(state, dtH: _stepH, lightDrive: drive);
  final next = osc.step(withPk, lux, _stepH, _melatonin.effect(withPk.melatoninH2));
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
}

void _validateProfile(ProfileSnapshot p) {
  if (p.sleepStartMin < 0 || p.sleepStartMin > 1439) {
    throw ArgumentError.value(p.sleepStartMin, 'sleepStartMin', 'must be in [0, 1439]');
  }
  if (p.sleepEndMin < 0 || p.sleepEndMin > 1439) {
    throw ArgumentError.value(p.sleepEndMin, 'sleepEndMin', 'must be in [0, 1439]');
  }
  if (p.sleepStartMin == p.sleepEndMin) {
    throw ArgumentError('sleepStartMin must differ from sleepEndMin (zero-length sleep)');
  }
  sleepBudgetForWindow(sleepStartMin: p.sleepStartMin, sleepEndMin: p.sleepEndMin);
  if (p.ageYears < 18 || p.ageYears > 100) {
    throw ArgumentError.value(p.ageYears, 'ageYears', 'must be in [18, 100]');
  }
  if (!p.bodyWeightKg.isFinite || p.bodyWeightKg <= 0) {
    throw ArgumentError.value(p.bodyWeightKg, 'bodyWeightKg', 'must be finite and positive');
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
    this.anchorBusinessWake = false,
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

  /// True only in home-anchor mode for slots at the destination during
  /// 09:00–18:00 destination-local time (§2.5 wakefulness enforcement):
  /// SLEEP is penalized in-beam and blocked in the post-pass there.
  final bool anchorBusinessWake;
}

class _TargetSpec {
  const new({
    required this.phi0,
    required this.horizonStartMs,
    required this.shiftStartMs,
    required this.rampEndMs,
    required this.deltaPhi,
    required this.bedPhase,
    required this.mode,
    required this.turnaround,
  });

  final double phi0;
  final int horizonStartMs;
  final int shiftStartMs;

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
  });

  final EngineState state;
  final double cost;
  final _BeamNode? parent;
  final ActionType action;
  final double doseMg;
  final int? lastDoseMs;
  final int seq;
}

/// Context-constrained receding-horizon beam search (spec §2.4, design §9a:
/// 30-minute decision steps, beam width 32).
///
/// Each slot branches over feasible photic regimes from the context mask
/// ({SEEK_LIGHT, AVOID_LIGHT, SLEEP, NEUTRAL}, SLEEP excluded where the
/// mask forbids it) times an optional melatonin dose branch (0.5/3 mg,
/// only when [PostPass]-independent eligibility says the model's own PRC
/// is productive — see `_melatoninEligible`). Physics advances in literal
/// 0.1 h sub-steps (5 per slot): melatonin PK first, then the JFK RK4 step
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
    return _assemble(input, specs, path);
  }

  PlanResult _assemble(SolverInput input, _Prepared specs, _BeamPath path) {
    final actions = _postActions(input, specs, path);
    final primary = _primaryBlocks(actions, specs);
    final overlays = _overlays(input, specs, path, actions);
    final blocks = <ActionBlock>[...primary, ...overlays]..sort(_compareBlocks);
    return PlanResult(
      blocks: blocks,
      checkpoints: _checkpoints(specs, path),
      strategy: _strategyFor(specs.target.deltaPhi),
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
    // Anchor wakefulness must survive the post-pass: no smoothing flip to
    // SLEEP and no NAP insertion in protected business-hours slots.
    final sleepBlockedSlots = <int>{
      for (var i = 0; i < specs.slots.length; i++)
        if (specs.slots[i].anchorBusinessWake) i,
    };
    final smoothed = PostPass.smoothPrimary(
      actions: path.actions,
      contexts: contexts,
      lockedPrefixSlots: specs.frozen.count,
      sleepBlockedSlots: sleepBlockedSlots,
    );
    if (!input.profile.useNaps) {
      return smoothed;
    }
    return PostPass.insertNaps(
      actions: smoothed,
      contexts: contexts,
      slotStartsMs: specs.slotStarts,
      sleepPressureAtSlotStart: path.sAtSlotStart,
      lockedPrefixSlots: specs.frozen.count,
      sleepBlockedSlots: sleepBlockedSlots,
    );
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
      blocks.addAll(
        input.priorPlan!.blocks.where((b) => b.priority == 2 && b.startUtcMs < boundary),
      );
    }
    if (input.profile.useMelatonin) {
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
    );
  }

  List<ActionBlock> _caffeineOverlays(
    SolverInput input,
    _Prepared specs,
    _BeamPath path,
    List<ActionType> finalActions,
  ) {
    return PostPass.caffeineBlocks(
      actions: finalActions,
      contexts: specs.contexts,
      slotStartsMs: specs.slotStarts,
      sleepPressureAtSlotStart: path.sAtSlotStart,
      metabolism: input.profile.caffeineMetabolism,
      bodyWeightKg: input.profile.bodyWeightKg,
    );
  }

  List<ActionBlock> _primaryBlocks(List<ActionType> actions, _Prepared specs) {
    final blocks = <ActionBlock>[];
    var i = 0;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length && actions[j] == actions[i] && j != specs.frozen.count) {
        j++;
      }
      blocks.add(_primaryBlock(actions[i], i, j, specs));
      i = j;
    }
    return blocks;
  }

  ActionBlock _primaryBlock(
    ActionType action,
    int startSlot,
    int endSlotExclusive,
    _Prepared specs,
  ) {
    var luxMin = 1 << 30;
    var luxMax = 0;
    for (var i = startSlot; i < endSlotExclusive; i++) {
      final (lo, hi) = _luxTarget(action, specs.slots[i]);
      luxMin = math.min(luxMin, lo);
      luxMax = math.max(luxMax, hi);
    }
    return ActionBlock(
      startUtcMs: specs.slots[startSlot].startMs,
      endUtcMs: specs.slots[endSlotExclusive - 1].startMs + _slotMs,
      type: action,
      contextEnv: specs.slots[startSlot].env,
      guidanceCode: _guidanceFor(action),
      targetLuxMin: luxMin,
      targetLuxMax: luxMax,
    );
  }

  (int, int) _luxTarget(ActionType action, _Slot slot) {
    return switch (action) {
      ActionType.seekLight => ((slot.seekLux * 0.8).round(), slot.seekLux.round()),
      ActionType.avoidLight => (slot.avoidFloorLux.round(), slot.avoidLux.round()),
      ActionType.neutral => (slot.neutralLux.round(), slot.neutralLux.round()),
      _ => (0, 0),
    };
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
    };
  }

  List<StateCheckpoint> _checkpoints(_Prepared specs, _BeamPath path) {
    final fresh = <StateCheckpoint>[];
    for (var i = 0; i < path.statesAfter.length; i++) {
      if ((i + 1) % 2 != 0 && i != path.statesAfter.length - 1) {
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
    final osc = JfkOscillator(tauXh: input.profile.chronotype.tauXh);
    var beam = <_BeamNode>[
      _BeamNode(
        state: specs.initialState,
        cost: 0,
        parent: null,
        action: specs.initialPrevAction,
        doseMg: 0,
        lastDoseMs: null,
        seq: 0,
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
    specs.lastBeam = _prune(candidates);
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
    for (final action in _allowedActions(slot)) {
      for (final dose in _doseOptions(input, parent, slot)) {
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
    final asleep = action == ActionType.sleep || action == ActionType.nap;
    final next = _advanceSlot(parent.state, osc, _luxFor(action, slot), asleep, doseMg);
    if (!_isFiniteState(next)) {
      return null;
    }
    final extra = frozen ? 0.0 : _slotCost(input.weights, parent, next, action, slot);
    return _BeamNode(
      state: next,
      cost: parent.cost + extra,
      parent: parent,
      action: action,
      doseMg: doseMg,
      lastDoseMs: doseMg > 0 ? slot.startMs : parent.lastDoseMs,
      seq: seq,
    );
  }

  List<ActionType> _allowedActions(_Slot slot) {
    if (ContextMask.sleepForbidden(slot.env)) {
      return const [ActionType.seekLight, ActionType.avoidLight, ActionType.neutral];
    }
    return const [
      ActionType.seekLight,
      ActionType.avoidLight,
      ActionType.sleep,
      ActionType.neutral,
    ];
  }

  List<double> _doseOptions(SolverInput input, _BeamNode parent, _Slot slot) {
    if (!input.profile.useMelatonin || !_melatoninEligible(parent, slot)) {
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
  bool _melatoninEligible(_BeamNode node, _Slot slot) {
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
      return deltaH >= 10.5 && deltaH <= 17.5;
    }
    return deltaH >= 21.5 || deltaH <= 6.0;
  }

  List<_BeamNode> _prune(List<_BeamNode> candidates) {
    final sorted = List<_BeamNode>.of(candidates)
      ..sort((a, b) {
        final byCost = a.cost.compareTo(b.cost);
        return byCost != 0 ? byCost : a.seq.compareTo(b.seq);
      });
    final seen = <int>{};
    final beam = <_BeamNode>[];
    for (final node in sorted) {
      if (beam.length >= beamWidth || !seen.add(_bucketKey(node))) {
        continue;
      }
      beam.add(node);
    }
    return beam;
  }

  int _bucketKey(_BeamNode node) {
    final phaseBucket = ((node.state.phaseRad + math.pi) / 0.2).floor().clamp(0, 31);
    final rBucket = (node.state.r / 0.1).floor().clamp(0, 31);
    final sBucket = (node.state.s / 0.05).floor().clamp(0, 31);
    final doseFlag = node.doseMg > 0 ? 1 : 0;
    return (((phaseBucket * 32 + rBucket) * 32 + sBucket) * 8 + node.action.index) * 2 + doseFlag;
  }

  double _slotCost(
    SolverWeights w,
    _BeamNode parent,
    EngineState after,
    ActionType action,
    _Slot slot,
  ) {
    final ang = _angDist(after.phaseRad, slot.targetPhaseEnd);
    final effectiveS = SleepCaffeine.effectiveSleepPressure(after.s, after.caffeineMgL);
    final debt = math.max(0, effectiveS - PostPass.highSleepPressureThreshold);
    final ampShort = math.max(0, 0.75 - after.r);
    final switchCost = action == parent.action ? 0.0 : w.switchPenalty;
    final anchorWakeCost = action == ActionType.sleep && slot.anchorBusinessWake
        ? w.context * _anchorBusinessWakePenalty
        : 0.0;
    return w.phase * ang * ang +
        w.amplitude * ampShort * ampShort +
        w.sleepDebt * debt * debt +
        w.context * _contextPenalty(action, slot.env, parent.state.s) +
        switchCost +
        anchorWakeCost;
  }

  /// Dimensionless per-slot context penalty table (× `w.context`).
  /// SLEEP in daytime is penalized unless sleep pressure is severe
  /// (S ≥ 0.75 ramping to no penalty at S = 1); SLEEP in flight carries a
  /// mild discomfort penalty (spec §2.4); SEEK at ground night (indoor
  /// 500 lux at best) is slightly discouraged; NEUTRAL carries a small
  /// baseline so decisive regimes win ties.
  double _contextPenalty(ActionType action, ContextEnv env, double sBefore) {
    return switch (action) {
      ActionType.sleep => _sleepContextPenalty(env, sBefore),
      ActionType.seekLight => env == ContextEnv.groundNight ? 0.1 : 0.0,
      ActionType.neutral => 0.02,
      _ => 0.0,
    };
  }

  double _sleepContextPenalty(ContextEnv env, double sBefore) {
    return switch (env) {
      ContextEnv.groundDay => 1.0 - ((sBefore - 0.75) / 0.25).clamp(0.0, 1.0),
      ContextEnv.inFlight => 0.25,
      ContextEnv.groundNight => 0.0,
      _ => 1.0,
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

  /// Advances a full 30-min slot in five literal 0.1 h sub-steps:
  /// melatonin PK (dose on the first sub-step), then JFK RK4 with the
  /// post-dose receptor drive, then Process S.
  EngineState _advanceSlot(
    EngineState state,
    JfkOscillator osc,
    double lux,
    bool asleep,
    double doseMg,
  ) {
    var current = state;
    for (var i = 0; i < _subStepsPerSlot; i++) {
      current = _advanceStep(current, osc, lux, asleep, i == 0 ? doseMg : 0.0);
    }
    return current;
  }

  EngineState _advanceStep(
    EngineState state,
    JfkOscillator osc,
    double lux,
    bool asleep,
    double doseMg,
  ) {
    final drive = JfkOscillator.lightDrive(state, lux);
    final withPk = _melatonin.step(state, dtH: _stepH, lightDrive: drive, oralDoseMg: doseMg);
    final next = osc.step(withPk, lux, _stepH, _melatonin.effect(withPk.melatoninH2));
    return next.copyWith(s: SleepCaffeine.advanceS(next.s, asleep, _stepH));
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

/// First slot of the effective solve horizon, shared by the solver and the
/// quick-turnaround comparator (design §5.8).
///
/// A fresh generation (including `replanFromNow` without a prior plan) never
/// emits primary blocks in the past: the horizon starts at
/// `max(floorSlot(firstDep - preDays), ceilSlot(nowUtcMs))`. A replan carrying
/// a prior plan keeps the desired pre-travel start so the prior-plan freeze
/// boundary and mismatch validation still cover the same horizon as before.
int effectiveHorizonStartMs(SolverInput input) {
  final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
  final desired = _floorSlot(input.legs.first.depUtcMs - preDays * _dayMs);
  if (input.replanFromNow && input.priorPlan != null) {
    return desired;
  }
  return math.max(desired, _ceilSlot(input.nowUtcMs));
}

/// Exclusive end of the effective solve horizon: seven days after the final
/// arrival, rounded up to the 30-minute slot grid (design §5.8).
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
    final target = _targetSpec(
      input,
      horizonStartMs,
      shiftStartMs,
      spin.bedPhase,
      spin.state.phaseRad,
    );
    final slots = _buildSlots(input, target, horizonStartMs, horizonEndMs);
    final frozen = _frozenPrefix(input, slots, horizonStartMs);
    return _Prepared._(
      input: input,
      slots: slots,
      slotStarts: [for (final s in slots) s.startMs],
      contexts: [for (final s in slots) s.env],
      initialState: spin.state,
      initialPrevAction:
          _inSleepWindow(_localMinuteOfDay(horizonStartMs, homeOffsetMin), input.profile)
          ? ActionType.sleep
          : ActionType.neutral,
      target: target,
      frozen: frozen,
      horizonStartMs: horizonStartMs,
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
    final homeOffsetMin = input.legs.first.depTzOffsetMin;
    final turnaround = describeTurnaround(input.legs);
    // Strategy delta per mode: finalDestination shifts to the final leg's
    // arrival offset; the turnaround modes shift to the turnaround
    // destination (homeAnchor reports it only as the candidate label).
    final double deltaPhi;
    if (input.targetMode == SolverTargetMode.finalDestination) {
      deltaPhi = shortestShiftDeltaPhi(homeOffsetMin, input.legs.last.arrTzOffsetMin);
    } else if (turnaround != null) {
      deltaPhi = turnaround.destinationDeltaPhi;
    } else if (input.targetMode == SolverTargetMode.shiftExcursion) {
      throw ArgumentError(
        'shiftExcursion target mode requires a round-trip turnaround '
        '(final arrival within +/-1 h of origin with a far destination); '
        'got a trip ending at ${input.legs.last.arrTzOffsetMin} from origin '
        'offset $homeOffsetMin',
      );
    } else {
      // homeAnchor without a turnaround: home-locked target, no business
      // window; strategy delta falls back to the final destination.
      deltaPhi = shortestShiftDeltaPhi(homeOffsetMin, input.legs.last.arrTzOffsetMin);
    }
    return _TargetSpec(
      phi0: phi0,
      horizonStartMs: horizonStartMs,
      shiftStartMs: shiftStartMs,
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
  ) {
    final slots = <_Slot>[];
    for (var startMs = horizonStartMs; startMs < horizonEndMs; startMs += _slotMs) {
      slots.add(_buildSlot(input, target, startMs));
    }
    return slots;
  }

  static _Slot _buildSlot(SolverInput input, _TargetSpec target, int startMs) {
    final (lat, lon) = _groundCoords(input, startMs);
    final slotUtc = DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true);
    final env = ContextMask.forSlot(slotUtc: slotUtc, legs: input.legs, lat: lat, lon: lon);
    final elevationDeg = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: startMs);
    final bounds = ContextMask.luxBounds(env, elevationDeg: elevationDeg);
    final targetStart = _targetPhaseAt(target, startMs);
    final hoursToBed = _hoursUntilPhase(targetStart, target.bedPhase);
    return _Slot(
      startMs: startMs,
      env: env,
      seekLux: bounds.maxLux,
      avoidLux: bounds.avoidLightFloorLux > 0 ? bounds.avoidLightFloorLux : bounds.minLux,
      avoidFloorLux: bounds.avoidLightFloorLux,
      neutralLux: math.min(math.max(bounds.minLux, 100), bounds.maxLux),
      targetPhaseStart: targetStart,
      targetPhaseEnd: _targetPhaseAt(target, startMs + _slotMs),
      doseMg: hoursToBed * _hourMs <= _melatoninDoseCapMs ? 3.0 : 0.5,
      anchorBusinessWake: _isAnchorBusinessWake(target, startMs),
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
    return switch (target.mode) {
      SolverTargetMode.finalDestination =>
        _rampFractionBetween(tMs, target.shiftStartMs, target.rampEndMs) * target.deltaPhi,
      SolverTargetMode.homeAnchor => 0.0,
      SolverTargetMode.shiftExcursion =>
        target.deltaPhi *
            (_rampFractionBetween(tMs, target.shiftStartMs, target.excursionRampUpEndMs) -
                _rampFractionBetween(tMs, target.turnaround!.returnDepartureMs, target.rampEndMs)),
    };
  }

  static double _rampFractionBetween(int tMs, int startMs, int endMs) {
    if (tMs <= startMs) {
      return 0;
    }
    if (tMs >= endMs) {
      return 1;
    }
    return (tMs - startMs) / (endMs - startMs);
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
    var p = 0;
    for (var i = 0; i < count; i++) {
      final slotStart = slots[i].startMs;
      while (p < priorPrimaries.length && priorPrimaries[p].endUtcMs <= slotStart) {
        p++;
      }
      if (p >= priorPrimaries.length || priorPrimaries[p].startUtcMs > slotStart) {
        throw PriorPlanMismatchError(
          'prior plan does not cover slot starting $slotStart (new horizon predates '
          'prior coverage or has a gap); regenerate the plan from scratch',
        );
      }
      actions[i] = priorPrimaries[p].type;
      doses[i] = _priorDoseAt(input.priorPlan!, slotStart);
    }
    return _FrozenPrefix(actions: actions, doses: doses, count: count, boundaryMs: boundaryMs);
  }

  static double _priorDoseAt(PlanResult prior, int slotStartMs) {
    for (final block in prior.blocks) {
      if (block.type == ActionType.melatonin && block.startUtcMs == slotStartMs) {
        return block.doseMgMin ?? 0;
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
