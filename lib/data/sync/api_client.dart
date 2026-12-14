/// Shared configuration for the optional online services (spec §4).
///
/// The app runs fully offline; a base URL arrives only when a build is
/// configured with `--dart-define JETLAG_API_BASE_URL=...`. An empty value
/// means "no server" and every client degrades to its typed-unavailable
/// behaviour (never fabricated success data). Auth tokens come from an
/// injectable provider — there are deliberately no hardcoded secrets in
/// the codebase; wiring a real token store (secure storage) is a follow-up.
library;

/// Injectable bearer-token source (spec §4 common headers). Returns null
/// when no user is authenticated; the sync client treats that as a typed
/// unavailable failure rather than sending unauthenticated user-data
/// mutations, while anonymous endpoints (flight lookup, reference
/// manifest, survey telemetry) simply omit the header.
typedef AuthTokenProvider = String? Function();

/// Base URL of the optional `/api/v1` backend, from
/// `--dart-define JETLAG_API_BASE_URL=...`; empty when unconfigured.
const String configuredApiBaseUrl = String.fromEnvironment('JETLAG_API_BASE_URL');

/// The §4 common request headers. [authToken] is included only when
/// non-empty (authenticated requests); [idempotencyKey] is mandatory on
/// POSTs (spec §4). Callers set these per request via dio `Options`, so a
/// test-injected dio sees exactly the same headers as production.
Map<String, String> apiHeaders({
  required String engineVersion,
  required String tzdataVersion,
  String? authToken,
  String? idempotencyKey,
}) {
  final headers = <String, String>{
    'X-Client-Engine-Version': engineVersion,
    'X-Tzdata-Version': tzdataVersion,
  };
  if (authToken != null && authToken.isNotEmpty) {
    headers['Authorization'] = 'Bearer $authToken';
  }
  if (idempotencyKey != null) {
    headers['Idempotency-Key'] = idempotencyKey;
  }
  return headers;
}
