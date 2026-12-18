# Timeshifter-Equivalent Offline-First App: Architecture, Circadian Engine & Specs (V4)

> **Document Purpose:** End-to-end system design, unambiguous functional/non-functional specifications, open-science circadian math engine, SQLite/Drift database schema, REST sync contracts, and out-of-the-box Flutter (Android & iOS) architecture.
> **Revision Status:** **V4.2 (Bounded Sleep Architecture + v1 Timeshifter-inspired Engine, 2026-12-17)** — incorporates 4 rounds of adversarial engineering and clinical review, the bounded sleep architecture design (`docs/superpowers/specs/2026-12-16-sleep-architecture-design.md`), and the v1.0 Timeshifter/Lockley engine evolution (engine 0.3.0, schema v4). Where earlier V4.1 text mentions 30-minute slots, 0.75 amplitude, 5.0 h caffeine half-life, or schema v2, the v1 addendum in §2.6 and §3.3 supersedes it.

---

## 1. Unambiguous Functional & Non-Functional Specifications

All timestamps internally use **UTC epoch milliseconds** (`int64`). Wall-clock displays are projections onto IANA timezones. Requirements follow RFC-2119 terminology (`MUST`, `SHOULD`, `MAY`).

### 1.1 Functional Specifications (FR)

| ID | Domain | Specification & Acceptance Criteria |
| :--- | :--- | :--- |
| **FR-01** | **User Baseline** | The system MUST capture habitual `sleep_start_min` (0–1439), `sleep_end_min` (0–1439), `chronotype` (`EXTREME_MORNING`, `MODERATE_MORNING`, `INTERMEDIATE`, `MODERATE_EVENING`, `EXTREME_EVENING`), `age_years` (18–100; under 18 blocked with medical notice), and `sex` (`FEMALE`, `MALE`, `OTHER_UNSPECIFIED`). The habitual sleep-window duration `(sleep_end_min - sleep_start_min) mod 1440` MUST be 4–12 h (240–720 min): equal endpoints and windows `< 4 h` or `> 12 h` MUST be rejected inline at onboarding/profile edit and by engine input validation; persisted profiles (including synced rows) outside 4–12 h MUST fail pre-solve with a typed profile-window error and route the user to edit the profile rather than being silently repaired. The validated window drives the daily sleep target `clamp(habitualSleepMin, 6 h, 9.5 h)` and bounded sleep policy (§2.4). |
| **FR-02** | **Intervention Toggles** | The user MUST be able to independently toggle `use_melatonin`, `use_caffeine`, `use_pre_travel` (0–3 days prior), and `use_naps` before plan generation. Every solve applies the validated 4–12 h habitual window and derived sleep target/budget from FR-01/§2.4; an invalid persisted profile MUST fail pre-solve with the typed profile-window error. Once a plan enters state `ACTIVE`, its snapshot settings MUST lock; edits require explicit confirmation to regenerate the plan from `now_utc`. |
| **FR-03** | **Offline Itinerary Entry** | The user MUST be able to construct a trip with 1 to 12 ordered flight legs completely offline by specifying per leg: `origin_iata` (3-char), `dest_iata` (3-char), `dep_local_wall` (`YYYY-MM-DDTHH:mm`), and `arr_local_wall` (`YYYY-MM-DDTHH:mm`). |
| **FR-04** | **DST & Leg Validation** | The system MUST resolve `dep_local_wall` and `arr_local_wall` against bundled IANA `tzdata`. It MUST reject legs where `arr_utc_ms <= dep_utc_ms`, block flight durations `< 20 min` or `> 22 h`, flag non-existent DST spring-forward wall times, and prompt disambiguation for ambiguous DST fall-back wall times. |
| **FR-05** | **Multi-Leg Splitting** | For multi-leg itineraries, any layover exceeding 36 hours MUST split into a distinct trip segment (`OUTBOUND`, `STOPOVER`, `HOMEBOUND`). Layovers $\le 36$ hours MUST be treated as transit legs inside the same plan. |
| **FR-06** | **Online Flight Lookup** | When network is available, the user MAY enter `(carrier_iata, flight_number, dep_date_local)` to autofill FR-03 fields via API. On timeout (`> 4 s`) or offline state, the UI MUST gracefully fall back to manual entry without losing form state. |
| **FR-07** | **Disruption Replanning** | While offline or online, the user MUST be able to modify any leg's departure/arrival time, mark a leg canceled, or insert a rerouted leg. The solver MUST preserve the user's *past* estimated circadian state up to `now_utc` and recompute interventions strictly for $t \ge \text{now\_utc}$. Fresh generation and regeneration MUST clamp the effective horizon start to `max(floorSlot(first_dep - pre_travel_days), ceilSlot(now_utc))` so no block is emitted in the past and target phase ramps over the actual remaining time. Plans persisted by an older engine version remain viewable with an older-engine notice and regenerate action, but their prefix MUST NOT be frozen/replayed: replanning them routes through the fresh-regeneration confirmation and solves fresh from `now_utc`. |
| **FR-08** | **Circadian Phase Estimation** | The solver MUST estimate initial Core Body Temperature minimum ($\text{CBT}_{\min}$) and Dim Light Melatonin Onset ($\text{DLMO}$) from habitual sleep midpoint and chronotype, and propagate circadian state $(x, x_c, n)$ across the entire trip horizon (up to 3 days pre-departure through 7 days post-final-arrival). |
| **FR-09** | **Light Interventions** | Every 15-minute control slot MUST assign exactly one primary state: `SEEK_LIGHT` (target lux, e.g., outdoor daylight or bright indoor), `AVOID_LIGHT` (dim environment or dark sunglasses; dark wakefulness), `SLEEP` (bounded core sleep in total darkness/mask), or `NEUTRAL` (normal ambient). Core `SLEEP` MUST be placed inside the target sleep opportunity — the profile's habitual window shifted along the target phase trajectory and evaluated at the slot midpoint — or, only when context permits, in `IN_FLIGHT`; outside that opportunity core `SLEEP` is hard-forbidden except in flight, and `AIRPORT_TRANSIT`/`TAKEOFF_LANDING` forbid `SLEEP`. Continuous core `SLEEP` MUST NOT exceed `min(10 h, targetSleepMin + 1.5 h)` and rolling 24 h `SLEEP`/`NAP` MUST NOT exceed `min(11 h, targetSleepMin + 2 h)` (floor to whole 15-minute slots). Emitted primary blocks MUST be context-uniform: split whenever action type or `context_env` changes, preserving contiguous 15-minute tiling. `AVOID_LIGHT` remains a valid dark-wakefulness state distinct from `SLEEP`. |
| **FR-10** | **Sleep & Dark Fallback** | Every `SLEEP` block MUST attach an explicit fallback instruction: *"If unable to sleep, remain in darkness / keep eye mask on"* (exact string preserved) so the circadian dark signal is preserved regardless of actual sleep onset. The `SLEEP` detail sheet MUST show a dynamic bounded duration/local wake-time line (e.g., `Scheduled sleep · 7.5 h · ends 07:00`), bounded-window framing, and early-wake guidance (if you wake early, resume the next plan block; do not force extra sleep), while preserving the exact fallback string. Ground-day sleep guidance MUST explain bounded daytime sleep after a shift rather than implying long daytime core sleep is normal. |
| **FR-11** | **Napping Rules** | If `use_naps = true`, the solver MAY insert `NAP` blocks of 15–20 min (tactical power nap, 15-min slot) or 60–90 min (recovery nap, 75-min emitted block) with guidance requiring a 30–45 min wake buffer before driving/duty only when modeled homeostatic sleep pressure $S(t) > 0.65$, the nap ends at least 4 hours prior to the next scheduled core `SLEEP` block, and context permits sleep. Every `NAP` counts toward the rolling 24 h sleep budget together with core `SLEEP` and MUST NOT cause `maxRolling24hSleepMs` to be exceeded; `NAP` is not a core `SLEEP` run for the continuous cap or `WAKE` alerts. Post-pass smoothing and nap insertion MUST preserve all §2.4 sleep invariants. |
| **FR-12** | **Melatonin Prescription & Safety** | If `use_melatonin = true`, the solver MUST schedule at most one dose per 24 h (0.5–3.0 mg immediate-release, melatonin-only), timed awake-only within direction-specific productive windows: chronobiotic 0.5 mg IR at DLMO − 3.5 h, combined 0.5–3 mg 30–60 min pre-bedtime when target bed is ≥3 h earlier, and westward soporific-only at bedtime (no morning doses). Dosing MUST be forbidden during `AIRPORT_TRANSIT` and `TAKEOFF_LANDING`, and capped at 0.5 mg if scheduled $> 2$ h before `SLEEP` to minimize soporific driving risk. First-time enablement MUST require explicit acknowledgment of contraindications (pregnancy/nursing, fluvoxamine, warfarin, epilepsy, autoimmune/transplant therapy, anticoagulants/SSRIs, no driving/alcohol for 8 hours); contraindicated or pregnant/nursing profiles fail closed before solving (`MelatoninContraindicatedError`). |
| **FR-13** | **Caffeine Prescription & Cutoff** | If `use_caffeine = true`, the solver MUST output two distinct markers: `CAFFEINE_OK` (advising small repeated doses of ~0.6 mg/kg every 2 h during high-sleepiness wake blocks) and `CAFFEINE_CUTOFF` placed such that modeled plasma caffeine at next core `SLEEP` onset is $\le 15\%$ of peak (minimum 6 hours prior; 12 h minimum for CYP1A2 inhibitors/pregnancy; eastward trips no later than DLMO − 5 h; 400 mg/day cap, 200 mg pregnancy). |
| **FR-14** | **Quick Turnaround Detection** | For round trips returning to the origin timezone (within $\pm 1$ hour) with destination stay $\le 72$ hours, the engine MUST evaluate both a **Shift** strategy and a **Home-Anchor** strategy. Home-Anchor MUST hard-exclude `SLEEP`/`NAP` during destination business hours (09:00–18:00 destination local while at destination) in both beam and post-pass, not only via a soft penalty. Evaluate cumulative 7-day Integrated Misalignment including a sleep-excess term (`w_sleep · max(0, RollingSleepH(t) - TargetSleepH)` with rolling sleep measured from primary `SLEEP`/`NAP` over the trailing 24 h capped at `maxRolling24hSleepMs`, §2.5), and automatically select Home-Anchor when its cost is at least 15% lower (`< 0.85 · M_shift`), with user override toggle. |
| **FR-15** | **Dual Timeline & Display Zone** | The UI MUST provide (a) a **3-Hour Now View** (high-contrast, single-glance current and next action) and (b) a **Full Trip Timeline**. Users MUST be able to toggle displayed clock labels between `Home Time`, `Destination Time`, and `Auto (In-Flight Interpolated)` without altering underlying UTC schedules. |
| **FR-16** | **Action Education Cards** | Tapping any intervention block MUST open a detail sheet containing: exact behavioral instructions, physiological rationale ("Why now?"), and practical environment tips (e.g., cabin vs. outdoor). For `SLEEP` blocks it MUST additionally show the dynamic bounded duration/local wake-time line, bounded-window framing, early-wake guidance, and the exact FR-10 fallback string. |
| **FR-17** | **Offline Local Alerts** | On plan creation or recalculation, the app MUST schedule OS-native local notifications for all transitions (`SEEK_LIGHT`, `AVOID_LIGHT`, `SLEEP`, `MELATONIN`, `CAFFEINE_CUTOFF`) and a `WAKE` alert at the end of each core `SLEEP` run, including optional 15-minute pre-alerts for light avoidance/sleep prep, operating with zero network dependency. A core `SLEEP` run is a maximal contiguous run of `SLEEP` slots, coalescing adjacent stored `SLEEP` blocks split only by `context_env` or a frozen boundary; it produces one `SLEEP` START/pre-alert and one `WAKE` at its end (even when the following primary is `NEUTRAL`; `NAP` never emits `WAKE`), never duplicate internal START/pre-alert/WAKE alerts. `WAKE` is a persisted notification kind (`PRE_ALERT`, `START`, `SENTINEL`, `WAKE`), competes for the rolling ≤55-slot budget plus sentinel, and is deduplicated/keyed like other kinds; pre-alert/start rules are unchanged. `WAKE` was introduced in schema version 2 by rebuilding `scheduled_notifications` preserving existing rows (current schema is v4). |
| **FR-18** | **Adherence & Post-Trip Survey** | Users MUST be able to log block adherence (`FOLLOWED`, `PARTIAL`, `SKIPPED`) offline and complete a post-trip jet lag severity survey (1–5 Likert scale) 48 hours after final arrival. Responses queue locally and sync when online. |

### 1.2 Non-Functional Specifications (NFR)

| ID | Category | Requirement |
| :--- | :--- | :--- |
| **NFR-01** | **Offline Completeness** | 100% of core flows (onboarding, itinerary entry, plan generation, delay replanning, timeline viewing, local notifications, survey capture) MUST function indefinitely in Airplane Mode after initial app install. |
| **NFR-02** | **Solver Latency** | End-to-end plan computation for a 14-day, 4-leg trip MUST complete in `< 250 ms` (p95) on mid-range hardware (e.g., Pixel 6a / iPhone 12) without dropping UI frames (60/120 fps maintained via background Isolate). |
| **NFR-03** | **App Bundle Footprint** | Bundled offline datasets (read-only airport SQLite DB + IANA `tzdata`) MUST add `< 4 MB` to final APK/IPA download size. |
| **NFR-04** | **iOS Notification Cap** | Local notification scheduling MUST never exceed iOS's 64 pending notification limit; a rolling scheduler MUST maintain $\le 55$ active slots plus 1 refresh-prompt sentinel. |
| **NFR-05** | **Clock Integrity** | The app MUST detect manual OS wall-clock tampering exceeding 5 minutes using monotonic device uptime deltas and warn the user before corrupting active UTC triggers. |
| **NFR-06** | **Privacy & Security** | Local SQLite DB MUST support OS file-level encryption (`NSFileProtectionCompleteUntilFirstUserAuthentication` on iOS; EncryptedSharedPreferences/SQLCipher key in Android Keystore). No health/profile data leaves the device unless the user explicitly opts into cloud sync. |
| **NFR-07** | **Determinism** | Given identical `(profile_snapshot, legs, tzdata_version, engine_version, now_utc)`, the solver MUST produce bit-identical schedules across Android and iOS (verified by shared golden-test fixtures). |
| **NFR-08** | **Zero-Setup Portability** | The Flutter codebase MUST build and run out of the box via `flutter pub get && flutter run` on Android (API 26+) and iOS (15.0+) with zero custom C++/Rust cross-compilation toolchains required. |

---

## 2. Open-Science Equivalent of the Proprietary Circadian Engine

Timeshifter's proprietary engine is a closed implementation of decades of peer-reviewed chronobiology. You can legally construct an equivalent, clinically grounded engine from scratch by combining five published mathematical models.

### 2.1 Central Circadian Pacemaker (Process C + Process L)
Implement the **Forger-Jewett-Kronauer (1999)** cubic van der Pol limit-cycle oscillator with retinal photoreceptor preprocessing (Process L):

$$\frac{dx}{dt} = \frac{\pi}{12} \left( x_c + B + \eta M \right)$$

$$\frac{dx_c}{dt} = \frac{\pi}{12} \left( \mu \left( x_c - \frac{4}{3} x_c^3 \right) - x \left[ \left( \frac{24}{0.99669 \, \tau_x} \right)^2 + k B \right] + \xi M \right)$$

$$\frac{dn}{dt} = 60 \left[ \alpha(I)(1 - n) - \beta n \right]$$

Where:
* $x(t)$ correlates inversely with Core Body Temperature ($\text{CBT}_{\min}$ occurs at phase $\phi = \text{atan2}(x_c, x) = \pi$, i.e., $x \approx -1, x_c = 0$).
* $n(t) \in [0, 1]$ is the fraction of activated retinal photoreceptors.
* $\alpha(I) = \alpha_0 \left( \frac{I}{I_0} \right)^p$ is the light activation rate for illuminance $I$ in lux (forced to $0$ during `SLEEP` when eyelids are closed).
* $B = G \, \alpha(I)(1 - n)(1 - 0.4x)(1 - 0.4x_c)$ is the photic drive modulated by circadian phase sensitivity.
* **v1 constants (engine 0.3.0)**: the production `CircadianOscillator` uses the St. Hilaire (2007b) 7th-order limit-cycle model with CIE S 026 melanopic preprocessing (see §2.6 and `jfk_oscillator.dart`): $\mu = 0.13$, $\alpha_0 = 0.1\text{ min}^{-1}$, $\beta = 0.007\text{ min}^{-1}$, $I_0 = 9500\text{ lux}$, $I_1 = 100\text{ lux}$, $p = 0.5$, $G = 37$, period correction $0.99729$, RK4 $\delta = 0.05\text{ h}$ ($\tau_x = 24.2\text{ h}$ nudged by chronotype/MEQ female prior). The cubic equations above are retained as historical background.
* **Integration**: Fixed-step 4th-order Runge-Kutta (RK4) at $\Delta t = 0.1\text{ h}$ (6 minutes) gives high numerical stability with negligible CPU cost.

### 2.2 Exogenous & Endogenous Melatonin Kinetics (St. Hilaire 2007 / Breslow 2013)
Couple a 3-compartment melatonin model—pineal ($H_1$), blood plasma ($H_2$), and GI oral absorption ($H_3$)—to the oscillator via $M(H_2)$:

$$\frac{dH_3}{dt} = -\beta_{AP} H_3 + \sum_j D_j \, \delta(t - t_j)$$

$$\frac{dH_1}{dt} = -\beta_{IP} H_1 + A(\phi)(1 - mB) \, \mathbf{1}_{\text{pos}}$$

$$\frac{dH_2}{dt} = \beta_{IP} H_1 - \beta_{CP} H_2 + \beta_{AP} H_3$$

$$M(H_2) = \frac{M_{\max}}{1 + \exp\left( \frac{H_{\text{sat}} - H_2}{\sigma} \right)}$$

* Endogenous pineal synthesis $A(\phi)$ turns on near $\text{DLMO}$ ($\approx 7\text{ h}$ before $\text{CBT}_{\min}$) and is acutely suppressed by light drive $B$ via $(1 - mB)$.
* Oral immediate-release melatonin ($D_j \in [0.5, 3.0]\text{ mg}$) peaks in plasma at ~45–60 min and clears rapidly ($t_{1/2} \approx 45\text{ min}$), generating a crisp phase-advance pulse when dosed ~5 h before habitual bedtime or a phase-delay pulse when dosed shortly after habitual wake time. Extended-release formulations blur across both zones of the Phase Response Curve (PRC), reducing net shift.

### 2.3 Sleep Homeostasis (Process S) & Caffeine Pharmacodynamics
Use **Borbély's Two-Process Model** coupled with a 1-compartment oral caffeine model:

* **Wakefulness**: $S(t + \Delta t) = 1 - \left( 1 - S(t) \right) e^{-\Delta t / \tau_w}$ with $\tau_w = 18.2\text{ h}$.
* **Sleep / Naps**: $S(t + \Delta t) = S(t) e^{-\Delta t / \tau_s}$ with $\tau_s = 4.2\text{ h}$.
* **Caffeine Plasma Level** $C(t)$ for doses $d_i$ taken at $t_i$:
  $$C(t) = \sum_{t_i \le t} \frac{d_i \, k_a}{V_d (k_a - k_e)} \left( e^{-k_e(t - t_i)} - e^{-k_a(t - t_i)} \right)$$
  with $k_a \approx 2.0\text{ h}^{-1}$ and $k_e = \ln(2) / 4.5 \approx 0.1540\text{ h}^{-1}$ (v0.3.0 default half-life 4.5 h; 3.5 h for `FAST`, 7.0 h for `SLOW`, 8 h for `CYP1A2_INHIBITED`, 12 h for `PREGNANCY`).
* **Effective Sleep Pressure**: $S_{\text{eff}}(t) = S(t) \left( 1 - \frac{g_{\max} C(t)}{C(t) + IC_{50}} \right)$ (modeled adenosine receptor antagonism).
* **Caffeine Cutoff Rule**: Place `CAFFEINE_CUTOFF` at the latest 15-min slot before each scheduled core `SLEEP` block where the actual 0.6 mg/kg dose decays to $\le 15\%$ of peak (4.5 h NORMAL half-life; minimum 6 h; CYP1A2/pregnancy minimum 12 h; eastward trips no later than DLMO − 5 h).

### 2.4 Open-Source Equivalent of the "Practicality Filter" (Constrained Trajectory Optimizer)
Pure Pontryagin optimal control on the JFK model (Serkh & Forger, 2014) yields **bang-bang** schedules—alternating between maximum bright light and complete darkness. Those schedules are physically unfollowable during travel.

Replace unconstrained optimal control with a **Context-Constrained Receding-Horizon Beam Search**:

1. **Build Context Mask** for every 15-min slot $k$ across the trip horizon:
   * **Polar-Safe Solar Elevation**: Compute instantaneous solar elevation angle $\theta_e(t)$ directly from `(lat, lon, utc_ms)` using NOAA solar declination and hour-angle equations (avoiding `acos` sunrise/sunset formulas that fail with `NaN` during Arctic Midnight Sun or Polar Night).
   * `GROUND_DAY` ($\theta_e(t) > 0^\circ$): $I_{\max} = \text{clamp}(10000 \cdot \sin(\theta_e), 500, 10000)\text{ lux}$; $I_{\min} = 5\text{ lux}$.
   * `GROUND_NIGHT` ($\theta_e(t) \le 0^\circ$): $I \in [0, 500]\text{ lux}$ (indoor lighting cap).
   * `AIRPORT_TRANSIT` (`dep - 120m` to `dep`, and `arr` to `arr + 60m`): `SLEEP` and `MELATONIN` forbidden; `AVOID_LIGHT` floored at $50\text{ lux}$ (sunglasses safety floor).
   * `IN_FLIGHT` (`dep + 30m` to `arr - 30m`): $I \in [0, 300]\text{ lux}$ (overhead LED / bright screen); `SLEEP` allowed under the in-flight exception subject to the hard sleep caps below.
   * `TAKEOFF_LANDING` (first/last 30m of flight): `SLEEP` and `MELATONIN` forbidden, ambient cabin light.

   Solar elevation now chooses light availability and lux bounds only; it no longer decides whether `SLEEP` is appropriate.

2. **Target Sleep Opportunity and Hard Bounds**:
   * Validate the profile window: endpoints in `[0, 1439]` and `habitualSleepMin = (sleepEndMin - sleepStartMin) mod 1440` in `[4 h, 12 h]`; reject invalid windows (`ArgumentError` at engine input, inline errors in onboarding/profile edit) and fail closed before solve on persisted invalid profiles with a typed profile-window error (no silent repair).
   * Daily target: `targetSleepMin = clamp(habitualSleepMin, 6 h, 9.5 h)`.
   * Baseline home local window `[sleepStartMin, sleepEndMin)` has width `targetSleepMin` (short baselines extend from the same start; long baselines shorten from the end). At time `t`, let `deltaH(t)` be the signed target shift in hours from the same `φ_target` ramp used by the active `SolverTargetMode` (`finalDestination`, `homeAnchor`, `shiftExcursion`). Target local clock minute is `(homeLocalMinute(t) - deltaH(t) * 60) mod 1440`; the slot is inside the sleep opportunity iff it lies in `[sleepStartMin, sleepStartMin + targetSleepMin)` at the slot midpoint in continuous UTC, so pre-travel starts at home, stays shift to destination, and excursion leaves/returns on its ramp.
   * Eligibility policy (beam and post-pass): inside the opportunity, `SLEEP` is allowed where `ContextMask` permits sleep; outside the opportunity, core `SLEEP` is **hard-forbidden** except in `IN_FLIGHT` slots. `AIRPORT_TRANSIT`/`TAKEOFF_LANDING` prohibitions are unchanged. `NAP` rules remain (§FR-11) and count toward the rolling budget.
   * Hard bounds: `maxContinuousSleepMs = min(10 h, targetSleepMin + 1.5 h)` measured across adjacent core `SLEEP` slots; `maxRolling24hSleepMs = min(11 h, targetSleepMin + 2 h)` counting all `SLEEP`/`NAP` slots in the trailing 96 slots (24 h at 15-min steps). Caps floor to whole 15-min slots toward the stricter bound; a slot is never split.
   * Transitions are hard rejections (not weights): sleep outside opportunity/context forbids it, continuous cap overrun, rolling 24 h cap overrun, and Home-Anchor destination business-hours `SLEEP`/`NAP` (§2.5).

3. **Initialize Baseline State**: Spin up the JFK oscillator for 14 simulated habitual days (16 h light / 8 h dark anchored to user's baseline sleep + chronotype) until it settles cleanly on the limit cycle.

4. **Beam Search Optimization** (15-minute decision slots, beam width $W = 32$):
   At each slot $h$, branch every surviving state across feasible regimes: `{SEEK_LIGHT, AVOID_LIGHT, SLEEP, NEUTRAL}` (plus optional `MELATONIN` once per 24 h when permitted by context mask). Advance the ODEs and evaluate the multi-objective cost function:

   $$J = w_\phi \cdot \text{ang\_dist}\!\left(\phi(h), \phi_{\text{target}}(h)\right)^2 + w_r \cdot \max\!\left(0, 0.6 - r(h)\right)^2 + w_s \cdot \text{SleepDebt}(h)^2 + w_c \cdot \text{ContextPenalty}(h) + w_{\text{sw}} \cdot \text{SwitchPenalty} + w_{\text{wakeInOpportunity}} \cdot \text{WakeInOpportunity}(h) + w_{\text{oversleep}} \cdot \max\!\left(0, \text{RollingSleepH}(h) - \text{TargetSleepH}\right)$$

   * **Sleep accounting state**: `_BeamNode` carries `sleepRunSlots` (current consecutive core `SLEEP` slot count; reset on wake, `NAP` excluded) and `rollingSleepSlots` (number of `SLEEP`/`NAP` slots in the trailing 96 slots = 24 h at 15-min steps, maintained compactly). Pruning bucket keys add coarse sleep-run and rolling-sleep dimensions so feasible sleep strategies are not pruned away by near-identical phase/radius/`S` states.
   * **Opportunity/wake term** ($w_{\text{wakeInOpportunity}}$): penalizes wake actions (`SEEK_LIGHT`/`AVOID_LIGHT`/`NEUTRAL`) during a sleep-opportunity slot where sleep is allowed, so the optimizer actively schedules sleep in the target window instead of relying on ties; zero where sleep is context-forbidden. The old solar-daytime `GROUND_DAY` sleep penalty/ramp is removed; `SLEEP` carries only a mild `IN_FLIGHT` discomfort penalty and other context penalties.
   * **Oversleep term** ($w_{\text{oversleep}}$): penalizes `max(0, rollingSleepH - targetSleepH)` in addition to the hard caps so the objective never prefers extra sleep once the target is met. `SleepDebt` is retained for high-pressure wakefulness.
   * **Dark wakefulness**: `AVOID_LIGHT` adds no penalty of its own; it remains a valid non-sleep way to sit in darkness for circadian phase control, explicitly distinct from bounded `SLEEP`.
   * **Amplitude Guard** ($w_r$): Prevents the optimizer from driving the oscillator through the Winfree singularity ($r = \sqrt{x^2 + x_c^2} \to 0$), which collapses circadian amplitude and causes severe malaise.
   * **Switch Hysteresis** ($w_{\text{sw}}$): Penalizes rapid flickering so blocks consolidate into human-followable 2–6 hour windows.

5. **Horizon, Now Clamp, and Replan**:
   * `desiredHorizonStart = floorSlot(firstDep - preTravelDays)` (0 days when pre-travel is off); `horizonStart = max(desiredHorizonStart, ceilSlot(nowUtcMs))` so a fresh generation never emits past blocks when generated inside the pre-travel window; horizon end stays `ceilSlot(lastArrival + 7 days)`.
   * Effective target-ramp start is `max(originalShiftStart, horizonStart)`, so a short-notice solve ramps `φ_target` over the remaining time instead of assuming unexecuted pre-travel. One shared effective-timeline helper is used by the solver and §2.5 comparator; an input with `now` at/after horizon end is rejected.
   * Replan-from-now freezes/replays the prior prefix for plans from the current engine version, with new bounds applying to frozen and future slots. Plans stamped by an older engine version are not auto-regenerated: they remain viewable with an older-engine notice and regenerate action, and replanning routes through the fresh-regeneration confirmation to solve fresh from `now` (never grandfathering an unsafe prefix).

6. **Post-Pass Smoothing & Boosters**: Merge tiny fragments (`< 60 min`) with sleep-policy-aware smoothing — a flip never assigns `SLEEP` outside the opportunity, in a sleep-forbidden/anchor-blocked slot, or past the continuous/rolling caps; if the preferred neighbour is infeasible use the next neighbour or `NEUTRAL`. Layer `NAP` blocks where $S(t) > 0.65$, at least 4 h before next core sleep, and within the rolling budget; place `CAFFEINE_OK` / `CAFFEINE_CUTOFF` markers. Locked replan prefix slots are never rewritten.

7. **Context-Uniform Blocks & Invariant Validator**:
   * Emitted primary blocks split whenever action type or `ContextEnv` changes (in addition to the frozen-boundary split) so every block has the single context it is labelled with; lux bounds aggregate over the block's own slots and the 15-minute contiguous tiling is preserved.
   * `validatePlanResult(plan, input)` is exported for tests/CLI/app and called by the solver facade before returning; it throws typed `PlanInvariantError` on any violation: primary tiling gaps/overlaps over the effective horizon, sleep/NAP context or opportunity policy, Home-Anchor business-hours exclusion, continuous/rolling caps, missing/single-context or invalid lux/dose fields, fresh blocks before the horizon/now clamp, and overlay legality. A fresh solve fails closed (no unsafe plan persisted; CLI exits non-zero); a replan whose prior prefix violates the sleep policy takes the legacy/fresh path (§9.1). Every golden fixture and CLI golden scenario asserts the validator passes.

### 2.5 Open-Source Equivalent of "Quick Turnaround"
When a round trip returns to within $\pm 1$ timezone of origin and the stay at destination is $\le 72\text{ hours}$:
* Run the optimizer twice:
  * **Plan A (Full Shift)**: $\phi_{\text{target}}$ jumps to destination local schedule, then back to home schedule.
  * **Plan B (Home Anchor)**: $\phi_{\text{target}}$ stays locked to home schedule; `SLEEP` and `NAP` are **hard-forbidden** during destination business hours (09:00–18:00 destination local while at destination) in `_allowedActions`, post-pass smoothing/naps, and the validator — not merely a soft `ContextPenalty` weight.
* Evaluate cumulative **7-day Integrated Misalignment** over the same effective horizon/`φ0` preparation used by the solver:
  $$M_{\text{total}} = \int_{t_{\text{dep}}}^{t_{\text{ret}} + 72\text{h}} \left( \text{ang\_dist}(\phi(t), \phi_{\text{env}}(t)) + \lambda \cdot \text{DaytimeSleepiness}(t) + w_{\text{sleep}} \cdot \max\!\left(0, \text{RollingSleepH}(t) - \text{TargetSleepH}\right) \right) dt$$
  where `TargetSleepH = targetSleepMin / 60` from `sleepBudgetForWindow`, `RollingSleepH(t)` is hours of primary `SLEEP`/`NAP` blocks overlapping `(t - 24 h, t]` capped at `maxRolling24hSleepMs`, and `w_sleep = 2π/24` rad per hour (one hour of rolling sleep above target weighted as a one-hour phase error). The sleep-excess term ensures a Home-Anchor plan cannot win merely by sleeping more total hours than the Shift plan.
* If $M_{\text{total}}(\text{Anchor}) < 0.85 \cdot M_{\text{total}}(\text{Shift})$, automatically select **Home Anchor** and badge the trip as `QUICK_TURNAROUND` (user override unchanged). Single-destination eligibility scope is unchanged.

---

## 3. Offline-First Database Schema (Two-DB SQLite / Drift Architecture)

To enable atomic delta-patching of airport data without risking user migrations, reference data lives in a **separate read-only SQLite database** (`airports_ref.sqlite`), while all user/trip data lives in `user_app.sqlite` (UUIDv7 primary keys, WAL mode).

### 3.1 Read-Only Reference DB (`airports_ref.sqlite`)

```sql
CREATE TABLE airports (
    iata_code       TEXT PRIMARY KEY CHECK (length(iata_code) = 3),
    icao_code       TEXT,
    name            TEXT NOT NULL,
    city            TEXT NOT NULL,
    country_iso2    TEXT NOT NULL,
    latitude        REAL NOT NULL CHECK (latitude BETWEEN -90.0 AND 90.0),
    longitude       REAL NOT NULL CHECK (longitude BETWEEN -180.0 AND 180.0),
    iana_timezone   TEXT NOT NULL, -- e.g., 'Asia/Kolkata', 'America/New_York'
    data_version    INTEGER NOT NULL
);
CREATE INDEX idx_airports_search ON airports(city, name);
```

### 3.2 User & Application DB (`user_app.sqlite`)

```sql
-- Schema version 4 (v2 adds WAKE to scheduled_notifications.notif_kind; v3 adds
-- v1 profile/checkpoint/action columns; v4 adds user_profiles.pregnant_or_nursing
-- and action_blocks.eyewear_mode/melatonin_mode/nap_tier; migrations preserve rows).
PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;

-- ============================================================================
-- 1. USER PROFILE & PREFERENCES
-- ============================================================================
CREATE TABLE user_profiles (
    id                      TEXT PRIMARY KEY, -- UUIDv7
    sleep_start_min         INTEGER NOT NULL CHECK (sleep_start_min BETWEEN 0 AND 1439),
    sleep_end_min           INTEGER NOT NULL CHECK (sleep_end_min BETWEEN 0 AND 1439),
    chronotype              TEXT NOT NULL CHECK (chronotype IN (
                                'EXTREME_MORNING', 'MODERATE_MORNING',
                                'INTERMEDIATE', 'MODERATE_EVENING', 'EXTREME_EVENING'
                            )),
    age_years               INTEGER NOT NULL CHECK (age_years BETWEEN 18 AND 100),
    sex                     TEXT NOT NULL CHECK (sex IN ('FEMALE', 'MALE', 'OTHER_UNSPECIFIED')),
    caffeine_metabolism     TEXT NOT NULL DEFAULT 'NORMAL' CHECK (caffeine_metabolism IN ('FAST', 'NORMAL', 'SLOW')),
    default_use_melatonin   INTEGER NOT NULL DEFAULT 0 CHECK (default_use_melatonin IN (0, 1)),
    melatonin_consent_utc   INTEGER, -- NULL until contraindications acknowledged
    default_use_caffeine    INTEGER NOT NULL DEFAULT 1 CHECK (default_use_caffeine IN (0, 1)),
    default_use_pre_travel  INTEGER NOT NULL DEFAULT 1 CHECK (default_use_pre_travel IN (0, 1)),
    default_use_naps        INTEGER NOT NULL DEFAULT 1 CHECK (default_use_naps IN (0, 1)),
    display_tz_mode         TEXT NOT NULL DEFAULT 'AUTO' CHECK (display_tz_mode IN ('HOME', 'DESTINATION', 'AUTO')),
    revision                INTEGER NOT NULL DEFAULT 1,
    updated_at_utc_ms       INTEGER NOT NULL
);

-- ============================================================================
-- 2. TRIPS & FLIGHT LEGS (dual wall-clock + UTC storage for DST resilience)
-- ============================================================================
CREATE TABLE trips (
    id                  TEXT PRIMARY KEY, -- UUIDv7
    profile_id          TEXT NOT NULL REFERENCES user_profiles(id),
    title               TEXT NOT NULL,
    status              TEXT NOT NULL CHECK (status IN ('DRAFT', 'UPCOMING', 'ACTIVE', 'COMPLETED', 'ARCHIVED')),
    home_iana_tz        TEXT NOT NULL,
    revision            INTEGER NOT NULL DEFAULT 1,
    created_at_utc_ms   INTEGER NOT NULL,
    updated_at_utc_ms   INTEGER NOT NULL,
    deleted_at_utc_ms   INTEGER -- soft delete for sync tombstones
);

CREATE TABLE flight_legs (
    id                  TEXT PRIMARY KEY, -- UUIDv7
    trip_id             TEXT NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
    leg_order           INTEGER NOT NULL,
    carrier_iata        TEXT, -- optional offline
    flight_number       TEXT, -- optional offline
    origin_iata         TEXT NOT NULL CHECK (length(origin_iata) = 3), -- validated against airports_ref.sqlite
    dest_iata           TEXT NOT NULL CHECK (length(dest_iata) = 3),
    -- Authoritative local wall-clock strings (survive future government DST changes)
    dep_local_wall      TEXT NOT NULL, -- ISO-8601 without offset: '2026-12-20T22:15'
    arr_local_wall      TEXT NOT NULL,
    -- Resolved UTC instants computed against tzdata_version
    dep_utc_ms          INTEGER NOT NULL,
    arr_utc_ms          INTEGER NOT NULL,
    dep_tz_offset_min   INTEGER NOT NULL,
    arr_tz_offset_min   INTEGER NOT NULL,
    tzdata_version      TEXT NOT NULL, -- e.g., '2026a'
    status              TEXT NOT NULL DEFAULT 'SCHEDULED' CHECK (status IN ('SCHEDULED', 'DELAYED', 'CANCELED')),
    updated_at_utc_ms   INTEGER NOT NULL,
    CHECK (arr_utc_ms > dep_utc_ms)
);
CREATE INDEX idx_legs_trip_order ON flight_legs(trip_id, leg_order);

-- ============================================================================
-- 3. GENERATED PLANS, INTERVENTION BLOCKS & CIRCADIAN STATE TRAJECTORY
-- ============================================================================
CREATE TABLE circadian_plans (
    id                      TEXT PRIMARY KEY, -- UUIDv7
    trip_id                 TEXT NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
    segment_type            TEXT NOT NULL CHECK (segment_type IN ('OUTBOUND', 'STOPOVER', 'HOMEBOUND')),
    strategy                TEXT NOT NULL CHECK (strategy IN ('SHIFT_ADVANCE', 'SHIFT_DELAY', 'QUICK_TURNAROUND_ANCHOR')),
    engine_version          TEXT NOT NULL, -- e.g., 'jfk-v1.4.0'
    settings_locked         INTEGER NOT NULL DEFAULT 0 CHECK (settings_locked IN (0, 1)),
    -- Immutable JSON snapshot of profile + toggles at generation time (FR-02)
    profile_snapshot_json   TEXT NOT NULL,
    horizon_start_utc_ms    INTEGER NOT NULL,
    horizon_end_utc_ms      INTEGER NOT NULL,
    generated_at_utc_ms     INTEGER NOT NULL,
    is_current              INTEGER NOT NULL DEFAULT 1 CHECK (is_current IN (0, 1))
);
CREATE INDEX idx_plans_trip_current ON circadian_plans(trip_id, is_current);

-- Note: Interval actions (SEEK_LIGHT, AVOID_LIGHT, SLEEP, NAP, CAFFEINE_OK, NEUTRAL) have end_utc_ms > start_utc_ms.
-- Point-in-time markers (MELATONIN, CAFFEINE_CUTOFF) have end_utc_ms == start_utc_ms.
CREATE TABLE action_blocks (
    id                  TEXT PRIMARY KEY, -- UUIDv7
    plan_id             TEXT NOT NULL REFERENCES circadian_plans(id) ON DELETE CASCADE,
    start_utc_ms        INTEGER NOT NULL,
    end_utc_ms          INTEGER NOT NULL,
    action_type         TEXT NOT NULL CHECK (action_type IN (
                            'SEEK_LIGHT', 'AVOID_LIGHT', 'SLEEP', 'NAP',
                            'MELATONIN', 'CAFFEINE_OK', 'CAFFEINE_CUTOFF', 'NEUTRAL'
                        )),
    priority            INTEGER NOT NULL DEFAULT 1, -- 1=primary layer (photic/sleep), 2=overlay (melatonin/caffeine)
    target_lux_min      INTEGER,
    target_lux_max      INTEGER,
    dose_mg_min         REAL,
    dose_mg_max         REAL,
    context_env         TEXT NOT NULL CHECK (context_env IN (
                            'GROUND_DAY', 'GROUND_NIGHT', 'AIRPORT_TRANSIT', 'IN_FLIGHT', 'TAKEOFF_LANDING'
                        )),
    guidance_code       TEXT NOT NULL, -- maps to localized UI card + science copy
    adherence_status    TEXT CHECK (adherence_status IN ('FOLLOWED', 'PARTIAL', 'SKIPPED')),
    adherence_logged_ms INTEGER,
    CHECK (end_utc_ms >= start_utc_ms)
);
CREATE INDEX idx_blocks_plan_time ON action_blocks(plan_id, start_utc_ms, end_utc_ms);

-- Hourly physiological state checkpoints (enables mid-trip recalculation from now_utc without full rewind)
CREATE TABLE circadian_state_checkpoints (
    plan_id             TEXT NOT NULL REFERENCES circadian_plans(id) ON DELETE CASCADE,
    timestamp_utc_ms    INTEGER NOT NULL,
    osc_x               REAL NOT NULL, -- JFK state x
    osc_xc              REAL NOT NULL, -- JFK state xc
    photoreceptor_n     REAL NOT NULL, -- Process L state n
    sleep_pressure_s    REAL NOT NULL, -- Borbely Process S
    caffeine_plasma_c   REAL NOT NULL, -- Plasma caffeine mg/L
    predicted_cbtmin_ms INTEGER NOT NULL,
    PRIMARY KEY (plan_id, timestamp_utc_ms)
);

-- ============================================================================
-- 4. POST-TRIP SURVEYS, LOCAL ALERTS LEDGER, CLOCK GUARD & SYNC OUTBOX
-- ============================================================================
CREATE TABLE post_trip_surveys (
    id                  TEXT PRIMARY KEY,
    plan_id             TEXT NOT NULL REFERENCES circadian_plans(id) ON DELETE CASCADE,
    jet_lag_severity    INTEGER NOT NULL CHECK (jet_lag_severity BETWEEN 1 AND 5),
    self_adherence_pct  INTEGER NOT NULL CHECK (self_adherence_pct BETWEEN 0 AND 100),
    used_melatonin      INTEGER NOT NULL CHECK (used_melatonin IN (0, 1)),
    notes               TEXT,
    submitted_at_utc_ms INTEGER NOT NULL
);

CREATE TABLE scheduled_notifications (
    os_notif_id         INTEGER PRIMARY KEY, -- 32-bit int required by Android/iOS
    plan_id             TEXT NOT NULL REFERENCES circadian_plans(id) ON DELETE CASCADE,
    block_id            TEXT REFERENCES action_blocks(id) ON DELETE CASCADE, -- NULL for sentinel; WAKE keyed to the core run's first SLEEP block
    notif_kind          TEXT NOT NULL CHECK (notif_kind IN ('PRE_ALERT', 'START', 'SENTINEL', 'WAKE')), -- WAKE at core SLEEP run end (FR-17)
    trigger_utc_ms      INTEGER NOT NULL,
    status              TEXT NOT NULL CHECK (status IN ('PENDING', 'FIRED', 'CANCELED'))
);
CREATE INDEX idx_notif_trigger ON scheduled_notifications(status, trigger_utc_ms);

-- Guards against manual wall-clock tampering mid-flight (NFR-05)
CREATE TABLE clock_anchors (
    id                      INTEGER PRIMARY KEY CHECK (id = 1),
    last_trusted_utc_ms     INTEGER NOT NULL,
    monotonic_uptime_ms     INTEGER NOT NULL,
    boot_session_id         TEXT NOT NULL -- detects reboot where monotonic counter resets
);

CREATE TABLE sync_outbox (
    id                  TEXT PRIMARY KEY, -- UUIDv7 (used as Idempotency-Key)
    entity_type         TEXT NOT NULL,    -- 'PROFILE' | 'TRIP' | 'ADHERENCE' | 'SURVEY'
    entity_id           TEXT NOT NULL,
    operation           TEXT NOT NULL CHECK (operation IN ('UPSERT', 'DELETE')),
    payload_json        TEXT NOT NULL,
    created_at_utc_ms   INTEGER NOT NULL,
    retry_count         INTEGER NOT NULL DEFAULT 0,
    next_retry_utc_ms   INTEGER NOT NULL
);
```

**Schema version and migrations:** `AppDatabase.schemaVersion` is `4`. Version 2 adds `WAKE` to `scheduled_notifications.notif_kind` (rebuilding the table to change the CHECK); v3 adds v1 profile/checkpoint/action columns; v4 adds explicit `pregnant_or_nursing` and persisted solver metadata (`eyewear_mode`, `melatonin_mode`, `nap_tier`). All Drift `onUpgrade` migrations preserve existing rows/indexes; fresh/synced invalid sleep windows still fail closed before solving. `WAKE` rows attach to a maximal contiguous core `SLEEP` run (first `SLEEP` block id, trigger at run end) and count toward the rolling ≤55-slot notification budget (FR-17). Profile sleep-window duration validation (4–12 h, FR-01) is enforced at engine/UI ingress; the SQL endpoint `CHECK`s remain range constraints.


---

## 2.6 v1 Timeshifter-Inspired Engine Addendum (engine 0.3.0)

The production engine is `packages/circadian_engine` 0.3.0 (15-minute control grid, RK4 at
`δ=0.05 h`, exact closed-form photoreceptor `n` update). Key v1 rules superseding earlier text:

- **Phase estimation (Module 1)**: MCTQ `MSF`, `MSF_sc`, social jetlag; `DLMO_0 = (0.80·W_free +
  15.17) mod 24` with a canonical 15:00 branch cut (continuous across midnight and 02:00;
  the residual ~4.8 h step at 15:00 is an accepted domain boundary outside the fitted habitual
  wake range <=15:00); `CBTmin_0 =
  (DLMO_0 + 7) mod 24`; `sigma_phi_0 = 2.0 h` if social jetlag >2 h else 1.5 h; `tau_c` mapped
  from MEQ/chronotype with female −0.09 h prior; age ocular transmittance; onboarding exposes
  work/free sleep windows, optional MEQ, and validates 4–12 h windows.
- **Clinical gates (Module 7)**: blind/no light perception → photic off + specialist referral;
  bipolar → no phase-advance light; retinal disease/photosensitizing meds → 500 lux cap and
  light-restriction guidance; melatonin contraindication or pregnancy/nursing → suppressed and
  `PlanController` fails closed with `MelatoninContraindicatedError`; caffeine cap 400 mg/day
  (200 mg pregnancy/sensitivity); age >=60 → 1.35× light duration + clinical caution copy.
  Warning codes are mapped to actionable clinician/referral text, never shown raw.
- **Solver & practicality (Modules 4–5)**: hierarchical solver rejects anti-phase >12 h branches,
  caps target slew at 1 h/day pre-departure and 1.5 h/day post-departure, enforces amplitude
  barrier `r_safe = 0.6` with hard abort `r_min = 0.45` in both trajectory and validator, aligns
  target angles to slot-end states, uses CPSS sleep inertia/caffeine PK in checkpoint state,
  and re-simulates final naps so PEAK_FATIGUE uses effective alertness. Replan freezes prior
  sleep/overlay/clinical legality and maps conflicts to typed `PriorPlanMismatchError`;
  unconfirmed adherence widens open-loop sigma by +0.5 h.
- **Clinical metadata & UI (schema v4)**: `eyewear_mode` (Cat 3 daytime driving 8–18% VLT only,
  never Cat 4; amber <530 nm indoors; blackout mask in flight), `melatonin_mode`, and `nap_tier`
  are persisted/rendered; guidance copy covers lens safety, nap tiers + 30–45 min wake buffer,
  melatonin modes/immediate-release/label-quality, caffeine 12 h CYP/pregnancy floor and taper,
  and a dedicated light-restriction card for retinal/photosensitive users. Melatonin notifications
  include the 8-hour no-driving/no-alcohol warning.

---

## 4. API Contracts (Optional Online Services & Cloud Sync)

The app requires **zero API calls** to run offline. When connectivity exists (and optionally authenticated for multi-device backup or flight auto-lookup), the backend exposes four minimal, versioned REST endpoints (`/api/v1`).

### Common Headers & Error Envelope
* **Request Headers**: `Authorization: Bearer <jwt>`, `X-Client-Engine-Version: jfk-v1.4.0`, `X-Tzdata-Version: 2026a`, `Idempotency-Key: <uuidv7>` (mandatory on all `POST`/`PUT`/`PATCH`).
* **Error Response** (`4xx`/`5xx`):
```json
{
  "error": {
    "code": "CONFLICT_REVISION_MISMATCH",
    "message": "Trip revision 4 is stale; server is at revision 5.",
    "retryable": false,
    "details": { "server_revision": 5 }
  }
}
```

### 4.1 Flight Schedule Lookup (Optional Convenience)
`GET /api/v1/flights/lookup?carrier=UA&number=838&dep_date=2026-12-20`

**Response `200 OK`** (`Cache-Control: private, max-age=300`):
```json
{
  "carrier_iata": "UA",
  "flight_number": "838",
  "legs": [
    {
      "origin_iata": "NRT",
      "dest_iata": "SFO",
      "dep_local_wall": "2026-12-20T17:15",
      "arr_local_wall": "2026-12-20T09:35",
      "origin_iana_tz": "Asia/Tokyo",
      "dest_iana_tz": "America/Los_Angeles",
      "status": "SCHEDULED"
    }
  ],
  "source_updated_utc_ms": 1797750000000
}
```

### 4.2 Offline-First Delta Sync (Push Outbox + Pull Changes)
`POST /api/v1/sync`

Accepts batched mutations from `sync_outbox` and returns server-side changes since `last_sync_cursor`. Uses **per-entity optimistic concurrency (`revision`)**; conflicts return the authoritative server object so the client resolves deterministically (last-write-wins on profile/adherence; server-wins-with-local-fork on conflicting trip leg edits).

**Request**:
```json
{
  "device_id": "0194b8c0-...",
  "last_sync_cursor": "1797740000000_0194b8a1",
  "mutations": [
    {
      "outbox_id": "0194b8c1-...",
      "entity_type": "TRIP",
      "entity_id": "0194b8b0-...",
      "operation": "UPSERT",
      "base_revision": 2,
      "payload": {
        "title": "BLR to SFO Interview",
        "home_iana_tz": "Asia/Kolkata",
        "legs": [
          {
            "id": "0194b8b1-...",
            "leg_order": 1,
            "origin_iata": "BLR",
            "dest_iata": "SFO",
            "dep_local_wall": "2026-12-20T14:55",
            "arr_local_wall": "2026-12-20T18:05",
            "status": "SCHEDULED"
          }
        ]
      }
    }
  ]
}
```

**Response `200 OK`**:
```json
{
  "new_sync_cursor": "1797752100000_0194b8c1",
  "mutation_results": [
    {
      "outbox_id": "0194b8c1-...",
      "status": "APPLIED",
      "new_revision": 3
    }
  ],
  "server_changes": [
    {
      "entity_type": "PROFILE",
      "entity_id": "0194a100-...",
      "revision": 7,
      "payload": { "...": "..." }
    }
  ]
}
```

### 4.3 Reference Data Delta Check (Airports & `tzdata`)
`GET /api/v1/reference/manifest?airports_ver=12&tzdata_ver=2026a`

**Response `200 OK`**:
```json
{
  "airports_update_available": true,
  "latest_airports_ver": 13,
  "delta_patch_url": "https://cdn.example.com/ref/airports_12_to_13.json.gz",
  "sha256": "e3b0c44298fc1c149afbf4c8996fb924...",
  "tzdata_update_available": false
}
```

### 4.4 Anonymous Clinical Survey Telemetry
`POST /api/v1/telemetry/surveys` (fire-and-forget batch upload from offline `post_trip_surveys` once online, stripped of PII).

---

## 5. Out-of-the-Box Flutter App Architecture (Android & iOS)

To guarantee `flutter pub get && flutter run` works immediately on both Android and iOS without C++/Rust NDK/Xcode build headaches, the entire circadian ODE solver and optimizer are written in **pure, strongly-typed AOT Dart** executed inside a background **`Isolate`**.

### 5.1 Architecture Layers & Runtime Flow

| Layer | Technology / Pattern | Responsibility |
| :--- | :--- | :--- |
| **Presentation (UI)** | Flutter Material 3 + Cupertino adaptive widgets, `flutter_riverpod`, `go_router` | 3-Hour Now Card, scrollable Full Plan Timeline, offline Flight Leg Builder, Tap-to-Learn sheets, Clock-Skew warning banner |
| **Domain & Circadian Core** | Pure Dart package (`packages/circadian_engine` — zero Flutter SDK imports) | JFK RK4 ODE solver, St. Hilaire melatonin PK/PD, Process S + Caffeine model, Polar-Safe NOAA Solar Elevation, Constrained Beam Search, Quick Turnaround evaluator. Executed via `Isolate.run()` |
| **Data & Offline Storage** | `drift` (type-safe SQLite) + `sqlite3_flutter_libs` + separate `airports_ref.sqlite` | ACID transactions, reactive `Stream` queries feeding Riverpod providers, `sync_outbox` persistence, atomic airport DB swapping |
| **Time & Platform Services** | `timezone` (bundled IANA DB), `flutter_local_notifications`, `workmanager`, tiny 30-line `MethodChannel` | Local-to-UTC conversion with DST validation, Rolling Notification Scheduler, monotonic uptime clock-skew check |

### 5.2 Project Directory Tree

```text
timeshifter_offline/
├── pubspec.yaml
├── assets/
│   ├── db/airports_ref_v1.sqlite     # ~1.2 MB pre-indexed IATA/ICAO + lat/lon + IANA tz
│   └── copy/guidance_cards_en.json   # Offline behavioral instructions & circadian science
├── packages/
│   └── circadian_engine/             # Pure Dart (100% unit-testable on CLI, zero Flutter deps)
│       ├── lib/
│       │   ├── models/               # ProfileSnapshot, FlightLegUtc, ActionBlock, EngineState
│       │   ├── physics/
│       │   │   ├── jfk_oscillator.dart       # Forger-Jewett-Kronauer 1999 RK4
│       │   │   ├── melatonin_pk.dart         # St. Hilaire 3-compartment PK/PD
│       │   │   ├── sleep_caffeine.dart       # Borbely Process S + Caffeine PK
│       │   │   └── solar_ephemeris.dart      # Polar-safe NOAA solar elevation angle
│       │   └── optimizer/
│       │       ├── context_mask.dart         # Flight/transit/day/night bounds
│       │       ├── beam_search_solver.dart   # Practicality Filter equivalent
│       │       └── quick_turnaround.dart     # Anchor vs. Shift cost comparator
│       └── test/golden_trips_test.dart       # Deterministic cross-platform regression tests
└── lib/
    ├── main.dart                     # Initializes tzdata, Drift DBs, Workmanager, Notifications
    ├── core/
    │   ├── time/
    │   │   ├── tz_resolver.dart      # Validates DST gaps/overlaps -> UTC epoch ms
    │   │   └── clock_skew_guard.dart # Compares DateTime.now().toUtc() vs monotonic uptime
    │   └── notifications/
    │       └── rolling_scheduler.dart # Maintains <= 55 OS alerts + 1 sentinel (NFR-04)
    ├── data/
    │   ├── db/
    │   │   ├── app_database.dart     # User Drift DB (matches Section 3.2)
    │   │   └── airport_database.dart # Read-only Drift DB (matches Section 3.1)
    │   └── repositories/             # TripRepository, PlanRepository, AirportRepository
    └── features/
        ├── onboarding/               # Sleep baseline, chronotype, melatonin safety consent
        ├── trip_builder/             # Offline IATA autocomplete, local wall-clock pickers
        ├── timeline/                 # 3-Hour Now View + Full Plan View + TZ toggle
        ├── disruption/               # Mid-flight delay/reroute modal -> partial replan
        └── survey/                   # Post-arrival adherence & jet lag score modal
```

### 5.3 Core `pubspec.yaml` Dependencies (100% Android + iOS Compatible)
* `flutter_riverpod: ^2.6.0` (state management & reactive streams)
* `go_router: ^14.6.0` (deep linking from notification taps directly to active action card)
* `drift: ^2.22.0` + `sqlite3_flutter_libs: ^0.5.28` + `path_provider: ^2.1.5` (local encrypted-capable SQLite)
* `timezone: ^0.10.0` (bundled full IANA `tzdata`—never relies on incomplete OS timezone tables)
* `flutter_local_notifications: ^18.0.0` (native `UNUserNotificationCenter` on iOS, `AlarmManager` on Android)
* `workmanager: ^0.5.2` (background queue top-up for rolling notifications)
* `uuid: ^4.5.1` (UUIDv7 generation)
* `dio: ^5.7.0` (optional online flight lookup & sync only)

### 5.4 Solving Android & iOS Platform Pitfalls Out of the Box

1. **Rolling Notification Scheduler (`rolling_scheduler.dart`)**:
   * iOS silently drops notifications past **64 pending items**. Query all future transitions (`trigger_utc_ms > now_utc`) from `action_blocks`. Schedule the earliest **55** transitions via `zonedSchedule` anchored in UTC. Schedule slot **56** as a sentinel alert at `slot[55].trigger_utc_ms - 30 min`: *"Open app to load your next jet lag alerts."*
   * Trigger `reconcileQueue()` automatically on app foreground (`AppLifecycleState.resumed`), plan edits, and every 12 hours via `workmanager`.
2. **Android 14+ Exact Alarm Permission Graceful Degradation**:
   * Request `POST_NOTIFICATIONS` at onboarding. Check `canScheduleExactNotifications()`. If granted, use `AndroidScheduleMode.exactAllowWhileIdle`. If denied, fall back to `AndroidScheduleMode.inexactAllowWhileIdle` (~5–10 min window, acceptable for circadian cues) and show a non-blocking banner to enable exact timing.
3. **Mid-Flight Clock-Skew Guard (`clock_skew_guard.dart`)**:
   * Store `(last_trusted_utc_ms, monotonic_uptime_ms)` via a 15-line native channel (`SystemClock.elapsedRealtime()` on Android; `ProcessInfo.processInfo.systemUptime` on iOS). If `|(now_utc - last_trusted_utc) - (now_mono - last_mono)| > 5 min` within the same boot session, display an urgent banner instructing the user to re-enable Automatic Date & Time.
4. **Isolate Execution Pattern**:
   ```dart
   Future<GeneratedPlanResult> computePlanOffline(SolverInput input) async {
     return await Isolate.run(() => CircadianBeamSolver(input).solve());
   }
   ```

---

## 6. Iterative Design Review & Adversarial Critique Log (Iterations 1–4)

### Iteration 1: Circadian Math & Optimization
* **Pontryagin Bang-Bang Control -> Constrained Beam Search**: Pure optimal control prescribes unfollowable 10,000 lux in dark cabins and drives large shifts through the Winfree amplitude singularity ($r \to 0$). Replaced with Context-Constrained Beam Search + amplitude barrier ($r_{safe} = 0.6$, hard abort $r_{min} = 0.45$) + switch hysteresis.
* **Mid-Trip Replanning -> Physiological Checkpoints**: Recomputing from Day -3 retroactively rewrites past light exposure. Added `circadian_state_checkpoints` to resume strictly from `now_utc`.
* **Fixed Melatonin Shift -> St. Hilaire PK/PD**: Melatonin has a full PRC (advances in evening, delays in morning). Coupled 3-compartment PK/PD directly to $(x, x_c)$.
* **Hardcoded 72 h Quick Turnaround -> Dual-Simulation Comparator**: Replaced fixed rule with 7-day integrated misalignment comparison between Shift and Home-Anchor trajectories.

### Iteration 2: Offline Timezones, Mobile OS & Airplane Mode
* **UTC-Only Storage -> Dual Wall-Clock + UTC**: Governments change DST rules frequently; storing `dep_local_wall` alongside `dep_utc_ms` and `tzdata_version` allows automatic re-resolution on `tzdata` updates.
* **Unbounded Alerts -> Rolling Scheduler**: Fixed iOS's silent 64-notification drop and Android 14+ `SCHEDULE_EXACT_ALARM` restrictions.
* **Trusted `DateTime.now()` -> Clock-Skew Guard**: Added monotonic uptime delta checks to catch manual mid-flight clock tampering.
* **Weather API Sunrise -> Offline NOAA Math**: Eliminated network dependency for daylight windows.

### Iteration 3: Flutter Packaging, Sync & Clinical Safety
* **Rust FFI -> Pure AOT Dart Isolate**: Eliminated NDK/Xcode cross-compilation friction (`flutter run` works out of the box) while staying well under the 250 ms latency budget.
* **Live Profile FK -> Immutable Plan Snapshot**: Prevented global setting toggles from silently mutating active plans mid-flight.
* **Auto-Increment IDs -> UUIDv7 + Outbox**: Eliminated multi-device offline ID collisions and duplicate retry mutations.
* **Single Melatonin Switch -> Age Gate + Consent Audit**: Added 18+ gate and `melatonin_consent_utc` contraindication acknowledgment.

### Iteration 4: Polar Edge Cases, Driving Safety & DB Isolation (Latest Review)
| V3 Assumption | Adversarial Critique / Failure Mode | V4 Fix Applied |
| :--- | :--- | :--- |
| *"Use NOAA sunrise/sunset equations to classify `GROUND_DAY` vs `GROUND_NIGHT`."* | **Polar `NaN` Crash:** At high-latitude airports (e.g., Reykjavik, Tromsø, Anchorage) during Midnight Sun or Polar Night, the sun never crosses the horizon; standard sunrise/sunset `acos(x)` formulas receive $|x| > 1$ and throw `NaN`. | Replaced sunrise/sunset equations with **instantaneous solar elevation angle $\theta_e(t)$** per 15-min slot (Section 2.4) and smoothly clamped daylight lux to `sin(theta_e)`. |
| *"Schedule melatonin whenever it falls in the productive phase-advance/delay window."* | **Soporific Driving Hazard:** A phase-advance dose (~5 h before habitual bedtime) can land while the traveler is driving to/from the airport (`AIRPORT_TRANSIT`), violating the 8-hour no-driving safety rule. | Added hard mask forbidding `MELATONIN` during `AIRPORT_TRANSIT` and `TAKEOFF_LANDING`, and capped doses to 0.5 mg (minimal soporific effect) when scheduled $> 2$ h before `SLEEP` (FR-12). |
| *"Store `airports` in the same SQLite DB as `user_profiles` and `trips`."* | **Delta-Patching & Migration Risk:** Bundled Flutter assets are read-only; merging reference tables into the user DB complicates atomic airport updates (Section 4.3) and risks corrupting user data. | Split into **two SQLite databases** (`airports_ref.sqlite` read-only + `user_app.sqlite` read-write) with app-level IATA validation so airport patches swap atomically (Section 3). |
| *"Track local alerts only by `block_id` and `is_sentinel`."* | **Missing Pre-Alerts:** Travelers need a 15-minute warning before `AVOID_LIGHT` or `SLEEP` (to put on sunglasses or wind down), which collides if `scheduled_notifications` cannot distinguish pre-alerts from start alerts. | Replaced `is_sentinel` with `notif_kind` (`PRE_ALERT`, `START`, `SENTINEL`) and documented interval vs. point-in-time semantics in `action_blocks` (Section 3.2). |