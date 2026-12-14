/// Optional online flight-schedule lookup (FR-06, spec §4.1).
///
/// The interface and the fake live here (Task 9) so the trip builder can be
/// built and tested fully offline; [DioFlightLookupService] (Task 13)
/// honours the same contract, including the 4-second timeout the UI
/// applies on top of [FlightLookupService.lookup].
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/sync/api_client.dart';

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

/// Dio-backed §4.1 client (Task 13):
/// `GET /api/v1/flights/lookup?carrier=&number=&dep_date=` with the §4
/// common headers (Authorization only when a token is configured — the
/// lookup is an anonymous convenience, unlike user-data sync) and a
/// per-request [timeout] (default [defaultFlightLookupTimeout], 4 s).
///
/// Mapping: the FIRST leg of the response `legs` array fills the result
/// (the [FlightLookupResult] shape is single-leg; multi-leg responses
/// keep the first scheduled leg — documented simplification). Transport
/// timeouts surface as [FlightLookupTimeout]; connection failures, HTTP
/// errors (incl. 404 no-such-flight and 5xx), an empty legs array, and
/// malformed bodies surface as [FlightLookupUnavailable] — the UI then
/// falls back to manual entry exactly as it does for the fake. An empty
/// [baseUrl] (unconfigured build) is unavailable without any HTTP call.
final class DioFlightLookupService implements FlightLookupService {
  new({
    required this.baseUrl,
    this.authTokenProvider,
    Dio? dio,
    this.timeout = defaultFlightLookupTimeout,
    this.engineVersion = planEngineVersion,
    this.tzdataVersion = bundledTzdataVersion,
  }) : _dio = dio ?? Dio(BaseOptions(baseUrl: baseUrl));

  final String baseUrl;
  final AuthTokenProvider? authTokenProvider;
  final Duration timeout;
  final String engineVersion;
  final String tzdataVersion;
  final Dio _dio;

  @override
  Future<FlightLookupResult> lookup({
    required String carrier,
    required String number,
    required String depDate,
  }) async {
    if (baseUrl.trim().isEmpty) {
      throw const FlightLookupUnavailable('flight lookup is not configured');
    }
    final Response<dynamic> response;
    final cancelToken = CancelToken();
    try {
      response = await _dio
          .get<dynamic>(
            '/api/v1/flights/lookup',
            queryParameters: <String, dynamic>{
              'carrier': carrier,
              'number': number,
              'dep_date': depDate,
            },
            options: Options(
              headers: apiHeaders(
                authToken: authTokenProvider?.call(),
                engineVersion: engineVersion,
                tzdataVersion: tzdataVersion,
              ),
              sendTimeout: timeout,
              receiveTimeout: timeout,
              connectTimeout: timeout,
            ),
            cancelToken: cancelToken,
          )
          // Enforce the budget around the whole call as well: dio's
          // transport timeouts cannot bound a custom HttpClientAdapter
          // that delays before responding.
          .timeout(timeout);
    } on TimeoutException {
      cancelToken.cancel();
      throw const FlightLookupTimeout();
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
    return _parseResult(response.data, carrier, number);
  }

  Exception _mapDioError(DioException error) {
    const timeoutTypes = {
      DioExceptionType.connectionTimeout,
      DioExceptionType.sendTimeout,
      DioExceptionType.receiveTimeout,
    };
    if (timeoutTypes.contains(error.type)) {
      return const FlightLookupTimeout();
    }
    final status = error.response?.statusCode;
    if (status == 404) {
      return const FlightLookupUnavailable('flight not found');
    }
    if (status != null && status >= 500) {
      return FlightLookupUnavailable('flight lookup server error ($status)');
    }
    if (status != null) {
      return FlightLookupUnavailable('flight lookup rejected ($status)');
    }
    return const FlightLookupUnavailable();
  }

  FlightLookupResult _parseResult(Object? data, String carrier, String number) {
    if (data is! Map<dynamic, dynamic>) {
      throw const FlightLookupUnavailable('malformed flight lookup response');
    }
    final body = data.cast<String, dynamic>();
    final legs = body['legs'];
    if (legs is! List<dynamic> || legs.isEmpty) {
      throw const FlightLookupUnavailable('no scheduled leg for that flight');
    }
    final first = legs.first;
    if (first is! Map<dynamic, dynamic>) {
      throw const FlightLookupUnavailable('malformed flight lookup response');
    }
    final leg = first.cast<String, dynamic>();
    String? field(String snake) {
      final value = leg[snake];
      return value is String ? value : null;
    }

    final origin = field('origin_iata');
    final dest = field('dest_iata');
    final depWall = field('dep_local_wall');
    final arrWall = field('arr_local_wall');
    if (origin == null || dest == null || depWall == null || arrWall == null) {
      throw const FlightLookupUnavailable('malformed flight lookup response');
    }
    final carrierField = body['carrier_iata'];
    final numberField = body['flight_number'];
    return FlightLookupResult(
      carrierIata: carrierField is String ? carrierField : carrier,
      flightNumber: numberField is String ? numberField : number,
      originIata: origin,
      destIata: dest,
      depLocalWall: depWall,
      arrLocalWall: arrWall,
      originIanaTz: field('origin_iana_tz'),
      destIanaTz: field('dest_iana_tz'),
    );
  }
}

/// Offline stand-in used by tests and as the app default when no backend
/// is configured (see `flightLookupServiceProvider`): returns [result]
/// after [delay], rethrows [error] when set, and otherwise throws
/// [FlightLookupUnavailable] (the honest offline behaviour — never a
/// fabricated schedule). Tests/dev only; production configures
/// [DioFlightLookupService] via `--dart-define JETLAG_API_BASE_URL`.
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
