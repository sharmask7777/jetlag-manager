//! Roenneberg MCTQ chronotype, intrinsic period, and baseline phase estimation (Module 1).

use ce_types::{ProfileSnapshot, Sex};

/// Roenneberg MCTQ sleep-corrected chronotype & social jetlag metrics (Module 1).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MctqMetrics {
    /// Free-day midsleep (hours, `[0, 24)`).
    pub msf_h: f64,
    /// Workday midsleep (hours, `[0, 24)`).
    pub msw_h: f64,
    /// Workday sleep duration (hours).
    pub sd_work_h: f64,
    /// Free-day sleep duration (hours).
    pub sd_free_h: f64,
    /// Weekly average sleep duration (hours).
    pub sd_week_h: f64,
    /// Sleep-corrected free-day midsleep (hours, `[0, 24)`).
    pub msf_sc_h: f64,
    /// Social jetlag `|MSF - MSW|` (hours).
    pub social_jetlag_h: f64,
}

/// Baseline circadian phase, intrinsic period, and optical modifiers (Module 1).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BaselinePhaseEstimate {
    /// MCTQ metrics.
    pub mctq: MctqMetrics,
    /// Baseline DLMO in local hours (`[0, 24)`).
    pub dlmo0_h: f64,
    /// Baseline `CBTmin` in local hours (`[0, 24)`).
    pub cbt_min0_h: f64,
    /// Phase uncertainty in hours.
    pub sigma_phi0_h: f64,
    /// Intrinsic circadian period `tau_c` in hours.
    pub tau_c_h: f64,
    /// Age-adjusted ocular transmittance factor in `[0.35, 1.0]`.
    pub eta_age: f64,
}

/// Wraps `hours` into `[0, 24)` using Euclidean modulo, normalizing `-0.0` and `24.0` to `0.0`.
#[allow(clippy::float_cmp)]
fn mod24(hours: f64) -> f64 {
    let r = hours.rem_euclid(24.0);
    if r == 0.0 || r == 24.0 { 0.0 } else { r }
}

/// Sleep duration in hours, wrapping past midnight.
fn sleep_duration_h(start_min: i32, end_min: i32) -> f64 {
    let diff = end_min.saturating_sub(start_min).rem_euclid(1440);
    f64::from(diff) / 60.0
}

/// Signed circular difference `a - b` in `(-12, 12]` hours.
fn circ_diff_h(a: f64, b: f64) -> f64 {
    let mut d = mod24(a - b);
    if d > 12.0 {
        d -= 24.0;
    }
    d
}

/// Computes MCTQ `MSF`, `MSW`, `MSF_sc`, and social jetlag from workday/free-day sleep.
#[must_use]
#[allow(clippy::similar_names)]
pub fn compute_mctq(profile: &ProfileSnapshot) -> MctqMetrics {
    let sd_work = sleep_duration_h(profile.work_sleep_start_min, profile.work_sleep_end_min);
    let sd_free = sleep_duration_h(profile.free_sleep_start_min, profile.free_sleep_end_min);
    let so_work = f64::from(profile.work_sleep_start_min) / 60.0;
    let so_free = f64::from(profile.free_sleep_start_min) / 60.0;
    let msw = mod24(so_work + sd_work / 2.0);
    let msf = mod24(so_free + sd_free / 2.0);
    let sd_week = (5.0 * sd_work + 2.0 * sd_free) / 7.0;
    let msf_sc = if sd_free > sd_work {
        mod24(msf - 0.5 * (sd_free - sd_week))
    } else {
        msf
    };
    let sjl = circ_diff_h(msf, msw).abs();
    MctqMetrics {
        msf_h: msf,
        msw_h: msw,
        sd_work_h: sd_work,
        sd_free_h: sd_free,
        sd_week_h: sd_week,
        msf_sc_h: msf_sc,
        social_jetlag_h: sjl,
    }
}

/// Maps chronotype / MEQ to intrinsic period `tau_c` in `[23.85, 24.45]` h
/// with Duffy et al. (2011) `-0.09` h female sex prior.
#[must_use]
pub fn estimate_tau_c(profile: &ProfileSnapshot) -> f64 {
    let base_offset = profile.meq_score.map_or_else(
        || profile.chronotype.tau_offset_h() * (0.25 / 0.15),
        |meq| {
            let norm = (f64::from(50_i32.saturating_sub(meq)) / 35.0).clamp(-1.0, 1.0);
            norm * 0.25
        },
    );
    let sex_prior = match profile.sex {
        Sex::Female => -0.09,
        Sex::Male => 0.0,
        Sex::OtherUnspecified => -0.045,
    };
    (24.18 + base_offset + sex_prior).clamp(23.85, 24.45)
}

/// Age-adjusted ocular transmittance factor in `[0.35, 1.0]` (`1.0 <= 35y`, `0.40` at `70y`).
#[must_use]
pub fn estimate_eta_age(age_years: i32) -> f64 {
    if age_years <= 35 {
        return 1.0;
    }
    let raw = 1.0 - 0.60 * (f64::from(age_years.saturating_sub(35)) / 35.0);
    raw.max(0.35)
}

/// Estimates baseline `DLMO_0`, `CBTmin_0`, `sigma_phi_0`, `tau_c`, and `eta_age` (Module 1).
#[must_use]
pub fn estimate_baseline_phase(profile: &ProfileSnapshot) -> BaselinePhaseEstimate {
    let mctq = compute_mctq(profile);
    let raw_wake_free = if mctq.sd_free_h > mctq.sd_work_h {
        mod24(mctq.msf_sc_h + 0.5 * mctq.sd_week_h)
    } else {
        f64::from(profile.free_sleep_end_min) / 60.0
    };
    let canonical_wake = if raw_wake_free > 15.0 {
        raw_wake_free - 24.0
    } else {
        raw_wake_free
    };
    let dlmo0 = mod24(0.80 * canonical_wake + 15.17);
    let cbt_min0 = mod24(dlmo0 + 7.0);
    let sigma_phi0 = if mctq.social_jetlag_h > 2.0 { 2.0 } else { 1.5 };
    BaselinePhaseEstimate {
        mctq,
        dlmo0_h: dlmo0,
        cbt_min0_h: cbt_min0,
        sigma_phi0_h: sigma_phi0,
        tau_c_h: estimate_tau_c(profile),
        eta_age: estimate_eta_age(profile.age_years),
    }
}
