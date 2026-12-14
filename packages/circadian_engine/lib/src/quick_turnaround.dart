import 'dart:math' as math;

import 'package:circadian_engine/src/beam_search_solver.dart';
import 'package:circadian_engine/src/models.dart';
import 'package:circadian_engine/src/sleep_caffeine.dart';
import 'package:circadian_engine/src/trip_segments.dart';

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

/// Anchor-selection threshold (spec §2.5 / FR-14): Home-Anchor ships iff
/// `M_anchor < 0.85 * M_shift` (at least 15% lower integrated misalignment).
const double quickTurnaroundAnchorRatioThreshold = 0.85;

const _slotMs = 1800000;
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
/// [SolverTargetMode.homeAnchor] (φ_target home-locked plus the
/// 09:00–18:00 destination wakefulness penalty). Costs are
/// [integratedMisalignmentTotal] over first-departure → return+72 h.
///
/// Winner selection: [QuickTurnaroundOverride.forceAnchor] /
/// [QuickTurnaroundOverride.forceShift] from [override] (or the input's
/// flag when [override] is null) ships that candidate; auto ships Anchor
/// iff `M_anchor < 0.85 * M_shift`.
QuickTurnaroundEvaluation compareQuickTurnaround(
  SolverInput input, {
  QuickTurnaroundOverride? override,
  CircadianBeamSolver solver = const CircadianBeamSolver(),
}) {
  final shape = describeTurnaround(input.legs);
  if (shape == null || shape.stayMs > quickTurnaroundMaxStayMs) {
    return QuickTurnaroundEvaluation(
      eligible: false,
      strategy: _directionStrategy(input, shape),
      shape: shape,
    );
  }
  final shiftRaw = solver.solve(solverInputWithTargetMode(input, SolverTargetMode.shiftExcursion));
  final anchorRaw = solver.solve(solverInputWithTargetMode(input, SolverTargetMode.homeAnchor));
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

PlanResult _relabel(PlanResult plan, Strategy strategy) {
  if (plan.strategy == strategy) {
    return plan;
  }
  return PlanResult(blocks: plan.blocks, checkpoints: plan.checkpoints, strategy: strategy);
}

/// §2.5 strategy for [input] (convenience over [compareQuickTurnaround]
/// for callers that need only the badge; note eligible trips pay for both
/// solver runs — the facade uses the full evaluation instead).
Strategy evaluateQuickTurnaround(
  SolverInput input, {
  QuickTurnaroundOverride? override,
  CircadianBeamSolver solver = const CircadianBeamSolver(),
}) {
  return compareQuickTurnaround(input, override: override, solver: solver).strategy;
}

/// 7-day integrated misalignment `M_total` (spec §2.5):
///
/// ```text
/// M = ∫[dep, ret+72h] ( angdist(φ(t), φ_env(t))
///                      + λ · DaytimeSleepiness(t) ) dt      [rad·h]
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
double integratedMisalignmentTotal(PlanResult plan, SolverInput input) {
  final legs = input.legs;
  final shape = describeTurnaround(legs);
  final homeOffsetMin = legs.first.depTzOffsetMin;
  final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
  final horizonStartMs = _floorSlot(legs.first.depUtcMs - preDays * _dayMs);
  final phi0 = spinUpCircadian(
    profile: input.profile,
    homeOffsetMin: homeOffsetMin,
    horizonStartMs: horizonStartMs,
  ).state.phaseRad;
  final windowStartMs = legs.first.depUtcMs;
  final windowEndMs = legs.last.arrUtcMs + 72 * _hourMs;
  var total = 0.0;
  for (final cp in plan.checkpoints) {
    if (cp.timestampUtcMs <= windowStartMs || cp.timestampUtcMs > windowEndMs) {
      continue;
    }
    total += _integrandAt(cp, input, shape, phi0, horizonStartMs) * 1.0;
  }
  return total;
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

int _floorSlot(int ms) => (ms ~/ _slotMs) * _slotMs;
