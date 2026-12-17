import 'package:circadian_engine/src/models.dart';

/// Safety gate evaluation for a user's [ProfileSnapshot] (Module 7).
class ClinicalGateResult {
  const new({
    required this.photicEntrainmentEnabled,
    required this.allowPhaseAdvanceLight,
    required this.effectiveUseMelatonin,
    required this.maxPrescribedLux,
    required this.dailyCaffeineCapMg,
    required this.warnings,
    this.photicDurationMultiplier = 1.0,
  });

  final bool photicEntrainmentEnabled;
  final bool allowPhaseAdvanceLight;
  final bool effectiveUseMelatonin;
  final double maxPrescribedLux;
  final double dailyCaffeineCapMg;
  final double photicDurationMultiplier;
  final List<String> warnings;
}

/// Evaluates mandatory clinical safety & contraindication guardrails (Module 7).
ClinicalGateResult evaluateClinicalGates(ProfileSnapshot profile) {
  final screen = profile.clinicalScreen;
  final warnings = <String>[];
  final pregnantOrNursing =
      screen.pregnantOrNursing || profile.caffeineMetabolism == CaffeineMetabolism.pregnancy;
  var photicEnabled = true;
  var allowAdvanceLight = true;
  var effectiveMelatonin = profile.useMelatonin;
  var maxLux = 10000.0;
  var caffeineCap = 400.0;
  var photicDurationMult = 1.0;

  if (!screen.lightPerception) {
    photicEnabled = false;
    warnings.add('NON_24_SPECIALIST_REFERRAL');
  }
  if (screen.bipolarHistory) {
    allowAdvanceLight = false;
    warnings.add('BIPOLAR_PHASE_ADVANCE_CAUTION');
  }
  if (screen.retinalDisease || screen.photosensitizingMeds) {
    maxLux = 500.0;
    warnings.add('OCULAR_PHOTOSENSITIVITY_LUX_CAP');
  }
  if (screen.melatoninContraindications || pregnantOrNursing) {
    effectiveMelatonin = false;
    if (profile.useMelatonin) {
      warnings.add('MELATONIN_CONTRAINDICATED');
    }
  }
  if (pregnantOrNursing || screen.caffeineSensitive) {
    caffeineCap = 200.0;
  }
  if (profile.ageYears >= 60) {
    photicDurationMult = 1.35;
    warnings.add('AGE_60_PLUS_CAUTION');
  }

  return ClinicalGateResult(
    photicEntrainmentEnabled: photicEnabled,
    allowPhaseAdvanceLight: allowAdvanceLight,
    effectiveUseMelatonin: effectiveMelatonin,
    maxPrescribedLux: maxLux,
    dailyCaffeineCapMg: caffeineCap,
    photicDurationMultiplier: photicDurationMult,
    warnings: List.unmodifiable(warnings),
  );
}
