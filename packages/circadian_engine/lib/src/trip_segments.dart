import 'dart:math' as math;

import 'package:circadian_engine/src/models.dart';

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

/// Shape of a round trip's far-destination turnaround, when one exists.
///
/// [destinationOffsetMin] is the arrival offset (among legs that are
/// followed by another leg) farthest from home on the shortest path;
/// ties go to the last such leg, so connection hubs at the destination's
/// own offset resolve to the final arrival there. [stayMs] is the ground
/// time at that destination between its arrival and the next departure.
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
/// (with a following leg) is more than ±1 h from home.
TurnaroundShape? describeTurnaround(List<FlightLegUtc> legs) {
  if (legs.length < 2) {
    return null;
  }
  final homeOffsetMin = legs.first.depTzOffsetMin;
  final finalOffsetMin = legs.last.arrTzOffsetMin;
  if ((finalOffsetMin - homeOffsetMin).abs() > quickTurnaroundReturnToleranceMin) {
    return null;
  }
  final index = _destinationLegIndex(legs, homeOffsetMin);
  if (index == null) {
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

/// Index of the leg arriving at the far destination: among legs with a
/// following leg, the one whose arrival offset is farthest (shortest-path
/// minutes) from home, last one winning ties; must exceed the far
/// threshold, otherwise null.
int? _destinationLegIndex(List<FlightLegUtc> legs, int homeOffsetMin) {
  int? bestIndex;
  var bestDistanceMin = _farDestinationMinOffsetMin;
  for (var i = 0; i + 1 < legs.length; i++) {
    final distanceMin = ((legs[i].arrTzOffsetMin - homeOffsetMin + 720) % 1440 - 720).abs();
    if (distanceMin > bestDistanceMin) {
      bestDistanceMin = distanceMin;
      bestIndex = i;
    } else if (bestIndex != null && distanceMin == bestDistanceMin) {
      bestIndex = i;
    }
  }
  return bestIndex;
}

/// Whether [legs] qualify for the §2.5 dual-simulation comparator:
/// a described turnaround whose destination stay is <= 72 h (FR-14).
bool isQuickTurnaroundCandidate(List<FlightLegUtc> legs) {
  final shape = describeTurnaround(legs);
  return shape != null && shape.stayMs <= quickTurnaroundMaxStayMs;
}
