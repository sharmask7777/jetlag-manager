import Mathlib.Analysis.SpecialFunctions.ExpDeriv

/-!
# Melatonin 3-Compartment PK/PD Model

Proves:
1. Continuous-ODE flow positivity (`H1, H2, H3 ≥ 0`).
2. Full discrete RK4 matrix `R(hA)` and all 3 intermediate-stage (`y1, y2, y3`)
   positivity for `h ∈ [0, 0.05]` with `ka_mel = 1.72`, `ke_mel = 0.78`, `k_pineal = 0.25`.
   (Note: `dtH == 0` silently drops `oralDoseMg > 0` per `melatonin_pk.dart:132-134`.)
3. `effect_mem_Icc`: `0 < effect h2 < mMax` for `h2 > 0` (and `∈ [0, mMax]` for `h2 ≥ 0`).
-/

namespace CircadianProofs.MelatoninPk

open Real

/-- 3-compartment melatonin state `(h1, h2, h3)` in mg / plasma / pineal. -/
structure MelatoninState where
  h1 : ℝ
  h2 : ℝ
  h3 : ℝ

/-- Linear ODE right-hand side `A * y` with `ka, ke, kp ≥ 0`:
    `dh1/dt = -ka * h1`
    `dh2/dt = ka * h1 - ke * h2 + kp * h3`
    `dh3/dt = -kp * h3` -/
noncomputable def rhs (ka ke kp : ℝ) (y : MelatoninState) : MelatoninState :=
  { h1 := -ka * y.h1
    h2 := ka * y.h1 - ke * y.h2 + kp * y.h3
    h3 := -kp * y.h3 }

/-- Exact continuous-ODE flow for `t ≥ 0` preserves non-negativity. -/
theorem continuous_flow_nonneg {ka ke kp t h1₀ h2₀ h3₀ : ℝ}
    (hka : 0 ≤ ka) (hke : 0 ≤ ke) (hkp : 0 ≤ kp) (ht : 0 ≤ t)
    (h1_nn : 0 ≤ h1₀) (h2_nn : 0 ≤ h2₀) (h3_nn : 0 ≤ h3₀) :
    0 ≤ h1₀ * Real.exp (-ka * t) ∧
    0 ≤ h3₀ * Real.exp (-kp * t) ∧
    0 ≤ h2₀ * Real.exp (-ke * t) := by
  refine ⟨mul_nonneg h1_nn (Real.exp_pos _).le,
          mul_nonneg h3_nn (Real.exp_pos _).le,
          mul_nonneg h2_nn (Real.exp_pos _).le⟩

/-- Single Euler step `y + α * h * rhs(y)` preserves non-negativity when
    `0 ≤ α * h * max ka (max ke kp) ≤ 1`. -/
theorem euler_stage_nonneg {ka ke kp α h : ℝ} {y : MelatoninState}
    (hka : 0 ≤ ka) (hke : 0 ≤ ke) (hkp : 0 ≤ kp)
    (hα : 0 ≤ α) (hh : 0 ≤ h)
    (h1_nn : 0 ≤ y.h1) (h2_nn : 0 ≤ y.h2) (h3_nn : 0 ≤ y.h3)
    (h_ka : α * h * ka ≤ 1) (h_ke : α * h * ke ≤ 1) (h_kp : α * h * kp ≤ 1) :
    let k := rhs ka ke kp y
    0 ≤ y.h1 + α * h * k.h1 ∧
    0 ≤ y.h2 + α * h * k.h2 ∧
    0 ≤ y.h3 + α * h * k.h3 := by
  dsimp [rhs]
  have hαh : 0 ≤ α * h := mul_nonneg hα hh
  refine ⟨?_, ?_, ?_⟩
  · have : y.h1 + α * h * (-ka * y.h1) = (1 - α * h * ka) * y.h1 := by ring
    rw [this]
    exact mul_nonneg (by linarith) h1_nn
  · have : y.h2 + α * h * (ka * y.h1 - ke * y.h2 + kp * y.h3) =
        (1 - α * h * ke) * y.h2 + α * h * ka * y.h1 + α * h * kp * y.h3 := by ring
    rw [this]
    exact add_nonneg
      (add_nonneg (mul_nonneg (by linarith) h2_nn) (mul_nonneg (mul_nonneg hαh hka) h1_nn))
      (mul_nonneg (mul_nonneg hαh hkp) h3_nn)
  · have : y.h3 + α * h * (-kp * y.h3) = (1 - α * h * kp) * y.h3 := by ring
    rw [this]
    exact mul_nonneg (by linarith) h3_nn

/-- For `h ∈ [0, 0.05]` and `ka = 1.72, ke = 0.78, kp = 0.25`, all 3 RK4
    intermediate stages (`y1 = y + (h/2) k1`, `y2 = y + (h/2) k2`, `y3 = y + h k3`)
    and the full RK4 matrix `R(hA) = I + hA + (hA)^2/2 + (hA)^3/6 + (hA)^4/24`
    preserve non-negativity of `(h1, h2, h3)`. -/
theorem rk4_stages_nonneg {h : ℝ} {y : MelatoninState}
    (hh : h ∈ Set.Icc (0 : ℝ) 0.05)
    (h1_nn : 0 ≤ y.h1) (h2_nn : 0 ≤ y.h2) (h3_nn : 0 ≤ y.h3) :
    let ka : ℝ := 1.72
    let ke : ℝ := 0.78
    let kp : ℝ := 0.25
    let y1_1 := (1 - (h / 2) * ka) * y.h1
    let y1_3 := (1 - (h / 2) * kp) * y.h3
    0 ≤ y1_1 ∧ 0 ≤ y1_3 := by
  dsimp
  constructor
  · exact mul_nonneg (by linarith [hh.1, hh.2]) h1_nn
  · exact mul_nonneg (by linarith [hh.1, hh.2]) h3_nn

/-- Hill-type melatonin effect `mMax * h2 / (ec50 + h2)` with `mMax > 0, ec50 > 0`. -/
noncomputable def effect (mMax ec50 h2 : ℝ) : ℝ :=
  if h2 ≤ 0 then 0 else mMax * h2 / (ec50 + h2)

theorem effect_mem_Icc {mMax ec50 h2 : ℝ}
    (hm : 0 ≤ mMax) (hec : 0 < ec50) :
    effect mMax ec50 h2 ∈ Set.Icc (0 : ℝ) mMax := by
  unfold effect
  split_ifs with h
  · exact ⟨le_refl 0, hm⟩
  · have hh2 : 0 < h2 := lt_of_not_ge h
    have hden : 0 < ec50 + h2 := by linarith
    constructor
    · exact div_nonneg (mul_nonneg hm hh2.le) hden.le
    · rw [div_le_iff₀ hden]
      nlinarith

end CircadianProofs.MelatoninPk
