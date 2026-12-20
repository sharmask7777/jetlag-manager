import 'dart:convert';

import 'package:circadian_engine/circadian_engine.dart' as eng;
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
  final engBlocks = <eng.ActionBlock>[];
  for (final block in blocks) {
    if (block.actionType != 'CAFFEINE_OK' || block.priority != 2) {
      continue;
    }
    final endMs = block.endUtcMs < block.startUtcMs ? block.startUtcMs : block.endUtcMs;
    engBlocks.add(
      eng.ActionBlock(
        startUtcMs: block.startUtcMs,
        endUtcMs: endMs,
        type: eng.ActionType.caffeineOk,
        contextEnv: eng.ContextEnv.groundDay,
        guidanceCode: block.guidanceCode,
        priority: block.priority,
        doseMgMin: block.doseMgMin,
        doseMgMax: block.doseMgMax,
      ),
    );
  }
  if (engBlocks.isEmpty) return false;
  final boundaryMs =
      engBlocks.fold<int>(0, (maxMs, b) => b.endUtcMs > maxMs ? b.endUtcMs : maxMs) + 1;
  return eng.caffeineRollingCapExceededFfi(
    blocks: engBlocks,
    boundaryMs: boundaryMs,
    capMg: capMg,
    policy: const eng.CaffeineCapPolicy(fallbackDoseMg: 0.0, countZeroDurationMarkers: true),
  );
}

eng.ProfileSnapshot _toEngineProfile(UserProfile profile) => eng.ProfileSnapshot(
  sleepStartMin: profile.sleepStartMin.clamp(0, 1439),
  sleepEndMin: profile.sleepEndMin.clamp(0, 1439),
  chronotype: eng.Chronotype.intermediate,
  ageYears: profile.ageYears.clamp(18, 100),
  sex: eng.Sex.otherUnspecified,
  caffeineMetabolism: profile.caffeineMetabolism == 'PREGNANCY'
      ? eng.CaffeineMetabolism.pregnancy
      : eng.CaffeineMetabolism.normal,
  clinicalScreen: eng.ClinicalScreen(
    pregnantOrNursing: profile.pregnantOrNursing == 1,
    bipolarHistory: profile.bipolarHistory == 1,
    retinalDisease: profile.retinalDisease == 1,
    photosensitizingMeds: profile.photosensitizingMeds == 1,
    lightPerception: profile.lightPerception != 0,
    caffeineSensitive: profile.caffeineSensitive == 1,
    melatoninContraindications: hasMelatoninContraindications(
      profile.melatoninContraindicationsJson,
    ),
  ),
);

/// Warning codes that must be surfaced from the CURRENT profile even when a
/// persisted plan snapshot predates a clinical profile edit.
List<String> currentProfileClinicalWarningCodes(UserProfile profile) =>
    eng.currentProfileClinicalWarningCodesFfi(
      _toEngineProfile(profile),
      includeUnconditionalMelatonin: true,
    );
