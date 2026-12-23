import Mathlib.Data.Real.Basic
import Mathlib.Order.Interval.Set.Basic
import Mathlib.Tactic

/-!
# Phase Estimator Clamping Bounds

Proves `clampTauC ∈ [23.85, 24.45]` and `clampEtaAge ∈ [0.35, 1.0]` for the
clamping step applied by `estimate_tau_c` and `estimate_eta_age` in
`packages/circadian_engine_rs/crates/ce-core/src/phase_estimator.rs`.

Scope note: This module proves the range-safety of the final clamps only; it
does not formalize the full MEQ/MCTQ linear regression or `15:00` branch cut.
-/

namespace CircadianProofs.PhaseEstimator

/-- Clamped intrinsic circadian period `τ_c` in hours. -/
noncomputable def clampTauC (tauC : ℝ) : ℝ :=
  max 23.85 (min 24.45 tauC)

theorem tauC_mem_Icc (tauC : ℝ) :
    clampTauC tauC ∈ Set.Icc (23.85 : ℝ) 24.45 := by
  unfold clampTauC
  constructor
  · exact le_max_left _ _
  · exact max_le (by norm_num) (min_le_left _ _)

/-- Age-dependent light sensitivity factor `η_age` clamped to `[0.35, 1.0]`. -/
noncomputable def clampEtaAge (eta : ℝ) : ℝ :=
  max 0.35 (min 1.0 eta)

theorem etaAge_mem_Icc (eta : ℝ) :
    clampEtaAge eta ∈ Set.Icc (0.35 : ℝ) 1.0 := by
  unfold clampEtaAge
  constructor
  · exact le_max_left _ _
  · exact max_le (by norm_num) (min_le_left _ _)

end CircadianProofs.PhaseEstimator
