import 'package:jetlag_manager/core/time/tz_resolver.dart';

/// Shortest acceptable flight duration (FR-04: block `< 20 min`).
const int minFlightDurationMs = 20 * Duration.millisecondsPerMinute;

/// Longest acceptable flight duration (FR-04: block `> 22 h`).
const int maxFlightDurationMs = 22 * Duration.millisecondsPerHour;

/// Why a leg was rejected. Expected validation failures are values of this
/// enum inside [Invalid], never thrown exceptions.
enum LegInvalidReason {
  departureNonexistent,
  departureAmbiguous,
  departureUnresolvable,
  arrivalNonexistent,
  arrivalAmbiguous,
  arrivalUnresolvable,
  arrivalNotAfterDeparture,
  durationTooShort,
  durationTooLong,
}

/// Outcome of [validateLeg].
sealed class LegValidationResult {
  const new();
}

/// The leg passed every FR-04 rule. [leg] carries everything persistence
/// (Task 7) and the trip builder (Task 9) need: wall strings, IANA zones,
/// authoritative UTC instants, offsets and the tzdata stamp. Its UTC/offset
/// fields mirror the engine's `FlightLegUtc` one-to-one.
final class Valid extends LegValidationResult {
  const new({required this.leg});

  final ResolvedLeg leg;
}

/// The leg was rejected; [reason] says why and [offending] carries the
/// underlying [TzResolution] when a wall time was the problem (e.g. the
/// [AmbiguousTime] candidates the user must choose between).
final class Invalid extends LegValidationResult {
  const new({required this.reason, this.offending});

  final LegInvalidReason reason;
  final TzResolution? offending;
}

/// A flight leg with resolved UTC instants (FR-04 dual-store shape).
///
/// Field-for-field the engine's `FlightLegUtc` (origin/dest IATA, UTC ms,
/// tz offsets, tzdata version) plus the authored wall strings and IANA
/// zones that Task 7 persists alongside so legs can be re-resolved after
/// a tzdata update.
final class ResolvedLeg {
  const new({
    required this.originIata,
    required this.destIata,
    required this.depIanaTz,
    required this.depWall,
    required this.arrIanaTz,
    required this.arrWall,
    required this.depUtcMs,
    required this.arrUtcMs,
    required this.depTzOffsetMin,
    required this.arrTzOffsetMin,
    required this.tzdataVersion,
  }) : assert(arrUtcMs > depUtcMs, 'arrival must follow departure');

  final String originIata;
  final String destIata;
  final String depIanaTz;
  final String depWall;
  final String arrIanaTz;
  final String arrWall;
  final int depUtcMs;
  final int arrUtcMs;
  final int depTzOffsetMin;
  final int arrTzOffsetMin;
  final String tzdataVersion;

  double get durationH => (arrUtcMs - depUtcMs) / Duration.millisecondsPerHour;
}

sealed class _Endpoint {
  const new();
}

final class _EndpointOk extends _Endpoint {
  const new({required this.resolved});

  final Resolved resolved;
}

final class _EndpointBad extends _Endpoint {
  const new({required this.reason, required this.offending});

  final LegInvalidReason reason;
  final TzResolution offending;
}

_Endpoint _resolveEndpoint({
  required String ianaTz,
  required String wallIso,
  required String? tzdataVersion,
  required int? ambiguousChoiceUtcMs,
  required LegInvalidReason nonexistentReason,
  required LegInvalidReason ambiguousReason,
  required LegInvalidReason unresolvableReason,
}) {
  final resolution = resolveWall(ianaTz: ianaTz, wallIso: wallIso, tzdataVersion: tzdataVersion);
  return switch (resolution) {
    Resolved() => _EndpointOk(resolved: resolution),
    NonexistentTime() => _EndpointBad(reason: nonexistentReason, offending: resolution),
    InvalidTime() => _EndpointBad(reason: unresolvableReason, offending: resolution),
    AmbiguousTime() => _ambiguousEndpoint(
      resolution: resolution,
      wallIso: wallIso,
      tzdataVersion: tzdataVersion,
      choiceUtcMs: ambiguousChoiceUtcMs,
      ambiguousReason: ambiguousReason,
    ),
  };
}

_Endpoint _ambiguousEndpoint({
  required AmbiguousTime resolution,
  required String wallIso,
  required String? tzdataVersion,
  required int? choiceUtcMs,
  required LegInvalidReason ambiguousReason,
}) {
  final choice = choiceUtcMs;
  if (choice == null || !resolution.candidatesUtcMs.contains(choice)) {
    return _EndpointBad(reason: ambiguousReason, offending: resolution);
  }
  // Invariant: the resolver only returns AmbiguousTime for a well-formed
  // wall time, so the timeline lookup cannot be null here.
  final timelineMs = parseWallTimelineMs(wallIso)!;
  return _EndpointOk(
    resolved: Resolved(
      utcMs: choice,
      offsetMin: (timelineMs - choice) ~/ Duration.millisecondsPerMinute,
      tzdataVersion: tzdataVersion ?? bundledTzdataVersion,
    ),
  );
}

/// Validates one flight leg against FR-04 and resolves both endpoints
/// against the bundled tzdata.
///
/// Rules, in precedence order: endpoints must resolve (DST gaps rejected;
/// DST overlaps rejected unless the caller disambiguates via
/// [depAmbiguousChoiceUtcMs]/[arrAmbiguousChoiceUtcMs] with one of the
/// [AmbiguousTime.candidatesUtcMs]), arrival must follow departure, and
/// the flight duration must lie within [minFlightDurationMs] ..
/// [maxFlightDurationMs] inclusive.
LegValidationResult validateLeg({
  required String originIata,
  required String destIata,
  required String depIanaTz,
  required String depLocalWall,
  required String arrIanaTz,
  required String arrLocalWall,
  String? tzdataVersion,
  int? depAmbiguousChoiceUtcMs,
  int? arrAmbiguousChoiceUtcMs,
}) {
  final Resolved depResolved;
  switch (_resolveEndpoint(
    ianaTz: depIanaTz,
    wallIso: depLocalWall,
    tzdataVersion: tzdataVersion,
    ambiguousChoiceUtcMs: depAmbiguousChoiceUtcMs,
    nonexistentReason: LegInvalidReason.departureNonexistent,
    ambiguousReason: LegInvalidReason.departureAmbiguous,
    unresolvableReason: LegInvalidReason.departureUnresolvable,
  )) {
    case _EndpointOk(:final resolved):
      depResolved = resolved;
    case _EndpointBad(:final reason, :final offending):
      return Invalid(reason: reason, offending: offending);
  }
  final Resolved arrResolved;
  switch (_resolveEndpoint(
    ianaTz: arrIanaTz,
    wallIso: arrLocalWall,
    tzdataVersion: tzdataVersion,
    ambiguousChoiceUtcMs: arrAmbiguousChoiceUtcMs,
    nonexistentReason: LegInvalidReason.arrivalNonexistent,
    ambiguousReason: LegInvalidReason.arrivalAmbiguous,
    unresolvableReason: LegInvalidReason.arrivalUnresolvable,
  )) {
    case _EndpointOk(:final resolved):
      arrResolved = resolved;
    case _EndpointBad(:final reason, :final offending):
      return Invalid(reason: reason, offending: offending);
  }
  if (arrResolved.utcMs <= depResolved.utcMs) {
    return const Invalid(reason: LegInvalidReason.arrivalNotAfterDeparture);
  }
  final durationMs = arrResolved.utcMs - depResolved.utcMs;
  if (durationMs < minFlightDurationMs) {
    return const Invalid(reason: LegInvalidReason.durationTooShort);
  }
  if (durationMs > maxFlightDurationMs) {
    return const Invalid(reason: LegInvalidReason.durationTooLong);
  }
  return Valid(
    leg: ResolvedLeg(
      originIata: originIata,
      destIata: destIata,
      depIanaTz: depIanaTz,
      depWall: depLocalWall,
      arrIanaTz: arrIanaTz,
      arrWall: arrLocalWall,
      depUtcMs: depResolved.utcMs,
      arrUtcMs: arrResolved.utcMs,
      depTzOffsetMin: depResolved.offsetMin,
      arrTzOffsetMin: arrResolved.offsetMin,
      tzdataVersion: depResolved.tzdataVersion,
    ),
  );
}
