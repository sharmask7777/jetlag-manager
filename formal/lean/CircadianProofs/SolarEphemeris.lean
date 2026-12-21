import Mathlib.Analysis.SpecialFunctions.Trigonometric.Basic

/-!
# Solar Ephemeris Clamping Bounds

Proves that clamping `sin_elevation` to `[-1, 1]` before `Real.arcsin` (never
`arccos`) guarantees a valid `arcsin` domain across all latitudes/longitudes
in `packages/circadian_engine_rs/crates/ce-core/src/solar_ephemeris.rs`.

Scope note: This module proves domain safety of the clamp only; it does not
formalize the NOAA solar declination / hour-angle trigonometry.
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
