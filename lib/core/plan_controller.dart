import 'dart:convert';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';

/// Engine stamp stored on every generated plan row (and in its snapshot).
/// Mirrors `version` in `packages/circadian_engine/pubspec.yaml`; bump both
/// together when the solver behaviour changes.
const String planEngineVersion = 'circadian_engine-0.1.0';

/// The trip does not exist (or is soft-deleted).
final class TripNotFoundError implements Exception {
  const new(this.tripId);

  final String tripId;

  @override
  String toString() => 'TripNotFoundError: trip $tripId not found';
}

/// Melatonin is enabled for this generation but the profile carries no
/// contraindication consent timestamp (FR-12). Generation is blocked before
/// any solving; the UI routes the user to the consent flow / profile edit.
final class MelatoninConsentRequiredError implements Exception {
  const new();

  @override
  String toString() => 'MelatoninConsentRequiredError: melatonin consent required';
}

/// A current plan for this trip is settings-locked (FR-02: a plan generated
/// for an ACTIVE trip). Regeneration requires explicit confirmation
/// (`confirmRegenerate: true`, from the "Regenerate from now?" dialog).
final class LockedPlanRegenerationRequiredError implements Exception {
  const new(this.tripId);

  final String tripId;

  @override
  String toString() =>
      'LockedPlanRegenerationRequiredError: trip $tripId has a locked plan; '
      'confirm regeneration from now';
}

/// A leg references an IATA code missing from the airport reference DB.
/// Thrown before solving, so no partial plan is ever persisted.
final class MissingAirportError implements Exception {
  const new(this.iata);

  final String iata;

  @override
  String toString() => 'MissingAirportError: no airport data for $iata';
}

/// Per-generation intervention toggles (FR-02). Presented in the
/// generate-confirm sheet, initialised from the profile defaults, and frozen
/// into the persisted snapshot for the plans they produce.
final class PlanSettings {
  const new({
    this.useMelatonin = false,
    this.useCaffeine = true,
    this.usePreTravel = true,
    this.useNaps = true,
    this.preTravelDays = 3,
    this.quickTurnaroundOverride = eng.QuickTurnaroundOverride.auto,
  });

  /// Sheet defaults taken from the profile row's `default_use_*` flags.
  factory fromProfile(UserProfile profile) {
    return PlanSettings(
      useMelatonin: profile.defaultUseMelatonin == 1,
      useCaffeine: profile.defaultUseCaffeine == 1,
      usePreTravel: profile.defaultUsePreTravel == 1,
      useNaps: profile.defaultUseNaps == 1,
    );
  }

  final bool useMelatonin;
  final bool useCaffeine;
  final bool usePreTravel;
  final bool useNaps;

  /// Pre-travel shift window in days (0–3, FR-02); ignored by the solver
  /// when [usePreTravel] is false.
  final int preTravelDays;
  final eng.QuickTurnaroundOverride quickTurnaroundOverride;
}

/// Injectable solver seam: production runs the engine in a background
/// isolate ([eng.computeTripPlanOffline]); widget tests substitute a canned
/// result so the fake-async zone never waits on a real isolate.
typedef PlanSolver = Future<eng.SegmentedPlanResult> Function(eng.SolverInput input);

/// Outcome of one generation: the persisted current plan rows (one per
/// segment) plus the full segmented solve they were sliced from.
final class GeneratePlanOutcome {
  const new({required this.plans, required this.segmented});

  final List<CircadianPlan> plans;
  final eng.SegmentedPlanResult segmented;
}

/// Generates and persists trip plans (FR-02/FR-08/FR-14; Task 10 wiring).
///
/// Flow: load trip + legs + profile → resolve settings (explicit argument or
/// profile defaults) → FR-12 consent gate → FR-02 locked-plan gate → build
/// [eng.SolverInput] (profile snapshot, dual-store UTC legs, airport
/// locations for every distinct IATA) → solve off-isolate → persist one
/// current plan row per FR-05 segment via [PlanRepository.savePlan].
///
/// Snapshot/locking rule (FR-02): every generated plan row stores the same
/// immutable JSON snapshot (profile fields, toggles, engine version, tzdata
/// version, generation instant). `settings_locked` is 1 only when the trip
/// is ACTIVE; regenerating while a locked current plan exists requires
/// `confirmRegenerate: true`.
///
/// Trip-status rule (deliberately minimal; lifecycle lands in Tasks 11/13):
/// generation leaves the trip status unchanged, except a DRAFT trip becomes
/// UPCOMING on its first generated plan.
///
/// On regeneration the previous current plans are rebuilt into an engine
/// [eng.PlanResult] prior plan so the solver can freeze the past at `now`
/// (FR-07 shape); if the prior trajectory no longer covers the new horizon
/// ([eng.PriorPlanMismatchError]) generation falls back to a fresh
/// deterministic solve rather than failing the user's regeneration.
final class PlanController {
  const new({
    required this.tripRepository,
    required this.profileRepository,
    required this.planRepository,
    required this.airportRepository,
    required this.nowUtcMs,
    this.solve,
  });

  final TripRepository tripRepository;
  final ProfileRepository profileRepository;
  final PlanRepository planRepository;
  final AirportRepository airportRepository;
  final NowUtcMsProvider nowUtcMs;

  /// Null selects the isolate facade ([eng.computeTripPlanOffline]).
  final PlanSolver? solve;

  /// Generates, persists and returns the current plans for [tripId].
  Future<GeneratePlanOutcome> generate(
    String tripId, {
    PlanSettings? settings,
    bool confirmRegenerate = false,
  }) async {
    final trip = await tripRepository.getById(tripId);
    if (trip == null) {
      throw TripNotFoundError(tripId);
    }
    final profile = await _requireProfile(trip.profileId);
    final effective = settings ?? PlanSettings.fromProfile(profile);
    if (effective.useMelatonin && profile.melatoninConsentUtc == null) {
      throw const MelatoninConsentRequiredError();
    }
    final existing = await planRepository.getCurrentPlans(tripId);
    // FR-02 lock (fix round 1): a current plan is protected when the trip is
    // ACTIVE *or* a stored current row is locked — the status arm covers a
    // plan generated while UPCOMING (locked=0) whose trip later went ACTIVE.
    // The gate only applies when a current plan exists to protect (a first
    // generation for an ACTIVE trip has no snapshot at risk).
    final isLocked =
        existing.isNotEmpty &&
        (trip.status == 'ACTIVE' || existing.any((plan) => plan.settingsLocked == 1));
    if (!confirmRegenerate && isLocked) {
      throw LockedPlanRegenerationRequiredError(tripId);
    }
    final legs = await tripRepository.getLegsForTrip(tripId);
    if (legs.isEmpty) {
      throw StateError('trip $tripId has no flight legs to solve');
    }
    final airports = await _airportLocations(legs);
    final priorPlan = existing.isEmpty ? null : await _priorPlan(existing);
    final input = _solverInput(
      profile: profile,
      settings: effective,
      legs: legs,
      airports: airports,
      priorPlan: priorPlan,
    );
    final segmented = await _solve(input);
    final outcome = await _persist(
      trip: trip,
      profile: profile,
      settings: effective,
      legs: legs,
      segmented: segmented,
    );
    await _promoteDraft(trip);
    return outcome;
  }

  Future<eng.SegmentedPlanResult> _solve(eng.SolverInput input) async {
    final solver = solve ?? eng.computeTripPlanOffline;
    try {
      return await solver(input);
    } on Object catch (error) {
      // The prior trajectory cannot cover the new horizon (e.g. an
      // earlier-departure reroute): regenerate from scratch. Documented
      // fallback on [_solverInput]'s prior-plan contract, not silent loss —
      // the new plan replaces the old currents per segment on save. The
      // name check also catches the error if an isolate wraps its type.
      final isMismatch =
          error is eng.PriorPlanMismatchError ||
          error.toString().contains('PriorPlanMismatchError');
      if (!isMismatch) {
        rethrow;
      }
      return await solver(_freshInput(input));
    }
  }

  eng.SolverInput _freshInput(eng.SolverInput input) {
    return eng.SolverInput(
      profile: input.profile,
      legs: input.legs,
      nowUtcMs: input.nowUtcMs,
      replanFromNow: false,
      airportLocations: input.airportLocations,
      weights: input.weights,
      preTravelDays: input.preTravelDays,
      quickTurnaroundOverride: input.quickTurnaroundOverride,
    );
  }

  Future<UserProfile> _requireProfile(String profileId) async {
    final profile = await profileRepository.get(profileId) ?? await profileRepository.getSingle();
    if (profile == null) {
      throw StateError('no user profile to generate a plan from');
    }
    return profile;
  }

  /// Locations for every distinct leg IATA. A missing airport is a typed
  /// [MissingAirportError] thrown before any solving/persisting.
  ///
  /// Elevation: the bundled airport DB (Task 7) carries no elevation column,
  /// and the engine uses elevation only as a validation gate (never in its
  /// lux/solar math), so we pass 0.0 explicitly and revisit when the seed
  /// gains elevations. Coordinates always come from the reference DB.
  Future<Map<String, eng.AirportLocation>> _airportLocations(List<FlightLeg> legs) async {
    final iatas = <String>{
      for (final leg in legs) ...[leg.originIata, leg.destIata],
    };
    final locations = <String, eng.AirportLocation>{};
    for (final iata in iatas) {
      final airport = await airportRepository.byIata(iata);
      if (airport == null) {
        throw MissingAirportError(iata);
      }
      locations[iata] = eng.AirportLocation(
        lat: airport.latitude,
        lon: airport.longitude,
        elevationM: 0,
      );
    }
    return locations;
  }

  eng.SolverInput _solverInput({
    required UserProfile profile,
    required PlanSettings settings,
    required List<FlightLeg> legs,
    required Map<String, eng.AirportLocation> airports,
    required eng.PlanResult? priorPlan,
  }) {
    return eng.SolverInput(
      profile: eng.ProfileSnapshot(
        sleepStartMin: profile.sleepStartMin,
        sleepEndMin: profile.sleepEndMin,
        chronotype: _chronotypeFor(profile.chronotype),
        ageYears: profile.ageYears,
        sex: _sexFor(profile.sex),
        caffeineMetabolism: _caffeineFor(profile.caffeineMetabolism),
        useMelatonin: settings.useMelatonin,
        useCaffeine: settings.useCaffeine,
        usePreTravel: settings.usePreTravel,
        useNaps: settings.useNaps,
      ),
      legs: [
        for (final leg in legs)
          eng.FlightLegUtc(
            originIata: leg.originIata,
            destIata: leg.destIata,
            depUtcMs: leg.depUtcMs,
            arrUtcMs: leg.arrUtcMs,
            depTzOffsetMin: leg.depTzOffsetMin,
            arrTzOffsetMin: leg.arrTzOffsetMin,
            tzdataVersion: leg.tzdataVersion,
          ),
      ],
      nowUtcMs: nowUtcMs(),
      replanFromNow: priorPlan != null,
      airportLocations: airports,
      priorPlan: priorPlan,
      preTravelDays: settings.preTravelDays,
      quickTurnaroundOverride: settings.quickTurnaroundOverride,
    );
  }

  /// Rebuilds the stitched prior trajectory from the persisted current plans
  /// (blocks + checkpoints across segments, stitched in time order).
  Future<eng.PlanResult> _priorPlan(List<CircadianPlan> plans) async {
    final blocks = <eng.ActionBlock>[];
    final checkpoints = <eng.StateCheckpoint>[];
    for (final plan in plans) {
      for (final row in await planRepository.getPlanBlocks(plan.id)) {
        blocks.add(_engineBlock(row));
      }
      for (final row in await planRepository.getPlanCheckpoints(plan.id)) {
        checkpoints.add(_engineCheckpoint(row));
      }
    }
    blocks.sort(_compareEngineBlocks);
    checkpoints.sort((a, b) => a.timestampUtcMs.compareTo(b.timestampUtcMs));
    return eng.PlanResult(
      blocks: blocks,
      checkpoints: checkpoints,
      strategy: _strategyFor(plans.first.strategy),
    );
  }

  int _compareEngineBlocks(eng.ActionBlock a, eng.ActionBlock b) {
    final byStart = a.startUtcMs.compareTo(b.startUtcMs);
    if (byStart != 0) {
      return byStart;
    }
    return a.priority.compareTo(b.priority);
  }

  eng.ActionBlock _engineBlock(ActionBlock row) {
    return eng.ActionBlock(
      startUtcMs: row.startUtcMs,
      endUtcMs: row.endUtcMs,
      type: _actionTypeFor(row.actionType),
      contextEnv: _contextFor(row.contextEnv),
      guidanceCode: row.guidanceCode,
      priority: row.priority,
      targetLuxMin: row.targetLuxMin,
      targetLuxMax: row.targetLuxMax,
      doseMgMin: row.doseMgMin,
      doseMgMax: row.doseMgMax,
    );
  }

  eng.StateCheckpoint _engineCheckpoint(CircadianStateCheckpoint row) {
    return eng.StateCheckpoint(
      timestampUtcMs: row.timestampUtcMs,
      state: eng.EngineState(
        x: row.oscX,
        xc: row.oscXc,
        n: row.photoreceptorN,
        s: row.sleepPressureS,
        caffeineMgL: row.caffeinePlasmaC,
      ),
      predictedCbtminMs: row.predictedCbtminMs,
    );
  }

  Future<GeneratePlanOutcome> _persist({
    required Trip trip,
    required UserProfile profile,
    required PlanSettings settings,
    required List<FlightLeg> legs,
    required eng.SegmentedPlanResult segmented,
  }) async {
    final now = nowUtcMs();
    final snapshot = _snapshotJson(
      profile: profile,
      settings: settings,
      tzdataVersion: legs.first.tzdataVersion,
      generatedAtMs: now,
    );
    final strategy = segmented.quickTurnaroundEvaluation?.strategy ?? segmented.strategy;
    final locked = trip.status == 'ACTIVE';
    final ranges = _segmentRanges(segmented);
    final checkpointsBySegment = _checkpointsBySegment(segmented, ranges);
    // One atomic generation save (fix round 1): demotes same-segment
    // successors AND stale-segment currents absent from this generation,
    // and rolls back entirely if any segment fails to persist.
    final saves = [
      for (var i = 0; i < segmented.segments.length; i++)
        PlanSave(
          PlanUpsert(
            tripId: trip.id,
            segmentType: segmented.segments[i].segment.type.dbValue,
            strategy: strategy.dbValue,
            engineVersion: planEngineVersion,
            settingsLocked: locked,
            profileSnapshotJson: snapshot,
            horizonStartUtcMs: ranges[i].startMs,
            horizonEndUtcMs: ranges[i].endMs,
          ),
          blocks: [for (final block in segmented.segments[i].plan.blocks) _blockUpsert(block)],
          checkpoints: checkpointsBySegment[i],
        ),
    ];
    final plans = await planRepository.saveGeneration(trip.id, saves);
    return GeneratePlanOutcome(plans: plans, segmented: segmented);
  }

  /// Primary-block time range per engine segment slice, in segment order.
  List<({int startMs, int endMs})> _segmentRanges(eng.SegmentedPlanResult segmented) {
    return [for (final slice in segmented.segments) (startMs: slice.startMs, endMs: slice.endMs)];
  }

  /// Assigns every stitched checkpoint to the first segment whose range end
  /// covers its timestamp (timestamps before the first range land in segment
  /// 0; after the last range in the final segment). Every checkpoint is
  /// assigned exactly once — none is dropped silently.
  List<List<CheckpointUpsert>> _checkpointsBySegment(
    eng.SegmentedPlanResult segmented,
    List<({int startMs, int endMs})> ranges,
  ) {
    final bySegment = [for (var i = 0; i < ranges.length; i++) <CheckpointUpsert>[]];
    for (final checkpoint in segmented.checkpoints) {
      bySegment[_segmentIndexFor(checkpoint.timestampUtcMs, ranges)].add(
        CheckpointUpsert(
          timestampUtcMs: checkpoint.timestampUtcMs,
          oscX: checkpoint.state.x,
          oscXc: checkpoint.state.xc,
          photoreceptorN: checkpoint.state.n,
          sleepPressureS: checkpoint.state.s,
          caffeinePlasmaC: checkpoint.state.caffeineMgL,
          predictedCbtminMs: checkpoint.predictedCbtminMs,
        ),
      );
    }
    return bySegment;
  }

  int _segmentIndexFor(int timestampMs, List<({int startMs, int endMs})> ranges) {
    for (var i = 0; i < ranges.length; i++) {
      if (timestampMs <= ranges[i].endMs) {
        return i;
      }
    }
    return ranges.length - 1;
  }

  BlockUpsert _blockUpsert(eng.ActionBlock block) {
    return BlockUpsert(
      startUtcMs: block.startUtcMs,
      endUtcMs: block.endUtcMs,
      actionType: block.type.dbValue,
      contextEnv: block.contextEnv.dbValue,
      guidanceCode: block.guidanceCode,
      priority: block.priority,
      targetLuxMin: block.targetLuxMin,
      targetLuxMax: block.targetLuxMax,
      doseMgMin: block.doseMgMin,
      doseMgMax: block.doseMgMax,
    );
  }

  /// The immutable per-generation snapshot (FR-02): profile fields, the
  /// toggles actually used, engine/tzdata stamps and generation instant.
  String _snapshotJson({
    required UserProfile profile,
    required PlanSettings settings,
    required String tzdataVersion,
    required int generatedAtMs,
  }) {
    return jsonEncode({
      'profile': {
        'sleep_start_min': profile.sleepStartMin,
        'sleep_end_min': profile.sleepEndMin,
        'chronotype': profile.chronotype,
        'age_years': profile.ageYears,
        'sex': profile.sex,
        'caffeine_metabolism': profile.caffeineMetabolism,
      },
      'toggles': {
        'use_melatonin': settings.useMelatonin,
        'use_caffeine': settings.useCaffeine,
        'use_pre_travel': settings.usePreTravel,
        'use_naps': settings.useNaps,
      },
      'pre_travel_days': settings.preTravelDays,
      'quick_turnaround_override': settings.quickTurnaroundOverride.dbValue,
      'engine_version': planEngineVersion,
      'tzdata_version': tzdataVersion,
      'generated_at_utc_ms': generatedAtMs,
    });
  }

  /// Documented minimal status rule: generation never moves a trip except
  /// DRAFT → UPCOMING on its first generated plan (see class docs).
  Future<void> _promoteDraft(Trip trip) async {
    if (trip.status != 'DRAFT') {
      return;
    }
    await tripRepository.updateTrip(
      trip.id,
      TripUpsert(
        profileId: trip.profileId,
        title: trip.title,
        status: 'UPCOMING',
        homeIanaTz: trip.homeIanaTz,
      ),
    );
  }

  static eng.Chronotype _chronotypeFor(String dbValue) {
    return eng.Chronotype.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.Sex _sexFor(String dbValue) {
    return eng.Sex.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.CaffeineMetabolism _caffeineFor(String dbValue) {
    return eng.CaffeineMetabolism.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.Strategy _strategyFor(String dbValue) {
    return eng.Strategy.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.ActionType _actionTypeFor(String dbValue) =>
      eng.ActionType.values.firstWhere((value) => value.dbValue == dbValue);

  static eng.ContextEnv _contextFor(String dbValue) =>
      eng.ContextEnv.values.firstWhere((value) => value.dbValue == dbValue);
}
