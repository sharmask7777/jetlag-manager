import 'dart:math' as math;

import 'package:circadian_engine/src/beam_search_solver.dart';
import 'package:circadian_engine/src/clinical_gates.dart';
import 'package:circadian_engine/src/context_mask.dart';
import 'package:circadian_engine/src/jfk_oscillator.dart';
import 'package:circadian_engine/src/melatonin_pk.dart';
import 'package:circadian_engine/src/models.dart';
import 'package:circadian_engine/src/phase_estimator.dart';
import 'package:circadian_engine/src/post_pass.dart';
import 'package:circadian_engine/src/sleep_caffeine.dart';
import 'package:circadian_engine/src/sleep_policy.dart';
import 'package:circadian_engine/src/solar_ephemeris.dart';
import 'package:circadian_engine/src/trip_segments.dart';

const int _slotMs = controlSlotMs; // 900,000 ms (15 min)
const int _hourMs = 3600000;
const int _dayMs = 86400000;
const double _subStepH = 0.05; // 3 min RK4
const int _subStepsPerSlot = 5;
const double _sigmaDiffusionH2PerDay = 0.15;
const double _rSafe = 0.75;
const double _rMinAbort = 0.45;
const int _hysteresisMinSlots = 4; // 1 hour
const _melatonin = MelatoninPk();

/// 4-stage hierarchical adjoint-guided circadian solver (Module 5).
class HierarchicalCircadianSolver {
  const new();

  /// Solves [input] using Stages 0-3 and validates hard invariants before returning.
  PlanResult solve(SolverInput input, {SolverTargetMode? overrideMode, bool? complianceConfirmed}) {
    final outcome = trySolve(
      input,
      overrideMode: overrideMode,
      complianceConfirmed: complianceConfirmed,
    );
    if (outcome.plan != null) {
      return outcome.plan!;
    }
    throw PriorPlanMismatchError(outcome.mismatchReason ?? 'no branch compatible with prior plan');
  }

  /// Attempts to solve [input], returning a typed mismatch reason without
  /// throwing [PriorPlanMismatchError] if replanning constraints diverge.
  ({String? mismatchReason, PlanResult? plan}) trySolve(
    SolverInput input, {
    SolverTargetMode? overrideMode,
    bool? complianceConfirmed,
  }) {
    final confirmed = complianceConfirmed ?? input.complianceConfirmed;
    final mode = overrideMode ?? input.targetMode;
    final gates = evaluateClinicalGates(input.profile);
    final init = baselineInitialState(
      profile: input.profile,
      homeOffsetMin: input.legs.first.depTzOffsetMin,
      horizonStartMs: effectiveHorizonStartMs(input),
    );
    final baseline = init.baseline;
    final horizonStartMs = effectiveHorizonStartMs(input);
    final slotCount = (effectiveHorizonEndMs(input) - horizonStartMs) ~/ _slotMs;
    final turnaround = describeTurnaround(input.legs);
    final slots = _compileStage0(input, gates, horizonStartMs, slotCount, mode, turnaround);
    final frozenOut = _extractFrozen(input, slots, horizonStartMs);
    if (frozenOut.data == null) {
      return (mismatchReason: frozenOut.mismatchReason, plan: null);
    }
    final frozen = frozenOut.data!;

    final branches = _candidateBranches(input, mode, baseline, turnaround);
    _SolvedBranch? best;
    String? lastMismatchReason;
    for (final branchDelta in branches) {
      final outcome = _solveBranch(
        input: input,
        gates: gates,
        baseline: baseline,
        slots: slots,
        frozen: frozen,
        initState: init.state,
        targetDeltaPhi: branchDelta,
        mode: mode,
        turnaround: turnaround,
        complianceConfirmed: confirmed,
      );
      if (outcome.branch != null) {
        final candidate = outcome.branch!;
        if (best == null || candidate.objective < best.objective) {
          best = candidate;
        }
      } else {
        lastMismatchReason = outcome.mismatchReason;
      }
    }
    if (best == null) {
      return (mismatchReason: lastMismatchReason, plan: null);
    }
    final plan = best.plan;
    validatePlanResult(plan, input);
    return (mismatchReason: null, plan: plan);
  }

  List<double> _candidateBranches(
    SolverInput input,
    SolverTargetMode mode,
    BaselinePhaseEstimate baseline,
    TurnaroundShape? turnaround,
  ) {
    if (mode == SolverTargetMode.homeAnchor) {
      return const [0];
    }
    if (mode == SolverTargetMode.shiftExcursion && turnaround != null) {
      return [turnaround.destinationDeltaPhi];
    }
    final homeOff = input.legs.first.depTzOffsetMin;
    final destOff = input.legs.last.arrTzOffsetMin;
    final shortest = shortestShiftDeltaPhi(homeOff, destOff);
    final absH = shortest.abs() * 12.0 / math.pi;
    final isEvening =
        baseline.tauCH > 24.22 ||
        input.profile.chronotype == Chronotype.moderateEvening ||
        input.profile.chronotype == Chronotype.extremeEvening;
    final thresholdH = isEvening ? 8.0 : 9.0;
    if (shortest < 0 && absH >= thresholdH && absH <= 12.0) {
      return [shortest, shortest + 2.0 * math.pi];
    }
    return [shortest];
  }

  List<_Stage0Slot> _compileStage0(
    SolverInput input,
    ClinicalGateResult gates,
    int horizonStartMs,
    int slotCount,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final slots = <_Stage0Slot>[];
    for (var i = 0; i < slotCount; i++) {
      final startMs = horizonStartMs + i * _slotMs;
      final (lat, lon) = groundCoordsAt(input, startMs);
      final env = ContextMask.forSlot(
        slotUtc: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
        legs: input.legs,
        lat: lat,
        lon: lon,
      );
      final elev = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: startMs);
      final anchorWake = _isAnchorWake(mode, turnaround, startMs);
      final feas = ContextMask.compileSlot(
        env: env,
        elevationDeg: elev,
        inSleepOpportunity: true,
        anchorBusinessWake: anchorWake,
        clinicalMelatoninAllowed: gates.effectiveUseMelatonin,
        clinicalPhoticAllowed: gates.photicEntrainmentEnabled,
      );
      slots.add(_Stage0Slot(startMs: startMs, feas: feas, elevDeg: elev, anchorWake: anchorWake));
    }
    return slots;
  }

  ({String? mismatchReason, _FrozenData? data}) _extractFrozen(
    SolverInput input,
    List<_Stage0Slot> slots,
    int horizonStartMs,
  ) {
    if (!input.replanFromNow || input.priorPlan == null) {
      return (mismatchReason: null, data: _FrozenData.empty(horizonStartMs));
    }
    final priorPrimaries = input.priorPlan!.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
    var boundaryMs = _findBoundary(slots, input.nowUtcMs, horizonStartMs);
    for (final b in priorPrimaries) {
      if (b.startUtcMs < boundaryMs && b.endUtcMs > boundaryMs) {
        boundaryMs = b.endUtcMs;
        break;
      }
    }
    final count = (boundaryMs - horizonStartMs) ~/ _slotMs;
    if (count <= 0) {
      return (mismatchReason: null, data: _FrozenData.empty(horizonStartMs));
    }
    if (count > slots.length) {
      return (mismatchReason: 'prior plan freeze boundary extends past horizon end', data: null);
    }
    final replay = _replayFrozenActions(slots, priorPrimaries, count);
    if (replay.actions == null) {
      return (mismatchReason: replay.mismatchReason, data: null);
    }
    final overlayErr = _verifyFrozenPointOverlays(input, horizonStartMs, boundaryMs);
    if (overlayErr != null) {
      return (mismatchReason: overlayErr, data: null);
    }
    final doses = [
      for (var i = 0; i < count; i++) _priorDoseAt(input.priorPlan!, slots[i].startMs),
    ];
    return (
      mismatchReason: null,
      data: _FrozenData(
        count: count,
        boundaryMs: boundaryMs,
        actions: replay.actions!,
        doses: doses,
      ),
    );
  }

  String? _verifyFrozenPointOverlays(SolverInput input, int horizonStartMs, int boundaryMs) {
    for (final b in input.priorPlan!.blocks.where((x) => x.priority == 2 && x.isPointInTime)) {
      if (b.startUtcMs < horizonStartMs || b.startUtcMs >= boundaryMs) {
        continue;
      }
      final (lat, lon) = groundCoordsAt(input, b.startUtcMs);
      final env = ContextMask.forSlot(
        slotUtc: DateTime.fromMillisecondsSinceEpoch(b.startUtcMs, isUtc: true),
        legs: input.legs,
        lat: lat,
        lon: lon,
      );
      if (b.contextEnv != env) {
        return 'prior overlay ${b.type.dbValue} at ${b.startUtcMs} context mismatches ${env.dbValue}';
      }
    }
    return null;
  }

  int _findBoundary(List<_Stage0Slot> slots, int nowUtcMs, int horizonStartMs) {
    for (final s in slots) {
      if (s.startMs >= nowUtcMs) {
        return s.startMs;
      }
    }
    return horizonStartMs + slots.length * _slotMs;
  }

  ({String? mismatchReason, List<ActionType>? actions}) _replayFrozenActions(
    List<_Stage0Slot> slots,
    List<ActionBlock> primaries,
    int count,
  ) {
    final actions = <ActionType>[];
    var p = 0;
    for (var i = 0; i < count; i++) {
      final start = slots[i].startMs;
      while (p < primaries.length && primaries[p].endUtcMs <= start) {
        p++;
      }
      if (p >= primaries.length || primaries[p].startUtcMs > start) {
        return (mismatchReason: 'prior plan gap or missing coverage at $start', actions: null);
      }
      if (primaries[p].contextEnv != slots[i].feas.env) {
        return (mismatchReason: 'prior plan context mismatch at $start', actions: null);
      }
      actions.add(primaries[p].type);
    }
    return (mismatchReason: null, actions: actions);
  }

  double _priorDoseAt(PlanResult prior, int slotStartMs) {
    for (final b in prior.blocks) {
      if (b.type == ActionType.melatonin && b.startUtcMs == slotStartMs) {
        return b.doseMgMax ?? b.doseMgMin ?? 0;
      }
    }
    return 0;
  }

  ({String? mismatchReason, _SolvedBranch? branch}) _solveBranch({
    required SolverInput input,
    required ClinicalGateResult gates,
    required BaselinePhaseEstimate baseline,
    required List<_Stage0Slot> slots,
    required _FrozenData frozen,
    required EngineState initState,
    required double targetDeltaPhi,
    required SolverTargetMode mode,
    required TurnaroundShape? turnaround,
    required bool complianceConfirmed,
  }) {
    final osc = CircadianOscillator(tauXh: baseline.tauCH);
    final budget = sleepBudgetForWindow(
      sleepStartMin: input.profile.sleepStartMin,
      sleepEndMin: input.profile.sleepEndMin,
    );
    final mismatch = _verifyFrozenSleepPolicy(
      input,
      slots,
      frozen,
      budget,
      targetDeltaPhi,
      mode,
      turnaround,
    );
    if (mismatch != null) {
      return (mismatchReason: mismatch, branch: null);
    }
    final sigma0 = complianceConfirmed ? baseline.sigmaPhi0H : baseline.sigmaPhi0H + 0.5;
    final targetAngles = _buildTargetAngles(
      input,
      slots,
      initState.phaseRad,
      targetDeltaPhi,
      mode,
      turnaround,
    );

    // Stage 1 + Stage 3 coordinate sweep on sleep duration trim (0, 2, 4 slots from target)
    final seedDoses = [
      for (var i = 0; i < slots.length; i++)
        if (i < frozen.count) frozen.doses[i] else 0.0,
    ];
    List<ActionType>? bestActions;
    List<double>? bestDoses;
    List<EngineState>? bestStates;
    var bestObj = double.infinity;

    for (final trimSlots in const [0, 2, 4]) {
      final actions = _stage1MacroSleep(
        input,
        slots,
        frozen,
        budget,
        targetDeltaPhi,
        mode,
        turnaround,
        trimSlots,
      );
      final fwd1 = _forwardSimulate(
        osc,
        gates,
        baseline,
        slots,
        actions,
        seedDoses,
        initState,
        sigma0,
      );
      var protected = _applyAdjointLightPolicy(
        gates,
        slots,
        frozen,
        actions,
        fwd1.states,
        initState,
        targetAngles,
        sigma0,
      );
      final fwd2 = _forwardSimulate(
        osc,
        gates,
        baseline,
        slots,
        actions,
        seedDoses,
        initState,
        sigma0,
      );
      protected = _applyAdjointLightPolicy(
        gates,
        slots,
        frozen,
        actions,
        fwd2.states,
        initState,
        targetAngles,
        sigma0,
      );
      _enforceHysteresis(actions, slots, frozen, protected, _hysteresisMinSlots);
      var smoothed = _smoothProtectedPipeline(
        actions,
        slots,
        frozen,
        budget,
        input,
        targetDeltaPhi,
        mode,
        turnaround,
        protected,
      );
      final fwdPreMel = _forwardSimulate(
        osc,
        gates,
        baseline,
        slots,
        smoothed,
        seedDoses,
        initState,
        sigma0,
      );
      final doses = _computeMelatoninDoses(
        gates,
        slots,
        frozen,
        smoothed,
        fwdPreMel.states,
        targetAngles,
      );
      var fwdFinal = _forwardSimulate(
        osc,
        gates,
        baseline,
        slots,
        smoothed,
        doses,
        initState,
        sigma0,
      );
      if (_enforcePostDoseGuards(
        gates,
        slots,
        frozen,
        smoothed,
        fwdFinal.states,
        initState,
        sigma0,
        protected,
      )) {
        smoothed = _smoothProtectedPipeline(
          smoothed,
          slots,
          frozen,
          budget,
          input,
          targetDeltaPhi,
          mode,
          turnaround,
          protected,
        );
        fwdFinal = _forwardSimulate(
          osc,
          gates,
          baseline,
          slots,
          smoothed,
          doses,
          initState,
          sigma0,
        );
      }
      final obj = _cartesianObjective(fwdFinal.states, targetAngles);
      if (obj < bestObj) {
        bestObj = obj;
        bestActions = smoothed;
        bestDoses = doses;
        bestStates = fwdFinal.states;
      }
    }

    final finalActions = _maybeInsertNaps(input, slots, frozen, bestActions!, bestStates!, budget);
    final melErr = _frozenMelatoninSleepMismatch(slots, frozen, finalActions);
    if (melErr != null) {
      return (mismatchReason: melErr, branch: null);
    }
    final blocks = _assembleBlocks(
      input,
      gates,
      slots,
      frozen,
      finalActions,
      bestDoses!,
      bestStates,
      targetAngles,
      targetDeltaPhi,
      mode,
      turnaround,
    );
    final checkpoints = _buildCheckpoints(slots, bestStates);
    final strategy = mode == SolverTargetMode.homeAnchor
        ? Strategy.quickTurnaroundAnchor
        : shiftStrategyForDeltaPhi(targetDeltaPhi);

    return (
      mismatchReason: null,
      branch: _SolvedBranch(
        objective: bestObj,
        plan: PlanResult(
          blocks: blocks,
          checkpoints: checkpoints,
          strategy: strategy,
          solvedDeltaPhiRad: targetDeltaPhi,
          clinicalWarnings: gates.warnings,
        ),
      ),
    );
  }

  List<ActionType> _smoothProtectedPipeline(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    SolverInput input,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    List<bool> protected,
  ) {
    final protectedSet = <int>{
      for (var i = 0; i < protected.length; i++)
        if (protected[i]) i,
    };
    final smoothed = _smoothWithPostPass(
      actions,
      slots,
      frozen,
      budget,
      input,
      targetDeltaPhi,
      mode,
      turnaround,
      protectedSet,
    );
    _growShortProtectedAvoidLight(smoothed, frozen.count, protected, _hysteresisMinSlots);
    final postGrowProtected = <int>{
      for (var i = 0; i < protected.length; i++)
        if (protected[i]) i,
    };
    return _smoothWithPostPass(
      smoothed,
      slots,
      frozen,
      budget,
      input,
      targetDeltaPhi,
      mode,
      turnaround,
      postGrowProtected,
    );
  }

  String? _frozenMelatoninSleepMismatch(
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
  ) {
    if (frozen.count == 0) {
      return null;
    }
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in slots) s.startMs],
    );
    for (var i = 0; i < frozen.count; i++) {
      if (frozen.doses[i] <= 0.5) {
        continue;
      }
      final nextCore = _nextCoreMs(cores, slots[i].startMs);
      if (nextCore != null && nextCore - slots[i].startMs > 2 * _hourMs) {
        return 'frozen high-dose melatonin at ${slots[i].startMs} >2h before core SLEEP';
      }
    }
    return null;
  }

  String? _verifyFrozenSleepPolicy(
    SolverInput input,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final tracker = _RollingSleepTracker();
    for (var i = 0; i < frozen.count; i++) {
      final act = frozen.actions[i];
      final slotErr = _frozenSlotViolation(
        act,
        input,
        slots[i],
        budget,
        targetDeltaPhi,
        mode,
        turnaround,
      );
      if (slotErr != null) {
        return slotErr;
      }
      tracker.record(act);
      if (tracker.exceeds(budget)) {
        return 'frozen sleep exceeds sleep budget caps';
      }
    }
    return null;
  }

  String? _frozenSlotViolation(
    ActionType act,
    SolverInput input,
    _Stage0Slot slot,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    if (act == ActionType.sleep &&
        !_frozenSleepSlotOk(input, slot, budget, targetDeltaPhi, mode, turnaround)) {
      return 'frozen SLEEP violates sleep policy at ${slot.startMs}';
    }
    if (act == ActionType.nap && (ContextMask.sleepForbidden(slot.feas.env) || slot.anchorWake)) {
      return 'frozen NAP violates sleep policy at ${slot.startMs}';
    }
    return null;
  }

  bool _frozenSleepSlotOk(
    SolverInput input,
    _Stage0Slot slot,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    if (ContextMask.sleepForbidden(slot.feas.env) || slot.anchorWake) {
      return false;
    }
    if (slot.feas.env == ContextEnv.inFlight) {
      return true;
    }
    final deltaH =
        _targetDeltaAtMs(input, slot.startMs, targetDeltaPhi, mode, turnaround) * 12.0 / math.pi;
    return _slotInOpportunity(input, slot.startMs, budget, deltaH);
  }

  List<ActionType> _stage1MacroSleep(
    SolverInput input,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    int trimSlots,
  ) {
    final actions = List<ActionType>.filled(slots.length, ActionType.neutral)
      ..setRange(0, frozen.count, frozen.actions);
    final tracker = _RollingSleepTracker();
    for (var i = 0; i < frozen.count; i++) {
      tracker.record(frozen.actions[i]);
    }
    final maxRun = math.max(12, budget.targetSleepMin ~/ 15 - trimSlots);
    var skipRestOfOpp = false;
    for (var i = frozen.count; i < slots.length; i++) {
      final wantSleep = _wantStage1Sleep(input, slots[i], budget, targetDeltaPhi, mode, turnaround);
      if (!wantSleep) {
        skipRestOfOpp = false;
      }
      final take =
          wantSleep &&
          !skipRestOfOpp &&
          tracker.canTakeSleep(maxRun, budget.maxRolling24hSleepSlots);
      if (wantSleep && !take && tracker.run > 0) {
        skipRestOfOpp = true;
      }
      final act = take ? ActionType.sleep : ActionType.neutral;
      actions[i] = act;
      tracker.record(act);
    }
    return actions;
  }

  bool _wantStage1Sleep(
    SolverInput input,
    _Stage0Slot slot,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final deltaH =
        _targetDeltaAtMs(input, slot.startMs, targetDeltaPhi, mode, turnaround) * 12.0 / math.pi;
    final inOpp = _slotInOpportunity(input, slot.startMs, budget, deltaH);
    return inOpp && !ContextMask.sleepForbidden(slot.feas.env) && !slot.anchorWake;
  }

  bool _slotInOpportunity(SolverInput input, int startMs, SleepBudget budget, double deltaH) {
    return isInSleepOpportunity(
      slotMidMs: startMs + _slotMs ~/ 2,
      homeOffsetMin: input.legs.first.depTzOffsetMin,
      sleepStartMin: input.profile.sleepStartMin,
      targetSleepMin: budget.targetSleepMin,
      targetDeltaH: deltaH,
    );
  }

  List<ActionType> _smoothWithPostPass(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    SolverInput input,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    Set<int> protectedSlots,
  ) {
    final contexts = [for (final s in slots) s.feas.env];
    final sleepBlocked = <int>{
      for (var i = 0; i < slots.length; i++)
        if (slots[i].anchorWake) i,
    };
    final inOppList = <bool>[];
    final sleepAllowed = <bool>[];
    for (final s in slots) {
      final deltaH =
          _targetDeltaAtMs(input, s.startMs, targetDeltaPhi, mode, turnaround) * 12.0 / math.pi;
      final inOpp = _slotInOpportunity(input, s.startMs, budget, deltaH);
      inOppList.add(inOpp);
      sleepAllowed.add(
        !ContextMask.sleepForbidden(s.feas.env) &&
            !s.anchorWake &&
            (inOpp || s.feas.env == ContextEnv.inFlight),
      );
    }
    return PostPass.smoothPrimary(
      actions: actions,
      contexts: contexts,
      sleepAllowed: sleepAllowed,
      inSleepOpportunity: inOppList,
      sleepBudget: budget,
      lockedPrefixSlots: frozen.count,
      sleepBlockedSlots: sleepBlocked,
      protectedSlots: protectedSlots,
    );
  }

  List<ActionType> _maybeInsertNaps(
    SolverInput input,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    SleepBudget budget,
  ) {
    if (!input.profile.useNaps) {
      return actions;
    }
    final contexts = [for (final s in slots) s.feas.env];
    final sAtStart = [for (final st in states) st.s];
    final sleepBlocked = <int>{
      for (var i = 0; i < slots.length; i++)
        if (slots[i].anchorWake) i,
    };
    return PostPass.insertNaps(
      actions: actions,
      contexts: contexts,
      slotStartsMs: [for (final s in slots) s.startMs],
      sleepPressureAtSlotStart: sAtStart,
      sleepAllowed: List.filled(slots.length, false),
      inSleepOpportunity: List.filled(slots.length, false),
      sleepBudget: budget,
      lockedPrefixSlots: frozen.count,
      sleepBlockedSlots: sleepBlocked,
    );
  }

  ({List<EngineState> states}) _forwardSimulate(
    CircadianOscillator osc,
    ClinicalGateResult gates,
    BaselinePhaseEstimate baseline,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<double> doses,
    EngineState initState,
    double sigma0,
  ) {
    final states = <EngineState>[];
    var cur = initState;
    var wasLongSleep = false;
    var sleepRun = 0;
    for (var i = 0; i < slots.length; i++) {
      final act = actions[i];
      final asleep = act == ActionType.sleep || act == ActionType.nap;
      sleepRun = asleep ? sleepRun + 1 : 0;
      final justWokeLong = !asleep && wasLongSleep;
      final effLux = _effectiveLuxFor(act, slots[i], gates, baseline, asleep);
      cur = _advanceSlotPhysics(osc, cur, effLux, doses[i], asleep, justWokeLong);
      final daysElapsed = (slots[i].startMs - slots.first.startMs) / _dayMs;
      cur = cur.copyWith(
        phaseSigmaH: math.sqrt(sigma0 * sigma0 + _sigmaDiffusionH2PerDay * daysElapsed),
      );
      wasLongSleep = sleepRun >= 2;
      states.add(cur);
    }
    return (states: states);
  }

  EngineState _advanceSlotPhysics(
    CircadianOscillator osc,
    EngineState start,
    double effLux,
    double doseMg,
    bool asleep,
    bool justWokeLong,
  ) {
    var cur = start;
    for (var s = 0; s < _subStepsPerSlot; s++) {
      final drive = CircadianOscillator.lightDrive(cur, effLux);
      final withMel = _melatonin.step(
        cur,
        dtH: _subStepH,
        lightDrive: drive,
        oralDoseMg: s == 0 ? doseMg : 0,
      );
      cur = osc.step(
        withMel,
        effLux,
        _subStepH,
        _melatonin.effect(withMel.melatoninH2),
        asleep: asleep,
      );
      cur = cur.copyWith(
        s: SleepCaffeine.advanceSModulated(cur.s, asleep, _subStepH, oscX: cur.x),
        sleepInertiaW: SleepCaffeine.advanceSleepInertia(
          cur.sleepInertiaW,
          asleep: asleep,
          justWokeFromLongSleep: justWokeLong && s == 0,
          dtH: _subStepH,
        ),
      );
    }
    return cur;
  }

  double _effectiveLuxFor(
    ActionType act,
    _Stage0Slot slot,
    ClinicalGateResult gates,
    BaselinePhaseEstimate baseline,
    bool asleep,
  ) {
    if (!gates.photicEntrainmentEnabled) {
      return 0;
    }
    return CircadianOscillator.effectiveMelanopicLux(
      ambientLux: _ambientLuxFor(act, slot, gates),
      asleep: asleep,
      hasBlackoutMask: asleep,
      etaAge: baseline.etaAge,
      etaLens: act == ActionType.avoidLight ? 0.12 : 1.0,
      kappaSpec: slot.feas.kappaSpec,
    );
  }

  bool _slotInDeadbandOrAbort(
    EngineState startSt,
    EngineState endSt,
    double daysElapsed,
    double sigma0,
  ) {
    final sigma = math.sqrt(sigma0 * sigma0 + _sigmaDiffusionH2PerDay * daysElapsed);
    final deadbandH = math.max(1.5, 1.96 * sigma);
    return _circDistH(startSt.phaseRad, math.pi) < deadbandH ||
        _circDistH(endSt.phaseRad, math.pi) < deadbandH ||
        startSt.r < _rMinAbort ||
        endSt.r < _rMinAbort;
  }

  bool _inAdvanceZone(EngineState st) {
    final hUntilCbt = ((st.phaseRad - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
    return hUntilCbt >= 18.0;
  }

  bool _enforcePostDoseGuards(
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    EngineState initState,
    double sigma0,
    List<bool> protected,
  ) {
    if (!gates.photicEntrainmentEnabled) {
      return false;
    }
    var changed = false;
    for (var i = frozen.count; i < slots.length; i++) {
      if (actions[i] != ActionType.seekLight) {
        continue;
      }
      final startSt = i == 0 ? initState : states[i - 1];
      final endSt = states[i];
      final daysElapsed = (slots[i].startMs - slots.first.startMs) / _dayMs;
      final badDeadband = _slotInDeadbandOrAbort(startSt, endSt, daysElapsed, sigma0);
      final badBipolar =
          !gates.allowPhaseAdvanceLight && (_inAdvanceZone(startSt) || _inAdvanceZone(endSt));
      if (badDeadband || badBipolar) {
        actions[i] = ActionType.avoidLight;
        protected[i] = true;
        changed = true;
      }
    }
    return changed;
  }

  List<bool> _applyAdjointLightPolicy(
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    EngineState initState,
    List<double> targetAngles,
    double sigma0,
  ) {
    final protected = List<bool>.filled(slots.length, false);
    if (!gates.photicEntrainmentEnabled) {
      return protected;
    }
    var lamX = 0.0;
    var lamXc = 0.0;
    for (var i = slots.length - 1; i >= frozen.count; i--) {
      final st = states[i];
      lamX = 0.85 * lamX + 0.5 * (st.x - math.cos(targetAngles[i]));
      lamXc = 0.85 * lamXc + 0.5 * (st.xc - math.sin(targetAngles[i]));
      if (actions[i] == ActionType.sleep || actions[i] == ActionType.nap) {
        continue;
      }
      final startSt = i == 0 ? initState : states[i - 1];
      final daysElapsed = (slots[i].startMs - slots.first.startMs) / _dayMs;
      _applyAdjointLightSlot(
        i,
        st,
        startSt,
        daysElapsed,
        lamX,
        lamXc,
        gates,
        slots,
        actions,
        protected,
        targetAngles,
        sigma0,
      );
    }
    return protected;
  }

  void _applyAdjointLightSlot(
    int i,
    EngineState st,
    EngineState startSt,
    double daysElapsed,
    double lamX,
    double lamXc,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<bool> protected,
    List<double> targetAngles,
    double sigma0,
  ) {
    if (_slotInDeadbandOrAbort(startSt, st, daysElapsed, sigma0)) {
      actions[i] = ActionType.avoidLight;
      protected[i] = true;
      return;
    }
    final inAdvance = _inAdvanceZone(startSt) || _inAdvanceZone(st);
    if (!gates.allowPhaseAdvanceLight && inAdvance) {
      protected[i] = true;
    }
    if (_circDistH(st.phaseRad, targetAngles[i]) < 0.75) {
      actions[i] = ActionType.neutral;
      return;
    }
    final sens = (1.0 - st.n) * (1.0 - 0.4 * st.x) * (1.0 - 0.4 * st.xc);
    final switching = sens * (lamX + lamXc * (0.33 * st.xc - 0.55 * st.x));
    actions[i] = _chooseLightAction(
      switching,
      slots[i].feas,
      gates.allowPhaseAdvanceLight || !inAdvance,
    );
  }

  ActionType _chooseLightAction(double switching, SlotFeasibility feas, bool allowSeek) {
    if (switching < -0.05 && feas.canBrightLight && allowSeek) {
      return ActionType.seekLight;
    }
    if (switching > 0.05) {
      return ActionType.avoidLight;
    }
    return ActionType.neutral;
  }

  void _enforceHysteresis(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<bool> protected,
    int minRun,
  ) {
    _growShortProtectedAvoidLight(actions, frozen.count, protected, minRun);
    var i = frozen.count;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length && actions[j] == actions[i]) {
        j++;
      }
      if (j - i < minRun) {
        _replaceShortRun(actions, i, j, frozen.count, protected);
      }
      i = j;
    }
  }

  void _growShortProtectedAvoidLight(
    List<ActionType> actions,
    int frozenCount,
    List<bool> protected,
    int minRun,
  ) {
    var i = frozenCount;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length && actions[j] == actions[i]) {
        j++;
      }
      if (actions[i] == ActionType.avoidLight && j - i < minRun && _anyProtected(protected, i, j)) {
        i = _expandProtectedRun(actions, frozenCount, protected, minRun, i, j);
      } else {
        i = j;
      }
    }
  }

  int _expandProtectedRun(
    List<ActionType> actions,
    int frozenCount,
    List<bool> protected,
    int minRun,
    int start,
    int end,
  ) {
    var s = start;
    var e = end;
    while (e - s < minRun) {
      if (e < actions.length && _isWakeAction(actions[e])) {
        actions[e] = ActionType.avoidLight;
        protected[e] = true;
        e++;
      } else if (s > frozenCount && _isWakeAction(actions[s - 1])) {
        s--;
        actions[s] = ActionType.avoidLight;
        protected[s] = true;
      } else {
        break;
      }
    }
    return e;
  }

  bool _anyProtected(List<bool> protected, int start, int end) {
    for (var k = start; k < end; k++) {
      if (protected[k]) return true;
    }
    return false;
  }

  bool _isWakeAction(ActionType act) => act != ActionType.sleep && act != ActionType.nap;

  void _replaceShortRun(
    List<ActionType> actions,
    int start,
    int end,
    int frozenCount,
    List<bool> protected,
  ) {
    if (actions[start] == ActionType.sleep || actions[start] == ActionType.nap) {
      return;
    }
    for (var k = start; k < end; k++) {
      if (protected[k]) {
        return;
      }
    }
    final replacement = start > frozenCount ? actions[start - 1] : ActionType.neutral;
    if (replacement == ActionType.sleep || replacement == ActionType.nap) {
      return;
    }
    for (var k = start; k < end; k++) {
      actions[k] = replacement;
    }
  }

  double _cartesianObjective(List<EngineState> states, List<double> targetAngles) {
    var total = 0.0;
    for (var i = 0; i < states.length; i++) {
      final st = states[i];
      final dx = st.x - math.cos(targetAngles[i]);
      final dxc = st.xc - math.sin(targetAngles[i]);
      final ampShort = math.max(0, _rSafe - st.r);
      total += (dx * dx + dxc * dxc) + 100 * ampShort * ampShort;
    }
    return total;
  }

  List<double> _computeMelatoninDoses(
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    List<double> targetAngles,
  ) {
    final doses = List<double>.filled(slots.length, 0);
    for (var i = 0; i < frozen.count; i++) {
      doses[i] = frozen.doses[i];
    }
    if (!gates.effectiveUseMelatonin) {
      return doses;
    }
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in slots) s.startMs],
    );
    int? lastDoseMs;
    for (var i = 0; i < frozen.count; i++) {
      if (doses[i] > 0) {
        lastDoseMs = slots[i].startMs;
      }
    }
    for (var i = frozen.count; i < slots.length; i++) {
      final dose = _melatoninDoseAt(slots[i], states[i], targetAngles[i], cores, lastDoseMs);
      if (dose > 0) {
        doses[i] = dose;
        lastDoseMs = slots[i].startMs;
      }
    }
    return doses;
  }

  double _melatoninDoseAt(
    _Stage0Slot slot,
    EngineState state,
    double targetAngle,
    List<CoreSleepWindow> cores,
    int? lastDoseMs,
  ) {
    if (!slot.feas.canMelatonin) {
      return 0;
    }
    if (lastDoseMs != null && slot.startMs - lastDoseMs < _dayMs) {
      return 0;
    }
    final signedErr = _signedAngleDiff(state.phaseRad, targetAngle);
    if (signedErr.abs() < math.pi / 12.0) {
      return 0;
    }
    final hUntilCbt = ((state.phaseRad - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
    final isAdvance = signedErr > 0;
    final targetH = isAdvance ? 10.5 : 22.5;
    if (_circDistH(hUntilCbt * math.pi / 12.0, targetH * math.pi / 12.0) > 0.25) {
      return 0;
    }
    final nextCore = _nextCoreMs(cores, slot.startMs);
    final nearSleep = nextCore != null && (nextCore - slot.startMs) <= 2 * _hourMs;
    return nearSleep ? 3.0 : 0.5;
  }

  double _signedAngleDiff(double a, double b) {
    var d = (a - b) % (2 * math.pi);
    if (d > math.pi) d -= 2 * math.pi;
    if (d <= -math.pi) d += 2 * math.pi;
    return d;
  }

  int? _nextCoreMs(List<CoreSleepWindow> cores, int fromMs) {
    for (final c in cores) {
      if (c.startMs > fromMs) {
        return c.startMs;
      }
    }
    return null;
  }

  List<ActionBlock> _assembleBlocks(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<double> doses,
    List<EngineState> states,
    List<double> targetAngles,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final blocks = <ActionBlock>[];
    var i = 0;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length &&
          actions[j] == actions[i] &&
          slots[j].feas.env == slots[i].feas.env &&
          j != frozen.count) {
        j++;
      }
      blocks.add(_buildPrimaryBlock(actions[i], i, j, slots, gates));
      i = j;
    }
    if (frozen.count > 0) {
      _addFrozenOverlays(blocks, input, frozen.boundaryMs);
    }
    _addPeakFatigueBlocks(blocks, slots, actions, states, frozen.boundaryMs);
    _addMelatoninBlockList(blocks, slots, doses, actions, states, targetAngles, frozen.boundaryMs);
    _addCaffeineOverlaysAndCutoffs(
      input,
      gates,
      blocks,
      slots,
      actions,
      states,
      targetDeltaPhi,
      mode,
      turnaround,
      frozen.boundaryMs,
    );
    blocks.sort((a, b) {
      final cmp = a.startUtcMs.compareTo(b.startUtcMs);
      return cmp != 0 ? cmp : a.priority.compareTo(b.priority);
    });
    return blocks;
  }

  ActionBlock _buildPrimaryBlock(
    ActionType act,
    int startIdx,
    int endIdx,
    List<_Stage0Slot> slots,
    ClinicalGateResult gates,
  ) {
    final env = slots[startIdx].feas.env;
    var luxMin = 1 << 30;
    var luxMax = 0;
    for (var k = startIdx; k < endIdx; k++) {
      final bounds = ContextMask.luxBounds(env, elevationDeg: slots[k].elevDeg);
      final lo = switch (act) {
        ActionType.seekLight => math.min(250, gates.maxPrescribedLux.round()),
        ActionType.avoidLight => bounds.avoidLightFloorLux.round(),
        ActionType.neutral => bounds.minLux.round(),
        _ => 0,
      };
      final hi = math.max(lo, _ambientLuxFor(act, slots[k], gates).round());
      luxMin = math.min(luxMin, lo);
      luxMax = math.max(luxMax, hi);
    }
    return ActionBlock(
      startUtcMs: slots[startIdx].startMs,
      endUtcMs: slots[endIdx - 1].startMs + _slotMs,
      type: act,
      contextEnv: env,
      guidanceCode: _guidanceCodeFor(act),
      targetLuxMin: luxMin,
      targetLuxMax: luxMax,
      eyewearMode: _eyewearFor(act, env),
    );
  }

  void _addFrozenOverlays(List<ActionBlock> blocks, SolverInput input, int boundaryMs) {
    final horizonStartMs = effectiveHorizonStartMs(input);
    for (final b in input.priorPlan!.blocks.where((x) => x.priority == 2)) {
      if (b.isPointInTime) {
        if (b.startUtcMs >= horizonStartMs && b.startUtcMs < boundaryMs) {
          blocks.add(b);
        }
        continue;
      }
      final startMs = math.max(b.startUtcMs, horizonStartMs);
      final endMs = math.min(b.endUtcMs, boundaryMs);
      if (startMs < endMs) {
        final (lat, lon) = groundCoordsAt(input, startMs);
        final env = ContextMask.forSlot(
          slotUtc: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
          legs: input.legs,
          lat: lat,
          lon: lon,
        );
        blocks.add(
          ActionBlock(
            startUtcMs: startMs,
            endUtcMs: endMs,
            type: b.type,
            contextEnv: env,
            guidanceCode: b.guidanceCode,
            priority: b.priority,
            targetLuxMin: b.targetLuxMin,
            targetLuxMax: b.targetLuxMax,
            doseMgMin: b.doseMgMin,
            doseMgMax: b.doseMgMax,
            eyewearMode: b.eyewearMode,
            melatoninMode: b.melatoninMode,
            napTier: b.napTier,
          ),
        );
      }
    }
  }

  void _addPeakFatigueBlocks(
    List<ActionBlock> blocks,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<EngineState> states,
    int boundaryMs,
  ) {
    var startIdx = -1;
    for (var i = 0; i < states.length; i++) {
      if (slots[i].startMs < boundaryMs) {
        continue;
      }
      final awake = actions[i] != ActionType.sleep && actions[i] != ActionType.nap;
      final baseA = SleepCaffeine.baseAlertness(
        s: states[i].s,
        x: states[i].x,
        xc: states[i].xc,
        sleepInertiaW: states[i].sleepInertiaW,
      );
      final isFatigued = awake && baseA < SleepCaffeine.criticalAlertnessThreshold;
      if (startIdx != -1 && (!isFatigued || slots[i].feas.env != slots[startIdx].feas.env)) {
        _emitPeakFatigue(blocks, slots, startIdx, i - 1);
        startIdx = -1;
      }
      if (isFatigued && startIdx == -1) {
        startIdx = i;
      }
    }
    if (startIdx != -1) {
      _emitPeakFatigue(blocks, slots, startIdx, states.length - 1);
    }
  }

  void _emitPeakFatigue(List<ActionBlock> blocks, List<_Stage0Slot> slots, int sIdx, int eIdx) {
    blocks.add(
      ActionBlock(
        startUtcMs: slots[sIdx].startMs,
        endUtcMs: slots[eIdx].startMs + _slotMs,
        type: ActionType.peakFatigue,
        contextEnv: slots[sIdx].feas.env,
        guidanceCode: 'peak_fatigue',
        priority: 2,
      ),
    );
  }

  void _addMelatoninBlockList(
    List<ActionBlock> blocks,
    List<_Stage0Slot> slots,
    List<double> doses,
    List<ActionType> actions,
    List<EngineState> states,
    List<double> targetAngles,
    int boundaryMs,
  ) {
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in slots) s.startMs],
    );
    for (var i = 0; i < slots.length; i++) {
      if (doses[i] > 0 && slots[i].startMs >= boundaryMs) {
        blocks.add(_buildMelatoninBlock(slots[i], doses[i], cores, states[i], targetAngles[i]));
      }
    }
  }

  ActionBlock _buildMelatoninBlock(
    _Stage0Slot slot,
    double doseMg,
    List<CoreSleepWindow> cores,
    EngineState state,
    double targetAngle,
  ) {
    final nextCore = _nextCoreMs(cores, slot.startMs);
    final nearSleep = nextCore != null && (nextCore - slot.startMs) <= 2 * _hourMs;
    final isAdvance = _signedAngleDiff(state.phaseRad, targetAngle) > 0;
    final mode = isAdvance
        ? (nearSleep ? MelatoninMode.combined : MelatoninMode.chronobiotic)
        : (nearSleep ? MelatoninMode.soporific : MelatoninMode.chronobiotic);
    final effDose = nearSleep ? doseMg : 0.5;
    return ActionBlock(
      startUtcMs: slot.startMs,
      endUtcMs: slot.startMs,
      type: ActionType.melatonin,
      contextEnv: slot.feas.env,
      guidanceCode: melatoninGuidance,
      priority: 2,
      doseMgMin: effDose,
      doseMgMax: effDose,
      melatoninMode: mode,
    );
  }

  void _addCaffeineOverlaysAndCutoffs(
    SolverInput input,
    ClinicalGateResult gates,
    List<ActionBlock> blocks,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<EngineState> states,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    int boundaryMs,
  ) {
    if (!input.profile.useCaffeine) {
      return;
    }
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in slots) s.startMs],
    );
    final cutoffs = _emitCaffeineCutoffs(
      input,
      blocks,
      slots,
      cores,
      boundaryMs,
      targetDeltaPhi,
      mode,
      turnaround,
    );
    final doseMg = SleepCaffeine.recommendedDoseMg(input.profile.bodyWeightKg);
    final history = _seedFrozenCaffeineHistory(blocks, doseMg, boundaryMs);
    var lastDoseMs = history.isEmpty ? -_dayMs : history.last.ms;
    for (var i = 0; i < slots.length; i++) {
      final tMs = slots[i].startMs;
      if (tMs < boundaryMs || !_isWake(actions[i]) || _afterCutoff(tMs, cores, cutoffs)) {
        continue;
      }
      history.removeWhere((d) => tMs - d.ms >= _dayMs);
      final usedMg = history.fold<double>(0, (s, d) => s + d.mg);
      if (usedMg + doseMg > gates.dailyCaffeineCapMg + 1e-6) {
        continue;
      }
      final baseA = SleepCaffeine.baseAlertness(
        s: states[i].s,
        x: states[i].x,
        xc: states[i].xc,
        sleepInertiaW: states[i].sleepInertiaW,
      );
      if (baseA < SleepCaffeine.targetAlertnessThreshold && tMs - lastDoseMs >= 2 * _hourMs) {
        blocks.add(
          ActionBlock(
            startUtcMs: tMs,
            endUtcMs: tMs + _slotMs,
            type: ActionType.caffeineOk,
            contextEnv: slots[i].feas.env,
            guidanceCode: caffeineOkGuidance,
            priority: 2,
            doseMgMin: doseMg,
            doseMgMax: doseMg,
          ),
        );
        history.add((ms: tMs, mg: doseMg));
        lastDoseMs = tMs;
      }
    }
  }

  List<({int ms, double mg})> _seedFrozenCaffeineHistory(
    List<ActionBlock> blocks,
    double fallbackDose,
    int boundaryMs,
  ) {
    final history = <({int ms, double mg})>[];
    for (final b in blocks) {
      if (b.type == ActionType.caffeineOk && b.startUtcMs < boundaryMs) {
        final mg = b.doseMgMax ?? b.doseMgMin ?? fallbackDose;
        for (var t = b.startUtcMs; t < b.endUtcMs && t < boundaryMs; t += 2 * _hourMs) {
          history.add((ms: t, mg: mg));
        }
      }
    }
    history.sort((a, b) => a.ms.compareTo(b.ms));
    return history;
  }

  Map<int, int> _emitCaffeineCutoffs(
    SolverInput input,
    List<ActionBlock> blocks,
    List<_Stage0Slot> slots,
    List<CoreSleepWindow> cores,
    int boundaryMs,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final cutoffs = <int, int>{};
    final cutoffH = SleepCaffeine.fr13CutoffH(
      doseMg: PostPass.caffeineReferenceDoseMg,
      metabolism: input.profile.caffeineMetabolism,
      bodyWeightKg: input.profile.bodyWeightKg,
    );
    for (final core in cores) {
      final deltaSlope =
          _targetDeltaAtMs(input, core.startMs, targetDeltaPhi, mode, turnaround) -
          _targetDeltaAtMs(input, core.startMs - _dayMs, targetDeltaPhi, mode, turnaround);
      final isEastward =
          deltaSlope < -1e-4 || (mode == SolverTargetMode.finalDestination && targetDeltaPhi < 0);
      // Eastward shifts add an extra 5h pre-DLMO (~12h pre-sleep) guard.
      final effectiveLeadH = isEastward ? math.max(cutoffH, 12) : cutoffH;
      final rawMs = core.startMs - (effectiveLeadH * _hourMs).round();
      final aligned = math.max(slots.first.startMs, (rawMs ~/ _slotMs) * _slotMs);
      cutoffs[core.startMs] = aligned;
      if (aligned >= boundaryMs) {
        final idx = ((aligned - slots.first.startMs) ~/ _slotMs).clamp(0, slots.length - 1);
        blocks.add(
          ActionBlock(
            startUtcMs: aligned,
            endUtcMs: aligned,
            type: ActionType.caffeineCutoff,
            contextEnv: slots[idx].feas.env,
            guidanceCode: caffeineCutoffGuidance,
            priority: 2,
          ),
        );
      }
    }
    return cutoffs;
  }

  bool _afterCutoff(int ms, List<CoreSleepWindow> cores, Map<int, int> cutoffs) {
    final nextCore = _nextCoreMs(cores, ms);
    if (nextCore == null) {
      return false;
    }
    final cutoff = cutoffs[nextCore];
    return cutoff != null && ms >= cutoff;
  }

  bool _isWake(ActionType t) =>
      t == ActionType.seekLight || t == ActionType.avoidLight || t == ActionType.neutral;

  List<StateCheckpoint> _buildCheckpoints(List<_Stage0Slot> slots, List<EngineState> states) {
    final cps = <StateCheckpoint>[];
    for (var i = 0; i < states.length; i++) {
      if ((i + 1) % 4 != 0 && i != states.length - 1) {
        continue;
      }
      final ts = slots[i].startMs + _slotMs;
      final hUntil = ((states[i].phaseRad - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
      cps.add(
        StateCheckpoint(
          timestampUtcMs: ts,
          state: states[i],
          predictedCbtminMs: ts + (hUntil * _hourMs).round(),
        ),
      );
    }
    return cps;
  }

  List<double> _buildTargetAngles(
    SolverInput input,
    List<_Stage0Slot> slots,
    double phi0,
    double deltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final startMs = slots.first.startMs;
    return [
      for (final slot in slots)
        phi0 -
            2.0 * math.pi * (slot.startMs - startMs) / _dayMs +
            _targetDeltaAtMs(input, slot.startMs, deltaPhi, mode, turnaround),
    ];
  }

  double _targetDeltaAtMs(
    SolverInput input,
    int tMs,
    double deltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    if (mode == SolverTargetMode.homeAnchor) {
      return 0;
    }
    final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
    final shiftStart = math.max(
      input.legs.first.depUtcMs - preDays * _dayMs,
      effectiveHorizonStartMs(input),
    );
    final rampEnd = input.legs.last.arrUtcMs + 2 * _dayMs;
    if (mode == SolverTargetMode.shiftExcursion && turnaround != null) {
      final upEnd = turnaround.outboundArrivalMs + 2 * _dayMs;
      final up = ((tMs - shiftStart) / math.max(1, upEnd - shiftStart)).clamp(0, 1);
      final down =
          ((tMs - turnaround.returnDepartureMs) /
                  math.max(1, rampEnd - turnaround.returnDepartureMs))
              .clamp(0, 1);
      return deltaPhi * (up - down);
    }
    final frac = ((tMs - shiftStart) / math.max(1, rampEnd - shiftStart)).clamp(0, 1);
    return deltaPhi * frac;
  }

  double _ambientLuxFor(ActionType act, _Stage0Slot slot, ClinicalGateResult gates) {
    final bounds = ContextMask.luxBounds(slot.feas.env, elevationDeg: slot.elevDeg);
    final raw = switch (act) {
      ActionType.seekLight => slot.feas.iAmbLux,
      ActionType.avoidLight => math.max<double>(10, bounds.avoidLightFloorLux),
      ActionType.neutral => math.min<double>(250, slot.feas.iAmbLux),
      _ => 0.0,
    };
    return math.min(raw, gates.maxPrescribedLux);
  }

  EyewearMode _eyewearFor(ActionType act, ContextEnv env) {
    if (act == ActionType.sleep) {
      return env == ContextEnv.inFlight ? EyewearMode.blackoutMask : EyewearMode.none;
    }
    if (act == ActionType.avoidLight) {
      return env == ContextEnv.groundDay ? EyewearMode.cat3Driving : EyewearMode.amberIndoor530nm;
    }
    return EyewearMode.none;
  }

  String _guidanceCodeFor(ActionType act) {
    return switch (act) {
      ActionType.seekLight => 'seek_light',
      ActionType.avoidLight => 'avoid_light',
      ActionType.neutral => 'neutral',
      ActionType.sleep => sleepDarkFallbackGuidance,
      ActionType.nap => napGuidance,
      ActionType.melatonin => melatoninGuidance,
      ActionType.caffeineOk => caffeineOkGuidance,
      ActionType.caffeineCutoff => caffeineCutoffGuidance,
      ActionType.peakFatigue => 'peak_fatigue',
    };
  }

  double _circDistH(double a, double b) {
    var d = ((a - b) % (2 * math.pi)).abs();
    if (d > math.pi) {
      d = 2 * math.pi - d;
    }
    return d * 12.0 / math.pi;
  }

  bool _isAnchorWake(SolverTargetMode mode, TurnaroundShape? shape, int startMs) {
    if (mode != SolverTargetMode.homeAnchor || shape == null) {
      return false;
    }
    if (startMs < shape.outboundArrivalMs || startMs >= shape.returnDepartureMs) {
      return false;
    }
    final localMin = ((startMs + shape.destinationOffsetMin * 60000) ~/ 60000) % 1440;
    final norm = localMin < 0 ? localMin + 1440 : localMin;
    return norm >= 540 && norm < 1080;
  }
}

class _Stage0Slot {
  const new({
    required this.startMs,
    required this.feas,
    required this.elevDeg,
    required this.anchorWake,
  });

  final int startMs;
  final SlotFeasibility feas;
  final double elevDeg;
  final bool anchorWake;
}

class _FrozenData {
  const new({
    required this.count,
    required this.boundaryMs,
    required this.actions,
    required this.doses,
  });

  factory empty(int horizonStartMs) =>
      _FrozenData(count: 0, boundaryMs: horizonStartMs, actions: const [], doses: const []);

  final int count;
  final int boundaryMs;
  final List<ActionType> actions;
  final List<double> doses;
}

class _SolvedBranch {
  const new({required this.objective, required this.plan});

  final double objective;
  final PlanResult plan;
}

class _RollingSleepTracker {
  int _run = 0;
  int _rolling = 0;
  final List<int> _history = <int>[];

  int get run => _run;

  bool canTakeSleep(int maxRun, int maxRolling) => _run < maxRun && _rolling < maxRolling;

  bool exceeds(SleepBudget budget) =>
      _run > budget.maxContinuousSleepSlots || _rolling > budget.maxRolling24hSleepSlots;

  void record(ActionType act) {
    final bit = (act == ActionType.sleep || act == ActionType.nap) ? 1 : 0;
    _run = act == ActionType.sleep ? _run + 1 : 0;
    _history.add(bit);
    _rolling += bit;
    if (_history.length > rollingSleepWindowSlots) {
      _rolling -= _history.removeAt(0);
    }
  }
}
