/// Optional online flight-schedule lookup (FR-06, spec §4.1).
///
/// The interface and the fake live here (Task 9) so the trip builder can be
/// built and tested fully offline; the Dio-backed implementation lands with
/// Task 13 and must honour the same contract, including the 4-second
/// timeout the UI applies on top of [FlightLookupService.lookup].
library;

/// Default lookup budget (FR-06: timeout `> 4 s` falls back to manual
/// entry). The trip-builder UI applies this via `Future.timeout`; tests
/// override `flightLookupTimeoutProvider` to run fast.
const Duration defaultFlightLookupTimeout = Duration(seconds: 4);

/// One flight's schedule as returned by the lookup (§4.1 shape): IATA codes
/// plus authored wall-clock strings in the origin/destination zones.
final class FlightLookupResult {
  const new({
    required this.carrierIata,
    required this.flightNumber,
    required this.originIata,
    required this.destIata,
    required this.depLocalWall,
    required this.arrLocalWall,
    this.originIanaTz,
    this.destIanaTz,
  });

  final String carrierIata;
  final String flightNumber;
  final String originIata;
  final String destIata;

  /// `YYYY-MM-DDTHH:mm` wall strings, same dual-store shape as FR-03 entry.
  final String depLocalWall;
  final String arrLocalWall;

  /// IANA zones the walls were authored in, when the source provides them.
  final String? originIanaTz;
  final String? destIanaTz;
}

/// Typed lookup failure: no network / offline (FR-06 manual fallback).
final class FlightLookupUnavailable implements Exception {
  const new([this.message = 'flight lookup unavailable (offline)']);

  final String message;

  @override
  String toString() => 'FlightLookupUnavailable: $message';
}

/// Typed lookup failure: the service itself reports a timeout (FR-06).
/// Distinct from the UI-side `Future.timeout` `TimeoutException` so callers
/// can tell a server-side timeout from a local budget expiry.
final class FlightLookupTimeout implements Exception {
  const new([this.message = 'flight lookup timed out']);

  final String message;

  @override
  String toString() => 'FlightLookupTimeout: $message';
}

/// Online flight lookup seam (FR-06). Implementations throw
/// [FlightLookupUnavailable] when offline and [FlightLookupTimeout] on a
/// server-side timeout; other failures propagate as their original
/// exception. The UI additionally bounds every call with
/// [defaultFlightLookupTimeout] and falls back to manual entry on any
/// failure, preserving the typed form (FR-06).
abstract interface class FlightLookupService {
  /// Looks up [carrier] flight [number] departing on [depDate]
  /// (`YYYY-MM-DD`, origin-local), per §4.1
  /// `GET /api/v1/flights/lookup?carrier=&number=&dep_date=`.
  Future<FlightLookupResult> lookup({
    required String carrier,
    required String number,
    required String depDate,
  });
}

/// Offline stand-in used by tests and as the app default until the Task 13
/// Dio implementation is wired: returns [result] after [delay], rethrows
/// [error] when set, and otherwise throws [FlightLookupUnavailable]
/// (the honest offline behaviour — never a fabricated schedule).
final class FakeFlightLookupService implements FlightLookupService {
  const new({this.result, this.delay = Duration.zero, this.error});

  /// Result returned on success; null (with no [error]) means unavailable.
  final FlightLookupResult? result;

  /// Simulated latency so tests can exercise the UI timeout path.
  final Duration delay;

  /// Exception thrown instead of returning, when set.
  final Exception? error;

  @override
  Future<FlightLookupResult> lookup({
    required String carrier,
    required String number,
    required String depDate,
  }) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    final found = result;
    if (found != null) {
      return found;
    }
    throw const FlightLookupUnavailable();
  }
}
