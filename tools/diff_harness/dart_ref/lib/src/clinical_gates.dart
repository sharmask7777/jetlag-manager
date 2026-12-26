import 'package:circadian_engine_dart_ref/src/models.dart';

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

/// Whether frozen/persisted CAFFEINE_OK blocks in a replan prefix exceed the
/// current profile's rolling 24 h cap. Interval blocks count one dose every
/// 2 h from their start (matching solver/validator cadence); a zero-duration
/// legacy marker counts as one dose. Doses before [boundaryMs] are included
/// so an old over-cap prefix cannot replay into a new plan and fail with an
/// opaque invariant error instead of the typed fresh-regeneration flow.
bool caffeineRollingCapExceeded({
  required List<ActionBlock> blocks,
  required int boundaryMs,
  required double capMg,
  required double fallbackDoseMg,
}) {
  final doses = <({int ms, double mg})>[];
  for (final block in blocks) {
    if (block.type == ActionType.caffeineOk && block.priority == 2) {
      _addCaffeineBlockDoses(doses, block, boundaryMs, fallbackDoseMg);
    }
  }
  doses.sort((a, b) => a.ms.compareTo(b.ms));
  return _rollingDosesExceedCap(doses, capMg);
}

void _addCaffeineBlockDoses(
  List<({int ms, double mg})> out,
  ActionBlock block,
  int boundaryMs,
  double fallbackDoseMg,
) {
  if (block.startUtcMs >= boundaryMs) return;
  final mg = block.doseMgMax ?? block.doseMgMin ?? fallbackDoseMg;
  if (block.endUtcMs <= block.startUtcMs) {
    out.add((ms: block.startUtcMs, mg: mg));
    return;
  }
  final endMs = block.endUtcMs < boundaryMs ? block.endUtcMs : boundaryMs;
  for (var t = block.startUtcMs; t < endMs; t += 2 * 3600000) {
    out.add((ms: t, mg: mg));
  }
}

bool _rollingDosesExceedCap(List<({int ms, double mg})> sortedDoses, double capMg) {
  final active = <({int ms, double mg})>[];
  for (final dose in sortedDoses) {
    active
      ..removeWhere((prior) => dose.ms - prior.ms >= 24 * 3600000)
      ..add(dose);
    final total = active.fold<double>(0, (sum, d) => sum + d.mg);
    if (total > capMg + 1e-6) return true;
  }
  return false;
}
