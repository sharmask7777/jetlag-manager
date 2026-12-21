import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/src/beam_search_solver.dart';
import 'package:circadian_engine_dart_ref/src/hierarchical_solver.dart';
import 'package:circadian_engine_dart_ref/src/models.dart';
import 'package:circadian_engine_dart_ref/src/sleep_caffeine.dart';
import 'package:circadian_engine_dart_ref/src/sleep_policy.dart';
import 'package:circadian_engine_dart_ref/src/trip_segments.dart';

/// Weight of the daytime-sleepiness term in the §2.5 integrated
/// misalignment (radians per unit effective sleep pressure).
///
/// Calibration (builder call, design §9a): one hour of phase error is
/// `2π/24 ≈ 0.262` rad of angular misalignment. Maximum daytime
/// sleepiness (`S_eff = 1`, fully sleep-pressured while awake in local
/// daytime) is weighted as a 2 h phase error — severe but not worse than
/// the multi-hour phase errors a long-haul shift/recovery cycle creates —
/// giving `λ = 2 · 2π/24 = π/6 ≈ 0.5236`. At the 5 h LHR→JFK offset the
/// phase term peaks at 1.31 rad, so the sleepiness term stays secondary
/// (<=40% of peak phase term) and cannot by itself flip the comparison.
const double quickTurnaroundLambda = math.pi / 6;

/// Weight of the rolling-24 h sleep-excess term in the §2.5 integrated
/// misalignment (radians per hour of sleep above the profile target).
///
/// Calibration (builder call, design §5.7): one hour of rolling sleep above
/// `targetSleepMin` is weighted as a 1 h phase error — the same angular
/// normalization as [quickTurnaroundLambda], `2π/24 = π/12 ≈ 0.2618` rad —
/// so a candidate cannot win merely by sleeping longer than its target. The
/// excess is measured from primary SLEEP/NAP blocks in the trailing 24 h at
/// each checkpoint and capped at the profile's `maxRolling24hSleepMs`.
const double quickTurnaroundSleepExcessWeight = math.pi / 12;

/// Anchor-selection threshold (spec §2.5 / FR-14): Home-Anchor ships iff
/// `M_anchor < 0.85 * M_shift` (at least 15% lower integrated misalignment).
const double quickTurnaroundAnchorRatioThreshold = 0.85;

const _hourMs = 3600000;
const _dayMs = 86400000;
const _businessStartMin = 540; // 09:00 local
const _businessEndMin = 1080; // 18:00 local

/// Outcome of the §2.5 dual-simulation comparison for one trip.
///
/// When [eligible] is false the comparator did not run: the plan fields
/// and costs are null and [strategy] is the trip's normal Shift strategy.
/// When eligible, [shiftPlan]/[anchorPlan] are the two candidate plans
/// relabelled with the strategy each would ship under, [plan] is the
/// winner, and the costs are the 7-day integrated misalignments.
class QuickTurnaroundEvaluation {
  const new({
    required this.eligible,
    required this.strategy,
    required this.shape,
    this.plan,
    this.shiftPlan,
    this.anchorPlan,
    this.shiftMisalignmentTotal,
    this.anchorMisalignmentTotal,
  });

  final bool eligible;

  /// Strategy the trip ships under (winner, or normal Shift if ineligible).
  final Strategy strategy;

  /// Turnaround geometry, or null for one-way / near-home trips.
  final TurnaroundShape? shape;

  /// Winning candidate plan (null when ineligible).
  final PlanResult? plan;
  final PlanResult? shiftPlan;
  final PlanResult? anchorPlan;

  /// `M_total` of the Shift plan (rad·h), null when ineligible.
  final double? shiftMisalignmentTotal;

  /// `M_total` of the Home-Anchor plan (rad·h), null when ineligible.
  final double? anchorMisalignmentTotal;

  /// `M_anchor / M_shift`, null when ineligible.
  double? get anchorToShiftRatio {
    final shift = shiftMisalignmentTotal;
    final anchor = anchorMisalignmentTotal;
    if (shift == null || anchor == null) {
      return null;
    }
    return anchor / shift;
  }
}

/// Normal Shift strategy for a trip that the comparator does not handle:
/// by turnaround destination delta for round trips, otherwise by the
/// final arrival offset (one-way convention, Task 4).
Strategy _directionStrategy(SolverInput input, TurnaroundShape? shape) {
  final homeOffsetMin = input.legs.first.depTzOffsetMin;
  final deltaPhi = shape != null
      ? shape.destinationDeltaPhi
      : shortestShiftDeltaPhi(homeOffsetMin, input.legs.last.arrTzOffsetMin);
  return shiftStrategyForDeltaPhi(deltaPhi);
}

/// Runs the §2.5 dual simulation when the trip is quick-turnaround
/// eligible (see [isQuickTurnaroundCandidate]) and returns the full
/// evaluation; otherwise returns an ineligible evaluation carrying the
/// normal Shift strategy and runs no solver at all.
///
/// The two runs share one identical [SolverInput] snapshot except for
/// `targetMode`: Shift = [SolverTargetMode.shiftExcursion] (φ_target
/// excursion to the destination and back), Anchor =
/// [SolverTargetMode.homeAnchor] (φ_target home-locked plus a hard
/// SLEEP/NAP exclusion during 09:00–18:00 destination business hours).
/// Costs are [integratedMisalignmentTotal] over first-departure →
/// return+72 h.
///
/// Winner selection: [QuickTurnaroundOverride.forceAnchor] /
/// [QuickTurnaroundOverride.forceShift] from [override] (or the input's
/// flag when [override] is null) ships that candidate; auto ships Anchor
/// iff `M_anchor < 0.85 * M_shift`.
QuickTurnaroundEvaluation compareQuickTurnaround(
  SolverInput input, {
  QuickTurnaroundOverride? override,
  HierarchicalCircadianSolver solver = const HierarchicalCircadianSolver(),
}) {
  final shape = describeTurnaround(input.legs);
  if (shape == null || shape.stayMs > quickTurnaroundMaxStayMs) {
    return QuickTurnaroundEvaluation(
      eligible: false,
      strategy: _directionStrategy(input, shape),
      shape: shape,
    );
  }
  final shiftOutcome = solver.trySolve(
    solverInputWithTargetMode(input, SolverTargetMode.shiftExcursion),
  );
  final anchorOutcome = solver.trySolve(
    solverInputWithTargetMode(input, SolverTargetMode.homeAnchor),
  );
  final shiftRaw = shiftOutcome.plan;
  final anchorRaw = anchorOutcome.plan;
  if (shiftRaw == null && anchorRaw == null) {
    throw PriorPlanMismatchError(
      shiftOutcome.mismatchReason ??
          anchorOutcome.mismatchReason ??
          'neither turnaround branch matches prior plan',
    );
  }
  if (shiftRaw == null || anchorRaw == null) {
    return _singleCompatibleEvaluation(
      input: input,
      shape: shape,
      shiftRaw: shiftRaw,
      anchorRaw: anchorRaw,
    );
  }
  final mShift = integratedMisalignmentTotal(shiftRaw, input);
  final mAnchor = integratedMisalignmentTotal(anchorRaw, input);
  final shiftPlan = _relabel(shiftRaw, shiftStrategyForDeltaPhi(shape.destinationDeltaPhi));
  final anchorPlan = _relabel(anchorRaw, Strategy.quickTurnaroundAnchor);
  final effective = override ?? input.quickTurnaroundOverride;
  final anchorChosen = switch (effective) {
    QuickTurnaroundOverride.forceAnchor => true,
    QuickTurnaroundOverride.forceShift => false,
    QuickTurnaroundOverride.auto => mAnchor < quickTurnaroundAnchorRatioThreshold * mShift,
  };
  return QuickTurnaroundEvaluation(
    eligible: true,
    strategy: anchorChosen ? Strategy.quickTurnaroundAnchor : shiftPlan.strategy,
    shape: shape,
    plan: anchorChosen ? anchorPlan : shiftPlan,
    shiftPlan: shiftPlan,
    anchorPlan: anchorPlan,
    shiftMisalignmentTotal: mShift,
    anchorMisalignmentTotal: mAnchor,
  );
}

QuickTurnaroundEvaluation _singleCompatibleEvaluation({
  required SolverInput input,
  required TurnaroundShape shape,
  PlanResult? shiftRaw,
  PlanResult? anchorRaw,
}) {
  if (anchorRaw != null) {
    final anchorPlan = _relabel(anchorRaw, Strategy.quickTurnaroundAnchor);
    return QuickTurnaroundEvaluation(
      eligible: true,
      strategy: Strategy.quickTurnaroundAnchor,
      shape: shape,
      plan: anchorPlan,
      anchorPlan: anchorPlan,
      anchorMisalignmentTotal: integratedMisalignmentTotal(anchorRaw, input),
    );
  }
  final shiftPlan = _relabel(shiftRaw!, shiftStrategyForDeltaPhi(shape.destinationDeltaPhi));
  return QuickTurnaroundEvaluation(
    eligible: true,
    strategy: shiftPlan.strategy,
    shape: shape,
    plan: shiftPlan,
    shiftPlan: shiftPlan,
    shiftMisalignmentTotal: integratedMisalignmentTotal(shiftRaw, input),
  );
}

PlanResult _relabel(PlanResult plan, Strategy strategy) {
  if (plan.strategy == strategy) {
    return plan;
  }
  return PlanResult(
    blocks: plan.blocks,
    checkpoints: plan.checkpoints,
    strategy: strategy,
    solvedDeltaPhiRad: plan.solvedDeltaPhiRad,
    clinicalWarnings: plan.clinicalWarnings,
    requestedHorizonStartUtcMs: plan.requestedHorizonStartUtcMs,
  );
}

/// §2.5 strategy for [input] (convenience over [compareQuickTurnaround]
/// for callers that need only the badge; note eligible trips pay for both
/// solver runs — the facade uses the full evaluation instead).
Strategy evaluateQuickTurnaround(
  SolverInput input, {
  QuickTurnaroundOverride? override,
  HierarchicalCircadianSolver solver = const HierarchicalCircadianSolver(),
}) {
  return compareQuickTurnaround(input, override: override, solver: solver).strategy;
}

/// 7-day integrated misalignment `M_total` (spec §2.5):
///
/// ```text
/// M = ∫[dep, ret+72h] ( angdist(φ(t), φ_env(t))
///                      + λ · DaytimeSleepiness(t)
///                      + w_sleep · max(0, rollingSleepH(t) − targetSleepH) ) dt
///                                                                  [rad·h]
/// ```
///
/// Definitions (builder calls, documented):
/// * Window: first departure → final arrival + 72 h. The integral is a
///   rectangle sum over the plan's hourly checkpoints with timestamps in
///   `(dep, ret+72h]`, each weighted 1 h (the §3.2 checkpoint cadence).
/// * `φ_env(t)`: phase of a clock entrained to the traveller's current
///   local schedule. It follows the home schedule before the outbound
///   arrival at the turnaround destination, the destination schedule
///   (home phase shifted by the destination delta) from that arrival
///   until the final arrival, and the home schedule afterwards. The home
///   schedule itself is the solver's: `φ_home(t) = φ0 − 2π(t − horizon)/24h`
///   with `φ0` from the shared 14-day spin-up ([spinUpCircadian]) at the
///   solver horizon start (first departure − pre-travel days, floored).
/// * `DaytimeSleepiness(t)`: effective sleep pressure
///   `S_eff = SleepCaffeine.effectiveSleepPressure(S, C)` from the
///   checkpoint state (beam plans carry `C = 0`, so `S_eff = S`), counted
///   only when the local clock at the current location reads
///   09:00–18:00; zero at other local times.
/// * `rollingSleepH(t)`: hours of primary SLEEP/NAP blocks overlapping
///   `(t − 24 h, t]`, using [sleepBudgetForWindow] from the profile and
///   `targetSleepH = targetSleepMin / 60`; capped at the profile's
///   `maxRolling24hSleepMs` before taking the excess. The excess term is a
///   soft comparator calibration ([quickTurnaroundSleepExcessWeight]).
double integratedMisalignmentTotal(PlanResult plan, SolverInput input) {
  final legs = input.legs;
  final shape = describeTurnaround(legs);
  final homeOffsetMin = legs.first.depTzOffsetMin;
  final horizonStartMs = effectiveHorizonStartMs(input);
  final phi0 = baselineInitialState(
    profile: input.profile,
    homeOffsetMin: homeOffsetMin,
    horizonStartMs: horizonStartMs,
  ).state.phaseRad;
  final windows = _primarySleepWindows(plan.blocks);
  final budget = sleepBudgetForWindow(
    sleepStartMin: input.profile.sleepStartMin,
    sleepEndMin: input.profile.sleepEndMin,
  );
  final targetSleepH = budget.targetSleepMin / 60;
  final capSleepH = budget.maxRolling24hSleepMs / _hourMs;
  final windowStartMs = legs.first.depUtcMs;
  final windowEndMs = legs.last.arrUtcMs + 72 * _hourMs;
  var total = 0.0;
  for (final cp in plan.checkpoints) {
    if (cp.timestampUtcMs <= windowStartMs || cp.timestampUtcMs > windowEndMs) {
      continue;
    }
    final excess = _sleepExcessCost(
      cp.timestampUtcMs,
      windows,
      targetSleepH: targetSleepH,
      capSleepH: capSleepH,
    );
    total += (_integrandAt(cp, input, shape, phi0, horizonStartMs) + excess) * 1.0;
  }
  return total;
}

List<({int startMs, int endMs})> _primarySleepWindows(List<ActionBlock> blocks) {
  final windows = <({int startMs, int endMs})>[];
  for (final block in blocks) {
    if (block.priority != 1 || block.endUtcMs <= block.startUtcMs) {
      continue;
    }
    if (block.type != ActionType.sleep && block.type != ActionType.nap) {
      continue;
    }
    windows.add((startMs: block.startUtcMs, endMs: block.endUtcMs));
  }
  windows.sort((a, b) => a.startMs.compareTo(b.startMs));
  return windows;
}

double _sleepExcessCost(
  int tsMs,
  List<({int startMs, int endMs})> windows, {
  required double targetSleepH,
  required double capSleepH,
}) {
  final rollingSleepH = _rollingSleepHAt(tsMs, windows, capSleepH);
  return quickTurnaroundSleepExcessWeight * math.max(0.0, rollingSleepH - targetSleepH);
}

double _rollingSleepHAt(int tsMs, List<({int startMs, int endMs})> windows, double capSleepH) {
  final windowStartMs = tsMs - _dayMs;
  var overlapMs = 0;
  for (final w in windows) {
    if (w.endMs <= windowStartMs) {
      continue;
    }
    if (w.startMs >= tsMs) {
      break;
    }
    final start = math.max(w.startMs, windowStartMs);
    final end = math.min(w.endMs, tsMs);
    if (end > start) {
      overlapMs += end - start;
    }
  }
  return math.min(capSleepH, overlapMs / _hourMs);
}

double _integrandAt(
  StateCheckpoint cp,
  SolverInput input,
  TurnaroundShape? shape,
  double phi0,
  int horizonStartMs,
) {
  final ts = cp.timestampUtcMs;
  final offsetMin = _envOffsetAt(ts, shape, input.legs.first.depTzOffsetMin);
  final homePhase = _wrapPi(phi0 - 2 * math.pi * (ts - horizonStartMs) / _dayMs);
  final destDelta = shape?.destinationDeltaPhi ?? 0.0;
  final envPhase = offsetMin == shape?.destinationOffsetMin
      ? _wrapPi(homePhase + destDelta)
      : homePhase;
  final angDist = _wrapPi(cp.state.phaseRad - envPhase).abs();
  final sleepiness = _daytimeSleepiness(cp, offsetMin);
  return angDist + quickTurnaroundLambda * sleepiness;
}

/// Environment offset at [tsMs]: destination offset while away (outbound
/// arrival → final arrival), home offset otherwise. Without a turnaround
/// shape the environment is the home schedule throughout (delta zero),
/// which keeps the integral well-defined for arbitrary solver plans.
int _envOffsetAt(int tsMs, TurnaroundShape? shape, int homeOffsetMin) {
  if (shape == null) {
    return homeOffsetMin;
  }
  if (tsMs >= shape.outboundArrivalMs && tsMs < shape.finalArrivalMs) {
    return shape.destinationOffsetMin;
  }
  return homeOffsetMin;
}

double _daytimeSleepiness(StateCheckpoint cp, int offsetMin) {
  final localMinute = _localMinuteOfDay(cp.timestampUtcMs, offsetMin);
  if (localMinute < _businessStartMin || localMinute >= _businessEndMin) {
    return 0;
  }
  return SleepCaffeine.effectiveSleepPressure(cp.state.s, cp.state.caffeineMgL);
}

double _wrapPi(double angleRad) {
  final wrapped = angleRad % (2 * math.pi);
  return wrapped > math.pi ? wrapped - 2 * math.pi : wrapped;
}

int _localMinuteOfDay(int utcMs, int offsetMin) {
  final m = ((utcMs + offsetMin * 60000) ~/ 60000) % 1440;
  return m < 0 ? m + 1440 : m;
}
