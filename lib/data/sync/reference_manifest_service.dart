/// Reference-data delta check (spec §4.3): compares the bundled airport
/// DB / tzdata versions against the server manifest.
///
/// Scope (Task 13): the check + typed result only. Downloading and
/// applying the delta patch (`delta_patch_url` + `sha256`) is a
/// documented follow-up; [ReferenceManifest] already carries everything
/// that step needs, and [ReferenceManifestService] is the seam it will
/// plug into. No application happens here and nothing is mutated.
library;

import 'package:dio/dio.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/sync/api_client.dart';

/// Typed manifest-check failure: unconfigured, offline, server error, or
/// malformed response. Reference data is bundled, so failing to check
/// for updates never blocks the app.
final class ReferenceManifestUnavailable implements Exception {
  const new([this.message = 'reference manifest unavailable']);

  final String message;

  @override
  String toString() => 'ReferenceManifestUnavailable: $message';
}

/// Parsed §4.3 manifest. Idempotency: absent optional fields stay null.
final class ReferenceManifest {
  const new({
    required this.airportsUpdateAvailable,
    required this.tzdataUpdateAvailable,
    this.latestAirportsVer,
    this.deltaPatchUrl,
    this.sha256,
    this.latestTzdataVer,
  });

  final bool airportsUpdateAvailable;
  final bool tzdataUpdateAvailable;
  final int? latestAirportsVer;
  final String? deltaPatchUrl;
  final String? sha256;

  /// `latest_tzdata_ver` when the server sends it (the §4.3 example
  /// response omits it); null otherwise.
  final String? latestTzdataVer;
}

/// Default manifest-check budget (background convenience check; the
/// bundled reference DB is always usable meanwhile).
const Duration defaultReferenceManifestTimeout = Duration(seconds: 10);

/// `GET /api/v1/reference/manifest?airports_ver=&tzdata_ver=` (§4.3).
abstract interface class ReferenceManifestService {
  Future<ReferenceManifest> check({required int airportsVer, required String tzdataVer});
}

/// Dio-backed §4.3 client. Throws [ReferenceManifestUnavailable] when
/// unconfigured (empty base URL, no HTTP call), on any transport/HTTP
/// failure, or on a malformed body. Sends the §4 common headers
/// (Authorization only when a token is configured).
final class DioReferenceManifestService implements ReferenceManifestService {
  new({
    required this.baseUrl,
    this.authTokenProvider,
    Dio? dio,
    this.timeout = defaultReferenceManifestTimeout,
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
  Future<ReferenceManifest> check({required int airportsVer, required String tzdataVer}) async {
    if (baseUrl.trim().isEmpty) {
      throw const ReferenceManifestUnavailable('reference manifest is not configured');
    }
    final Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>(
        '/api/v1/reference/manifest',
        queryParameters: <String, dynamic>{'airports_ver': airportsVer, 'tzdata_ver': tzdataVer},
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
      );
    } on DioException catch (error) {
      throw ReferenceManifestUnavailable('manifest check failed (${error.type.name})');
    }
    return _parse(response.data);
  }

  ReferenceManifest _parse(Object? data) {
    if (data is! Map<dynamic, dynamic>) {
      throw const ReferenceManifestUnavailable('malformed manifest response');
    }
    final body = data.cast<String, dynamic>();
    bool flag(String key) => body[key] == true;
    final latest = body['latest_airports_ver'];
    final url = body['delta_patch_url'];
    final sha = body['sha256'];
    final tzdata = body['latest_tzdata_ver'];
    return ReferenceManifest(
      airportsUpdateAvailable: flag('airports_update_available'),
      tzdataUpdateAvailable: flag('tzdata_update_available'),
      latestAirportsVer: latest is num ? latest.toInt() : null,
      deltaPatchUrl: url is String ? url : null,
      sha256: sha is String ? sha : null,
      latestTzdataVer: tzdata is String ? tzdata : null,
    );
  }
}

/// Unconfigured-build stand-in: always typed-unavailable (see
/// `referenceManifestServiceProvider`); the bundled reference DB is used.
final class OfflineReferenceManifestService implements ReferenceManifestService {
  const new();

  @override
  Future<ReferenceManifest> check({required int airportsVer, required String tzdataVer}) async {
    throw const ReferenceManifestUnavailable('reference manifest is not configured');
  }
}
