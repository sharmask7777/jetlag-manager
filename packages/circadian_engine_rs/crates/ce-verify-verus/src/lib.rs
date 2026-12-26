//! Standalone Verus deductive verification crate for discrete circadian engine invariants.
//!
//! # Verification Boundary
//! - `f64` finiteness, NaN/Inf rejection, and IEEE-754 rounding are owned by Kani / `ce-verify`.
//! - Unbounded discrete integer/boolean invariants (arbitrary `n` doses, arbitrary `n` segments,
//!   exact `24 * 3_600_000` ms boundary expiration, and `count_zero_duration_markers`) are owned
//!   by Verus in this crate.
//! - Caffeine doses and caps are modeled in **scaled fixed-point nanograms** (`1 mg = 1_000_000 ng`)
//!   so the strict exceedance check is `total_ng > cap_ng + 1`.

/// 1 milligram in nanograms (`1_000_000 ng`).
pub const NG_PER_MG: i64 = 1_000_000;

/// 24 hours in milliseconds (`86_400_000 ms`).
pub const MS_PER_24H: i64 = 24 * 3_600_000;

/// Clinical gate output in pure integer/boolean form.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ClinicalGateResult {
    /// Effective melatonin usage after clinical gating.
    pub effective_use_melatonin: bool,
    /// Whether phase-advance light is permitted.
    pub allow_phase_advance_light: bool,
    /// Maximum prescribed lux (integer lux).
    pub max_prescribed_lux: u32,
    /// Daily caffeine cap in nanograms (`1 mg = 1_000_000 ng`).
    pub daily_caffeine_cap_ng: i64,
    /// Photic duration multiplier in basis points (`10_000 = 1.00x`, `13_500 = 1.35x`).
    pub photic_duration_multiplier_bps: u32,
}

#[cfg(verus_keep_ghost)]
use vstd::prelude::*;

#[cfg(verus_keep_ghost)]
verus! {

/// Spec: 24-hour window membership. A dose at `t_prev` is active at `t_curr` iff
/// `t_curr - t_prev < MS_PER_24H` (exact `24 * 3_600_000` ms boundary expires).
pub open spec fn dose_active_at(t_prev: int, t_curr: int) -> bool {
    t_prev <= t_curr && (t_curr - t_prev) < 86_400_000
}

/// Spec: sum of active doses in `doses[0..=idx]` at time `doses[idx].0`.
pub open spec fn window_sum_ng(doses: Seq<(i64, i64, bool)>, idx: int, count_zero_duration_markers: bool) -> int
    decreases idx
{
    if idx < 0 || idx >= doses.len() {
        0
    } else {
        let t_curr = doses[idx].0 as int;
        let d_ng = doses[idx].1 as int;
        let is_zero_dur = doses[idx].2;
        let include = if count_zero_duration_markers || !is_zero_dur { d_ng } else { 0 };
        include + window_sum_before(doses, idx - 1, t_curr, count_zero_duration_markers)
    }
}

pub open spec fn window_sum_before(
    doses: Seq<(i64, i64, bool)>,
    j: int,
    t_curr: int,
    count_zero_duration_markers: bool,
) -> int
    decreases j
{
    if j < 0 {
        0
    } else {
        let t_prev = doses[j].0 as int;
        let d_ng = doses[j].1 as int;
        let is_zero_dur = doses[j].2;
        let rest = window_sum_before(doses, j - 1, t_curr, count_zero_duration_markers);
        if dose_active_at(t_prev, t_curr) && (count_zero_duration_markers || !is_zero_dur) {
            d_ng + rest
        } else {
            rest
        }
    }
}

/// 1. Sleep-budget bounds check.
pub exec fn sleep_budget_ok(
    total_sleep_ms: i64,
    max_continuous_ms: i64,
    max_24h_ms: i64,
    horizon_ms: i64,
) -> (ok: bool)
    requires
        horizon_ms >= 0,
        max_continuous_ms >= 0,
        max_24h_ms >= 0,
    ensures
        ok == (total_sleep_ms >= 0
            && total_sleep_ms <= horizon_ms
            && total_sleep_ms <= max_continuous_ms
            && total_sleep_ms <= max_24h_ms),
{
    total_sleep_ms >= 0
        && total_sleep_ms <= horizon_ms
        && total_sleep_ms <= max_continuous_ms
        && total_sleep_ms <= max_24h_ms
}

/// 2. Clinical-gate completeness matching `ce-core::evaluate_clinical_gates_core`.
///
/// Bit layout of `mask`:
/// - bit 0 (`1`): `light_perception` (1 = true)
/// - bit 1 (`2`): `bipolar_history`
/// - bit 2 (`4`): `pregnant_or_nursing` (or `CaffeineMetabolism::Pregnancy`)
/// - bit 3 (`8`): `retinal_disease || photosensitizing_meds`
/// - bit 4 (`16`): `melatonin_contraindications`
/// - bit 5 (`32`): `caffeine_sensitive`
pub exec fn clinical_gate_evaluate(
    mask: u32,
    age_years: u32,
    use_melatonin: bool,
    _photic_entrainment_enabled: bool,
) -> (res: ClinicalGateResult)
    ensures
        res.allow_phase_advance_light == ((mask & 2u32) == 0u32),
        res.max_prescribed_lux == (if (mask & 8u32) != 0u32 { 500u32 } else { 10_000u32 }),
        res.effective_use_melatonin == (use_melatonin && (mask & 20u32) == 0u32),
        res.daily_caffeine_cap_ng == (if (mask & 36u32) != 0u32 { 200 * NG_PER_MG } else { 400 * NG_PER_MG }),
        res.photic_duration_multiplier_bps == (if age_years >= 60 { 13_500u32 } else { 10_000u32 }),
{
    let bipolar = (mask & 2u32) != 0u32;
    let pregnancy = (mask & 4u32) != 0u32;
    let ocular_cap = (mask & 8u32) != 0u32;
    let mel_contra = (mask & 16u32) != 0u32;
    let caf_sens = (mask & 32u32) != 0u32;
    let allow_phase_advance_light = !bipolar;
    let max_prescribed_lux: u32 = if ocular_cap { 500 } else { 10_000 };
    let effective_use_melatonin = use_melatonin && !(mel_contra || pregnancy);
    let daily_caffeine_cap_ng: i64 = if pregnancy || caf_sens { 200 * NG_PER_MG } else { 400 * NG_PER_MG };
    let photic_duration_multiplier_bps: u32 = if age_years >= 60 { 13_500 } else { 10_000 };
    ClinicalGateResult {
        effective_use_melatonin,
        allow_phase_advance_light,
        max_prescribed_lux,
        daily_caffeine_cap_ng,
        photic_duration_multiplier_bps,
    }
}

/// 3. Rolling 24 h caffeine window check in scaled fixed-point nanograms (`1 mg = 1_000_000 ng`).
/// Returns `true` iff any 24 h window has `total_ng > cap_ng + 1`.
/// Exact `24 * 3_600_000` ms boundary expires (`t_curr - t_prev >= MS_PER_24H`).
pub exec fn caffeine_rolling_cap_exceeded_ng(
    sorted_doses: &[(i64, i64, bool)],
    cap_ng: i64,
    count_zero_duration_markers: bool,
) -> (exceeded: bool)
    requires
        cap_ng >= 0,
        cap_ng < i64::MAX - 1,
        forall|i: int, j: int| 0 <= i < j < sorted_doses.len() ==> sorted_doses[i].0 <= sorted_doses[j].0,
        forall|i: int| 0 <= i < sorted_doses.len() ==> sorted_doses[i].0 >= 0 && sorted_doses[i].1 >= 0,
    ensures
        exceeded == (exists|k: int| 0 <= k < sorted_doses.len()
            && window_sum_ng(sorted_doses@, k, count_zero_duration_markers) > (cap_ng as int) + 1),
{
    let n = sorted_doses.len();
    let mut i: usize = 0;
    while i < n
        invariant
            0 <= i <= n,
            n == sorted_doses.len(),
        decreases n - i
    {
        let t_curr = sorted_doses[i].0;
        let mut total_ng: i128 = 0;
        let mut j: usize = 0;
        while j <= i
            invariant
                0 <= j <= i + 1,
                i < n,
                n == sorted_doses.len(),
            decreases (i + 1) - j
        {
            let (t_prev, d_ng, is_zero_dur) = sorted_doses[j];
            if t_curr - t_prev < MS_PER_24H && (count_zero_duration_markers || !is_zero_dur) {
                total_ng = total_ng + (d_ng as i128);
            }
            j = j + 1;
        }
        if total_ng > (cap_ng as i128) + 1 {
            return true;
        }
        i = i + 1;
    }
    false
}

/// 4. Segment partition and monotonicity check.
pub exec fn segments_partition_and_monotone(
    starts_ms: &[i64],
    ends_ms: &[i64],
    horizon_start_ms: i64,
    horizon_end_ms: i64,
) -> (ok: bool)
    requires
        starts_ms.len() == ends_ms.len(),
    ensures
        ok ==> (
            (starts_ms.len() == 0 ==> horizon_start_ms == horizon_end_ms)
            && (starts_ms.len() > 0 ==> (
                starts_ms[0] == horizon_start_ms
                && ends_ms[starts_ms.len() - 1] == horizon_end_ms
                && forall|k: int| 0 <= k < starts_ms.len() ==> starts_ms[k] < ends_ms[k]
                && forall|k: int| 0 <= k + 1 < starts_ms.len() ==> ends_ms[k] == starts_ms[k + 1]
            ))
        ),
{
    let n = starts_ms.len();
    if n == 0 {
        return horizon_start_ms == horizon_end_ms;
    }
    if starts_ms[0] != horizon_start_ms || ends_ms[n - 1] != horizon_end_ms {
        return false;
    }
    let mut i: usize = 0;
    while i < n
        invariant
            0 <= i <= n,
            n == starts_ms.len(),
            n == ends_ms.len(),
            n > 0,
            starts_ms[0] == horizon_start_ms,
            ends_ms[n - 1] == horizon_end_ms,
            forall|k: int| 0 <= k < i ==> starts_ms[k] < ends_ms[k],
            forall|k: int| 0 <= k < i && k + 1 < n ==> ends_ms[k] == starts_ms[k + 1],
        decreases n - i
    {
        if starts_ms[i] >= ends_ms[i] {
            return false;
        }
        if i + 1 < n && ends_ms[i] != starts_ms[i + 1] {
            return false;
        }
        i = i + 1;
    }
    true
}

/// 5. Primary-block tiling checker soundness.
pub exec fn primary_tiling_sound(
    starts_ms: &[i64],
    ends_ms: &[i64],
    slot_ms: i64,
    horizon_start_ms: i64,
    horizon_end_ms: i64,
) -> (ok: bool)
    requires
        starts_ms.len() == ends_ms.len(),
        slot_ms > 0,
        horizon_start_ms >= 0,
        forall|k: int| 0 <= k < starts_ms.len() ==> starts_ms[k] >= horizon_start_ms && ends_ms[k] >= horizon_start_ms,
    ensures
        ok ==> (
            (starts_ms.len() == 0 ==> horizon_start_ms == horizon_end_ms)
            && (starts_ms.len() > 0 ==> (
                starts_ms[0] == horizon_start_ms
                && ends_ms[starts_ms.len() - 1] == horizon_end_ms
                && forall|k: int| 0 <= k < starts_ms.len() ==> starts_ms[k] < ends_ms[k]
                && forall|k: int| 0 <= k + 1 < starts_ms.len() ==> ends_ms[k] == starts_ms[k + 1]
                && forall|k: int| 0 <= k < starts_ms.len() ==> (starts_ms[k] - horizon_start_ms) % slot_ms == 0
                && forall|k: int| 0 <= k < starts_ms.len() ==> (ends_ms[k] - horizon_start_ms) % slot_ms == 0
            ))
        ),
{
    if !segments_partition_and_monotone(starts_ms, ends_ms, horizon_start_ms, horizon_end_ms) {
        return false;
    }
    let n = starts_ms.len();
    let mut i: usize = 0;
    while i < n
        invariant
            0 <= i <= n,
            n == starts_ms.len(),
            n == ends_ms.len(),
            slot_ms > 0,
            forall|k: int| 0 <= k < i ==> (starts_ms[k] - horizon_start_ms) % slot_ms == 0,
            forall|k: int| 0 <= k < i ==> (ends_ms[k] - horizon_start_ms) % slot_ms == 0,
        decreases n - i
    {
        if (starts_ms[i] - horizon_start_ms) % slot_ms != 0
            || (ends_ms[i] - horizon_start_ms) % slot_ms != 0
        {
            return false;
        }
        i = i + 1;
    }
    true
}

} // verus!

#[cfg(not(verus_keep_ghost))]
/// 1. Sleep-budget bounds check.
pub fn sleep_budget_ok(
    total_sleep_ms: i64,
    max_continuous_ms: i64,
    max_24h_ms: i64,
    horizon_ms: i64,
) -> bool {
    total_sleep_ms >= 0
        && total_sleep_ms <= horizon_ms
        && total_sleep_ms <= max_continuous_ms
        && total_sleep_ms <= max_24h_ms
}

#[cfg(not(verus_keep_ghost))]
/// 2. Clinical-gate completeness matching `ce-core::evaluate_clinical_gates_core`.
pub fn clinical_gate_evaluate(
    mask: u32,
    age_years: u32,
    use_melatonin: bool,
    _photic_entrainment_enabled: bool,
) -> ClinicalGateResult {
    let bipolar = (mask & 2u32) != 0u32;
    let pregnancy = (mask & 4u32) != 0u32;
    let ocular_cap = (mask & 8u32) != 0u32;
    let mel_contra = (mask & 16u32) != 0u32;
    let caf_sens = (mask & 32u32) != 0u32;
    let allow_phase_advance_light = !bipolar;
    let max_prescribed_lux: u32 = if ocular_cap { 500 } else { 10_000 };
    let effective_use_melatonin = use_melatonin && !(mel_contra || pregnancy);
    let daily_caffeine_cap_ng: i64 = if pregnancy || caf_sens {
        200 * NG_PER_MG
    } else {
        400 * NG_PER_MG
    };
    let photic_duration_multiplier_bps: u32 = if age_years >= 60 { 13_500 } else { 10_000 };
    ClinicalGateResult {
        effective_use_melatonin,
        allow_phase_advance_light,
        max_prescribed_lux,
        daily_caffeine_cap_ng,
        photic_duration_multiplier_bps,
    }
}

#[cfg(not(verus_keep_ghost))]
/// 3. Rolling 24 h caffeine window check in scaled fixed-point nanograms (`1 mg = 1_000_000 ng`).
/// Returns `true` iff any 24 h window has `total_ng > cap_ng + 1`.
/// Exact `24 * 3_600_000` ms boundary expires (`t_curr - t_prev >= MS_PER_24H`).
pub fn caffeine_rolling_cap_exceeded_ng(
    sorted_doses: &[(i64, i64, bool)],
    cap_ng: i64,
    count_zero_duration_markers: bool,
) -> bool {
    let n = sorted_doses.len();
    for i in 0..n {
        let t_curr = sorted_doses[i].0;
        let mut total_ng: i128 = 0;
        for &(t_prev, d_ng, is_zero_dur) in &sorted_doses[..=i] {
            if t_curr - t_prev < MS_PER_24H && (count_zero_duration_markers || !is_zero_dur) {
                total_ng += i128::from(d_ng);
            }
        }
        if total_ng > i128::from(cap_ng) + 1 {
            return true;
        }
    }
    false
}

#[cfg(not(verus_keep_ghost))]
/// 4. Segment partition and monotonicity check.
pub fn segments_partition_and_monotone(
    starts_ms: &[i64],
    ends_ms: &[i64],
    horizon_start_ms: i64,
    horizon_end_ms: i64,
) -> bool {
    let n = starts_ms.len();
    if n == 0 {
        return horizon_start_ms == horizon_end_ms;
    }
    if starts_ms[0] != horizon_start_ms || ends_ms[n - 1] != horizon_end_ms {
        return false;
    }
    for i in 0..n {
        if starts_ms[i] >= ends_ms[i] {
            return false;
        }
        if i + 1 < n && ends_ms[i] != starts_ms[i + 1] {
            return false;
        }
    }
    true
}

#[cfg(not(verus_keep_ghost))]
/// 5. Primary-block tiling checker soundness.
pub fn primary_tiling_sound(
    starts_ms: &[i64],
    ends_ms: &[i64],
    slot_ms: i64,
    horizon_start_ms: i64,
    horizon_end_ms: i64,
) -> bool {
    if !segments_partition_and_monotone(starts_ms, ends_ms, horizon_start_ms, horizon_end_ms) {
        return false;
    }
    for i in 0..starts_ms.len() {
        if (starts_ms[i] - horizon_start_ms) % slot_ms != 0
            || (ends_ms[i] - horizon_start_ms) % slot_ms != 0
        {
            return false;
        }
    }
    true
}
