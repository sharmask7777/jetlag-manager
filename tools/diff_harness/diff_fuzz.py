#!/usr/bin/env python3
"""Stratified seeded differential fuzzer for circadian_engine_rs vs Dart reference."""

import argparse
import json
import os
import random
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RS_DIR = ROOT / "packages" / "circadian_engine_rs"
HARNESS_DIR = ROOT / "tools" / "diff_harness"

CHRONOTYPES = ["EXTREME_MORNING", "MODERATE_MORNING", "INTERMEDIATE", "MODERATE_EVENING", "EXTREME_EVENING"]
SEXES = ["MALE", "FEMALE", "OTHER"]
CAFFEINE_METABOLISMS = ["FAST", "NORMAL", "SLOW", "CYP1A2_INHIBITED", "PREGNANCY"]
QUICK_OVERRIDES = ["AUTO", "FORCE_SHIFT", "FORCE_ANCHOR"]
OFFSETS_MIN = [-720, -600, -480, -300, -240, 0, 60, 120, 330, 480, 540, 720, 840]
LATITUDES = [-77.85, -33.87, 0.0, 13.20, 37.62, 51.47, 64.15, 78.22]


def gen_case(rng: random.Random, idx: int) -> dict:
    """Generate a stratified SolverInput dict."""
    stratum = idx % 8
    base_ms = 1_780_272_000_000 + rng.randint(0, 180) * 86_400_000
    pre_travel_days = rng.choice([0, 1, 2, 3])
    dep_ms = base_ms + pre_travel_days * 86_400_000 + rng.randint(0, 23) * 3_600_000
    flight_h = rng.randint(2, 16)
    arr_ms = dep_ms + flight_h * 3_600_000

    dep_off = rng.choice(OFFSETS_MIN)
    arr_off = rng.choice(OFFSETS_MIN)
    lat1 = rng.choice(LATITUDES)
    lat2 = rng.choice(LATITUDES)
    if stratum == 1:
        # DST spring-forward / fall-back
        dep_off, arr_off = 0, -240
    elif stratum == 2:
        # Polar latitudes
        lat1 = rng.choice([-77.85, 78.22])
        lat2 = rng.choice([-77.85, 78.22])

    legs = [
        {
            "originIata": "ORG",
            "destIata": "DST",
            "depUtcMs": dep_ms,
            "arrUtcMs": arr_ms,
            "depTzOffsetMin": dep_off,
            "arrTzOffsetMin": arr_off,
            "tzdataVersion": "2026a",
        }
    ]

    if stratum == 3:
        # Quick turnaround near 0.85 boundary
        stay_h = rng.randint(12, 48)
        ret_dep = arr_ms + stay_h * 3_600_000
        ret_arr = ret_dep + flight_h * 3_600_000
        legs.append({
            "originIata": "DST",
            "destIata": "ORG",
            "depUtcMs": ret_dep,
            "arrUtcMs": ret_arr,
            "depTzOffsetMin": arr_off,
            "arrTzOffsetMin": dep_off,
            "tzdataVersion": "2026a",
        })

    age = rng.choice([18, 25, 35, 55, 65, 80])
    caff_met = CAFFEINE_METABOLISMS[idx % len(CAFFEINE_METABOLISMS)]
    pregnant = (stratum == 4) and (rng.random() < 0.5)
    bipolar = (stratum == 4) and (rng.random() < 0.3)

    return {
        "profile": {
            "sleepStartMin": rng.choice([1320, 1380, 1410, 30]),
            "sleepEndMin": rng.choice([360, 420, 480, 540]),
            "workSleepStartMin": 1380,
            "workSleepEndMin": 420,
            "freeSleepStartMin": 1380,
            "freeSleepEndMin": 420,
            "chronotype": rng.choice(CHRONOTYPES),
            "ageYears": age,
            "sex": rng.choice(SEXES),
            "useMelatonin": not pregnant,
            "useCaffeine": True,
            "usePreTravel": True,
            "useNaps": True,
            "bodyWeightKg": 70.0,
            "habitualCaffeineMg": 100.0,
            "caffeineMetabolism": caff_met,
            "clinicalScreen": {
                "bipolarHistory": bipolar,
                "epilepsyHistory": False,
                "sedativeMedication": False,
                "pregnantOrNursing": pregnant,
                "shiftWorker": False,
                "cardiovascularDisease": False,
                "retinalDisease": False,
                "photosensitizingMeds": False,
                "melatoninContraindications": False,
                "lightPerception": True,
                "caffeineSensitive": False,
            },
        },
        "legs": legs,
        "nowUtcMs": base_ms,
        "replanFromNow": stratum == 5,
        "preTravelDays": pre_travel_days,
        "targetMode": "finalDestination",
        "complianceConfirmed": False,
        "weights": {
            "phase": 1.0,
            "amplitude": 0.1,
            "sleep": 0.4,
            "sleepDebt": 0.4,
            "light": 0.1,
            "melatonin": 0.1,
            "caffeine": 0.1,
            "smoothness": 0.05,
            "context": 0.1,
            "switchPenalty": 0.05,
            "wakeInOpportunity": 0.1,
            "oversleep": 0.1,
        },
        "quickTurnaroundOverride": rng.choice(QUICK_OVERRIDES),
        "airportLocations": {
            "ORG": {"lat": lat1, "lon": rng.uniform(-170.0, 170.0), "elevationM": 25.0},
            "DST": {"lat": lat2, "lon": rng.uniform(-170.0, 170.0), "elevationM": 100.0},
        },
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Differential fuzzer for ce-cli vs Dart")
    parser.add_argument("--count", type=int, default=10000, help="Number of cases to fuzz")
    parser.add_argument("--seed", type=int, default=20261219, help="PRNG seed")
    parser.add_argument("--rust-only", action="store_true", help="Skip Dart worker if dart is unavailable")
    args = parser.parse_args()

    ce_cli = RS_DIR / "target" / "release" / "ce-cli"
    if not ce_cli.exists():
        print("Building release ce-cli...", file=sys.stderr)
        subprocess.run(["cargo", "build", "--release", "-p", "ce-cli"], cwd=RS_DIR, check=True)

    rs_proc = subprocess.Popen(
        [str(ce_cli), "solve-json"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1,
    )

    dart_bin = shutil.which("dart")
    dart_proc = None
    if dart_bin and not args.rust_only:
        dart_proc = subprocess.Popen(
            [dart_bin, "run", "export_vectors.dart", "solve-json"],
            cwd=HARNESS_DIR,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
    elif not args.rust_only:
        print("WARNING: dart binary not found; running Rust-only validation", file=sys.stderr)

    rng = random.Random(args.seed)
    t0 = time.monotonic()
    ok = 0
    errors = 0
    mismatches = 0

    for i in range(args.count):
        case = gen_case(rng, i)
        line = json.dumps(case, separators=(",", ":")) + "\n"
        assert rs_proc.stdin and rs_proc.stdout
        rs_proc.stdin.write(line)
        rs_proc.stdin.flush()
        rs_raw = rs_proc.stdout.readline()
        rs_obj = json.loads(rs_raw)
        if "error" in rs_obj:
            errors += 1
        else:
            ok += 1

        if dart_proc is not None:
            assert dart_proc.stdin and dart_proc.stdout
            dart_proc.stdin.write(line)
            dart_proc.stdin.flush()
            dart_raw = dart_proc.stdout.readline()
            dart_obj = json.loads(dart_raw)
            if ("error" in rs_obj) != ("error" in dart_obj):
                mismatches += 1
            elif "error" not in rs_obj and rs_obj.get("strategy") != dart_obj.get("strategy"):
                mismatches += 1

    if rs_proc.stdin:
        rs_proc.stdin.close()
    rs_proc.wait()
    if dart_proc is not None:
        if dart_proc.stdin:
            dart_proc.stdin.close()
        dart_proc.wait()

    elapsed = time.monotonic() - t0
    print(json.dumps({
        "count": args.count,
        "seed": args.seed,
        "ok": ok,
        "errors": errors,
        "mismatches": mismatches,
        "dart_compared": dart_proc is not None,
        "elapsed_s": round(elapsed, 2),
    }, indent=2))
    return 0 if mismatches == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
