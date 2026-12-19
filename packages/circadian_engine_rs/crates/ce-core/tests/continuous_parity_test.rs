//! Layer 1 parity tests for `jfk_oscillator`, `melatonin_pk`, and `sleep_caffeine`.

#![allow(
    clippy::expect_used,
    clippy::panic,
    clippy::too_many_lines,
    clippy::cognitive_complexity
)]

use ce_core::jfk_oscillator::CircadianOscillator;
use ce_core::melatonin_pk::MelatoninPk;
use ce_core::sleep_caffeine::{CaffeineDose, SleepCaffeine};
use ce_types::{CaffeineMetabolism, EngineError, EngineState};
use serde_json::Value;

const TOL: f64 = 1e-12;

fn load_vectors() -> Value {
    let raw = include_str!("../../../../../tools/diff_harness/vectors/continuous.json");
    serde_json::from_str(raw).expect("valid continuous.json")
}

fn assert_close(actual: f64, expected: f64, label: &str) {
    let diff = (actual - expected).abs();
    let limit = TOL * expected.abs().max(1.0);
    assert!(
        diff <= limit,
        "{label}: actual={actual} expected={expected} diff={diff} limit={limit}"
    );
}

fn parse_metabolism(s: &str) -> CaffeineMetabolism {
    match s {
        "FAST" => CaffeineMetabolism::Fast,
        "NORMAL" => CaffeineMetabolism::Normal,
        "SLOW" => CaffeineMetabolism::Slow,
        "CYP1A2_INHIBITED" => CaffeineMetabolism::Cyp1a2Inhibited,
        "PREGNANCY" => CaffeineMetabolism::Pregnancy,
        other => panic!("unknown metabolism: {other}"),
    }
}

#[test]
fn parity_jfk_oscillator() {
    let v = load_vectors();
    let jfk = &v["jfk_oscillator"];

    for case in jfk["effective_melanopic_lux"].as_array().unwrap() {
        let got = CircadianOscillator::effective_melanopic_lux(
            case["ambientLux"].as_f64().unwrap(),
            case["asleep"].as_bool().unwrap(),
            case["hasBlackoutMask"].as_bool().unwrap(),
            case["etaAge"].as_f64().unwrap(),
            case["etaLens"].as_f64().unwrap(),
            case["kappaSpec"].as_f64().unwrap(),
        )
        .unwrap();
        assert_close(
            got,
            case["result"].as_f64().unwrap(),
            "effective_melanopic_lux",
        );
    }

    for case in jfk["activation_rate"].as_array().unwrap() {
        let got =
            CircadianOscillator::activation_rate(case["effectiveLux"].as_f64().unwrap()).unwrap();
        assert_close(got, case["result"].as_f64().unwrap(), "activation_rate");
    }

    for case in jfk["light_drive"].as_array().unwrap() {
        let s = EngineState {
            x: case["x"].as_f64().unwrap(),
            xc: case["xc"].as_f64().unwrap(),
            n: case["n"].as_f64().unwrap(),
            ..EngineState::default()
        };
        let got =
            CircadianOscillator::light_drive(&s, case["effectiveLux"].as_f64().unwrap()).unwrap();
        assert_close(got, case["result"].as_f64().unwrap(), "light_drive");
    }

    for case in jfk["advance_photoreceptor_exact"].as_array().unwrap() {
        let got = CircadianOscillator::advance_photoreceptor_exact(
            case["n"].as_f64().unwrap(),
            case["effectiveLux"].as_f64().unwrap(),
            case["dtH"].as_f64().unwrap(),
        )
        .unwrap();
        assert_close(
            got,
            case["result"].as_f64().unwrap(),
            "advance_photoreceptor_exact",
        );
    }

    for case in jfk["non_photic_drive"].as_array().unwrap() {
        let got = CircadianOscillator::non_photic_drive(
            case["xc"].as_f64().unwrap(),
            case["asleep"].as_bool(),
        );
        assert_close(got, case["result"].as_f64().unwrap(), "non_photic_drive");
    }

    for case in jfk["step"].as_array().unwrap() {
        let osc = CircadianOscillator::new(case["tauXh"].as_f64().unwrap()).unwrap();
        let s = EngineState {
            x: case["x"].as_f64().unwrap(),
            xc: case["xc"].as_f64().unwrap(),
            n: case["n"].as_f64().unwrap(),
            ..EngineState::default()
        };
        let next = osc
            .step(
                &s,
                case["effectiveLux"].as_f64().unwrap(),
                case["dtH"].as_f64().unwrap(),
                case["melatoninEffect"].as_f64().unwrap(),
                case["asleep"].as_bool(),
            )
            .unwrap();
        assert_close(next.x, case["nextX"].as_f64().unwrap(), "step.x");
        assert_close(next.xc, case["nextXc"].as_f64().unwrap(), "step.xc");
        assert_close(next.n, case["nextN"].as_f64().unwrap(), "step.n");
    }

    // Invalid dtH = 0.26 rejection
    let osc = CircadianOscillator::new(24.2).unwrap();
    let err = osc.step(&EngineState::default(), 500.0, 0.26, 0.0, Some(false));
    assert_eq!(err, Err(EngineError::InvalidArgument));
}

#[test]
fn parity_melatonin_pk() {
    let v = load_vectors();
    let mel = &v["melatonin_pk"];
    let pk = MelatoninPk;

    for case in mel["bolus_h3_pmol_per_l"].as_array().unwrap() {
        let got = MelatoninPk::bolus_h3_pmol_per_l(case["doseMg"].as_f64().unwrap());
        assert_close(got, case["result"].as_f64().unwrap(), "bolus_h3_pmol_per_l");
    }

    for case in mel["endogenous_synthesis_pmol_per_l_per_h"]
        .as_array()
        .unwrap()
    {
        let got =
            MelatoninPk::endogenous_synthesis_pmol_per_l_per_h(case["phaseRad"].as_f64().unwrap());
        assert_close(
            got,
            case["result"].as_f64().unwrap(),
            "endogenous_synthesis_pmol_per_l_per_h",
        );
    }

    for case in mel["effect"].as_array().unwrap() {
        let got = pk.effect(case["h2PmolPerL"].as_f64().unwrap()).unwrap();
        assert_close(got, case["result"].as_f64().unwrap(), "effect");
    }

    for case in mel["step"].as_array().unwrap() {
        let s = EngineState {
            x: case["x"].as_f64().unwrap(),
            xc: case["xc"].as_f64().unwrap(),
            melatonin_h1: case["h1"].as_f64().unwrap(),
            melatonin_h2: case["h2"].as_f64().unwrap(),
            melatonin_h3: case["h3"].as_f64().unwrap(),
            ..EngineState::default()
        };
        let next = pk
            .step(
                &s,
                case["dtH"].as_f64().unwrap(),
                case["lightDrive"].as_f64().unwrap(),
                case["oralDoseMg"].as_f64().unwrap(),
            )
            .unwrap();
        assert_close(
            next.melatonin_h1,
            case["nextH1"].as_f64().unwrap(),
            "mel.step.h1",
        );
        assert_close(
            next.melatonin_h2,
            case["nextH2"].as_f64().unwrap(),
            "mel.step.h2",
        );
        assert_close(
            next.melatonin_h3,
            case["nextH3"].as_f64().unwrap(),
            "mel.step.h3",
        );
    }

    // Invalid dtH = 0.26 and oralDoseMg = -1.0 rejections
    assert_eq!(
        pk.step(&EngineState::default(), 0.26, 0.0, 0.0),
        Err(EngineError::InvalidArgument)
    );
    assert_eq!(
        pk.step(&EngineState::default(), 0.25, 0.0, -1.0),
        Err(EngineError::InvalidArgument)
    );
}

#[test]
fn parity_sleep_caffeine() {
    let v = load_vectors();
    let sc = &v["sleep_caffeine"];

    for case in sc["advance_s"].as_array().unwrap() {
        let got = SleepCaffeine::advance_s(
            case["s"].as_f64().unwrap(),
            case["asleep"].as_bool().unwrap(),
            case["dtH"].as_f64().unwrap(),
        )
        .unwrap();
        assert_close(got, case["result"].as_f64().unwrap(), "advance_s");
    }

    let multi_doses = [
        CaffeineDose {
            at_h: 0.0,
            mg: 100.0,
        },
        CaffeineDose {
            at_h: 4.0,
            mg: 80.0,
        },
        CaffeineDose {
            at_h: 8.0,
            mg: 60.0,
        },
    ];

    for case in sc["pk_by_phenotype"].as_array().unwrap() {
        let met = parse_metabolism(case["metabolism"].as_str().unwrap());
        assert_close(
            SleepCaffeine::elimination_rate_per_h(met),
            case["eliminationRatePerH"].as_f64().unwrap(),
            "elimination_rate_per_h",
        );
        assert_close(
            SleepCaffeine::single_dose_peak_time_h(met),
            case["singleDosePeakTimeH"].as_f64().unwrap(),
            "single_dose_peak_time_h",
        );
        assert_close(
            SleepCaffeine::single_dose_peak_mg_l(80.0, met, 70.0).unwrap(),
            case["singleDosePeakMgL"].as_f64().unwrap(),
            "single_dose_peak_mg_l",
        );
        assert_close(
            SleepCaffeine::hours_to_residual_fraction(80.0, met, 70.0, 0.25).unwrap(),
            case["hoursToResidualFraction25"].as_f64().unwrap(),
            "hours_to_residual_fraction",
        );
        let cutoff25 = SleepCaffeine::fr13_cutoff_h(80.0, met, 70.0, 0.25).unwrap();
        assert!(cutoff25 >= 6.0);
        assert_close(
            cutoff25,
            case["fr13CutoffH25"].as_f64().unwrap(),
            "fr13_cutoff_h_25",
        );
        let cutoff80 = SleepCaffeine::fr13_cutoff_h(80.0, met, 70.0, 0.80).unwrap();
        assert!(cutoff80 >= 6.0);
        assert_close(
            cutoff80,
            case["fr13CutoffH80Floor"].as_f64().unwrap(),
            "fr13_cutoff_h_80_floor",
        );

        for c in case["multiDoseConcentrationAt"].as_array().unwrap() {
            let got = SleepCaffeine::concentration_at(
                &multi_doses,
                c["atH"].as_f64().unwrap(),
                met,
                70.0,
            )
            .unwrap();
            assert_close(
                got,
                c["result"].as_f64().unwrap(),
                "multi_dose_concentration_at",
            );
        }
    }

    for case in sc["body_weight"].as_array().unwrap() {
        let bw = case["bodyWeightKg"].as_f64().unwrap();
        assert_close(
            SleepCaffeine::volume_of_distribution_l(bw).unwrap(),
            case["volumeOfDistributionL"].as_f64().unwrap(),
            "volume_of_distribution_l",
        );
        assert_close(
            SleepCaffeine::recommended_dose_mg(bw).unwrap(),
            case["recommendedDoseMg"].as_f64().unwrap(),
            "recommended_dose_mg",
        );
        assert_close(
            SleepCaffeine::recommended_min_dose_mg(bw).unwrap(),
            case["recommendedMinDoseMg"].as_f64().unwrap(),
            "recommended_min_dose_mg",
        );
    }

    for case in sc["effective_sleep_pressure"].as_array().unwrap() {
        let got = SleepCaffeine::effective_sleep_pressure(
            case["s"].as_f64().unwrap(),
            case["caffeineMgL"].as_f64().unwrap(),
        )
        .unwrap();
        assert_close(
            got,
            case["result"].as_f64().unwrap(),
            "effective_sleep_pressure",
        );
    }

    for case in sc["advance_s_modulated"].as_array().unwrap() {
        let got = SleepCaffeine::advance_s_modulated(
            case["s"].as_f64().unwrap(),
            case["asleep"].as_bool().unwrap(),
            case["dtH"].as_f64().unwrap(),
            case["oscX"].as_f64().unwrap(),
            case["caffeineMgL"].as_f64().unwrap(),
            case["caffeineThreshMgL"].as_f64().unwrap(),
        )
        .unwrap();
        assert_close(got, case["result"].as_f64().unwrap(), "advance_s_modulated");
    }

    for case in sc["advance_sleep_inertia"].as_array().unwrap() {
        let got = SleepCaffeine::advance_sleep_inertia(
            case["w"].as_f64().unwrap(),
            case["asleep"].as_bool().unwrap(),
            case["justWokeFromLongSleep"].as_bool().unwrap(),
            case["dtH"].as_f64().unwrap(),
        )
        .unwrap();
        assert_close(
            got,
            case["result"].as_f64().unwrap(),
            "advance_sleep_inertia",
        );
    }

    for case in sc["alertness"].as_array().unwrap() {
        assert_close(
            SleepCaffeine::circadian_alertness(
                case["x"].as_f64().unwrap(),
                case["xc"].as_f64().unwrap(),
                case["h"].as_f64().unwrap(),
            ),
            case["circadianAlertness"].as_f64().unwrap(),
            "circadian_alertness",
        );
        assert_close(
            SleepCaffeine::base_alertness(
                case["s"].as_f64().unwrap(),
                case["x"].as_f64().unwrap(),
                case["xc"].as_f64().unwrap(),
                case["sleepInertiaW"].as_f64().unwrap(),
            ),
            case["baseAlertness"].as_f64().unwrap(),
            "base_alertness",
        );
        assert_close(
            SleepCaffeine::effective_alertness(
                case["baseAlertness"].as_f64().unwrap(),
                case["caffeineMgL"].as_f64().unwrap(),
            )
            .unwrap(),
            case["effectiveAlertness"].as_f64().unwrap(),
            "effective_alertness",
        );
    }

    // Invalid doseMg and fraction rejections
    assert_eq!(
        SleepCaffeine::hours_to_residual_fraction(0.0, CaffeineMetabolism::Normal, 70.0, 0.25),
        Err(EngineError::InvalidArgument)
    );
    assert_eq!(
        SleepCaffeine::hours_to_residual_fraction(80.0, CaffeineMetabolism::Normal, 70.0, 1.0),
        Err(EngineError::InvalidArgument)
    );
}
