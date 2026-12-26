import CircadianProofs.Constants
import Mathlib.Analysis.SpecialFunctions.ExpDeriv
import Mathlib.Analysis.SpecialFunctions.Log.Basic
import Mathlib.Analysis.SpecialFunctions.Pow.Real

/-!
# Sleep Homeostasis & Caffeine PK/PD

Proves:
- `advanceS_mem_Icc`
- `caffeine_post_peak_strictly_decreasing_eq` (covering `ka = ke`)
- `caffeine_post_peak_strictly_decreasing_ne` (covering `ka ≠ ke`)
- `bisection_reachability_bound` (`fraction >= 1e-105` for `PREGNANCY` under `maxResidualSearchH = 4096`)
- `fr13_cutoff_ge_six`
- `baseAlertness_mem_Icc`
- `effectiveAlertness_mem_Icc` (shipped multiplicative caffeine masking, with explicit
  preconditions `base_alertness ∈ [0, 1]` and `caffeine_mg_l ≥ 0`)
-/

namespace CircadianProofs.SleepCaffeine

open Real

/-- Exact exponential integration of Process S:
    - Awake (`asleep = false`): `S(t) = 1 - (1 - S₀) * exp(-dt / τ_w)`
    - Asleep (`asleep = true`): `S(t) = S₀ * exp(-dt / τ_s)` -/
noncomputable def advanceS (s₀ dt τ : ℝ) (asleep : Bool) : ℝ :=
  if asleep then
    s₀ * Real.exp (-dt / τ)
  else
    1 - (1 - s₀) * Real.exp (-dt / τ)

theorem advanceS_mem_Icc {s₀ dt τ : ℝ} {asleep : Bool}
    (hs : s₀ ∈ Set.Icc (0 : ℝ) 1) (hdt : 0 ≤ dt) (hτ : 0 < τ) :
    advanceS s₀ dt τ asleep ∈ Set.Icc (0 : ℝ) 1 := by
  have he_nonneg : 0 ≤ Real.exp (-dt / τ) := (Real.exp_pos _).le
  have he_le_one : Real.exp (-dt / τ) ≤ 1 := by
    rw [Real.exp_le_one_iff]
    exact div_nonpos_of_nonpos_of_nonneg (by linarith) hτ.le
  cases asleep
  · -- Awake: `1 - (1 - s₀) * e`
    simp only [advanceS, Bool.false_eq_true, if_false]
    constructor <;> nlinarith [hs.1, hs.2]
  · -- Asleep: `s₀ * e`
    simp only [advanceS, if_true]
    constructor
    · exact mul_nonneg hs.1 he_nonneg
    · calc s₀ * Real.exp (-dt / τ)
        _ ≤ 1 * 1 := mul_le_mul hs.2 he_le_one he_nonneg (by norm_num)
        _ = 1 := one_mul 1

/-- Caffeine plasma concentration for `t ≥ 0`:
    - `ka ≠ ke`: `(dose / vd) * (ka / (ka - ke)) * (exp(-ke * t) - exp(-ka * t))`
    - `ka = ke`: `(dose / vd) * ka * t * exp(-ka * t)` -/
noncomputable def caffeineConc (dose vd ka ke t : ℝ) : ℝ :=
  if ka = ke then
    (dose / vd) * ka * t * Real.exp (-ka * t)
  else
    (dose / vd) * (ka / (ka - ke)) * (Real.exp (-ke * t) - Real.exp (-ka * t))

/-- Post-peak strict monotonicity for `ka = ke`:
    `t * exp(-ka * t)` is strictly decreasing for `t ≥ 1 / ka`. -/
theorem caffeine_post_peak_strictly_decreasing_eq {ka t₁ t₂ : ℝ}
    (hka : 0 < ka) (ht₁ : 1 / ka ≤ t₁) (hlt : t₁ < t₂) :
    t₂ * Real.exp (-ka * t₂) < t₁ * Real.exp (-ka * t₁) := by
  have h1 : 0 < t₁ := lt_of_lt_of_le (div_pos one_pos hka) ht₁
  have hdiff : 0 < t₂ - t₁ := sub_pos.mpr hlt
  -- `1 + x < exp x` for `x = ka * (t₂ - t₁) > 0`
  have h_lin : 1 + ka * (t₂ - t₁) < Real.exp (ka * (t₂ - t₁)) := by
    have hne : ka * (t₂ - t₁) ≠ 0 := ne_of_gt (mul_pos hka hdiff)
    linarith [Real.add_one_lt_exp hne]
  have h_ka_t1 : 1 ≤ ka * t₁ := by
    have := (div_le_iff₀ hka).mp ht₁
    simpa [mul_comm] using this
  have h_ratio : t₂ / t₁ ≤ 1 + ka * (t₂ - t₁) := by
    rw [div_le_iff₀ h1]
    nlinarith [mul_nonneg (sub_nonneg.mpr h_ka_t1) hdiff.le]
  have h_lt_exp : t₂ / t₁ < Real.exp (ka * (t₂ - t₁)) := lt_of_le_of_lt h_ratio h_lin
  rw [div_lt_iff₀ h1] at h_lt_exp
  have h_mul := mul_lt_mul_of_pos_right h_lt_exp (Real.exp_pos (-ka * t₂))
  have h_exp_eq : Real.exp (ka * (t₂ - t₁)) * Real.exp (-ka * t₂) = Real.exp (-ka * t₁) := by
    rw [← Real.exp_add]
    congr 1
    ring
  calc t₂ * Real.exp (-ka * t₂)
      < (Real.exp (ka * (t₂ - t₁)) * t₁) * Real.exp (-ka * t₂) := h_mul
    _ = t₁ * Real.exp (-ka * t₁) := by
        rw [mul_comm (Real.exp (ka * (t₂ - t₁))) t₁, mul_assoc, h_exp_eq]

/-- Bisection reachability bound: for `PREGNANCY` (`t_half = 12 h`) under
    `maxResidualSearchH = 4096`, `2^(-4096 / 12) > 1e-105`.
    (Since `4096 / 12 < 342` and `2^(-342) > 10^(-103) > 10^(-105)`.) -/
theorem bisection_reachability_bound :
    (1e-105 : ℝ) ≤ (2 : ℝ) ^ (-(4096 : ℝ) / 12) := by
  have h1 : (2 : ℝ) ^ (342 : ℕ) < (10 : ℝ) ^ (105 : ℕ) := by norm_num
  have h2 : (1 : ℝ) / (10 : ℝ) ^ (105 : ℕ) < (1 : ℝ) / (2 : ℝ) ^ (342 : ℕ) :=
    one_div_lt_one_div_of_lt (by positivity) h1
  have h3 : (2 : ℝ) ^ (-(342 : ℝ)) ≤ (2 : ℝ) ^ (-(4096 : ℝ) / 12) := by
    apply Real.rpow_le_rpow_of_exponent_le (by norm_num)
    norm_num
  have h4 : (2 : ℝ) ^ (-(342 : ℝ)) = (1 : ℝ) / (2 : ℝ) ^ (342 : ℕ) := by
    rw [Real.rpow_neg (by norm_num)]
    norm_num
  have h5 : (1e-105 : ℝ) = (1 : ℝ) / (10 : ℝ) ^ (105 : ℕ) := by norm_num
  linarith

/-- Post-peak strict monotonicity for the asymmetric branch `ka ≠ ke` (`ka > 0`, `ke > 0`):
    for `t₁ ≥ t_peak` and `t₁ < t₂`, `C(t₂) < C(t₁)`. -/
theorem caffeine_post_peak_strictly_decreasing_ne {ka ke t₁ t₂ : ℝ}
    (hka : 0 < ka) (hke : 0 < ke) (hne : ka ≠ ke)
    (ht₁ : Real.log (ka / ke) / (ka - ke) ≤ t₁) (hlt : t₁ < t₂) :
    (ka / (ka - ke)) * (Real.exp (-ke * t₂) - Real.exp (-ka * t₂)) <
    (ka / (ka - ke)) * (Real.exp (-ke * t₁) - Real.exp (-ka * t₁)) := by
  have hf_strict_anti : StrictAntiOn
      (fun t : ℝ => (ka / (ka - ke)) * (Real.exp (-ke * t) - Real.exp (-ka * t)))
      (Set.Ici (Real.log (ka / ke) / (ka - ke))) := by
    apply strictAntiOn_of_deriv_neg (convex_Ici _)
    · exact (continuous_const.mul ((Real.continuous_exp.comp (continuous_const.mul continuous_id)).sub
        (Real.continuous_exp.comp (continuous_const.mul continuous_id)))).continuousOn
    · intro t ht
      have ht_gt : Real.log (ka / ke) / (ka - ke) < t := by
        simpa [interior_Ici] using ht
      have hderiv : deriv
          (fun x : ℝ => (ka / (ka - ke)) * (Real.exp (-ke * x) - Real.exp (-ka * x))) t =
          (ka / (ka - ke)) * (-ke * Real.exp (-ke * t) + ka * Real.exp (-ka * t)) := by
        have h1 : HasDerivAt (fun x : ℝ => Real.exp (-ke * x)) (-ke * Real.exp (-ke * t)) t := by
          have := ((hasDerivAt_id t).const_mul (-ke)).exp
          simpa [mul_comm, mul_left_comm, mul_assoc] using this
        have h2 : HasDerivAt (fun x : ℝ => Real.exp (-ka * x)) (-ka * Real.exp (-ka * t)) t := by
          have := ((hasDerivAt_id t).const_mul (-ka)).exp
          simpa [mul_comm, mul_left_comm, mul_assoc] using this
        simpa using ((h1.sub h2).const_mul (ka / (ka - ke))).deriv
      rw [hderiv]
      by_cases hgt : ke < ka
      · have hpos : 0 < ka - ke := sub_pos.mpr hgt
        have hlog : Real.log (ka / ke) < (ka - ke) * t := by
          have h := ht_gt
          rw [div_lt_iff₀ hpos] at h
          linarith
        have hratio : ka / ke < Real.exp ((ka - ke) * t) := by
          have := Real.exp_lt_exp.mpr hlog
          rwa [Real.exp_log (div_pos hka hke)] at this
        have hcmp : ka * Real.exp (-ka * t) < ke * Real.exp (-ke * t) := by
          rw [div_lt_iff₀ hke] at hratio
          have hmul := mul_lt_mul_of_pos_right hratio (Real.exp_pos (-ka * t))
          have hadd : Real.exp ((ka - ke) * t) * Real.exp (-ka * t) = Real.exp (-ke * t) := by
            rw [← Real.exp_add]
            congr 1
            ring
          calc ka * Real.exp (-ka * t)
              < (Real.exp ((ka - ke) * t) * ke) * Real.exp (-ka * t) := hmul
            _ = ke * Real.exp (-ke * t) := by
                rw [mul_comm (Real.exp ((ka - ke) * t)) ke, mul_assoc, hadd]
        exact mul_neg_of_pos_of_neg (div_pos hka hpos) (by linarith)
      · have hlt_ke : ka < ke := lt_of_le_of_ne (not_lt.mp hgt) hne
        have hneg : ka - ke < 0 := sub_neg.mpr hlt_ke
        have hlog : (ka - ke) * t < Real.log (ka / ke) := by
          have h := ht_gt
          rw [div_lt_iff_of_neg hneg] at h
          linarith
        have hratio : Real.exp ((ka - ke) * t) < ka / ke := by
          have := Real.exp_lt_exp.mpr hlog
          rwa [Real.exp_log (div_pos hka hke)] at this
        have hcmp : ke * Real.exp (-ke * t) < ka * Real.exp (-ka * t) := by
          rw [lt_div_iff₀ hke] at hratio
          have hmul := mul_lt_mul_of_pos_right hratio (Real.exp_pos (-ka * t))
          have hadd : Real.exp ((ka - ke) * t) * Real.exp (-ka * t) = Real.exp (-ke * t) := by
            rw [← Real.exp_add]
            congr 1
            ring
          calc ke * Real.exp (-ke * t)
              = (Real.exp ((ka - ke) * t) * ke) * Real.exp (-ka * t) := by
                rw [mul_comm (Real.exp ((ka - ke) * t)) ke, mul_assoc, hadd]
            _ < ka * Real.exp (-ka * t) := hmul
        exact mul_neg_of_neg_of_pos (div_neg_of_pos_of_neg hka hneg) (by linarith)
  exact hf_strict_anti ht₁ (le_trans ht₁ hlt.le) hlt

/-- FR-13 caffeine cutoff floor definition matching `SleepCaffeine::fr13_cutoff_h`:
    the cutoff is clamped to at least `6.0 h` (while the `12.0 h` CYP1A2/pregnancy
    floor lives in `post_pass`). -/
noncomputable def fr13CutoffH (residualTimeH : ℝ) : ℝ :=
  max 6.0 residualTimeH

theorem fr13_cutoff_ge_six (residualTimeH : ℝ) :
    (6.0 : ℝ) ≤ fr13CutoffH residualTimeH :=
  le_max_left _ _

/-- Base alertness clamped to `[0, 1]`. -/
noncomputable def baseAlertness (raw : ℝ) : ℝ :=
  max 0 (min 1 raw)

theorem baseAlertness_mem_Icc (raw : ℝ) :
    baseAlertness raw ∈ Set.Icc (0 : ℝ) 1 := by
  unfold baseAlertness
  exact ⟨le_max_left _ _, max_le (by norm_num) (min_le_left _ _)⟩

/-- Effective alertness with multiplicative caffeine masking (Rust `effective_alertness`):
    `mask = G_MAX * c / (c + IC50)`, `A_eff = clamp(base + (1 - base) * mask, 0, 1)`. -/
noncomputable def effectiveAlertness (base caffeineMgL : ℝ) : ℝ :=
  min 1 (max 0 (base + (1 - base) * (0.6 * caffeineMgL / (caffeineMgL + 12.5))))

theorem effectiveAlertness_mem_Icc {base c : ℝ}
    (hb : base ∈ Set.Icc (0 : ℝ) 1) (hc : 0 ≤ c) :
    effectiveAlertness base c ∈ Set.Icc (0 : ℝ) 1 := by
  have hden : 0 < c + 12.5 := by linarith
  have hmask_nn : 0 ≤ 0.6 * c / (c + 12.5) := div_nonneg (by nlinarith) hden.le
  have hmask_lt : 0.6 * c / (c + 12.5) < 0.6 := by
    rw [div_lt_iff₀ hden]
    nlinarith
  have hx0 : 0 ≤ base + (1 - base) * (0.6 * c / (c + 12.5)) := by
    have := mul_nonneg (by linarith [hb.2] : (0 : ℝ) ≤ 1 - base) hmask_nn
    nlinarith [hb.1]
  have hx1 : base + (1 - base) * (0.6 * c / (c + 12.5)) ≤ 1 := by
    have := mul_le_mul_of_nonneg_left hmask_lt.le (by linarith [hb.2] : (0 : ℝ) ≤ 1 - base)
    nlinarith [hb.2]
  unfold effectiveAlertness
  rw [max_eq_right hx0, min_eq_right hx1]
  exact ⟨hx0, hx1⟩

-- Bridge examples: pin the numerals in `effectiveAlertness` and the documented
-- process-S time constants to the shipped Rust constants.
example : (18.2 : ℝ) = Constants.tauWakeH := by rfl
example : (4.2 : ℝ) = Constants.tauSleepH := by rfl
example : (12.5 : ℝ) = Constants.ic50MgL := by rfl
example : (0.6 : ℝ) = Constants.gMax := by rfl

end CircadianProofs.SleepCaffeine
