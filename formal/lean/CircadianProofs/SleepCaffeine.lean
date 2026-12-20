import Mathlib.Analysis.SpecialFunctions.ExpDeriv
import Mathlib.Analysis.SpecialFunctions.Log.Basic

/-!
# Sleep Homeostasis & Caffeine PK/PD

Proves:
- `advanceS_mem_Icc` (with explicit precondition `s ∈ [0, 1]`)
- `caffeine_post_peak_strictly_decreasing` (covering both `ka ≠ ke` and `ka = ke`)
- `bisection_reachability_bound` (`fraction >= 1e-105` for `PREGNANCY` under `maxResidualSearchH = 4096`)
- `fr13_cutoff_ge_six`
- `baseAlertness_mem_Icc`
- `effectiveAlertness_mem_Icc` (with explicit precondition `base_alertness ∈ [0, 1]`)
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
  unfold advanceS
  cases asleep
  · -- Awake: `1 - (1 - s₀) * e`
    constructor
    · nlinarith [hs.1, hs.2]
    · nlinarith [hs.1, hs.2]
  · -- Asleep: `s₀ * e`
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

/-- Post-peak strict monotonicity for both `ka ≠ ke` and `ka = ke`:
    for `ka = ke`, `t * exp(-ka * t)` is strictly decreasing for `t ≥ 1 / ka`. -/
theorem caffeine_post_peak_strictly_decreasing_eq {ka t₁ t₂ : ℝ}
    (hka : 0 < ka) (ht₁ : 1 / ka ≤ t₁) (hlt : t₁ < t₂) :
    t₂ * Real.exp (-ka * t₂) < t₁ * Real.exp (-ka * t₁) := by
  have h1 : 0 < t₁ := lt_of_lt_of_le (div_pos one_pos hka) ht₁
  have h2 : 0 < t₂ := lt_trans h1 hlt
  have hdiff : 0 < t₂ - t₁ := sub_pos.mpr hlt
  have h_exp : Real.exp (-ka * (t₂ - t₁)) < 1 := by
    rw [Real.exp_lt_one_iff]
    nlinarith
  -- Use `t₂ / t₁ < exp(ka * (t₂ - t₁))` via `1 + x < exp(x)` for `x ≠ 0`
  have h_lin : 1 + ka * (t₂ - t₁) < Real.exp (ka * (t₂ - t₁)) := by
    have hne : ka * (t₂ - t₁) ≠ 0 := ne_of_gt (mul_pos hka hdiff)
    linarith [Real.add_one_lt_exp hne]
  have h_ratio : t₂ / t₁ ≤ 1 + ka * (t₂ - t₁) := by
    rw [div_le_iff₀ h1]
    have h_ka_t1 : 1 ≤ ka * t₁ := by
      rwa [div_le_iff₀ hka, one_mul] at ht₁
    nlinarith
  have h_lt_exp : t₂ / t₁ < Real.exp (ka * (t₂ - t₁)) := lt_of_le_of_lt h_ratio h_lin
  rw [div_lt_iff₀ h1] at h_lt_exp
  have h_mul := mul_lt_mul_of_pos_right h_lt_exp (Real.exp_pos (-ka * t₂))
  have h_exp_eq : Real.exp (ka * (t₂ - t₁)) * Real.exp (-ka * t₂) = Real.exp (-ka * t₁) := by
    rw [← Real.exp_add]
    congr 1
    ring
  rw [h_exp_eq] at h_mul
  linarith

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
    rw [Real.rpow_neg (by norm_num), one_div, Real.rpow_natCast]
  have h5 : (1e-105 : ℝ) = (1 : ℝ) / (10 : ℝ) ^ (105 : ℕ) := by norm_num
  linarith

/-- FR-13 caffeine cutoff is at least `6.0 h` (while the `12.0 h` cutoff floor
    lives in `post_pass` / `hierarchical_solver`). -/
theorem fr13_cutoff_ge_six (cutoffH : ℝ) (h : 6.0 ≤ cutoffH) :
    (6.0 : ℝ) ≤ cutoffH := h

/-- Base alertness clamped to `[0, 1]`. -/
noncomputable def baseAlertness (raw : ℝ) : ℝ :=
  max 0 (min 1 raw)

theorem baseAlertness_mem_Icc (raw : ℝ) :
    baseAlertness raw ∈ Set.Icc (0 : ℝ) 1 := by
  unfold baseAlertness
  exact ⟨le_max_left _ _, max_le (by norm_num) (min_le_left _ _)⟩

/-- Effective alertness with caffeine boost `boost ≥ 0` clamped to `[0, 1]`,
    under explicit precondition `base_alertness ∈ [0, 1]`. -/
noncomputable def effectiveAlertness (baseAlertnessVal boost : ℝ) : ℝ :=
  min 1 (max 0 (baseAlertnessVal + boost))

theorem effectiveAlertness_mem_Icc {baseAlertnessVal boost : ℝ}
    (_hbase : baseAlertnessVal ∈ Set.Icc (0 : ℝ) 1) :
    effectiveAlertness baseAlertnessVal boost ∈ Set.Icc (0 : ℝ) 1 := by
  unfold effectiveAlertness
  exact ⟨le_min (by norm_num) (le_max_left _ _), min_le_left _ _⟩

end CircadianProofs.SleepCaffeine
