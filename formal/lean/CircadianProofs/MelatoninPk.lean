import CircadianProofs.Constants
import Mathlib.Analysis.SpecialFunctions.ExpDeriv

/-!
# Melatonin 3-Compartment PK/PD Model

Matches the shipped Rust constants and sigmoid receptor effect in
`packages/circadian_engine_rs/crates/ce-core/src/melatonin_pk.rs`:
- `BETA_IP_PER_H = 2.8188` (`ka`: pineal infusion rate, `H1 -> H2`)
- `BETA_CP_PER_H = 1.206`  (`ke`: plasma clearance rate, `H2 -> out`)
- `BETA_AP_PER_H = 1.4`    (`kp`: oral absorption rate, `H3 -> H2`)
- `M_MAX = 0.019513`, `H_SAT = 861.0`, `SIGMA = 50.0`

Proves:
1. Decoupled compartment decay factors `h1₀ exp(-ka t)`, `h3₀ exp(-kp t)`,
   and the homogeneous `H2` term `h2₀ exp(-ke t)` are non-negative.
   (Note: the full coupled `H2(t)` variation-of-constants integral adds
   non-negative contributions from `H1(s)` and `H3(s)`.)
2. `euler_stage_nonneg`: generic explicit Euler stage preserves non-negativity
   when `0 ≤ α * h * max(ka, ke, kp) ≤ 1`.
3. `rk4_stages_nonneg`: all three RK4 intermediate stages (`y1, y2, y3`) and
   `rk4_update_nonneg`: the full linear RK4 update preserve non-negativity of
   `(h1, h2, h3)` for `h ∈ [0, 0.05]` using the shipped constants
   (`2.8188, 1.206, 1.4`), since `0.05 * 2.8188 = 0.14094 ≤ 1`.
4. `effect_mem_Ioo` and `effect_mem_Icc`: the shipped logistic sigmoid
   `M_MAX / (1 + exp((H_SAT - h2) / SIGMA))` lies strictly in `(0, M_MAX)` over `ℝ`.
   (Note: `dt_h == 0.0` in Rust `MelatoninPk::step` returns early without adding oral bolus.)

`rhs` is the homogeneous right-hand side; `rhsWithSynthesis` adds the non-negative
pineal synthesis term the shipped `MelatoninPk::derivative` applies to `dh1`.
-/

namespace CircadianProofs.MelatoninPk

open Real

/-- 3-compartment melatonin state `(h1, h2, h3)` in pmol/L. -/
structure MelatoninState where
  h1 : ℝ
  h2 : ℝ
  h3 : ℝ

/-- Linear homogeneous ODE right-hand side `A * y` with `ka, ke, kp ≥ 0`:
    `dh1/dt = -ka * h1`
    `dh2/dt = ka * h1 - ke * h2 + kp * h3`
    `dh3/dt = -kp * h3` -/
noncomputable def rhs (ka ke kp : ℝ) (y : MelatoninState) : MelatoninState :=
  { h1 := -ka * y.h1
    h2 := ka * y.h1 - ke * y.h2 + kp * y.h3
    h3 := -kp * y.h3 }

/-- Full derivative including non-negative pineal synthesis (Rust `melatonin_pk.rs:177-182`). -/
noncomputable def rhsWithSynthesis (ka ke kp synthesis : ℝ) (y : MelatoninState) : MelatoninState :=
  let k := rhs ka ke kp y
  { h1 := k.h1 + synthesis, h2 := k.h2, h3 := k.h3 }

/-- Decoupled exponential decay bounds for `(h1, h2, h3)` remain non-negative for `t ≥ 0`. -/
theorem continuous_flow_nonneg {ka ke kp t h1₀ h2₀ h3₀ : ℝ}
    (_hka : 0 ≤ ka) (_hke : 0 ≤ ke) (_hkp : 0 ≤ kp) (_ht : 0 ≤ t)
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
    (hka : 0 ≤ ka) (_hke : 0 ≤ ke) (hkp : 0 ≤ kp)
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

/-- For `h ∈ [0, 0.05]` and the shipped Rust constants
    `BETA_IP_PER_H = 2.8188`, `BETA_CP_PER_H = 1.206`, `BETA_AP_PER_H = 1.4`,
    every RK4 intermediate stage `y1 = y + (h/2) k1`, `y2 = y + (h/2) k2`,
    `y3 = y + h k3` preserves non-negativity of all three compartments `(h1, h2, h3)`. -/
theorem rk4_stages_nonneg {h : ℝ} {y : MelatoninState}
    (hh : h ∈ Set.Icc (0 : ℝ) 0.05)
    (h1_nn : 0 ≤ y.h1) (h2_nn : 0 ≤ y.h2) (h3_nn : 0 ≤ y.h3) :
    let ka : ℝ := 2.8188
    let ke : ℝ := 1.206
    let kp : ℝ := 1.4
    let k1 := rhs ka ke kp y
    let y1 : MelatoninState :=
      { h1 := y.h1 + (h / 2) * k1.h1
        h2 := y.h2 + (h / 2) * k1.h2
        h3 := y.h3 + (h / 2) * k1.h3 }
    let k2 := rhs ka ke kp y1
    let y2 : MelatoninState :=
      { h1 := y.h1 + (h / 2) * k2.h1
        h2 := y.h2 + (h / 2) * k2.h2
        h3 := y.h3 + (h / 2) * k2.h3 }
    let k3 := rhs ka ke kp y2
    let y3 : MelatoninState :=
      { h1 := y.h1 + h * k3.h1
        h2 := y.h2 + h * k3.h2
        h3 := y.h3 + h * k3.h3 }
    (0 ≤ y1.h1 ∧ 0 ≤ y1.h2 ∧ 0 ≤ y1.h3) ∧
    (0 ≤ y2.h1 ∧ 0 ≤ y2.h2 ∧ 0 ≤ y2.h3) ∧
    (0 ≤ y3.h1 ∧ 0 ≤ y3.h2 ∧ 0 ≤ y3.h3) := by
  dsimp [rhs]
  have hh0 : 0 ≤ h := hh.1
  have hh1 : h ≤ 0.05 := hh.2
  have hka : (0 : ℝ) ≤ 2.8188 := by norm_num
  have hke : (0 : ℝ) ≤ 1.206 := by norm_num
  have hkp : (0 : ℝ) ≤ 1.4 := by norm_num
  refine ⟨?_, ?_, ?_⟩
  · -- Stage 1: y1 = y + (h/2) k1
    have h1 := euler_stage_nonneg (ka := 2.8188) (ke := 1.206) (kp := 1.4)
      (α := (1 : ℝ) / 2) (h := h) (y := y)
      hka hke hkp (by norm_num) hh0 h1_nn h2_nn h3_nn
      (by linarith) (by linarith) (by linarith)
    dsimp [rhs] at h1
    simpa [div_eq_mul_inv, mul_comm, mul_left_comm, mul_assoc] using h1
  · -- Stage 2: y2 = y + (h/2) k2
    refine ⟨?_, ?_, ?_⟩
    · have : y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1))) =
          (1 - 7047 / 5000 * h + 49660209 / 25000000 * (h * h)) * y.h1 := by ring
      rw [this]
      clear this
      exact mul_nonneg (by nlinarith) h1_nn
    · have : y.h2 + h / 2 * (2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)) -
          1.206 * (y.h2 + h / 2 * (2.8188 * y.h1 - 1.206 * y.h2 + 1.4 * y.h3)) +
          1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))) =
          (1 - 603 / 1000 * h + 363609 / 1000000 * (h * h)) * y.h2 +
          (7047 / 5000 * h - 35453457 / 12500000 * (h * h)) * y.h1 +
          (7 / 10 * h - 9121 / 10000 * (h * h)) * y.h3 := by ring
      rw [this]
      clear this
      exact add_nonneg
        (add_nonneg (mul_nonneg (by nlinarith) h2_nn) (mul_nonneg (by nlinarith) h1_nn))
        (mul_nonneg (by nlinarith) h3_nn)
    · have : y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))) =
          (1 - 7 / 10 * h + 49 / 100 * (h * h)) * y.h3 := by ring
      rw [this]
      clear this
      exact mul_nonneg (by nlinarith) h3_nn
  · -- Stage 3: y3 = y + h k3
    refine ⟨?_, ?_, ?_⟩
    · have : y.h1 + h * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1))))) =
          (1 - 7047 / 2500 * h + 49660209 / 12500000 * (h * h) -
            349955492823 / 62500000000 * (h * h * h)) * y.h1 := by ring
      rw [this]
      clear this
      exact mul_nonneg (by nlinarith) h1_nn
    · have : y.h2 + h * (2.8188 * (y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)))) -
          1.206 * (y.h2 + h / 2 * (2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)) -
            1.206 * (y.h2 + h / 2 * (2.8188 * y.h1 - 1.206 * y.h2 + 1.4 * y.h3)) +
            1.4 * (y.h3 + h / 2 * (-1.4 * y.h3)))) +
          1.4 * (y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))))) =
          (1 - 603 / 500 * h + 363609 / 500000 * (h * h) -
            219256227 / 500000000 * (h * h * h)) * y.h2 +
          (7047 / 2500 * h - 35453457 / 6250000 * (h * h) +
            563739838533 / 62500000000 * (h * h * h)) * y.h1 +
          (7 / 5 * h - 9121 / 5000 * (h * h) + 8929963 / 5000000 * (h * h * h)) * y.h3 := by ring
      rw [this]
      clear this
      exact add_nonneg
        (add_nonneg (mul_nonneg (by nlinarith) h2_nn) (mul_nonneg (by nlinarith) h1_nn))
        (mul_nonneg (by nlinarith) h3_nn)
    · have : y.h3 + h * (-1.4 * (y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))))) =
          (1 - 7 / 5 * h + 49 / 50 * (h * h) - 343 / 500 * (h * h * h)) * y.h3 := by ring
      rw [this]
      clear this
      exact mul_nonneg (by nlinarith) h3_nn

/-- The complete RK4 update `y + h/6 (k1 + 2k2 + 2k3 + k4)` preserves non-negativity
    for `h ∈ [0, 0.05]` with the shipped constants. -/
theorem rk4_update_nonneg {h : ℝ} {y : MelatoninState}
    (hh : h ∈ Set.Icc (0 : ℝ) 0.05)
    (h1_nn : 0 ≤ y.h1) (h2_nn : 0 ≤ y.h2) (h3_nn : 0 ≤ y.h3) :
    let ka : ℝ := 2.8188
    let ke : ℝ := 1.206
    let kp : ℝ := 1.4
    let k1 := rhs ka ke kp y
    let y1 : MelatoninState := { h1 := y.h1 + h / 2 * k1.h1, h2 := y.h2 + h / 2 * k1.h2, h3 := y.h3 + h / 2 * k1.h3 }
    let k2 := rhs ka ke kp y1
    let y2 : MelatoninState := { h1 := y.h1 + h / 2 * k2.h1, h2 := y.h2 + h / 2 * k2.h2, h3 := y.h3 + h / 2 * k2.h3 }
    let k3 := rhs ka ke kp y2
    let y3 : MelatoninState := { h1 := y.h1 + h * k3.h1, h2 := y.h2 + h * k3.h2, h3 := y.h3 + h * k3.h3 }
    let k4 := rhs ka ke kp y3
    0 ≤ y.h1 + h / 6 * (k1.h1 + 2 * k2.h1 + 2 * k3.h1 + k4.h1) ∧
    0 ≤ y.h2 + h / 6 * (k1.h2 + 2 * k2.h2 + 2 * k3.h2 + k4.h2) ∧
    0 ≤ y.h3 + h / 6 * (k1.h3 + 2 * k2.h3 + 2 * k3.h3 + k4.h3) := by
  dsimp only
  dsimp [rhs]
  have hh0 : 0 ≤ h := hh.1
  have hh1 : h ≤ 0.05 := hh.2
  have hsq_le : h * h ≤ 0.05 * h := by nlinarith
  have hcu_le : h * h * h ≤ 0.0025 * h := by nlinarith [hsq_le]
  have hqu_le : h * h * h * h ≤ 0.000125 * h := by nlinarith [hcu_le]
  refine ⟨?_, ?_, ?_⟩
  · have : y.h1 + h / 6 *
        (-2.8188 * y.h1 +
          2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1))) +
          2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1))))) +
          (-2.8188 * (y.h1 + h * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)))))))) =
        y.h1 * (1 - 7047 / 2500 * h + 49660209 / 12500000 * (h * h) -
          116651830941 / 31250000000 * (h * h * h) +
          822045452641227 / 312500000000000 * (h * h * h * h)) := by ring
    rw [this]
    clear this
    exact mul_nonneg h1_nn (by nlinarith [hsq_le, hcu_le, hqu_le])
  · have : y.h2 + h / 6 *
        ((2.8188 * y.h1 - 1.206 * y.h2 + 1.4 * y.h3) +
          2 * (2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)) -
            1.206 * (y.h2 + h / 2 * (2.8188 * y.h1 - 1.206 * y.h2 + 1.4 * y.h3)) +
            1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))) +
          2 * (2.8188 * (y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)))) -
            1.206 * (y.h2 + h / 2 * (2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)) -
              1.206 * (y.h2 + h / 2 * (2.8188 * y.h1 - 1.206 * y.h2 + 1.4 * y.h3)) +
              1.4 * (y.h3 + h / 2 * (-1.4 * y.h3)))) +
            1.4 * (y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))))) +
          (2.8188 * (y.h1 + h * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)))))) -
            1.206 * (y.h2 + h * (2.8188 * (y.h1 + h / 2 * (-2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)))) -
              1.206 * (y.h2 + h / 2 * (2.8188 * (y.h1 + h / 2 * (-2.8188 * y.h1)) -
                1.206 * (y.h2 + h / 2 * (2.8188 * y.h1 - 1.206 * y.h2 + 1.4 * y.h3)) +
                1.4 * (y.h3 + h / 2 * (-1.4 * y.h3)))) +
              1.4 * (y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3)))))) +
            1.4 * (y.h3 + h * (-1.4 * (y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3)))))))) =
        y.h1 * (7047 / 2500 * h - 35453457 / 6250000 * (h * h) +
            187913279511 / 31250000000 * (h * h * h) -
            347150997591723 / 78125000000000 * (h * h * h * h)) +
          y.h2 * (1 - 603 / 500 * h + 363609 / 500000 * (h * h) -
            73085409 / 250000000 * (h * h * h) +
            44070501627 / 500000000000 * (h * h * h * h)) +
          y.h3 * (7 / 5 * h - 9121 / 5000 * (h * h) + 8929963 / 7500000 * (h * h * h) -
            7785767689 / 15000000000 * (h * h * h * h)) := by ring
    rw [this]
    clear this
    exact add_nonneg
      (add_nonneg (mul_nonneg h1_nn (by nlinarith [hsq_le, hcu_le, hqu_le])) (mul_nonneg h2_nn (by nlinarith [hsq_le, hcu_le, hqu_le])))
      (mul_nonneg h3_nn (by nlinarith [hsq_le, hcu_le, hqu_le]))
  · have : y.h3 + h / 6 *
        (-1.4 * y.h3 +
          2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))) +
          2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3))))) +
          (-1.4 * (y.h3 + h * (-1.4 * (y.h3 + h / 2 * (-1.4 * (y.h3 + h / 2 * (-1.4 * y.h3)))))))) =
        y.h3 * (1 - 7 / 5 * h + 49 / 50 * (h * h) - 343 / 750 * (h * h * h) +
          2401 / 15000 * (h * h * h * h)) := by ring
    rw [this]
    clear this
    exact mul_nonneg h3_nn (by nlinarith [hsq_le, hcu_le, hqu_le])

-- Bridge examples: the numerals the RK4 theorems above hard-code are the
-- shipped Rust constants, so drift in either side fails the build here.
example : (2.8188 : ℝ) = Constants.betaIpPerH := by rfl
example : (1.206 : ℝ) = Constants.betaCpPerH := by rfl
example : (1.4 : ℝ) = Constants.betaApPerH := by rfl

/-- Logistic sigmoid melatonin effect matching shipped Rust `MelatoninPk::effect`:
    `M(H2) = M_MAX / (1 + exp((H_SAT - H2) / SIGMA))`
    with `mMax > 0`, `sigma > 0`. -/
noncomputable def effect (mMax hSat sigma h2 : ℝ) : ℝ :=
  mMax / (1 + Real.exp ((hSat - h2) / sigma))

theorem effect_mem_Ioo {mMax hSat sigma h2 : ℝ}
    (hm : 0 < mMax) :
    0 < effect mMax hSat sigma h2 ∧ effect mMax hSat sigma h2 < mMax := by
  unfold effect
  have he : 0 < Real.exp ((hSat - h2) / sigma) := Real.exp_pos _
  have hden : 1 < 1 + Real.exp ((hSat - h2) / sigma) := by linarith
  constructor
  · exact div_pos hm (by linarith)
  · exact div_lt_self hm hden

theorem effect_mem_Icc {mMax hSat sigma h2 : ℝ}
    (hm : 0 < mMax) :
    effect mMax hSat sigma h2 ∈ Set.Icc (0 : ℝ) mMax := by
  have h := effect_mem_Ioo (hSat := hSat) (sigma := sigma) (h2 := h2) hm
  exact ⟨h.1.le, h.2.le⟩

end CircadianProofs.MelatoninPk
