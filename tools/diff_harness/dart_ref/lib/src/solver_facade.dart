import 'dart:isolate';

import 'package:circadian_engine_dart_ref/src/beam_search_solver.dart';
import 'package:circadian_engine_dart_ref/src/hierarchical_solver.dart';
import 'package:circadian_engine_dart_ref/src/models.dart';
import 'package:circadian_engine_dart_ref/src/quick_turnaround.dart';
import 'package:circadian_engine_dart_ref/src/trip_segments.dart';

/// One segment's slice of a trip plan (design §9a segment rule: one plan
/// per segment, circadian state chaining segment → segment).
///
/// [plan] contains exactly the blocks and checkpoints of the whole-trip
/// solve that fall in this segment's time range (see [solveTrip] for the
/// boundary rule) and carries the trip-level [PlanResult.strategy], so
/// persistence/notifications can key rows to the owning segment while the
/// stitched plan stays the single source of trajectory truth.
class SegmentPlan {
  const new({required this.segment, required this.plan});

  final TripSegment segment;
  final PlanResult plan;

  /// First primary block start of this slice.
  int get startMs => plan.blocks.where((b) => b.priority == 1).first.startUtcMs;

  /// Last primary block end of this slice.
  int get endMs => plan.blocks.where((b) => b.priority == 1).last.endUtcMs;
}

/// Whole-trip result: per-segment plans plus the stitched single plan.
///
/// Shape decision (documented builder call): [solveTrip] solves the trip
/// once as a single continuous horizon — so circadian state chains across
/// segment boundaries by construction, with no spin-up reset — and then
/// slices that one trajectory into per-segment [SegmentPlan]s. Segments
/// are therefore never re-solved independently (the beam has no
/// initial-state injection; an independent re-solve would silently
/// restart from the habitual baseline and break chaining).
///
/// Consumers: Task 7 persistence stores one `circadian_plans` row per
/// [SegmentPlan]; Task 10's timeline stitches [segments] (or reads
/// [stitchedPlan] directly — both are the same trajectory).
class SegmentedPlanResult {
  const new({required this.segments, required this.stitchedPlan, this.quickTurnaroundEvaluation});

  final List<SegmentPlan> segments;

  /// The whole-trip plan exactly as a single-horizon solve produced it:
  /// concatenating the segment slices reproduces its blocks/checkpoints.
  final PlanResult stitchedPlan;

  /// Comparator outcome when this trip ran the §2.5 dual simulation
  /// (eligible quick turnaround), else null.
  final QuickTurnaroundEvaluation? quickTurnaroundEvaluation;

  Strategy get strategy => stitchedPlan.strategy;
  List<ActionBlock> get blocks => stitchedPlan.blocks;
  List<StateCheckpoint> get checkpoints => stitchedPlan.checkpoints;
  List<String> get clinicalWarnings => stitchedPlan.clinicalWarnings;
}

/// Synchronous engine entry point for a whole trip ([SolverInput] legs).
///
/// Mode resolution, in precedence order:
/// 1. An explicit non-default `input.targetMode` is honoured as a single
///    whole-trip solve (escape hatch; no comparator runs).
/// 2. A quick-turnaround-eligible trip runs the §2.5 comparator
///    ([compareQuickTurnaround]) across the whole trip — the integration
///    window (first departure → return + 72 h) spans segment boundaries
///    by design — and ships the winning candidate.
/// 3. A round trip with a longer destination stay ships the
///    [SolverTargetMode.shiftExcursion] plan (shift there, back on return).
/// 4. Everything else ships the default final-destination solve —
///    including multi-stop round trips outside the single-destination
///    quick-turnaround scope ([describeTurnaround] returns null for
///    them; they get no excursion target and no comparator, by design).
///
/// The winner is then sliced into FR-05 segments (see [SegmentedPlanResult]).
SegmentedPlanResult solveTrip(SolverInput input) {
  final evaluation = _maybeEvaluate(input);
  final whole = evaluation?.plan ?? _solveWholeTrip(input, evaluation);
  return _sliceSegments(input, whole, evaluation);
}

QuickTurnaroundEvaluation? _maybeEvaluate(SolverInput input) {
  if (input.targetMode != SolverTargetMode.finalDestination) {
    return null;
  }
  if (!isQuickTurnaroundCandidate(input.legs)) {
    return null;
  }
  return compareQuickTurnaround(input);
}

PlanResult _solveWholeTrip(SolverInput input, QuickTurnaroundEvaluation? evaluation) {
  const solver = HierarchicalCircadianSolver();
  if (input.targetMode != SolverTargetMode.finalDestination) {
    return solver.solve(input);
  }
  if (describeTurnaround(input.legs) != null) {
    // Long-stay round trip (ineligible only because stay > 72 h).
    return solver.solve(input, overrideMode: SolverTargetMode.shiftExcursion);
  }
  return solver.solve(input);
}

/// Slices [whole] into per-segment plans. Segment boundaries sit at the
/// primary-block start nearest each >36 h layover midpoint (floored to a
/// 15-min slot first): boundaries are block starts, so no primary block is
/// ever split, segment slices tile the horizon, and overlay markers are
/// owned by the segment containing their start instant.
SegmentedPlanResult _sliceSegments(
  SolverInput input,
  PlanResult whole,
  QuickTurnaroundEvaluation? evaluation,
) {
  final tripSegments = splitTripSegments(input.legs);
  final primaries = whole.blocks.where((b) => b.priority == 1).toList()
    ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  final horizonStartMs = primaries.first.startUtcMs;
  final horizonEndMs = primaries.last.endUtcMs;
  final boundaries = _segmentBoundaries(tripSegments, primaries);
  final bounds = [horizonStartMs, ...boundaries, horizonEndMs];
  return SegmentedPlanResult(
    segments: [
      for (var i = 0; i < tripSegments.length; i++)
        SegmentPlan(
          segment: tripSegments[i],
          plan: _sliceRange(whole, bounds[i], bounds[i + 1], i == 0),
        ),
    ],
    stitchedPlan: whole,
    quickTurnaroundEvaluation: evaluation,
  );
}

List<int> _segmentBoundaries(List<TripSegment> segments, List<ActionBlock> primaries) {
  final boundaries = <int>[];
  for (var i = 0; i + 1 < segments.length; i++) {
    final layoverMidMs = (segments[i].lastArrivalMs + segments[i + 1].firstDepartureMs) ~/ 2;
    final floored = (layoverMidMs ~/ 900000) * 900000;
    boundaries.add(_blockStartAtOrAfter(primaries, floored));
  }
  return boundaries;
}

int _blockStartAtOrAfter(List<ActionBlock> primaries, int ms) {
  for (final b in primaries) {
    if (b.startUtcMs >= ms) {
      return b.startUtcMs;
    }
  }
  return primaries.last.endUtcMs;
}

PlanResult _sliceRange(PlanResult whole, int startMs, int endMs, bool isFirst) {
  final blocks = whole.blocks.where((b) => b.startUtcMs >= startMs && b.startUtcMs < endMs).toList()
    ..sort(_compareBlocks);
  final checkpoints = whole.checkpoints
      .where(
        (c) =>
            (isFirst ? c.timestampUtcMs >= startMs : c.timestampUtcMs > startMs) &&
            c.timestampUtcMs <= endMs,
      )
      .toList();
  return PlanResult(
    blocks: blocks,
    checkpoints: checkpoints,
    strategy: whole.strategy,
    solvedDeltaPhiRad: whole.solvedDeltaPhiRad,
    clinicalWarnings: whole.clinicalWarnings,
    requestedHorizonStartUtcMs: whole.requestedHorizonStartUtcMs,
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

/// Computes the whole-trip plan off the UI isolate (spec §5.4 pattern).
///
/// Isolate contract: [input] must be sendable — every [SolverInput] field
/// is plain immutable data (profile/legs/weights/enums and a map of
/// [AirportLocation]s, plus an optional plain engine [PlanResult] as
/// `priorPlan`); no closures, streams, sockets, or Flutter objects may be
/// smuggled in. The isolate receives a copy; inputs are treated as
/// immutable and the solver never mutates them. Returns the stitched
/// whole-trip plan (see [SegmentedPlanResult.stitchedPlan]); use
/// [computeTripPlanOffline] when per-segment plans are required.
Future<PlanResult> computePlanOffline(SolverInput input) async {
  final result = await computeTripPlanOffline(input);
  return result.stitchedPlan;
}

/// Segmented variant of [computePlanOffline] (same isolate contract):
/// runs [solveTrip] in a background isolate and returns the per-segment
/// plans with the stitched whole-trip plan.
Future<SegmentedPlanResult> computeTripPlanOffline(SolverInput input) {
  return Isolate.run(() => solveTrip(input));
}
