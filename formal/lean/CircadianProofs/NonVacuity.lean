import CircadianProofs.Photoreceptor
import CircadianProofs.MelatoninPk
import CircadianProofs.SleepCaffeine
import CircadianProofs.PhaseEstimator
import CircadianProofs.SolarEphemeris

/-!
# Non-vacuity witnesses

One `example` per theorem in the proof modules, instantiating every hypothesis
with concrete values. A theorem whose hypotheses cannot be instantiated is
vacuous, so a missing example here is a finding, not an exemption.

Note: this module imports the individual proof modules, never the root
`CircadianProofs` module (the root imports this file).
-/

namespace CircadianProofs.NonVacuity

open CircadianProofs

-- Photoreceptor.activationRate_nonneg
example : 0 ≤ Photoreceptor.activationRate 0.1 1 1 1 1 :=
  Photoreceptor.activationRate_nonneg (α₀ := 0.1) (I₀ := 1) (I₁ := 1) (p := 1) (I_eff := 1)
    (by norm_num) (by norm_num) (by norm_num)

-- Photoreceptor.n_mem_Icc
example : Photoreceptor.advancePhotoreceptorExact 0.5 0.1 0.007 1 ∈ Set.Icc (0 : ℝ) 1 :=
  Photoreceptor.n_mem_Icc (n₀ := 0.5) (α := 0.1) (β := 0.007) (dt := 1)
    (by norm_num) (by norm_num) (by norm_num) (by norm_num)

-- MelatoninPk.continuous_flow_nonneg
example : 0 ≤ (1 : ℝ) * Real.exp (-(1 : ℝ) * 1) ∧
    0 ≤ (1 : ℝ) * Real.exp (-(1 : ℝ) * 1) ∧
    0 ≤ (1 : ℝ) * Real.exp (-(1 : ℝ) * 1) :=
  MelatoninPk.continuous_flow_nonneg (ka := 1) (ke := 1) (kp := 1) (t := 1)
    (h1₀ := 1) (h2₀ := 1) (h3₀ := 1)
    (by norm_num) (by norm_num) (by norm_num) (by norm_num)
    (by norm_num) (by norm_num) (by norm_num)

-- MelatoninPk.euler_stage_nonneg
example :
    let k := MelatoninPk.rhs 1 1 1 ⟨1, 1, 1⟩
    0 ≤ (⟨1, 1, 1⟩ : MelatoninPk.MelatoninState).h1 + 1 * 0.5 * k.h1 ∧
    0 ≤ (⟨1, 1, 1⟩ : MelatoninPk.MelatoninState).h2 + 1 * 0.5 * k.h2 ∧
    0 ≤ (⟨1, 1, 1⟩ : MelatoninPk.MelatoninState).h3 + 1 * 0.5 * k.h3 :=
  MelatoninPk.euler_stage_nonneg (ka := 1) (ke := 1) (kp := 1)
    (α := 1) (h := 0.5) (y := ⟨1, 1, 1⟩)
    (by norm_num) (by norm_num) (by norm_num) (by norm_num) (by norm_num)
    (by norm_num) (by norm_num) (by norm_num)
    (by norm_num) (by norm_num) (by norm_num)

-- MelatoninPk.rk4_stages_nonneg
example :
    let y : MelatoninPk.MelatoninState := ⟨1, 1, 1⟩
    let ka : ℝ := 2.8188
    let ke : ℝ := 1.206
    let kp : ℝ := 1.4
    let k1 := MelatoninPk.rhs ka ke kp y
    let y1 : MelatoninPk.MelatoninState :=
      { h1 := y.h1 + (0.01 / 2) * k1.h1
        h2 := y.h2 + (0.01 / 2) * k1.h2
        h3 := y.h3 + (0.01 / 2) * k1.h3 }
    let k2 := MelatoninPk.rhs ka ke kp y1
    let y2 : MelatoninPk.MelatoninState :=
      { h1 := y.h1 + (0.01 / 2) * k2.h1
        h2 := y.h2 + (0.01 / 2) * k2.h2
        h3 := y.h3 + (0.01 / 2) * k2.h3 }
    let k3 := MelatoninPk.rhs ka ke kp y2
    let y3 : MelatoninPk.MelatoninState :=
      { h1 := y.h1 + 0.01 * k3.h1
        h2 := y.h2 + 0.01 * k3.h2
        h3 := y.h3 + 0.01 * k3.h3 }
    (0 ≤ y1.h1 ∧ 0 ≤ y1.h2 ∧ 0 ≤ y1.h3) ∧
    (0 ≤ y2.h1 ∧ 0 ≤ y2.h2 ∧ 0 ≤ y2.h3) ∧
    (0 ≤ y3.h1 ∧ 0 ≤ y3.h2 ∧ 0 ≤ y3.h3) :=
  MelatoninPk.rk4_stages_nonneg (h := 0.01) (y := ⟨1, 1, 1⟩)
    (by norm_num) (by norm_num) (by norm_num) (by norm_num)

-- MelatoninPk.rk4_update_nonneg
example :
    let ka : ℝ := 2.8188
    let ke : ℝ := 1.206
    let kp : ℝ := 1.4
    let y : MelatoninPk.MelatoninState := ⟨1, 1, 1⟩
    let k1 := MelatoninPk.rhs ka ke kp y
    let y1 : MelatoninPk.MelatoninState :=
      { h1 := y.h1 + 0.01 / 2 * k1.h1
        h2 := y.h2 + 0.01 / 2 * k1.h2
        h3 := y.h3 + 0.01 / 2 * k1.h3 }
    let k2 := MelatoninPk.rhs ka ke kp y1
    let y2 : MelatoninPk.MelatoninState :=
      { h1 := y.h1 + 0.01 / 2 * k2.h1
        h2 := y.h2 + 0.01 / 2 * k2.h2
        h3 := y.h3 + 0.01 / 2 * k2.h3 }
    let k3 := MelatoninPk.rhs ka ke kp y2
    let y3 : MelatoninPk.MelatoninState :=
      { h1 := y.h1 + 0.01 * k3.h1
        h2 := y.h2 + 0.01 * k3.h2
        h3 := y.h3 + 0.01 * k3.h3 }
    let k4 := MelatoninPk.rhs ka ke kp y3
    0 ≤ y.h1 + 0.01 / 6 * (k1.h1 + 2 * k2.h1 + 2 * k3.h1 + k4.h1) ∧
    0 ≤ y.h2 + 0.01 / 6 * (k1.h2 + 2 * k2.h2 + 2 * k3.h2 + k4.h2) ∧
    0 ≤ y.h3 + 0.01 / 6 * (k1.h3 + 2 * k2.h3 + 2 * k3.h3 + k4.h3) :=
  MelatoninPk.rk4_update_nonneg (h := 0.01) (y := ⟨1, 1, 1⟩)
    (by norm_num) (by norm_num) (by norm_num) (by norm_num)

-- MelatoninPk.effect_mem_Ioo
example : 0 < MelatoninPk.effect 0.019513 861 50 400 ∧
    MelatoninPk.effect 0.019513 861 50 400 < 0.019513 :=
  MelatoninPk.effect_mem_Ioo (mMax := 0.019513) (hSat := 861) (sigma := 50) (h2 := 400) (by norm_num)

-- MelatoninPk.effect_mem_Icc
example : MelatoninPk.effect 0.019513 861 50 400 ∈ Set.Icc (0 : ℝ) 0.019513 :=
  MelatoninPk.effect_mem_Icc (mMax := 0.019513) (hSat := 861) (sigma := 50) (h2 := 400) (by norm_num)

-- SleepCaffeine.advanceS_mem_Icc
example : SleepCaffeine.advanceS 0.5 1 18.2 false ∈ Set.Icc (0 : ℝ) 1 :=
  SleepCaffeine.advanceS_mem_Icc (s₀ := 0.5) (dt := 1) (τ := 18.2) (asleep := false)
    (by norm_num) (by norm_num) (by norm_num)

-- SleepCaffeine.caffeine_post_peak_strictly_decreasing_eq
example : (2 : ℝ) * Real.exp (-(1 : ℝ) * 2) < (1 : ℝ) * Real.exp (-(1 : ℝ) * 1) :=
  SleepCaffeine.caffeine_post_peak_strictly_decreasing_eq (ka := 1) (t₁ := 1) (t₂ := 2)
    (by norm_num) (by norm_num) (by norm_num)

-- SleepCaffeine.bisection_reachability_bound (closed statement, no hypotheses)
example : (1e-105 : ℝ) ≤ (2 : ℝ) ^ (-(4096 : ℝ) / 12) :=
  SleepCaffeine.bisection_reachability_bound

-- SleepCaffeine.caffeine_post_peak_strictly_decreasing_ne
-- `t₁` is chosen exactly at the peak time so the peak hypothesis is `le_refl`.
example :
    ((1 : ℝ) / (1 - 2)) *
        (Real.exp (-(2 : ℝ) * (Real.log ((1 : ℝ) / 2) / (1 - 2) + 1)) -
          Real.exp (-(1 : ℝ) * (Real.log ((1 : ℝ) / 2) / (1 - 2) + 1))) <
      ((1 : ℝ) / (1 - 2)) *
        (Real.exp (-(2 : ℝ) * (Real.log ((1 : ℝ) / 2) / (1 - 2))) -
          Real.exp (-(1 : ℝ) * (Real.log ((1 : ℝ) / 2) / (1 - 2)))) :=
  SleepCaffeine.caffeine_post_peak_strictly_decreasing_ne
    (ka := 1) (ke := 2)
    (t₁ := Real.log ((1 : ℝ) / 2) / (1 - 2))
    (t₂ := Real.log ((1 : ℝ) / 2) / (1 - 2) + 1)
    (by norm_num) (by norm_num) (by norm_num) (le_refl _) (by linarith)

-- SleepCaffeine.fr13_cutoff_ge_six
example : (6.0 : ℝ) ≤ SleepCaffeine.fr13CutoffH 3 :=
  SleepCaffeine.fr13_cutoff_ge_six 3

-- SleepCaffeine.baseAlertness_mem_Icc
example : SleepCaffeine.baseAlertness 0.5 ∈ Set.Icc (0 : ℝ) 1 :=
  SleepCaffeine.baseAlertness_mem_Icc 0.5

-- SleepCaffeine.effectiveAlertness_mem_Icc
example : SleepCaffeine.effectiveAlertness 0.5 2 ∈ Set.Icc (0 : ℝ) 1 :=
  SleepCaffeine.effectiveAlertness_mem_Icc (base := 0.5) (c := 2) (by norm_num) (by norm_num)

-- PhaseEstimator.tauC_mem_Icc
example : PhaseEstimator.clampTauC 24 ∈ Set.Icc (23.85 : ℝ) 24.45 :=
  PhaseEstimator.tauC_mem_Icc 24

-- PhaseEstimator.etaAge_mem_Icc
example : PhaseEstimator.clampEtaAge 0.5 ∈ Set.Icc (0.35 : ℝ) 1.0 :=
  PhaseEstimator.etaAge_mem_Icc 0.5

-- SolarEphemeris.sin_elevation_mem_Icc
example : SolarEphemeris.sinElevationClamped 0.5 ∈ Set.Icc (-1 : ℝ) 1 :=
  SolarEphemeris.sin_elevation_mem_Icc 0.5

end CircadianProofs.NonVacuity
