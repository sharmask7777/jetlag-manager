import CircadianProofs.Photoreceptor
import CircadianProofs.MelatoninPk
import CircadianProofs.SleepCaffeine
import CircadianProofs.PhaseEstimator
import CircadianProofs.SolarEphemeris

/-!
# Axiom audit

One `#print axioms` per theorem in the proof modules (18 theorems at the time
of writing). A healthy transcript lists only Lean's standard axioms
(`propext`, `Classical.choice`, `Quot.sound`); any `sorryAx` in the build log
fails the `Lean axiom audit` grep in the `rust-verify-heavy` CI job.

Note: this module imports the individual proof modules, never the root
`CircadianProofs` module (the root imports this file).
-/

#print axioms CircadianProofs.Photoreceptor.activationRate_nonneg
#print axioms CircadianProofs.Photoreceptor.n_mem_Icc

#print axioms CircadianProofs.MelatoninPk.continuous_flow_nonneg
#print axioms CircadianProofs.MelatoninPk.euler_stage_nonneg
#print axioms CircadianProofs.MelatoninPk.rk4_stages_nonneg
#print axioms CircadianProofs.MelatoninPk.rk4_update_nonneg
#print axioms CircadianProofs.MelatoninPk.effect_mem_Ioo
#print axioms CircadianProofs.MelatoninPk.effect_mem_Icc

#print axioms CircadianProofs.SleepCaffeine.advanceS_mem_Icc
#print axioms CircadianProofs.SleepCaffeine.caffeine_post_peak_strictly_decreasing_eq
#print axioms CircadianProofs.SleepCaffeine.bisection_reachability_bound
#print axioms CircadianProofs.SleepCaffeine.caffeine_post_peak_strictly_decreasing_ne
#print axioms CircadianProofs.SleepCaffeine.fr13_cutoff_ge_six
#print axioms CircadianProofs.SleepCaffeine.baseAlertness_mem_Icc
#print axioms CircadianProofs.SleepCaffeine.effectiveAlertness_mem_Icc

#print axioms CircadianProofs.PhaseEstimator.tauC_mem_Icc
#print axioms CircadianProofs.PhaseEstimator.etaAge_mem_Icc

#print axioms CircadianProofs.SolarEphemeris.sin_elevation_mem_Icc
