//! NOAA Global Monitoring Laboratory solar elevation ephemeris.

use core::f64::consts::PI;

use ce_types::EngineError;

/// Milliseconds per 24-hour day.
const MS_PER_DAY: i64 = 86_400_000;

/// Milliseconds per minute.
const MS_PER_MINUTE: f64 = 60_000.0;

/// Sine of an angle in degrees.
fn sin_deg(deg: f64) -> f64 {
    ce_math::sin(deg * PI / 180.0)
}

/// Cosine of an angle in degrees.
fn cos_deg(deg: f64) -> f64 {
    ce_math::cos(deg * PI / 180.0)
}

/// Euclidean modulo on `f64`, normalizing `-0.0` and `r == period` to `0.0`.
#[allow(clippy::float_cmp)]
fn rem_euclid_norm(x: f64, period: f64) -> f64 {
    let r = x.rem_euclid(period);
    if r == 0.0 || r == period { 0.0 } else { r }
}

/// Validates geographic coordinates.
fn validate_coordinates(lat_deg: f64, lon_deg: f64) -> Result<(), EngineError> {
    if !lat_deg.is_finite() || !(-90.0..=90.0).contains(&lat_deg) {
        return Err(EngineError::InvalidArgument);
    }
    if !lon_deg.is_finite() || !(-180.0..=180.0).contains(&lon_deg) {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// Sun declination (radians) and equation of time (minutes) for a Julian century.
struct SunPosition {
    /// Solar declination in radians.
    declination_rad: f64,
    /// Equation of time in minutes.
    equation_of_time_min: f64,
}

/// Computes solar declination and equation of time for a Julian century.
#[allow(clippy::unreadable_literal)]
fn sun_position(julian_century: f64) -> SunPosition {
    let t = julian_century;
    let mean_longitude_deg = rem_euclid_norm(280.46646 + t * (36000.76983 + 0.0003032 * t), 360.0);
    let mean_anomaly_deg = 357.52911 + t * (35999.05029 - 0.0001537 * t);
    let eccentricity = 0.016_708_634 - t * (0.000_042_037 + 0.000_000_126_7 * t);
    let equation_of_center_deg = sin_deg(mean_anomaly_deg)
        * (1.914602 - t * (0.004817 + 0.000014 * t))
        + sin_deg(2.0 * mean_anomaly_deg) * (0.019993 - 0.000101 * t)
        + sin_deg(3.0 * mean_anomaly_deg) * 0.000289;
    let true_longitude_deg = mean_longitude_deg + equation_of_center_deg;
    let omega_deg = 125.04 - 1934.136 * t;
    let apparent_longitude_deg = true_longitude_deg - 0.00569 - 0.00478 * sin_deg(omega_deg);
    let mean_obliquity_deg =
        23.0 + (26.0 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60.0) / 60.0;
    let obliquity_deg = mean_obliquity_deg + 0.00256 * cos_deg(omega_deg);

    let declination_sin = (ce_math::sin(obliquity_deg * PI / 180.0)
        * ce_math::sin(apparent_longitude_deg * PI / 180.0))
    .clamp(-1.0, 1.0);
    let declination_rad = ce_math::asin(declination_sin);

    let tan_half_obliq = ce_math::tan(obliquity_deg * PI / 360.0);
    let y = ce_math::pow(tan_half_obliq, 2.0);
    let equation_of_time_series_rad = y * sin_deg(2.0 * mean_longitude_deg)
        - 2.0 * eccentricity * sin_deg(mean_anomaly_deg)
        + 4.0 * eccentricity * y * sin_deg(mean_anomaly_deg) * cos_deg(2.0 * mean_longitude_deg)
        - 0.5 * y * y * sin_deg(4.0 * mean_longitude_deg)
        - 1.25 * eccentricity * eccentricity * sin_deg(2.0 * mean_anomaly_deg);
    let equation_of_time_min = 4.0 * equation_of_time_series_rad * 180.0 / PI;

    SunPosition {
        declination_rad,
        equation_of_time_min,
    }
}

/// Geometric solar elevation angle, in degrees, at `(lat_deg, lon_deg)` at `utc_ms`.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] for non-finite coordinates or
/// latitude outside `[-90, 90]` / longitude outside `[-180, 180]`.
#[allow(clippy::cast_precision_loss, clippy::as_conversions)]
pub fn solar_elevation_deg(lat_deg: f64, lon_deg: f64, utc_ms: i64) -> Result<f64, EngineError> {
    validate_coordinates(lat_deg, lon_deg)?;

    let julian_day = (utc_ms as f64) / (MS_PER_DAY as f64) + 2_440_587.5;
    let julian_century = (julian_day - 2_451_545.0) / 36_525.0;
    let sun = sun_position(julian_century);

    let utc_minutes_of_day = (utc_ms.rem_euclid(MS_PER_DAY) as f64) / MS_PER_MINUTE;
    let true_solar_time_min = rem_euclid_norm(
        utc_minutes_of_day + sun.equation_of_time_min + 4.0 * lon_deg,
        1440.0,
    );
    let hour_angle_rad = (true_solar_time_min / 4.0 - 180.0) * PI / 180.0;
    let lat_rad = lat_deg * PI / 180.0;

    let sin_elevation = ce_math::sin(lat_rad) * ce_math::sin(sun.declination_rad)
        + ce_math::cos(lat_rad) * ce_math::cos(sun.declination_rad) * ce_math::cos(hour_angle_rad);
    let clamped = sin_elevation.clamp(-1.0, 1.0);
    Ok(ce_math::asin(clamped) * 180.0 / PI)
}
