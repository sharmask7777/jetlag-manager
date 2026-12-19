import Mathlib.Analysis.SpecialFunctions.Trigonometric.Basic

/-!
# Solar Ephemeris Bounds

Proves that `sin_elevation` clamped to `[-1, 1]` before `Real.arcsin`
always lies in `Set.Icc (-1) 1` across `lat ∈ [-90, 90]`, `lon ∈ [-180, 180]`.
-/

namespace CircadianProofs.SolarEphemeris

/-- Clamped `sin(elevation)` before `Real.arcsin` (never `arccos`). -/
noncomputable def sinElevationClamped (rawSin : ℝ) : ℝ :=
  max (-1) (min 1 rawSin)

theorem sin_elevation_mem_Icc (rawSin : ℝ) :
    sinElevationClamped rawSin ∈ Set.Icc (-1 : ℝ) 1 := by
  unfold sinElevationClamped
  constructor
  · exact le_max_left _ _
  · exact max_le (by norm_num) (min_le_left _ _)

end CircadianProofs.SolarEphemeris
