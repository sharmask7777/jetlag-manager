import 'dart:async';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/features/disruption/disruption_modal.dart';
import 'package:jetlag_manager/features/survey/survey_screen.dart';
import 'package:jetlag_manager/features/timeline/adherence_controls.dart';
import 'package:jetlag_manager/features/timeline/block_detail_sheet.dart';
import 'package:jetlag_manager/features/timeline/clock_skew_banner.dart';
import 'package:jetlag_manager/features/timeline/generate_plan_sheet.dart';
import 'package:jetlag_manager/features/timeline/notification_permission_banner.dart';
import 'package:jetlag_manager/features/timeline/now_view.dart';
import 'package:material_ui/material_ui.dart';

/// Display-zone modes for timeline clock labels (FR-15), mirroring the
/// `user_profiles.display_tz_mode` CHECK.
enum DisplayTzMode {
  home(dbValue: 'HOME', label: 'Home time'),
  destination(dbValue: 'DESTINATION', label: 'Destination time'),
  auto(dbValue: 'AUTO', label: 'Auto');

  new({required this.dbValue, required this.label});

  final String dbValue;
  final String label;

  /// Parses a persisted mode string; unknown values fall back to AUTO.
  static DisplayTzMode fromDbValue(String value) {
    return DisplayTzMode.values.firstWhere(
      (mode) => mode.dbValue == value,
      orElse: () => DisplayTzMode.auto,
    );
  }
}

/// One leg's UTC span + endpoint offsets (the AUTO interpolation inputs).
typedef LegSpan = ({int depUtcMs, int arrUtcMs, int depTzOffsetMin, int arrTzOffsetMin});

/// The UTC offset (minutes) used to label [utcMs] in [mode] (FR-15):
///
/// * HOME: the first leg's departure offset (home).
/// * DESTINATION: the final leg's arrival offset.
/// * AUTO: while in flight, linear interpolation between that leg's
///   departure and arrival offsets by flight progress ("Auto (In-Flight
///   Interpolated)", §9a); on the ground, the offset of where the traveller
///   currently is — origin before the first departure, the previous leg's
///   arrival airport during a layover, the final destination afterwards.
///
/// Labels only: block UTC instants are never altered by the mode.
int displayOffsetMin({
  required DisplayTzMode mode,
  required int utcMs,
  required List<LegSpan> legs,
}) {
  if (legs.isEmpty) {
    return 0;
  }
  return switch (mode) {
    DisplayTzMode.home => legs.first.depTzOffsetMin,
    DisplayTzMode.destination => legs.last.arrTzOffsetMin,
    DisplayTzMode.auto => _autoOffsetMin(utcMs, legs),
  };
}

int _autoOffsetMin(int utcMs, List<LegSpan> legs) {
  for (var i = 0; i < legs.length; i++) {
    final leg = legs[i];
    if (utcMs < leg.depUtcMs) {
      return i == 0 ? leg.depTzOffsetMin : legs[i - 1].arrTzOffsetMin;
    }
    if (utcMs <= leg.arrUtcMs) {
      final progress = (utcMs - leg.depUtcMs) / (leg.arrUtcMs - leg.depUtcMs);
      final offset = leg.depTzOffsetMin + (leg.arrTzOffsetMin - leg.depTzOffsetMin) * progress;
      return offset.round();
    }
  }
  return legs.last.arrTzOffsetMin;
}

/// Formats [utcMs] shifted by [offsetMin] as `YYYY-MM-DD HH:mm` (a label
/// projection of the instant; the instant itself is unchanged).
String formatDisplayTime(int utcMs, int offsetMin) {
  final shifted = DateTime.fromMillisecondsSinceEpoch(
    utcMs + offsetMin * Duration.millisecondsPerMinute,
    isUtc: true,
  );
  String two(int value) => value.toString().padLeft(2, '0');
  return '${shifted.year}-${two(shifted.month)}-${two(shifted.day)} '
      '${two(shifted.hour)}:${two(shifted.minute)}';
}

/// Plan screen for `/trips/:id/plan` (FR-02/FR-15/FR-16): Now view + full
/// stitched timeline over the trip's current per-segment plans, the
/// HOME/DESTINATION/AUTO label toggle, tap-to-learn block details, and
/// plan (re)generation through the FR-02-confirming generate sheet — which
/// is presented automatically when the trip has no current plan yet (the
/// `trip_generate_plan` button in the trip builder lands here).
///
/// A notification tap deep-link arrives as `?block=<blockId>` (see
/// `core/router.dart`): [deepLinkBlockId] opens that block's detail sheet
/// post-frame once loaded when the block is still in the stitched plan;
/// a missing/deleted block simply shows the plan (no sheet, no crash).
class TimelineScreen extends ConsumerStatefulWidget {
  const new({required this.tripId, this.deepLinkBlockId, super.key});

  final String tripId;

  /// Block to open on arrival (notification deep-link), or null.
  final String? deepLinkBlockId;

  @override
  ConsumerState<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends ConsumerState<TimelineScreen> {
  bool _loading = true;
  bool _loadError = false;
  bool _tripMissing = false;
  bool _tzInitialised = false;
  bool _generateSheetShown = false;
  bool _deepLinkHandled = false;
  Trip? _trip;
  UserProfile? _profile;
  List<FlightLeg> _legs = const [];
  List<CircadianPlan> _plans = const [];
  List<ActionBlock> _blocks = const [];
  DisplayTzMode _tzMode = DisplayTzMode.auto;

  /// Plan id eligible for the post-trip survey entry (FR-18), or null
  /// when no entry should show (not due, or already submitted), plus how
  /// it presents: due (≥48 h) vs manual early access (COMPLETED trip).
  String? _surveyPlanId;
  SurveyEntryKind _surveyKind = SurveyEntryKind.none;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant TimelineScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deepLinkBlockId != widget.deepLinkBlockId) {
      // A live foreground tap re-routed to this same screen with a new
      // block: open it against the already-loaded blocks (when still
      // loading, the in-flight _load handles the new param on arrival).
      _deepLinkHandled = false;
      if (!_loading) {
        _maybeOpenDeepLinkBlock(_blocks);
      }
    }
  }

  /// Consumes the notification deep-link once: opens the detail sheet
  /// post-frame for `widget.deepLinkBlockId` when that block is present
  /// in `blocks`; a missing/deleted block shows the plan silently.
  void _maybeOpenDeepLinkBlock(List<ActionBlock> blocks) {
    final blockId = widget.deepLinkBlockId;
    if (blockId == null || _deepLinkHandled) {
      return;
    }
    _deepLinkHandled = true;
    ActionBlock? target;
    for (final block in blocks) {
      if (block.id == blockId) {
        target = block;
      }
    }
    if (target == null) {
      return;
    }
    final found = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(showBlockDetail(context, found));
      }
    });
  }

  List<LegSpan> get _spans => [
    for (final leg in _legs)
      (
        depUtcMs: leg.depUtcMs,
        arrUtcMs: leg.arrUtcMs,
        depTzOffsetMin: leg.depTzOffsetMin,
        arrTzOffsetMin: leg.arrTzOffsetMin,
      ),
  ];

  /// `START → END` label for [block] in the active display zone. The end
  /// instant gets its own AUTO offset (in-flight interpolation is per
  /// instant); the stored UTC instants are untouched.
  String _labelFor(ActionBlock block) {
    final startOffset = displayOffsetMin(mode: _tzMode, utcMs: block.startUtcMs, legs: _spans);
    final endOffset = displayOffsetMin(mode: _tzMode, utcMs: block.endUtcMs, legs: _spans);
    return '${formatDisplayTime(block.startUtcMs, startOffset)} → '
        '${formatDisplayTime(block.endUtcMs, endOffset)}';
  }

  Future<void> _load() async {
    try {
      final trip = await ref.read(tripRepositoryProvider).getById(widget.tripId);
      if (!mounted) {
        return;
      }
      if (trip == null) {
        setState(() {
          _tripMissing = true;
          _loading = false;
        });
        return;
      }
      final profileRepo = ref.read(profileRepositoryProvider);
      final profile = await profileRepo.get(trip.profileId) ?? await profileRepo.getSingle();
      final legs = await ref.read(tripRepositoryProvider).getLegsForTrip(widget.tripId);
      final planRepo = ref.read(planRepositoryProvider);
      final plans = await planRepo.getCurrentPlans(widget.tripId);
      final blocks = <ActionBlock>[];
      for (final plan in plans) {
        blocks.addAll(await planRepo.getPlanBlocks(plan.id));
      }
      blocks.sort((a, b) {
        final byStart = a.startUtcMs.compareTo(b.startUtcMs);
        return byStart != 0 ? byStart : a.priority.compareTo(b.priority);
      });
      final survey = await _pendingSurveyPlanId(trip, legs, plans);
      if (!mounted) {
        return;
      }
      setState(() {
        _trip = trip;
        _profile = profile;
        _legs = legs;
        _plans = plans;
        _blocks = blocks;
        _surveyPlanId = survey.planId;
        _surveyKind = survey.kind;
        _loading = false;
        if (!_tzInitialised) {
          _tzMode = DisplayTzMode.fromDbValue(profile?.displayTzMode ?? 'AUTO');
          _tzInitialised = true;
        }
      });
      // Top up the rolling notification queue on every timeline load
      // (spec §5.4.1 reconcile triggers; generation completion hooks the
      // same reconcile via PlanController.onPlanGenerated).
      unawaited(_reconcileNotifications());
      _maybeOpenDeepLinkBlock(blocks);
      if (plans.isEmpty && !_generateSheetShown) {
        _generateSheetShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(_openGenerateSheet());
          }
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _loadError = true;
          _loading = false;
        });
      }
    }
  }

  /// The final segment's plan id when the post-trip survey entry should
  /// show (FR-18, I8): due strictly ≥48 h after the final NON-CANCELED
  /// arrival. A COMPLETED trip before that mark is manual/early access
  /// only ([SurveyEntryKind.manual], honestly labelled in the button) —
  /// it never counts as "due". [plans] arrive in segment order, so the
  /// last is the final segment.
  Future<({String? planId, SurveyEntryKind kind})> _pendingSurveyPlanId(
    Trip trip,
    List<FlightLeg> legs,
    List<CircadianPlan> plans,
  ) async {
    const none = (planId: null, kind: SurveyEntryKind.none);
    if (plans.isEmpty || legs.isEmpty) {
      return none;
    }
    final spans = [for (final leg in legs) (arrUtcMs: leg.arrUtcMs, status: leg.status)];
    final kind = surveyEntryKind(
      nowUtcMs: ref.read(nowUtcMsProvider)(),
      finalArrivalUtcMs: finalArrivalUtcMsOf(spans),
      tripStatus: trip.status,
    );
    if (kind == SurveyEntryKind.none) {
      return none;
    }
    final planId = plans.last.id;
    final existing = await ref.read(surveyRepositoryProvider).latestForPlan(planId);
    return existing == null ? (planId: planId, kind: kind) : none;
  }

  /// Reconciles the rolling notification queue after a load and refreshes
  /// the exact-alarm + notification-permission banner flags. Best-effort:
  /// failures defer to the next reconcile trigger (generation, resume,
  /// 12 h top-up) and never fail the timeline load.
  Future<void> _reconcileNotifications() async {
    try {
      final result = await ref.read(rollingSchedulerProvider).reconcileQueue();
      if (mounted) {
        ref.read(exactAlarmDeniedProvider.notifier).state = result.exactAlarmsDenied;
        await ref.read(notificationPermissionServiceProvider).refreshStatus();
      }
    } on Object {
      // See above: notification top-up failure must not break the screen.
    }
  }

  /// Persists an acknowledged melatonin consent (FR-12) on the profile row,
  /// preserving all other fields (including the melatonin default toggle —
  /// consent is an acknowledgement, not a default).
  Future<void> _stampConsent(int consentMs) async {
    final profile = _profile;
    if (profile == null) {
      return;
    }
    await ref
        .read(profileRepositoryProvider)
        .upsert(
          ProfileUpsert(
            id: profile.id,
            sleepStartMin: profile.sleepStartMin,
            sleepEndMin: profile.sleepEndMin,
            chronotype: profile.chronotype,
            ageYears: profile.ageYears,
            sex: profile.sex,
            caffeineMetabolism: profile.caffeineMetabolism,
            defaultUseMelatonin: profile.defaultUseMelatonin == 1,
            melatoninConsentUtc: consentMs,
            defaultUseCaffeine: profile.defaultUseCaffeine == 1,
            defaultUsePreTravel: profile.defaultUsePreTravel == 1,
            defaultUseNaps: profile.defaultUseNaps == 1,
            displayTzMode: profile.displayTzMode,
          ),
        );
  }

  /// The locked snapshot settings of the current plan (FR-02): disruption
  /// replans reuse these — never the profile defaults — so the settings a
  /// plan was generated with govern every replan derived from it.
  PlanSettings? get _snapshotSettings =>
      _plans.isEmpty ? null : planSettingsFromSnapshotJson(_plans.first.profileSnapshotJson);

  /// Maps controller failures to sheet-facing messages; returns null on
  /// success. The typed errors keep their specifics (missing IATA, consent).
  /// A prior-plan mismatch (FR-07) offers the explicit fresh-regeneration
  /// confirmation before anything is discarded; declining keeps the sheet
  /// open with the current plan untouched.
  Future<String?> _generate(
    PlanSettings settings, {
    required bool confirmRegenerate,
    bool freshSolveOnMismatch = false,
  }) async {
    try {
      await ref
          .read(planControllerProvider)
          .generate(
            widget.tripId,
            settings: settings,
            confirmRegenerate: confirmRegenerate,
            freshSolveOnMismatch: freshSolveOnMismatch,
          );
      return null;
    } on MissingAirportError catch (error) {
      return 'Airport data is missing for ${error.iata}. That leg cannot be planned yet.';
    } on MelatoninConsentRequiredError {
      return 'Melatonin needs the safety acknowledgement first. Edit your profile to continue.';
    } on LockedPlanRegenerationRequiredError {
      return 'This plan is locked. Confirm regeneration from now to replace it.';
    } on Object catch (error) {
      // Typed mismatch check (not a typed catch: it extends StateError).
      if (error is! eng.PriorPlanMismatchError || !mounted || freshSolveOnMismatch) {
        return 'Could not generate the plan. Please try again.';
      }
      final fresh = await confirmFreshRegenerate(context, cancelLabel: 'Cancel');
      if (!mounted) {
        return 'Could not generate the plan. Please try again.';
      }
      if (!fresh) {
        return "Past plan can't be preserved with these changes. Your current plan is unchanged.";
      }
      return await _generate(
        settings,
        confirmRegenerate: confirmRegenerate,
        freshSolveOnMismatch: true,
      );
    }
  }

  Future<void> _openDisruption() async {
    final trip = _trip;
    if (!mounted || trip == null) {
      return;
    }
    await showDisruptionModal(
      context,
      trip: trip,
      legs: _legs,
      settings: _snapshotSettings,
      onApplied: () => unawaited(_load()),
    );
  }

  Future<void> _openGenerateSheet({bool confirmRegenerate = false}) async {
    final profile = _profile;
    if (!mounted || profile == null) {
      return;
    }
    final generated = await showGeneratePlanSheet(
      context,
      profile: profile,
      nowUtcMs: ref.read(nowUtcMsProvider),
      onConsentGranted: _stampConsent,
      onGenerate: (settings) => _generate(settings, confirmRegenerate: confirmRegenerate),
    );
    if (generated == true && mounted) {
      await _load();
    }
  }

  /// Regeneration entry point. A protected current plan (FR-02: trip ACTIVE
  /// — even when the stored row was generated unlocked while UPCOMING — or
  /// any current row locked) first asks "Regenerate from now?"; cancelling
  /// keeps the current plan untouched. Mirrors the controller gate.
  Future<void> _onRegenerateTap() async {
    final locked = _trip?.status == 'ACTIVE' || _plans.any((plan) => plan.settingsLocked == 1);
    if (!locked) {
      await _openGenerateSheet();
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Regenerate from now?'),
        content: const Text(
          "This plan's settings are locked. Regenerating replaces it with a "
          'fresh plan computed from now with the settings you choose.',
        ),
        actions: [
          Semantics(
            identifier: 'regenerate_cancel',
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
          ),
          Semantics(
            identifier: 'regenerate_confirm',
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Regenerate'),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _openGenerateSheet(confirmRegenerate: true);
    }
  }

  Widget _tzToggle() {
    return Semantics(
      identifier: 'tz_toggle',
      child: SegmentedButton<DisplayTzMode>(
        segments: [
          for (final mode in DisplayTzMode.values)
            ButtonSegment<DisplayTzMode>(value: mode, label: Text(mode.label)),
        ],
        selected: {_tzMode},
        onSelectionChanged: (selection) => setState(() => _tzMode = selection.first),
      ),
    );
  }

  Widget _blockTile(int index) {
    final block = _blocks[index];
    final nowMs = ref.read(nowUtcMsProvider)();
    final isCurrent = block.startUtcMs <= nowMs && nowMs < block.endUtcMs;
    final isCompleted = block.endUtcMs <= nowMs;
    final emphasis = isCurrent
        ? 'Current'
        : isCompleted
        ? 'Completed'
        : 'Upcoming';
    return Semantics(
      identifier: 'timeline_block_$index',
      label: '${block.actionType}, $emphasis',
      child: Card(
        color: isCurrent ? Theme.of(context).colorScheme.secondaryContainer : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(block.actionType),
              subtitle: Text(
                '${isCurrent
                    ? 'Current · '
                    : isCompleted
                    ? 'Completed · '
                    : ''}'
                '${_labelFor(block)} · ${block.contextEnv}',
              ),
              onTap: () => unawaited(showBlockDetail(context, block)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: AdherenceControls(block: block, onLogged: (_) => unawaited(_load())),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('No plan yet for this trip.'),
          const SizedBox(height: 16),
          Semantics(
            identifier: 'timeline_generate_plan',
            child: FilledButton(
              onPressed: () => unawaited(_openGenerateSheet()),
              child: const Text('Generate plan'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: NowView(
            blocks: _blocks,
            nowMs: ref.read(nowUtcMsProvider)(),
            labelFor: _labelFor,
            onTapBlock: (block) => unawaited(showBlockDetail(context, block)),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          // Wrap (not Row): with the survey entry shown, the three action
          // buttons exceed a phone-width row by ~28px at 411dp (found by the
          // Task 14 integration run); wrapping keeps every target reachable.
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              Semantics(
                identifier: 'disruption_open',
                child: TextButton(
                  onPressed: () => unawaited(_openDisruption()),
                  child: const Text('Flight disrupted'),
                ),
              ),
              Semantics(
                identifier: 'regenerate_plan',
                child: TextButton(
                  onPressed: () => unawaited(_onRegenerateTap()),
                  child: const Text('Regenerate plan'),
                ),
              ),
              if (_surveyPlanId != null)
                Semantics(
                  identifier: 'timeline_survey_open',
                  child: TextButton(
                    onPressed: () => context.push('/survey/$_surveyPlanId'),
                    child: Text(
                      _surveyKind == SurveyEntryKind.due
                          ? 'Complete post-trip survey'
                          : 'Complete post-trip survey (manual)',
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: Semantics(
            identifier: 'timeline_list',
            child: ListView.builder(
              itemCount: _blocks.length,
              itemBuilder: (context, index) => _blockTile(index),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: Text('Loading plan…')));
    }
    if (_tripMissing) {
      return const Scaffold(body: Center(child: Text('Trip not found')));
    }
    if (_loadError) {
      return Scaffold(
        appBar: AppBar(title: const Text('Plan')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Could not load this plan.'),
              const SizedBox(height: 16),
              Semantics(
                identifier: 'timeline_load_retry',
                child: FilledButton(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _loadError = false;
                    });
                    unawaited(_load());
                  },
                  child: const Text('Retry'),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final guard = ref.watch(clockGuardProvider);
    return Scaffold(
      appBar: AppBar(title: Text(_trip?.title ?? 'Plan')),
      body: Column(
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), child: _tzToggle()),
          // NFR-05 tamper banner + §5.4.2 exact-alarm fallback banner.
          if (guard case AsyncData(:final value) when value is ClockTampered)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: ClockSkewBanner(result: value),
            ),
          if (ref.watch(exactAlarmDeniedProvider))
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: ExactAlarmBanner(denied: true),
            ),
          // Permission-denied banner (design §2): non-blocking, with an
          // Open-settings remediation; clears on resume once granted.
          if (ref.watch(notificationPermissionDeniedProvider))
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: NotificationPermissionBanner(denied: true),
            ),
          // Sync-conflict surfacing (Task 13 fix I4): the sync trigger
          // records trip ids whose push conflicted on another device.
          if (ref.watch(syncConflictedTripIdsProvider).isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Semantics(
                identifier: 'sync_conflict_banner',
                child: const Text(
                  'Sync conflict: a trip changed on another device. '
                  'Your local copy is kept and will re-sync as a fork.',
                ),
              ),
            ),
          Expanded(child: _plans.isEmpty ? _emptyState() : _content()),
        ],
      ),
    );
  }
}
