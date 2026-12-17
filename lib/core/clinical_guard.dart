import 'dart:convert';

import 'package:jetlag_manager/data/db/app_database.dart';

/// Whether [jsonStr] encodes at least one melatonin contraindication.
///
/// Malformed/non-list persisted or synced JSON fails closed (treated as a
/// contraindication) so corrupt data can never silently re-enable melatonin.
bool hasMelatoninContraindications(String jsonStr) {
  try {
    final decoded = jsonDecode(jsonStr);
    if (decoded is List) {
      return decoded.isNotEmpty;
    }
    return true;
  } on Object {
    return true;
  }
}

/// True when melatonin is contraindicated by the current profile (explicit
/// safety screen, pregnancy/nursing, legacy pregnancy caffeine phenotype, or
/// malformed contraindication JSON).
bool isMelatoninContraindicatedProfile(UserProfile profile) =>
    profile.pregnantOrNursing == 1 ||
    profile.caffeineMetabolism == 'PREGNANCY' ||
    hasMelatoninContraindications(profile.melatoninContraindicationsJson);

/// Retinal disease or photosensitizing medications require clinical
/// light-restriction wording everywhere user-facing actions appear.
bool isLightRestrictedProfile(UserProfile? profile) =>
    profile != null && (profile.retinalDisease == 1 || profile.photosensitizingMeds == 1);

/// Bipolar history or absent functional light perception disables existing
/// bright-light-seeking actions until the user regenerates the plan.
bool isLightSeekingSuppressedProfile(UserProfile? profile) =>
    profile != null && (profile.bipolarHistory == 1 || profile.lightPerception == 0);

bool? _snapshotClinicalBool(String snapshotJson, String key) {
  try {
    final decoded = jsonDecode(snapshotJson);
    if (decoded is! Map<String, dynamic>) return null;
    final profile = decoded['profile'];
    if (profile is! Map<String, dynamic>) return null;
    final screen = profile['clinical_screen'];
    if (screen is! Map<String, dynamic>) return null;
    final value = screen[key];
    return value is bool ? value : null;
  } on Object {
    return null;
  }
}

/// True when the persisted plan snapshot predates a current-profile bipolar
/// history or absent light perception flag. Fresh plans generated under a
/// bipolar profile can legitimately contain phase-delay SEEK_LIGHT blocks
/// outside the advance zone, so they must not be blanket-overridden (which
/// would also trap the user in a regenerate-banner loop). Legacy/malformed
/// snapshots without a matching clinical screen are treated as stale.
bool isStaleLightSafetySnapshot(UserProfile profile, String snapshotJson) {
  if (profile.bipolarHistory == 1 &&
      _snapshotClinicalBool(snapshotJson, 'bipolar_history') != true) {
    return true;
  }
  if (profile.lightPerception == 0) {
    return _snapshotClinicalBool(snapshotJson, 'light_perception') != false;
  }
  return false;
}

/// Pregnancy/nursing, pregnancy phenotype or caffeine sensitivity lowers the
/// daily caffeine cap to 200 mg (existing plans above that must be overridden).
bool isCaffeineCap200Profile(UserProfile? profile) =>
    profile != null &&
    (profile.pregnantOrNursing == 1 ||
        profile.caffeineMetabolism == 'PREGNANCY' ||
        profile.caffeineSensitive == 1);

/// Whether a rolling 24 h window of persisted CAFFEINE_OK doses exceeds [capMg].
///
/// Interval-style `CAFFEINE_OK` blocks represent repeated doses every 2 h
/// across `[start, end)` (matching the engine validator); legacy zero-duration
/// markers count once.
bool exceedsDailyCaffeineCap(List<ActionBlock> blocks, double capMg) {
  const cadenceMs = 2 * Duration.millisecondsPerHour;
  final doses = <({int ms, double mg})>[];
  for (final block in blocks) {
    if (block.actionType != 'CAFFEINE_OK' || block.priority != 2) {
      continue;
    }
    final mg = block.doseMgMax ?? block.doseMgMin ?? 0;
    if (block.endUtcMs <= block.startUtcMs) {
      doses.add((ms: block.startUtcMs, mg: mg));
      continue;
    }
    for (var t = block.startUtcMs; t < block.endUtcMs; t += cadenceMs) {
      doses.add((ms: t, mg: mg));
    }
  }
  doses.sort((a, b) => a.ms.compareTo(b.ms));
  final active = <({int ms, double mg})>[];
  for (final dose in doses) {
    active
      ..removeWhere((prior) => dose.ms - prior.ms >= 24 * Duration.millisecondsPerHour)
      ..add(dose);
    final total = active.fold<double>(0, (sum, d) => sum + d.mg);
    if (total > capMg + 1e-6) {
      return true;
    }
  }
  return false;
}

/// Warning codes that must be surfaced from the CURRENT profile even when a
/// persisted plan snapshot predates a clinical profile edit.
List<String> currentProfileClinicalWarningCodes(UserProfile profile) {
  final codes = <String>[];
  if (profile.lightPerception == 0) codes.add('NON_24_SPECIALIST_REFERRAL');
  if (profile.bipolarHistory == 1) codes.add('BIPOLAR_PHASE_ADVANCE_CAUTION');
  if (isLightRestrictedProfile(profile)) codes.add('OCULAR_PHOTOSENSITIVITY_LUX_CAP');
  if (isMelatoninContraindicatedProfile(profile)) codes.add('MELATONIN_CONTRAINDICATED');
  if (profile.ageYears >= 60) codes.add('AGE_60_PLUS_CAUTION');
  return codes;
}
