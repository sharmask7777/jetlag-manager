//! Validated data model and canonical JSON hashing for the circadian engine.
//!
//! Every struct and enum here mirrors `packages/circadian_engine/lib/src/models.dart`
//! and `beam_search_solver.dart`. All domain invariants are enforced at runtime
//! by checked constructors returning [`Result<T, EngineError>`] rather than
//! `debug_assert!`.

#![forbid(unsafe_code)]

use core::fmt;
use std::collections::BTreeMap;

use serde::ser::{
    SerializeMap, SerializeSeq, SerializeStruct, SerializeStructVariant, SerializeTuple,
    SerializeTupleStruct, SerializeTupleVariant,
};
use serde::{Deserialize, Serialize, Serializer};
use sha2::{Digest, Sha256};

/// Milliseconds per hour as `f64`.
const MS_PER_HOUR: f64 = 3_600_000.0;

/// Minimum valid minute-of-day (`00:00`).
const MIN_MINUTE_OF_DAY: i32 = 0;

/// Maximum valid minute-of-day (`23:59`).
const MAX_MINUTE_OF_DAY: i32 = 1439;

/// Minimum valid MEQ score.
const MIN_MEQ: i32 = 16;

/// Maximum valid MEQ score.
const MAX_MEQ: i32 = 86;

/// Minimum valid adult age in years.
const MIN_AGE_YEARS: i32 = 18;

/// Maximum valid adult age in years.
const MAX_AGE_YEARS: i32 = 100;

/// Minimum valid UTC timezone offset in minutes (`UTC-12:00`).
const MIN_TZ_OFFSET_MIN: i32 = -720;

/// Maximum valid UTC timezone offset in minutes (`UTC+14:00`).
const MAX_TZ_OFFSET_MIN: i32 = 840;

/// Typed error returned by `ce-types` constructors and canonical hashing.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EngineError {
    /// An input violated a domain precondition or contained a non-finite float.
    InvalidArgument,
    /// A serialization failure occurred while building canonical JSON.
    SerializationFailed(String),
}

impl fmt::Display for EngineError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidArgument => f.write_str("invalid argument"),
            Self::SerializationFailed(msg) => write!(f, "serialization failed: {msg}"),
        }
    }
}

impl std::error::Error for EngineError {}

/// Converts an `i64` to `f64` for duration calculations.
#[allow(clippy::as_conversions, clippy::cast_precision_loss)]
const fn i64_to_f64(value: i64) -> f64 {
    value as f64
}

/// Converts a `f32` to `f64` for canonical float serialization.
#[allow(clippy::as_conversions)]
const fn f32_to_f64(value: f32) -> f64 {
    value as f64
}

/// Validates that `minute` is within `0..=1439`.
const fn validate_minute_of_day(minute: i32) -> Result<i32, EngineError> {
    if minute >= MIN_MINUTE_OF_DAY && minute <= MAX_MINUTE_OF_DAY {
        Ok(minute)
    } else {
        Err(EngineError::InvalidArgument)
    }
}

/// Chronotype bands from spec §3.2 (`user_profiles.chronotype`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum Chronotype {
    /// Extreme morning chronotype (`tau_x = 24.05 h`).
    ExtremeMorning,
    /// Moderate morning chronotype (`tau_x = 24.125 h`).
    ModerateMorning,
    /// Intermediate chronotype (`tau_x = 24.2 h`).
    Intermediate,
    /// Moderate evening chronotype (`tau_x = 24.275 h`).
    ModerateEvening,
    /// Extreme evening chronotype (`tau_x = 24.35 h`).
    ExtremeEvening,
}

impl Chronotype {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::ExtremeMorning => "EXTREME_MORNING",
            Self::ModerateMorning => "MODERATE_MORNING",
            Self::Intermediate => "INTERMEDIATE",
            Self::ModerateEvening => "MODERATE_EVENING",
            Self::ExtremeEvening => "EXTREME_EVENING",
        }
    }

    /// Returns the offset from the `24.2 h` reference period, in hours.
    #[must_use]
    pub const fn tau_offset_h(self) -> f64 {
        match self {
            Self::ExtremeMorning => -0.15,
            Self::ModerateMorning => -0.075,
            Self::Intermediate => 0.0,
            Self::ModerateEvening => 0.075,
            Self::ExtremeEvening => 0.15,
        }
    }

    /// Returns the intrinsic circadian period `tau_x` in hours.
    #[must_use]
    pub const fn tau_x_h(self) -> f64 {
        24.2 + self.tau_offset_h()
    }
}

/// Biological sex, as stored in `user_profiles.sex`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum Sex {
    /// Female.
    Female,
    /// Male.
    Male,
    /// Other or unspecified.
    OtherUnspecified,
}

impl Sex {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::Female => "FEMALE",
            Self::Male => "MALE",
            Self::OtherUnspecified => "OTHER_UNSPECIFIED",
        }
    }
}

/// Caffeine metabolizer phenotype (spec §2.3 / FR-13).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum CaffeineMetabolism {
    /// Fast metabolizer (`3.5 h` half-life).
    Fast,
    /// Normal metabolizer (`4.5 h` half-life).
    Normal,
    /// Slow metabolizer (`7.0 h` half-life).
    Slow,
    /// CYP1A2-inhibited metabolizer (`8.0 h` half-life).
    #[serde(rename = "CYP1A2_INHIBITED")]
    Cyp1a2Inhibited,
    /// Pregnancy (`12.0 h` half-life).
    Pregnancy,
}

impl CaffeineMetabolism {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::Fast => "FAST",
            Self::Normal => "NORMAL",
            Self::Slow => "SLOW",
            Self::Cyp1a2Inhibited => "CYP1A2_INHIBITED",
            Self::Pregnancy => "PREGNANCY",
        }
    }

    /// Returns the elimination half-life in hours.
    #[must_use]
    pub const fn half_life_h(self) -> f64 {
        match self {
            Self::Fast => 3.5,
            Self::Normal => 4.5,
            Self::Slow => 7.0,
            Self::Cyp1a2Inhibited => 8.0,
            Self::Pregnancy => 12.0,
        }
    }
}

/// Hard clinical safety & contraindication screen (Module 7).
#[allow(clippy::struct_excessive_bools)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClinicalScreen {
    /// History of bipolar disorder.
    pub bipolar_history: bool,
    /// Retinal disease contraindication.
    pub retinal_disease: bool,
    /// Photosensitizing medications.
    pub photosensitizing_meds: bool,
    /// Melatonin contraindications.
    pub melatonin_contraindications: bool,
    /// Intact light perception.
    pub light_perception: bool,
    /// Caffeine sensitivity.
    pub caffeine_sensitive: bool,
    /// Pregnant or nursing.
    pub pregnant_or_nursing: bool,
}

impl Default for ClinicalScreen {
    fn default() -> Self {
        Self {
            bipolar_history: false,
            retinal_disease: false,
            photosensitizing_meds: false,
            melatonin_contraindications: false,
            light_perception: true,
            caffeine_sensitive: false,
            pregnant_or_nursing: false,
        }
    }
}

/// Eyewear recommendation attached to light-avoidance or sleep blocks.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum EyewearMode {
    /// No eyewear required.
    None,
    /// Category 3 driving sunglasses.
    Cat3Driving,
    /// Amber indoor 530nm blue-blocking glasses.
    #[serde(rename = "AMBER_INDOOR_530NM")]
    AmberIndoor530nm,
    /// Blackout sleep mask.
    BlackoutMask,
}

impl EyewearMode {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::None => "NONE",
            Self::Cat3Driving => "CAT3_DRIVING",
            Self::AmberIndoor530nm => "AMBER_INDOOR_530NM",
            Self::BlackoutMask => "BLACKOUT_MASK",
        }
    }
}

/// Melatonin dosing mode (Module 4).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum MelatoninMode {
    /// Low-dose chronobiotic timing.
    Chronobiotic,
    /// Combined chronobiotic and soporific.
    Combined,
    /// Soporific sleep-aid dosing.
    Soporific,
}

impl MelatoninMode {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::Chronobiotic => "CHRONOBIOTIC",
            Self::Combined => "COMBINED",
            Self::Soporific => "SOPORIFIC",
        }
    }
}

/// Nap tier (Module 4).
///
/// The variant names are legacy: the durations are authoritative via
/// [`NapTier::duration_slots`] (30 and 90 minutes).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum NapTier {
    /// Legacy 15-minute power-nap name; the duration is 30 minutes.
    #[serde(rename = "POWER_15_MIN")]
    Power15Min,
    /// Legacy 75-minute recovery-nap name; the duration is 90 minutes.
    #[serde(rename = "RECOVERY_75_MIN")]
    Recovery75Min,
}

impl NapTier {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::Power15Min => "POWER_15_MIN",
            Self::Recovery75Min => "RECOVERY_75_MIN",
        }
    }

    /// Returns the nap duration in 15-minute solver slots.
    ///
    /// This is the single source of truth for nap durations: [`Self::Power15Min`]
    /// is 30 minutes (2 slots) and [`Self::Recovery75Min`] is 90 minutes (6
    /// slots). Both are accepted by the plan validator.
    ///
    /// The variant names are legacy: they date from the original 15-minute
    /// power and 75-minute recovery designs. They are kept, together with their
    /// [`Self::db_value`] strings, because `nap_tier` is persisted in the app
    /// database; the durations returned here are authoritative.
    #[must_use]
    pub const fn duration_slots(self) -> usize {
        match self {
            Self::Power15Min => 2,
            Self::Recovery75Min => 6,
        }
    }
}

/// Builder input for [`ProfileSnapshot::new`].
#[allow(clippy::struct_excessive_bools)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ProfileSnapshotInput {
    /// Habitual bedtime minute of day (`0..=1439`).
    pub sleep_start_min: i32,
    /// Habitual wake minute of day (`0..=1439`).
    pub sleep_end_min: i32,
    /// Work-day bedtime minute of day (`0..=1439`), defaulting to `sleep_start_min`.
    pub work_sleep_start_min: Option<i32>,
    /// Work-day wake minute of day (`0..=1439`), defaulting to `sleep_end_min`.
    pub work_sleep_end_min: Option<i32>,
    /// Free-day bedtime minute of day (`0..=1439`), defaulting to `sleep_start_min`.
    pub free_sleep_start_min: Option<i32>,
    /// Free-day wake minute of day (`0..=1439`), defaulting to `sleep_end_min`.
    pub free_sleep_end_min: Option<i32>,
    /// Optional Morningness-Eveningness Questionnaire score (`16..=86`).
    pub meq_score: Option<i32>,
    /// Chronotype band.
    pub chronotype: Chronotype,
    /// Age in years (`18..=100`).
    pub age_years: i32,
    /// Biological sex.
    pub sex: Sex,
    /// Caffeine metabolism phenotype.
    pub caffeine_metabolism: CaffeineMetabolism,
    /// Whether melatonin interventions are enabled.
    pub use_melatonin: bool,
    /// Whether caffeine interventions are enabled.
    pub use_caffeine: bool,
    /// Whether pre-travel shifting is enabled.
    pub use_pre_travel: bool,
    /// Whether naps are enabled.
    pub use_naps: bool,
    /// Body weight in kilograms (`> 0.0`, finite).
    pub body_weight_kg: f64,
    /// Habitual daily caffeine intake in mg (`>= 0.0`, finite).
    pub habitual_caffeine_mg: f64,
    /// Clinical contraindication screen.
    pub clinical_screen: ClinicalScreen,
}

impl Default for ProfileSnapshotInput {
    fn default() -> Self {
        Self {
            sleep_start_min: 23 * 60,
            sleep_end_min: 7 * 60,
            work_sleep_start_min: None,
            work_sleep_end_min: None,
            free_sleep_start_min: None,
            free_sleep_end_min: None,
            meq_score: None,
            chronotype: Chronotype::Intermediate,
            age_years: 30,
            sex: Sex::OtherUnspecified,
            caffeine_metabolism: CaffeineMetabolism::Normal,
            use_melatonin: false,
            use_caffeine: true,
            use_pre_travel: true,
            use_naps: true,
            body_weight_kg: 70.0,
            habitual_caffeine_mg: 0.0,
            clinical_screen: ClinicalScreen::default(),
        }
    }
}

/// Immutable profile snapshot consumed by the engine (FR-02).
#[allow(clippy::struct_excessive_bools)]
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProfileSnapshot {
    /// Habitual bedtime minute of day (`0..=1439`).
    pub sleep_start_min: i32,
    /// Habitual wake minute of day (`0..=1439`).
    pub sleep_end_min: i32,
    /// Work-day bedtime minute of day (`0..=1439`).
    pub work_sleep_start_min: i32,
    /// Work-day wake minute of day (`0..=1439`).
    pub work_sleep_end_min: i32,
    /// Free-day bedtime minute of day (`0..=1439`).
    pub free_sleep_start_min: i32,
    /// Free-day wake minute of day (`0..=1439`).
    pub free_sleep_end_min: i32,
    /// Optional MEQ score (`16..=86`).
    pub meq_score: Option<i32>,
    /// Chronotype band.
    pub chronotype: Chronotype,
    /// Age in years (`18..=100`).
    pub age_years: i32,
    /// Biological sex.
    pub sex: Sex,
    /// Caffeine metabolism phenotype.
    pub caffeine_metabolism: CaffeineMetabolism,
    /// Whether melatonin interventions are enabled.
    pub use_melatonin: bool,
    /// Whether caffeine interventions are enabled.
    pub use_caffeine: bool,
    /// Whether pre-travel shifting is enabled.
    pub use_pre_travel: bool,
    /// Whether naps are enabled.
    pub use_naps: bool,
    /// Body weight in kilograms (`> 0.0`, finite).
    pub body_weight_kg: f64,
    /// Habitual daily caffeine intake in mg (`>= 0.0`, finite).
    pub habitual_caffeine_mg: f64,
    /// Clinical contraindication screen.
    pub clinical_screen: ClinicalScreen,
}

impl ProfileSnapshot {
    /// Validates and constructs a [`ProfileSnapshot`].
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if any sleep minute, MEQ score,
    /// age, body weight, or habitual caffeine value is out of range or non-finite.
    pub fn new(input: ProfileSnapshotInput) -> Result<Self, EngineError> {
        let sleep_start_min = validate_minute_of_day(input.sleep_start_min)?;
        let sleep_end_min = validate_minute_of_day(input.sleep_end_min)?;
        let work_sleep_start_min =
            validate_minute_of_day(input.work_sleep_start_min.unwrap_or(sleep_start_min))?;
        let work_sleep_end_min =
            validate_minute_of_day(input.work_sleep_end_min.unwrap_or(sleep_end_min))?;
        let free_sleep_start_min =
            validate_minute_of_day(input.free_sleep_start_min.unwrap_or(sleep_start_min))?;
        let free_sleep_end_min =
            validate_minute_of_day(input.free_sleep_end_min.unwrap_or(sleep_end_min))?;

        validate_profile_scalars(&input)?;

        Ok(Self {
            sleep_start_min,
            sleep_end_min,
            work_sleep_start_min,
            work_sleep_end_min,
            free_sleep_start_min,
            free_sleep_end_min,
            meq_score: input.meq_score,
            chronotype: input.chronotype,
            age_years: input.age_years,
            sex: input.sex,
            caffeine_metabolism: input.caffeine_metabolism,
            use_melatonin: input.use_melatonin,
            use_caffeine: input.use_caffeine,
            use_pre_travel: input.use_pre_travel,
            use_naps: input.use_naps,
            body_weight_kg: input.body_weight_kg,
            habitual_caffeine_mg: input.habitual_caffeine_mg,
            clinical_screen: input.clinical_screen,
        })
    }
}

/// Validates non-minute scalar fields on `ProfileSnapshotInput`.
fn validate_profile_scalars(input: &ProfileSnapshotInput) -> Result<(), EngineError> {
    if let Some(meq) = input.meq_score
        && !(MIN_MEQ..=MAX_MEQ).contains(&meq)
    {
        return Err(EngineError::InvalidArgument);
    }
    if !(MIN_AGE_YEARS..=MAX_AGE_YEARS).contains(&input.age_years) {
        return Err(EngineError::InvalidArgument);
    }
    if !input.body_weight_kg.is_finite() || input.body_weight_kg <= 0.0 {
        return Err(EngineError::InvalidArgument);
    }
    if !input.habitual_caffeine_mg.is_finite() || input.habitual_caffeine_mg < 0.0 {
        return Err(EngineError::InvalidArgument);
    }
    Ok(())
}

/// One flight leg with authoritative UTC instants (spec §3.2 `flight_legs`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FlightLegUtc {
    /// Origin IATA airport code.
    pub origin_iata: String,
    /// Destination IATA airport code.
    pub dest_iata: String,
    /// Departure UTC epoch milliseconds.
    pub dep_utc_ms: i64,
    /// Arrival UTC epoch milliseconds.
    pub arr_utc_ms: i64,
    /// Departure timezone offset in minutes.
    pub dep_tz_offset_min: i32,
    /// Arrival timezone offset in minutes.
    pub arr_tz_offset_min: i32,
    /// Timezone database version string.
    pub tzdata_version: String,
}

impl FlightLegUtc {
    /// Validates and constructs a [`FlightLegUtc`].
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if `arr_utc_ms <= dep_utc_ms`
    /// or either timezone offset is outside `-720..=840`.
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        origin_iata: String,
        dest_iata: String,
        dep_utc_ms: i64,
        arr_utc_ms: i64,
        dep_tz_offset_min: i32,
        arr_tz_offset_min: i32,
        tzdata_version: String,
    ) -> Result<Self, EngineError> {
        if arr_utc_ms <= dep_utc_ms {
            return Err(EngineError::InvalidArgument);
        }
        if !(MIN_TZ_OFFSET_MIN..=MAX_TZ_OFFSET_MIN).contains(&dep_tz_offset_min)
            || !(MIN_TZ_OFFSET_MIN..=MAX_TZ_OFFSET_MIN).contains(&arr_tz_offset_min)
        {
            return Err(EngineError::InvalidArgument);
        }
        Ok(Self {
            origin_iata,
            dest_iata,
            dep_utc_ms,
            arr_utc_ms,
            dep_tz_offset_min,
            arr_tz_offset_min,
            tzdata_version,
        })
    }

    /// Returns the flight duration in hours.
    #[must_use]
    pub fn duration_h(&self) -> f64 {
        i64_to_f64(self.arr_utc_ms.saturating_sub(self.dep_utc_ms)) / MS_PER_HOUR
    }
}

/// Action kinds emitted in a plan (spec §3.2 `action_blocks.action_type`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum ActionType {
    /// Seek bright light.
    SeekLight,
    /// Avoid light.
    AvoidLight,
    /// Main sleep episode.
    Sleep,
    /// Scheduled nap.
    Nap,
    /// Melatonin dose marker.
    Melatonin,
    /// Caffeine permitted window.
    CaffeineOk,
    /// Caffeine cutoff marker.
    CaffeineCutoff,
    /// Peak fatigue window.
    PeakFatigue,
    /// Neutral background window.
    Neutral,
}

impl ActionType {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::SeekLight => "SEEK_LIGHT",
            Self::AvoidLight => "AVOID_LIGHT",
            Self::Sleep => "SLEEP",
            Self::Nap => "NAP",
            Self::Melatonin => "MELATONIN",
            Self::CaffeineOk => "CAFFEINE_OK",
            Self::CaffeineCutoff => "CAFFEINE_CUTOFF",
            Self::PeakFatigue => "PEAK_FATIGUE",
            Self::Neutral => "NEUTRAL",
        }
    }

    /// Returns `true` for point-in-time markers (`end_utc_ms == start_utc_ms`).
    #[must_use]
    pub const fn is_point_in_time(self) -> bool {
        matches!(self, Self::Melatonin | Self::CaffeineCutoff)
    }
}

/// Context environment attached to each block (spec §2.4 context mask).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum ContextEnv {
    /// Ground daytime.
    GroundDay,
    /// Ground nighttime.
    GroundNight,
    /// Airport transit.
    AirportTransit,
    /// In flight.
    InFlight,
    /// Takeoff or landing.
    TakeoffLanding,
}

impl ContextEnv {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::GroundDay => "GROUND_DAY",
            Self::GroundNight => "GROUND_NIGHT",
            Self::AirportTransit => "AIRPORT_TRANSIT",
            Self::InFlight => "IN_FLIGHT",
            Self::TakeoffLanding => "TAKEOFF_LANDING",
        }
    }
}

/// A single scheduled intervention block (spec §3.2 `action_blocks`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ActionBlock {
    /// Block start UTC epoch milliseconds.
    pub start_utc_ms: i64,
    /// Block end UTC epoch milliseconds.
    pub end_utc_ms: i64,
    /// Action kind (serialized as `"type"` to match Dart JSON).
    #[serde(rename = "type")]
    pub action_type: ActionType,
    /// Context environment.
    pub context_env: ContextEnv,
    /// Guidance localization key.
    pub guidance_code: String,
    /// Layer priority (`1` = primary, `2` = overlay).
    pub priority: i32,
    /// Optional minimum target illuminance in lux.
    pub target_lux_min: Option<i32>,
    /// Optional maximum target illuminance in lux.
    pub target_lux_max: Option<i32>,
    /// Optional minimum dose in mg.
    pub dose_mg_min: Option<f64>,
    /// Optional maximum dose in mg.
    pub dose_mg_max: Option<f64>,
    /// Optional eyewear recommendation.
    pub eyewear_mode: Option<EyewearMode>,
    /// Optional melatonin dosing mode.
    pub melatonin_mode: Option<MelatoninMode>,
    /// Optional nap tier.
    pub nap_tier: Option<NapTier>,
}

impl ActionBlock {
    /// Validates and constructs an [`ActionBlock`] with default overlay fields.
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if `end_utc_ms < start_utc_ms`.
    pub fn new(
        start_utc_ms: i64,
        end_utc_ms: i64,
        action_type: ActionType,
        context_env: ContextEnv,
        guidance_code: String,
    ) -> Result<Self, EngineError> {
        if end_utc_ms < start_utc_ms {
            return Err(EngineError::InvalidArgument);
        }
        Ok(Self {
            start_utc_ms,
            end_utc_ms,
            action_type,
            context_env,
            guidance_code,
            priority: 1,
            target_lux_min: None,
            target_lux_max: None,
            dose_mg_min: None,
            dose_mg_max: None,
            eyewear_mode: None,
            melatonin_mode: None,
            nap_tier: None,
        })
    }

    /// Returns the block duration in hours.
    #[must_use]
    pub fn duration_h(&self) -> f64 {
        i64_to_f64(self.end_utc_ms.saturating_sub(self.start_utc_ms)) / MS_PER_HOUR
    }

    /// Returns `true` if this block is a point-in-time marker.
    #[must_use]
    pub const fn is_point_in_time(&self) -> bool {
        self.action_type.is_point_in_time()
    }
}

/// Complete physiological state at one instant.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EngineState {
    /// JFK pacemaker activity; `CBTmin` occurs at `x ≈ -1`, `xc = 0`.
    pub x: f64,
    /// JFK complementary variable.
    pub xc: f64,
    /// Fraction of activated retinal photoreceptors (Process L).
    pub n: f64,
    /// Borbely Process S sleep pressure in `[0, 1]`.
    pub s: f64,
    /// Plasma caffeine concentration in mg/L.
    pub caffeine_mg_l: f64,
    /// Pineal melatonin compartment (pmol/L).
    pub melatonin_h1: f64,
    /// Plasma melatonin compartment (pmol/L).
    pub melatonin_h2: f64,
    /// Oral absorption compartment (pmol/L).
    pub melatonin_h3: f64,
    /// Post-awakening sleep inertia `W(t)` in `[0, 1]`.
    pub sleep_inertia_w: f64,
    /// Open-loop phase uncertainty standard deviation (hours).
    pub phase_sigma_h: f64,
}

impl Default for EngineState {
    fn default() -> Self {
        Self {
            x: 0.0,
            xc: 0.0,
            n: 0.0,
            s: 0.0,
            caffeine_mg_l: 0.0,
            melatonin_h1: 0.0,
            melatonin_h2: 0.0,
            melatonin_h3: 0.0,
            sleep_inertia_w: 0.0,
            phase_sigma_h: 1.5,
        }
    }
}

impl EngineState {
    /// Returns the limit-cycle radius `sqrt(x^2 + xc^2)`.
    #[must_use]
    pub fn r(&self) -> f64 {
        ce_math::sqrt(self.x * self.x + self.xc * self.xc)
    }

    /// Returns the phase `atan2(xc, x)` in radians; `CBTmin` sits at `pi`.
    #[must_use]
    pub fn phase_rad(&self) -> f64 {
        ce_math::atan2(self.xc, self.x)
    }
}

/// One physiological checkpoint of the solved trajectory.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StateCheckpoint {
    /// Checkpoint UTC epoch milliseconds.
    pub timestamp_utc_ms: i64,
    /// Physiological state at this checkpoint.
    pub state: EngineState,
    /// Predicted `CBTmin` UTC epoch milliseconds.
    pub predicted_cbtmin_ms: i64,
}

/// Strategy selected by the solver (spec §3.2 `circadian_plans.strategy`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum Strategy {
    /// Phase-advance strategy.
    ShiftAdvance,
    /// Phase-delay strategy.
    ShiftDelay,
    /// Quick-turnaround home-anchor strategy.
    QuickTurnaroundAnchor,
}

impl Strategy {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::ShiftAdvance => "SHIFT_ADVANCE",
            Self::ShiftDelay => "SHIFT_DELAY",
            Self::QuickTurnaroundAnchor => "QUICK_TURNAROUND_ANCHOR",
        }
    }
}

/// User override for the quick-turnaround comparator (FR-14).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum QuickTurnaroundOverride {
    /// Automatic dual-simulation comparator.
    Auto,
    /// Force the shift plan on eligible trips.
    ForceShift,
    /// Force the home-anchor plan on eligible trips.
    ForceAnchor,
}

impl QuickTurnaroundOverride {
    /// Returns the database string representation.
    #[must_use]
    pub const fn db_value(self) -> &'static str {
        match self {
            Self::Auto => "AUTO",
            Self::ForceShift => "FORCE_SHIFT",
            Self::ForceAnchor => "FORCE_ANCHOR",
        }
    }
}

/// Which `phi_target` trajectory the beam tracks (spec §2.5 plans).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SolverTargetMode {
    /// Ramp from home to the final leg's arrival offset.
    FinalDestination,
    /// Stay on the home schedule (`phi_target = phi_home`).
    HomeAnchor,
    /// Excursion: ramp home -> destination -> hold -> ramp back home.
    ShiftExcursion,
}

/// Result of one solver run.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanResult {
    /// Scheduled intervention blocks.
    pub blocks: Vec<ActionBlock>,
    /// Physiological state checkpoints.
    pub checkpoints: Vec<StateCheckpoint>,
    /// Selected strategy.
    pub strategy: Strategy,
    /// Solved phase shift in radians, if applicable.
    pub solved_delta_phi_rad: Option<f64>,
    /// Clinical warnings emitted during solving.
    pub clinical_warnings: Vec<String>,
    /// Unclamped desired horizon start used when this plan was generated.
    pub requested_horizon_start_utc_ms: Option<i64>,
}

impl PlanResult {
    /// Constructs a [`PlanResult`], rejecting non-finite `solved_delta_phi_rad`.
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if `solved_delta_phi_rad` is
    /// `Some(v)` where `v` is `NaN` or infinite.
    pub fn new(
        blocks: Vec<ActionBlock>,
        checkpoints: Vec<StateCheckpoint>,
        strategy: Strategy,
        solved_delta_phi_rad: Option<f64>,
        clinical_warnings: Vec<String>,
    ) -> Result<Self, EngineError> {
        if let Some(delta) = solved_delta_phi_rad
            && !delta.is_finite()
        {
            return Err(EngineError::InvalidArgument);
        }
        Ok(Self {
            blocks,
            checkpoints,
            strategy,
            solved_delta_phi_rad,
            clinical_warnings,
            requested_horizon_start_utc_ms: None,
        })
    }
}

/// Ground coordinates (and elevation) of one airport.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AirportLocation {
    /// Latitude in degrees (`-90.0..=90.0`).
    pub lat: f64,
    /// Longitude in degrees (`-180.0..=180.0`).
    pub lon: f64,
    /// Elevation in meters above sea level, if known.
    pub elevation_m: Option<f64>,
}

impl AirportLocation {
    /// Validates and constructs an [`AirportLocation`].
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if `lat`, `lon`, or
    /// `elevation_m` (when `Some`) is non-finite or out of range.
    pub fn new(lat: f64, lon: f64, elevation_m: Option<f64>) -> Result<Self, EngineError> {
        if !lat.is_finite() || !(-90.0..=90.0).contains(&lat) {
            return Err(EngineError::InvalidArgument);
        }
        if !lon.is_finite() || !(-180.0..=180.0).contains(&lon) {
            return Err(EngineError::InvalidArgument);
        }
        if let Some(elev) = elevation_m
            && !elev.is_finite()
        {
            return Err(EngineError::InvalidArgument);
        }
        Ok(Self {
            lat,
            lon,
            elevation_m,
        })
    }
}

/// Cost weights for the beam-search objective.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SolverWeights {
    /// Phase-error weight (`> 0.0`).
    pub phase: f64,
    /// Amplitude-floor guard weight (`>= 0.0`).
    pub amplitude: f64,
    /// Sleep-debt weight (`>= 0.0`).
    pub sleep_debt: f64,
    /// Context-penalty weight (`>= 0.0`).
    pub context: f64,
    /// Regime-switch penalty weight (`>= 0.0`).
    pub switch_penalty: f64,
    /// Wake-in-opportunity weight (`>= 0.0`).
    pub wake_in_opportunity: f64,
    /// Oversleep penalty weight (`>= 0.0`).
    pub oversleep: f64,
}

impl Default for SolverWeights {
    fn default() -> Self {
        Self {
            phase: 1.0,
            amplitude: 1000.0,
            sleep_debt: 4.0,
            context: 1.0,
            switch_penalty: 0.5,
            wake_in_opportunity: 0.5,
            oversleep: 4.0,
        }
    }
}

impl SolverWeights {
    /// Returns a [`SolverWeights`] with `phase` overridden, leaving other
    /// fields at their defaults.
    ///
    /// # Errors
    ///
    /// This constructor is infallible and always returns `Ok`; validation of
    /// non-positive or non-finite weights happens in [`SolverInput::new`].
    pub fn try_with_phase(phase: f64) -> Result<Self, EngineError> {
        Ok(Self {
            phase,
            ..Self::default()
        })
    }

    /// Validates that all weights are finite and non-negative, and `phase > 0`.
    fn validate(&self) -> Result<(), EngineError> {
        let non_neg = [
            self.amplitude,
            self.sleep_debt,
            self.context,
            self.switch_penalty,
            self.wake_in_opportunity,
            self.oversleep,
        ];
        if !self.phase.is_finite() || self.phase <= 0.0 {
            return Err(EngineError::InvalidArgument);
        }
        if non_neg.iter().any(|w| !w.is_finite() || *w < 0.0) {
            return Err(EngineError::InvalidArgument);
        }
        Ok(())
    }
}

/// Immutable solver input (FR-02 snapshot + UTC legs + FR-07 replan data).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SolverInput {
    /// User profile snapshot.
    pub profile: ProfileSnapshot,
    /// Chronologically ordered, non-overlapping flight legs.
    pub legs: Vec<FlightLegUtc>,
    /// Current wall-clock UTC epoch milliseconds.
    pub now_utc_ms: i64,
    /// Whether to freeze and replay `prior_plan` up to `now_utc_ms`.
    pub replan_from_now: bool,
    /// Airport locations keyed by IATA code.
    pub airport_locations: BTreeMap<String, AirportLocation>,
    /// Optional prior plan for replanning.
    pub prior_plan: Option<PlanResult>,
    /// Objective cost weights.
    pub weights: SolverWeights,
    /// Target phase trajectory mode.
    pub target_mode: SolverTargetMode,
    /// Quick-turnaround user override.
    pub quick_turnaround_override: QuickTurnaroundOverride,
    /// Whether prior-plan compliance is confirmed during open-loop replanning.
    pub compliance_confirmed: bool,
    /// Pre-travel shift window in days (`0..=3`).
    pub pre_travel_days: i32,
}

impl SolverInput {
    /// Validates and constructs a [`SolverInput`].
    ///
    /// # Errors
    ///
    /// Returns [`EngineError::InvalidArgument`] if `legs` is empty, legs
    /// overlap or are out of order, any leg endpoint is missing from
    /// `airport_locations` or lacks an elevation, or `weights` are invalid.
    pub fn new(
        profile: ProfileSnapshot,
        legs: Vec<FlightLegUtc>,
        now_utc_ms: i64,
        replan_from_now: bool,
        airport_locations: BTreeMap<String, AirportLocation>,
        weights: SolverWeights,
    ) -> Result<Self, EngineError> {
        if legs.is_empty() {
            return Err(EngineError::InvalidArgument);
        }
        weights.validate()?;
        validate_legs_and_airports(&legs, &airport_locations)?;

        Ok(Self {
            profile,
            legs,
            now_utc_ms,
            replan_from_now,
            airport_locations,
            prior_plan: None,
            weights,
            target_mode: SolverTargetMode::FinalDestination,
            quick_turnaround_override: QuickTurnaroundOverride::Auto,
            compliance_confirmed: true,
            pre_travel_days: 3,
        })
    }
}

/// Validates leg ordering, non-overlap, and airport location/elevation presence.
fn validate_legs_and_airports(
    legs: &[FlightLegUtc],
    airports: &BTreeMap<String, AirportLocation>,
) -> Result<(), EngineError> {
    let mut prev_arr: Option<i64> = None;
    for leg in legs {
        if let Some(arr) = prev_arr
            && leg.dep_utc_ms < arr
        {
            return Err(EngineError::InvalidArgument);
        }
        prev_arr = Some(leg.arr_utc_ms);

        for code in [&leg.origin_iata, &leg.dest_iata] {
            let loc = airports.get(code).ok_or(EngineError::InvalidArgument)?;
            if loc.elevation_m.is_none() {
                return Err(EngineError::InvalidArgument);
            }
        }
    }
    Ok(())
}

/// Canonical JSON value representation with sorted object keys.
enum CanonicalValue {
    /// JSON `null`.
    Null,
    /// JSON boolean.
    Bool(bool),
    /// Signed integer.
    Int(i128),
    /// Unsigned integer.
    Uint(u128),
    /// Finite IEEE-754 `f64` with `-0.0` normalized to `+0.0`.
    Float(f64),
    /// UTF-8 string.
    Str(String),
    /// JSON array.
    Array(Vec<Self>),
    /// JSON object with lexicographically sorted keys.
    Object(BTreeMap<String, Self>),
}

impl CanonicalValue {
    /// Appends compact canonical JSON to `out`.
    fn write_json(&self, out: &mut String) -> fmt::Result {
        match self {
            Self::Str(s) => write_escaped_str(s, out),
            Self::Array(items) => write_json_array(items, out),
            Self::Object(map) => write_json_object(map, out),
            _ => self.write_json_scalar(out),
        }
    }

    /// Appends a scalar canonical JSON value to `out`.
    fn write_json_scalar(&self, out: &mut String) -> fmt::Result {
        use fmt::Write as _;
        match self {
            Self::Null => {
                out.push_str("null");
                Ok(())
            }
            Self::Bool(true) => {
                out.push_str("true");
                Ok(())
            }
            Self::Bool(false) => {
                out.push_str("false");
                Ok(())
            }
            Self::Int(n) => write!(out, "{n}"),
            Self::Uint(n) => write!(out, "{n}"),
            Self::Float(f) => write_dart_float(*f, out),
            Self::Str(_) | Self::Array(_) | Self::Object(_) => Ok(()),
        }
    }
}

/// Appends a canonical JSON array to `out`.
fn write_json_array(items: &[CanonicalValue], out: &mut String) -> fmt::Result {
    out.push('[');
    for (idx, item) in items.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        item.write_json(out)?;
    }
    out.push(']');
    Ok(())
}

/// Appends a canonical JSON object to `out`.
fn write_json_object(map: &BTreeMap<String, CanonicalValue>, out: &mut String) -> fmt::Result {
    out.push('{');
    for (idx, (k, v)) in map.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        write_escaped_str(k, out)?;
        out.push(':');
        v.write_json(out)?;
    }
    out.push('}');
    Ok(())
}

/// Appends `value` formatted like Dart's `double.toString`.
///
/// Dart implements the ECMAScript `Number::toString` algorithm: positional
/// notation for `1e-6 <= |value| < 1e21`, exponential notation outside that
/// range (with an explicit `+` for positive exponents), and a trailing `.0`
/// for integral values. This is the number format of the shipped app's
/// `jsonEncode`, so canonical JSON matches the app byte for byte.
fn write_dart_float(value: f64, out: &mut String) -> fmt::Result {
    use fmt::Write as _;

    if value == 0.0 {
        return out.write_str("0.0");
    }
    if value.is_sign_negative() {
        out.push('-');
    }
    let (digits, n) = shortest_decimal(value.abs())?;
    write_dart_decimal(&digits, n, out)
}

/// Appends shortest decimal `digits` at decimal-point position `n`.
///
/// Picks the positional layout for `1e-6 <= |value| < 1e21` and exponential
/// notation outside that range, matching Dart's `double.toString`.
fn write_dart_decimal(digits: &str, n: i64, out: &mut String) -> fmt::Result {
    let k = i64::try_from(digits.len()).map_err(|_| fmt::Error)?;

    if k <= n && n <= 21 {
        write_dart_integral(digits, k, n, out)
    } else if 0 < n && n <= 21 {
        write_dart_fraction(digits, n, out)
    } else if -6 < n && n <= 0 {
        write_dart_subunit(digits, n, out)
    } else {
        write_exponential(digits, n, out)
    }
}

/// Appends integral `digits` padded with zeros up to position `n`, then `.0`.
///
/// Requires `k <= n`, where `k` is `digits.len()`.
fn write_dart_integral(digits: &str, k: i64, n: i64, out: &mut String) -> fmt::Result {
    use fmt::Write as _;

    out.write_str(digits)?;
    for _ in k..n {
        out.push('0');
    }
    out.write_str(".0")
}

/// Appends `digits` with the decimal point after its first `n` digits.
///
/// Requires `0 < n < digits.len()`.
fn write_dart_fraction(digits: &str, n: i64, out: &mut String) -> fmt::Result {
    use fmt::Write as _;

    let (head, tail) = digits.split_at(usize::try_from(n).map_err(|_| fmt::Error)?);
    out.write_str(head)?;
    out.push('.');
    out.write_str(tail)
}

/// Appends `0.`, the leading zeros for a negative position `n`, and `digits`.
///
/// Requires `n <= 0`.
fn write_dart_subunit(digits: &str, n: i64, out: &mut String) -> fmt::Result {
    use fmt::Write as _;

    out.write_str("0.")?;
    for _ in n..0 {
        out.push('0');
    }
    out.write_str(digits)
}

/// Returns the shortest round-trip decimal digits of the positive finite
/// `value` together with the decimal-point position `n`, so that
/// `value = 0.<digits> * 10^n`.
///
/// [`ryu`] supplies the digits - the same shortest-and-closest choice Dart
/// makes - and only their layout is normalized here. Returns [`fmt::Error`]
/// if the representation cannot be laid out, which cannot happen in practice.
fn shortest_decimal(value: f64) -> Result<(String, i64), fmt::Error> {
    let mut buffer = ryu::Buffer::new();
    let shortest = buffer.format_finite(value);
    let (mantissa, exponent) = match shortest.split_once('e') {
        Some((mantissa, exponent)) => (mantissa, exponent.parse::<i64>().map_err(|_| fmt::Error)?),
        None => (shortest, 0_i64),
    };
    let (int_part, frac_part) = match mantissa.split_once('.') {
        Some((int_part, frac_part)) => (int_part, frac_part),
        None => (mantissa, ""),
    };

    let mut digits = String::with_capacity(int_part.len().saturating_add(frac_part.len()));
    digits.push_str(int_part);
    digits.push_str(frac_part);
    let int_len = i64::try_from(int_part.len()).map_err(|_| fmt::Error)?;
    let mut n = int_len.checked_add(exponent).ok_or(fmt::Error)?;
    let leading = digits.bytes().take_while(|byte| *byte == b'0').count();
    digits.drain(..leading);
    let leading = i64::try_from(leading).map_err(|_| fmt::Error)?;
    n = n.checked_sub(leading).ok_or(fmt::Error)?;
    digits.truncate(digits.trim_end_matches('0').len());
    Ok((digits, n))
}

/// Appends `digits` in ECMAScript exponential notation for decimal-point
/// position `n`; `digits` must be non-empty.
fn write_exponential(digits: &str, n: i64, out: &mut String) -> fmt::Result {
    use fmt::Write as _;

    let mut chars = digits.chars();
    if let Some(first) = chars.next() {
        out.push(first);
    }
    let rest = chars.as_str();
    if !rest.is_empty() {
        out.push('.');
        out.push_str(rest);
    }
    out.push('e');
    let exponent = n.checked_sub(1).ok_or(fmt::Error)?;
    if exponent >= 0 {
        out.push('+');
    }
    write!(out, "{exponent}")
}

/// Writes a JSON-escaped string to `out`.
fn write_escaped_str(s: &str, out: &mut String) -> fmt::Result {
    out.push('"');
    for ch in s.chars() {
        write_escaped_char(ch, out)?;
    }
    out.push('"');
    Ok(())
}

/// Returns the simple two-character JSON escape sequence for `ch`, if any.
const fn simple_json_escape(ch: char) -> Option<&'static str> {
    match ch {
        '"' => Some("\\\""),
        '\\' => Some("\\\\"),
        '\x08' => Some("\\b"),
        '\x0c' => Some("\\f"),
        '\n' => Some("\\n"),
        '\r' => Some("\\r"),
        '\t' => Some("\\t"),
        _ => None,
    }
}

/// Appends a single JSON-escaped character to `out`.
///
/// Only the characters JSON requires are escaped - quote, backslash, and
/// everything below `U+0020` - matching Dart's `jsonEncode`. DEL and the C1
/// controls are emitted verbatim.
fn write_escaped_char(ch: char, out: &mut String) -> fmt::Result {
    use fmt::Write as _;
    if let Some(escaped) = simple_json_escape(ch) {
        out.push_str(escaped);
        return Ok(());
    }
    if u32::from(ch) < 0x20 {
        return write!(out, "\\u{:04x}", u32::from(ch));
    }
    out.push(ch);
    Ok(())
}

/// Custom `serde::ser::Error` wrapper for [`CanonicalSerializer`].
#[derive(Debug, Clone)]
struct SerError(EngineError);

impl fmt::Display for SerError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Display::fmt(&self.0, f)
    }
}

impl std::error::Error for SerError {}

impl serde::ser::Error for SerError {
    fn custom<T: fmt::Display>(msg: T) -> Self {
        Self(EngineError::SerializationFailed(msg.to_string()))
    }
}

/// `serde::Serializer` that builds [`CanonicalValue`] directly.
struct CanonicalSerializer;

impl CanonicalSerializer {
    /// Normalizes a finite `f64` (`-0.0` -> `+0.0`) or rejects non-finite values.
    fn normalize_f64(value: f64) -> Result<CanonicalValue, SerError> {
        if !value.is_finite() {
            return Err(SerError(EngineError::InvalidArgument));
        }
        let normalized = if value == 0.0 { 0.0 } else { value };
        Ok(CanonicalValue::Float(normalized))
    }
}

impl Serializer for CanonicalSerializer {
    type Ok = CanonicalValue;
    type Error = SerError;
    type SerializeSeq = SeqCollector;
    type SerializeTuple = SeqCollector;
    type SerializeTupleStruct = SeqCollector;
    type SerializeTupleVariant = VariantSeqCollector;
    type SerializeMap = MapCollector;
    type SerializeStruct = StructCollector;
    type SerializeStructVariant = VariantStructCollector;

    fn serialize_bool(self, v: bool) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Bool(v))
    }

    fn serialize_i8(self, v: i8) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Int(i128::from(v)))
    }

    fn serialize_i16(self, v: i16) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Int(i128::from(v)))
    }

    fn serialize_i32(self, v: i32) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Int(i128::from(v)))
    }

    fn serialize_i64(self, v: i64) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Int(i128::from(v)))
    }

    fn serialize_i128(self, v: i128) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Int(v))
    }

    fn serialize_u8(self, v: u8) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Uint(u128::from(v)))
    }

    fn serialize_u16(self, v: u16) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Uint(u128::from(v)))
    }

    fn serialize_u32(self, v: u32) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Uint(u128::from(v)))
    }

    fn serialize_u64(self, v: u64) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Uint(u128::from(v)))
    }

    fn serialize_u128(self, v: u128) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Uint(v))
    }

    fn serialize_f32(self, v: f32) -> Result<Self::Ok, Self::Error> {
        Self::normalize_f64(f32_to_f64(v))
    }

    fn serialize_f64(self, v: f64) -> Result<Self::Ok, Self::Error> {
        Self::normalize_f64(v)
    }

    fn serialize_char(self, v: char) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Str(v.to_string()))
    }

    fn serialize_str(self, v: &str) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Str(v.to_owned()))
    }

    fn serialize_bytes(self, v: &[u8]) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Array(
            v.iter()
                .map(|b| CanonicalValue::Uint(u128::from(*b)))
                .collect(),
        ))
    }

    fn serialize_none(self) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Null)
    }

    fn serialize_some<T: ?Sized + Serialize>(self, value: &T) -> Result<Self::Ok, Self::Error> {
        value.serialize(self)
    }

    fn serialize_unit(self) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Null)
    }

    fn serialize_unit_struct(self, _name: &'static str) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Null)
    }

    fn serialize_unit_variant(
        self,
        _name: &'static str,
        _variant_index: u32,
        variant: &'static str,
    ) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Str(variant.to_owned()))
    }

    fn serialize_newtype_struct<T: ?Sized + Serialize>(
        self,
        _name: &'static str,
        value: &T,
    ) -> Result<Self::Ok, Self::Error> {
        value.serialize(self)
    }

    fn serialize_newtype_variant<T: ?Sized + Serialize>(
        self,
        _name: &'static str,
        _variant_index: u32,
        variant: &'static str,
        value: &T,
    ) -> Result<Self::Ok, Self::Error> {
        let mut map = BTreeMap::new();
        let _ = map.insert(variant.to_owned(), value.serialize(self)?);
        Ok(CanonicalValue::Object(map))
    }

    fn serialize_seq(self, len: Option<usize>) -> Result<Self::SerializeSeq, Self::Error> {
        Ok(SeqCollector(Vec::with_capacity(len.unwrap_or(0))))
    }

    fn serialize_tuple(self, len: usize) -> Result<Self::SerializeTuple, Self::Error> {
        Ok(SeqCollector(Vec::with_capacity(len)))
    }

    fn serialize_tuple_struct(
        self,
        _name: &'static str,
        len: usize,
    ) -> Result<Self::SerializeTupleStruct, Self::Error> {
        Ok(SeqCollector(Vec::with_capacity(len)))
    }

    fn serialize_tuple_variant(
        self,
        _name: &'static str,
        _variant_index: u32,
        variant: &'static str,
        len: usize,
    ) -> Result<Self::SerializeTupleVariant, Self::Error> {
        Ok(VariantSeqCollector {
            variant: variant.to_owned(),
            items: Vec::with_capacity(len),
        })
    }

    fn serialize_map(self, _len: Option<usize>) -> Result<Self::SerializeMap, Self::Error> {
        Ok(MapCollector {
            map: BTreeMap::new(),
            next_key: None,
        })
    }

    fn serialize_struct(
        self,
        _name: &'static str,
        _len: usize,
    ) -> Result<Self::SerializeStruct, Self::Error> {
        Ok(StructCollector(BTreeMap::new()))
    }

    fn serialize_struct_variant(
        self,
        _name: &'static str,
        _variant_index: u32,
        variant: &'static str,
        _len: usize,
    ) -> Result<Self::SerializeStructVariant, Self::Error> {
        Ok(VariantStructCollector {
            variant: variant.to_owned(),
            fields: BTreeMap::new(),
        })
    }
}

/// Collector for sequences, tuples, and tuple structs.
struct SeqCollector(Vec<CanonicalValue>);

impl SerializeSeq for SeqCollector {
    type Ok = CanonicalValue;
    type Error = SerError;

    fn serialize_element<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        self.0.push(value.serialize(CanonicalSerializer)?);
        Ok(())
    }

    fn end(self) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Array(self.0))
    }
}

impl SerializeTuple for SeqCollector {
    type Ok = CanonicalValue;
    type Error = SerError;

    fn serialize_element<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        SerializeSeq::serialize_element(self, value)
    }

    fn end(self) -> Result<Self::Ok, Self::Error> {
        SerializeSeq::end(self)
    }
}

impl SerializeTupleStruct for SeqCollector {
    type Ok = CanonicalValue;
    type Error = SerError;

    fn serialize_field<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        SerializeSeq::serialize_element(self, value)
    }

    fn end(self) -> Result<Self::Ok, Self::Error> {
        SerializeSeq::end(self)
    }
}

/// Collector for tuple enum variants.
struct VariantSeqCollector {
    /// Variant name.
    variant: String,
    /// Variant elements.
    items: Vec<CanonicalValue>,
}

impl SerializeTupleVariant for VariantSeqCollector {
    type Ok = CanonicalValue;
    type Error = SerError;

    fn serialize_field<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        self.items.push(value.serialize(CanonicalSerializer)?);
        Ok(())
    }

    fn end(self) -> Result<Self::Ok, Self::Error> {
        let mut map = BTreeMap::new();
        let _ = map.insert(self.variant, CanonicalValue::Array(self.items));
        Ok(CanonicalValue::Object(map))
    }
}

/// Collector for maps with string keys.
struct MapCollector {
    /// Accumulated sorted key-value pairs.
    map: BTreeMap<String, CanonicalValue>,
    /// Pending key awaiting its value.
    next_key: Option<String>,
}

impl SerializeMap for MapCollector {
    type Ok = CanonicalValue;
    type Error = SerError;

    fn serialize_key<T: ?Sized + Serialize>(&mut self, key: &T) -> Result<(), Self::Error> {
        let CanonicalValue::Str(k) = key.serialize(CanonicalSerializer)? else {
            return Err(SerError(EngineError::InvalidArgument));
        };
        self.next_key = Some(k);
        Ok(())
    }

    fn serialize_value<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        let key = self
            .next_key
            .take()
            .ok_or_else(|| SerError(EngineError::SerializationFailed("missing map key".into())))?;
        let _ = self.map.insert(key, value.serialize(CanonicalSerializer)?);
        Ok(())
    }

    fn end(self) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Object(self.map))
    }
}

/// Collector for structs.
struct StructCollector(BTreeMap<String, CanonicalValue>);

impl SerializeStruct for StructCollector {
    type Ok = CanonicalValue;
    type Error = SerError;

    fn serialize_field<T: ?Sized + Serialize>(
        &mut self,
        key: &'static str,
        value: &T,
    ) -> Result<(), Self::Error> {
        let _ = self
            .0
            .insert(key.to_owned(), value.serialize(CanonicalSerializer)?);
        Ok(())
    }

    fn end(self) -> Result<Self::Ok, Self::Error> {
        Ok(CanonicalValue::Object(self.0))
    }
}

/// Collector for struct enum variants.
struct VariantStructCollector {
    /// Variant name.
    variant: String,
    /// Variant fields.
    fields: BTreeMap<String, CanonicalValue>,
}

impl SerializeStructVariant for VariantStructCollector {
    type Ok = CanonicalValue;
    type Error = SerError;

    fn serialize_field<T: ?Sized + Serialize>(
        &mut self,
        key: &'static str,
        value: &T,
    ) -> Result<(), Self::Error> {
        let _ = self
            .fields
            .insert(key.to_owned(), value.serialize(CanonicalSerializer)?);
        Ok(())
    }

    fn end(self) -> Result<Self::Ok, Self::Error> {
        let mut map = BTreeMap::new();
        let _ = map.insert(self.variant, CanonicalValue::Object(self.fields));
        Ok(CanonicalValue::Object(map))
    }
}

/// Serializes `value` as compact canonical JSON with lexicographically sorted
/// object keys.
///
/// Canonical JSON is the deterministic encoding used for hashing: object keys
/// are sorted, floats use the shipped app's (Dart's) number format, `-0.0` is
/// normalized to `0.0`, and no insignificant whitespace is emitted.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `value` contains `NaN` or
/// `±Infinity` (in `f32` or `f64`), or [`EngineError::SerializationFailed`] if
/// `Serialize` fails.
pub fn canonical_json<T: Serialize>(value: &T) -> Result<String, EngineError> {
    let canonical = value.serialize(CanonicalSerializer).map_err(|e| e.0)?;
    let mut json = String::new();
    canonical
        .write_json(&mut json)
        .map_err(|e| EngineError::SerializationFailed(e.to_string()))?;
    Ok(json)
}

/// Serializes `value` as canonical key-sorted compact JSON and returns its
/// lowercase hex SHA-256 digest.
///
/// # Errors
///
/// Returns [`EngineError::InvalidArgument`] if `value` contains `NaN` or
/// `±Infinity` (in `f32` or `f64`), or [`EngineError::SerializationFailed`] if
/// `Serialize` fails.
pub fn canonical_json_sha256<T: Serialize>(value: &T) -> Result<String, EngineError> {
    let json = canonical_json(value)?;
    let digest = Sha256::digest(json.as_bytes());
    let mut hex = String::with_capacity(64);
    for byte in digest {
        use fmt::Write as _;
        write!(hex, "{byte:02x}").map_err(|e| EngineError::SerializationFailed(e.to_string()))?;
    }
    Ok(hex)
}
