import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/src/models.dart';

/// Layover length that splits a trip into distinct segments (FR-05):
/// strictly greater than 36 h splits; exactly 36 h does not.
const int segmentSplitLayoverMs = 36 * 3600000;

/// Maximum destination stay for quick-turnaround eligibility (FR-14 / §2.5).
const int quickTurnaroundMaxStayMs = 72 * 3600000;

/// |final offset − origin offset| tolerance for "returns to origin
/// timezone" (FR-14: within ±1 hour).
const int quickTurnaroundReturnToleranceMin = 60;

/// A "far destination" is more than this many minutes (shortest-path) from
/// the home offset. A round trip whose farthest point is within ±1 h is an
/// ordinary short hop, not a quick turnaround.
const int _farDestinationMinOffsetMin = 60;

/// Segment kinds persisted per plan row (spec §3.2 `circadian_plans`).
enum SegmentType {
  outbound(dbValue: 'OUTBOUND'),
  stopover(dbValue: 'STOPOVER'),
  homebound(dbValue: 'HOMEBOUND');

  new({required this.dbValue});

  final String dbValue;
}

/// One contiguous run of legs forming a single segment (FR-05).
///
/// Segments are runs of [FlightLegUtc] in trip order: a new segment starts
/// after every layover exceeding [segmentSplitLayoverMs]. A single-segment
/// trip is [SegmentType.outbound]; in a multi-segment trip the first is
/// outbound, the last homebound, and every middle segment is a stopover.
class TripSegment {
  new({required this.index, required this.type, required List<FlightLegUtc> legs})
    : legs = List.unmodifiable(legs);

  final int index;
  final SegmentType type;
  final List<FlightLegUtc> legs;

  int get firstDepartureMs => legs.first.depUtcMs;
  int get lastArrivalMs => legs.last.arrUtcMs;
}

/// Splits [legs] (precondition: non-empty, sorted, non-overlapping — the
/// shape `SolverInput` validates) into FR-05 segments.
List<TripSegment> splitTripSegments(List<FlightLegUtc> legs) {
  if (legs.isEmpty) {
    throw ArgumentError.value(legs, 'legs', 'at least one flight leg is required');
  }
  final runs = <List<FlightLegUtc>>[];
  var current = <FlightLegUtc>[legs.first];
  for (var i = 1; i < legs.length; i++) {
    final layoverMs = legs[i].depUtcMs - legs[i - 1].arrUtcMs;
    if (layoverMs > segmentSplitLayoverMs) {
      runs.add(current);
      current = <FlightLegUtc>[];
    }
    current.add(legs[i]);
  }
  runs.add(current);
  return [
    for (var i = 0; i < runs.length; i++)
      TripSegment(index: i, type: _segmentTypeFor(i, runs.length), legs: runs[i]),
  ];
}

SegmentType _segmentTypeFor(int index, int count) {
  if (count <= 1 || index == 0) {
    return SegmentType.outbound;
  }
  return index == count - 1 ? SegmentType.homebound : SegmentType.stopover;
}

/// Signed shortest-path phase shift (radians) that takes a clock entrained
/// at [homeOffsetMin] to the same local clock time at [destOffsetMin]:
/// the CBTmin UTC instant moves by `-(dest - home)` minutes, normalized to
/// the shortest angular path. Positive means delay (westward), negative
/// advance (eastward) — the Task 4 solver convention.
double shortestShiftDeltaPhi(int homeOffsetMin, int destOffsetMin) {
  final rawShiftMin = -(destOffsetMin - homeOffsetMin);
  final shiftMin = ((rawShiftMin + 720) % 1440) - 720;
  return 2 * math.pi * shiftMin / 1440;
}

/// Shift strategy for a signed destination delta (Task 4 convention:
/// positive delta delays; the zero tie reports advance).
Strategy shiftStrategyForDeltaPhi(double deltaPhi) {
  return deltaPhi > 0 ? Strategy.shiftDelay : Strategy.shiftAdvance;
}

/// Pre-travel target-shift slew cap (hours per day).
const double maxPreTravelShiftRateHPerDay = 1;

/// Post-departure modeled advance/delay slew cap (hours per day).
const double maxModeledShiftRateHPerDay = 1.5;

/// Cumulative target-shift hours permitted by [tMs] under the Module 5
/// Practicality Filter slew caps: at most [maxPreTravelShiftRateHPerDay]
/// before [departureMs] and at most [maxModeledShiftRateHPerDay] after it.
/// Callers divide by the total shift to obtain a [0, 1] ramp fraction.
double cumulativeAllowedShiftH({required int tMs, required int startMs, required int departureMs}) {
  if (tMs <= startMs) {
    return 0;
  }
  const hourMs = 3600000;
  final preEnd = departureMs > startMs ? math.min(tMs, departureMs) : startMs;
  final preHours = math.max(0, preEnd - startMs) / hourMs;
  var allowedH = preHours * maxPreTravelShiftRateHPerDay / 24;
  final postStart = math.max(departureMs, startMs);
  if (tMs > postStart) {
    final postHours = (tMs - postStart) / hourMs;
    allowedH += postHours * maxModeledShiftRateHPerDay / 24;
  }
  return allowedH;
}

/// Shape of a round trip's far-destination turnaround, when one exists
/// under the single-destination scope of [describeTurnaround].
///
/// [destinationOffsetMin] is the arrival offset of the destination
/// leg (farthest from home, last winning ties), so connection hubs at
/// the destination's own offset resolve to the final arrival there.
/// [stayMs] is the ground time at that
/// destination between its arrival and the next departure.
class TurnaroundShape {
  const new({
    required this.homeOffsetMin,
    required this.destinationOffsetMin,
    required this.destinationDeltaPhi,
    required this.outboundArrivalMs,
    required this.returnDepartureMs,
    required this.finalArrivalMs,
    required this.stayMs,
  });

  final int homeOffsetMin;
  final int destinationOffsetMin;

  /// Signed shortest-path shift from home to destination (radians).
  final double destinationDeltaPhi;

  /// Arrival instant at the destination (end of the outbound travel).
  final int outboundArrivalMs;

  /// First departure instant after arriving at the destination.
  final int returnDepartureMs;

  /// Arrival instant of the final leg (back within ±1 h of home).
  final int finalArrivalMs;

  /// Ground stay at the destination: returnDeparture − outboundArrival.
  final int stayMs;
}

/// Describes the turnaround of [legs], or null when the trip is not a
/// round trip with a far destination: fewer than two legs, the final
/// arrival is more than ±1 h from the origin offset, or no leg arrival
/// is more than ±1 h from home.
///
/// **SCOPE RESTRICTION (fix round 1, option b — loud by design):** the
/// §2.5 model (single φ_target excursion, single φ_env destination,
/// single anchor business window) is defined for trips with exactly ONE
/// far destination region. A trip describes a turnaround only when:
///
/// * arrivals up to the destination move monotonically along the
///   shortest home→destination offset arc (intermediate far arrivals
///   are en-route transit hubs — e.g. BLR→LHR→JFK — never a detour, an
///   overshoot past the destination, or a backtrack/re-entry);
/// * every ground stay except the destination stay (the stay after the
///   destination leg, the single destination of this model) is <=36 h
///   ([segmentSplitLayoverMs]) at *any* offset — so the destination
///   stay is the only stay that may exceed 36 h, and no second long
///   stopover (far or near-home) can hide behind it.
///
/// Multi-stop trips outside this class — a second far region, a second
/// long stay at *any* offset (near-home included), or re-entry — return
/// null here: they are not quick-turnaround candidates, `solveTrip`
/// falls back to the plain final-destination solve for them, and their
/// FR-05 segment splitting is unaffected. Generalising φ_target/φ_env
/// to per-stop trajectories was judged non-contained (solver target,
/// anchor windows, and the misalignment integral all assume one
/// destination); canonical single-destination and short-hub trips are
/// unaffected and remain correctly computed. Intermediate far arrivals
/// with stays <=36 h are transit hubs in the FR-05 sense (they do not
/// split segments), however far their offset is from home.
TurnaroundShape? describeTurnaround(List<FlightLegUtc> legs) {
  if (legs.length < 2) {
    return null;
  }
  final homeOffsetMin = legs.first.depTzOffsetMin;
  final finalOffsetMin = legs.last.arrTzOffsetMin;
  if ((finalOffsetMin - homeOffsetMin).abs() > quickTurnaroundReturnToleranceMin) {
    return null;
  }
  final index = _lastFarArrivalIndex(legs, homeOffsetMin);
  if (index == null || !_isSingleDestinationTrip(legs, homeOffsetMin, index)) {
    return null;
  }
  final outboundArrivalMs = legs[index].arrUtcMs;
  final returnDepartureMs = legs[index + 1].depUtcMs;
  return TurnaroundShape(
    homeOffsetMin: homeOffsetMin,
    destinationOffsetMin: legs[index].arrTzOffsetMin,
    destinationDeltaPhi: shortestShiftDeltaPhi(homeOffsetMin, legs[index].arrTzOffsetMin),
    outboundArrivalMs: outboundArrivalMs,
    returnDepartureMs: returnDepartureMs,
    finalArrivalMs: legs.last.arrUtcMs,
    stayMs: returnDepartureMs - outboundArrivalMs,
  );
}

/// Signed shortest-path difference `a − b` in minutes, in [−720, 720).
int _shortestOffsetDiffMin(int a, int b) => ((a - b + 720) % 1440) - 720;

/// Index of the destination leg: the arrival farthest (shortest-path)
/// from home, last one winning ties; null when no leg arrives more than
/// ±1 h from home. Farthest (not last) matters because return-path hubs
/// can themselves be far from an eastern home (LHR→BLR returns via a
/// far-from-BLR LHR arrival) without being the destination; ties go to
/// the last so same-offset second stops select the later stay — the
/// blanket 36 h rule in [_isSingleDestinationTrip] then rejects the
/// trip if the earlier same-offset stay was long.
int? _lastFarArrivalIndex(List<FlightLegUtc> legs, int homeOffsetMin) {
  int? bestIndex;
  var bestDistanceMin = _farDestinationMinOffsetMin;
  for (var i = 0; i < legs.length; i++) {
    final distanceMin = _shortestOffsetDiffMin(legs[i].arrTzOffsetMin, homeOffsetMin).abs();
    if (distanceMin > bestDistanceMin) {
      bestDistanceMin = distanceMin;
      bestIndex = i;
    } else if (bestIndex != null && distanceMin == bestDistanceMin) {
      bestIndex = i;
    }
  }
  return bestIndex;
}

/// The option-(b) gate (see [describeTurnaround]): arrivals up to the
/// destination are monotonic along the shortest home→destination arc,
/// and no non-destination ground stay exceeds 36 h.
bool _isSingleDestinationTrip(List<FlightLegUtc> legs, int homeOffsetMin, int destIndex) {
  if (!_isEnRouteMonotonic(legs, homeOffsetMin, destIndex)) {
    return false;
  }
  // Every stay other than the destination stay (after destIndex) <=36 h,
  // at any offset — a long near-home stop disqualifies just as a long
  // second far stay does.
  for (var i = 0; i + 1 < legs.length; i++) {
    if (i == destIndex) {
      continue;
    }
    if (legs[i + 1].depUtcMs - legs[i].arrUtcMs > segmentSplitLayoverMs) {
      return false;
    }
  }
  return true;
}

/// True when every arrival offset up to [destIndex] lies on the shortest
/// arc from home to the destination offset, moving monotonically toward
/// it. En-route hubs (BLR→LHR→JFK) pass; detours (offset behind home on
/// the wrong side), overshoots past the destination, and backtracks
/// (visiting then leaving the far side) fail.
bool _isEnRouteMonotonic(List<FlightLegUtc> legs, int homeOffsetMin, int destIndex) {
  final destProgress = _shortestOffsetDiffMin(legs[destIndex].arrTzOffsetMin, homeOffsetMin);
  var prevProgress = 0;
  for (var i = 0; i <= destIndex; i++) {
    final progress = _shortestOffsetDiffMin(legs[i].arrTzOffsetMin, homeOffsetMin);
    if (!_onMonotonicArc(progress, prevProgress, destProgress)) {
      return false;
    }
    prevProgress = progress;
  }
  return true;
}

bool _onMonotonicArc(int progress, int prevProgress, int destProgress) {
  if (destProgress >= 0) {
    return progress >= prevProgress && progress <= destProgress;
  }
  return progress <= prevProgress && progress >= destProgress;
}

/// Whether [legs] qualify for the §2.5 dual-simulation comparator:
/// a described turnaround (single-destination scope per
/// [describeTurnaround]) whose destination stay is <= 72 h (FR-14).
bool isQuickTurnaroundCandidate(List<FlightLegUtc> legs) {
  final shape = describeTurnaround(legs);
  return shape != null && shape.stayMs <= quickTurnaroundMaxStayMs;
}
