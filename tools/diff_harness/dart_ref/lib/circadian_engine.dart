/// Pure-Dart circadian engine (zero Flutter imports).
///
/// Models the human circadian pacemaker with the Forger-Jewett-Kronauer (1999)
/// oscillator, Borbély's Process S with caffeine PK/PD, and the
/// St. Hilaire/Breslow three-compartment melatonin model. All constants and
/// calibration notes live next to their definitions in `src/`.
library;

export 'src/beam_search_solver.dart';
export 'src/clinical_gates.dart';
export 'src/context_mask.dart';
export 'src/hierarchical_solver.dart';
export 'src/jfk_oscillator.dart';
export 'src/melatonin_pk.dart';
export 'src/models.dart';
export 'src/phase_estimator.dart';
export 'src/post_pass.dart';
export 'src/quick_turnaround.dart';
export 'src/sleep_caffeine.dart';
export 'src/sleep_policy.dart';
export 'src/solar_ephemeris.dart';
export 'src/solver_facade.dart';
export 'src/trip_segments.dart';
