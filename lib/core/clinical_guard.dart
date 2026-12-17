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
