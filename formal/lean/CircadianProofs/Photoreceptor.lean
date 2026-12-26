import CircadianProofs.Constants
import Mathlib.Analysis.SpecialFunctions.Pow.Real
import Mathlib.Analysis.SpecialFunctions.ExpDeriv

/-!
# Photoreceptor Dynamics (JFK / Kronauer Model)

Proves invariance of `n ∈ [0, 1]` under `advancePhotoreceptorExact` and
non-negativity of `activationRate` over exact `ℝ`.
-/

namespace CircadianProofs.Photoreceptor

open Real

/-- Activation rate matching shipped Rust `jfk_oscillator.rs::activation_rate`:
    `α(I_eff) = α₀ * (I_eff / I₀)^p * (I_eff / (I_eff + I₁))`
    with `α₀ ≥ 0`, `I₀ > 0`, `I₁ > 0`, `p > 0`. -/
noncomputable def activationRate (α₀ I₀ I₁ p I_eff : ℝ) : ℝ :=
  if I_eff ≤ 0 then 0
  else
    α₀ * ((I_eff / I₀) ^ p) * (I_eff / (I_eff + I₁))

theorem activationRate_nonneg {α₀ I₀ I₁ p I_eff : ℝ}
    (hα : 0 ≤ α₀) (hI₀ : 0 < I₀) (hI₁ : 0 < I₁) :
    0 ≤ activationRate α₀ I₀ I₁ p I_eff := by
  unfold activationRate
  split_ifs with h
  · exact le_refl 0
  · have hI : 0 < I_eff := lt_of_not_ge h
    have hr : 0 ≤ (I_eff / I₀) ^ p :=
      Real.rpow_nonneg (div_nonneg hI.le hI₀.le) p
    have hs : 0 ≤ I_eff / (I_eff + I₁) :=
      div_nonneg hI.le (by linarith)
    exact mul_nonneg (mul_nonneg hα hr) hs

/-- Exact exponential integration of `dn/dt = 60 * (α * (1 - n) - β * n)`
    over `dt ≥ 0`:
    `n(dt) = n_ss + (n₀ - n_ss) * exp(-60 * (α + β) * dt)`
    where `n_ss = α / (α + β)` when `α + β > 0`. -/
noncomputable def advancePhotoreceptorExact (n₀ α β dt : ℝ) : ℝ :=
  if α + β ≤ 0 then n₀
  else
    let n_ss := α / (α + β)
    n_ss + (n₀ - n_ss) * Real.exp (-60 * (α + β) * dt)

theorem n_mem_Icc {n₀ α β dt : ℝ}
    (hn : n₀ ∈ Set.Icc (0 : ℝ) 1)
    (hα : 0 ≤ α) (hβ : 0 ≤ β) (hdt : 0 ≤ dt) :
    advancePhotoreceptorExact n₀ α β dt ∈ Set.Icc (0 : ℝ) 1 := by
  unfold advancePhotoreceptorExact
  split_ifs with hsum
  · exact hn
  · have hpos : 0 < α + β := lt_of_not_ge hsum
    set n_ss := α / (α + β)
    set e := Real.exp (-60 * (α + β) * dt)
    have hn_ss_nonneg : 0 ≤ n_ss := div_nonneg hα hpos.le
    have hn_ss_le_one : n_ss ≤ 1 := by
      rw [div_le_one hpos]
      linarith
    have he_nonneg : 0 ≤ e := (Real.exp_pos _).le
    have he_le_one : e ≤ 1 := by
      rw [Real.exp_le_one_iff]
      nlinarith
    have hcomb : n_ss + (n₀ - n_ss) * e = (1 - e) * n_ss + e * n₀ := by ring
    rw [hcomb]
    constructor
    · exact add_nonneg (mul_nonneg (by linarith) hn_ss_nonneg) (mul_nonneg he_nonneg hn.1)
    · calc (1 - e) * n_ss + e * n₀
        _ ≤ (1 - e) * 1 + e * 1 := by
          apply add_le_add
          · exact mul_le_mul_of_nonneg_left hn_ss_le_one (by linarith)
          · exact mul_le_mul_of_nonneg_left hn.2 he_nonneg
        _ = 1 := by ring

-- Bridge examples: the phototransduction and pacemaker parameters are generic
-- in the theorems above, so pin the shipped Rust values here.
example : (0.1 : ℝ) = Constants.alpha0PerMin := by rfl
example : (0.007 : ℝ) = Constants.betaPerMin := by rfl
example : (9500.0 : ℝ) = Constants.i0Lux := by rfl
example : (100.0 : ℝ) = Constants.i1Lux := by rfl
example : (0.5 : ℝ) = Constants.pExponent := by rfl

end CircadianProofs.Photoreceptor
