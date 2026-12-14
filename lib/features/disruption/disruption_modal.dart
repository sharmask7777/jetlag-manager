import 'dart:async';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/trip_builder/leg_form.dart';
import 'package:material_ui/material_ui.dart';

/// One leg as staged in the disruption modal before Apply: the resolved
/// dual-store leg plus its persisted id (null for an inserted reroute) and
/// pending status.
final class _PendingLeg {
  new({required this.resolved, required this.status, this.id, this.carrierIata, this.flightNumber});

  final String? id;
  ResolvedLeg resolved;
  String status;

  /// Status to restore when a staged cancellation is undone.
  String? statusBeforeCancel;
  String? carrierIata;
  String? flightNumber;

  bool get isCanceled => status == 'CANCELED';
}

enum _FormMode { none, edit, insert }

TripUpsert _tripFields(Trip trip) {
  return TripUpsert(
    profileId: trip.profileId,
    title: trip.title,
    status: trip.status,
    homeIanaTz: trip.homeIanaTz,
  );
}

/// Persists the disruption leg changes, then replans from `now` with the
/// locked snapshot settings (FR-07): the engine freezes the past and only
/// recomputes from the freeze boundary.
///
/// If the prior plan cannot cover the new horizon the controller throws
/// [eng.PriorPlanMismatchError]; [onPriorMismatch] asks the user whether to
/// regenerate from scratch. Declining (or any other failure) rolls the leg
/// changes back from [rollbackLegs] — the persisted plan was never touched
/// (generation only persists after a successful solve). Rollback semantics
/// are revision-ordered, not identical-state: leg/trip content returns to
/// the [rollbackLegs] set, but the trip revision advances and TRIP outbox
/// rows accumulate for the persist + rollback writes. Rollback is
/// exception-safe: it runs even when [onPriorMismatch] itself throws, in
/// which case the original mismatch error is surfaced. On the decline
/// path rollback is strict instead: its failure throws to the caller
/// rather than returning the decline sentinel over unrestored legs.
/// Returns null when the user declined the fresh regeneration (and the
/// rollback succeeded).
Future<GeneratePlanOutcome?> persistAndReplanDisruption({
  required TripRepository tripRepository,
  required PlanController planController,
  required Trip trip,
  required List<LegUpsert> newLegs,
  required List<LegUpsert> rollbackLegs,
  required Future<bool> Function() onPriorMismatch,
  PlanSettings? settings,
}) async {
  Future<void> persist(List<LegUpsert> legs) =>
      tripRepository.updateTrip(trip.id, _tripFields(trip), legs: legs);

  // Best-effort rollback for error paths: a rollback failure must never
  // mask the original error being surfaced to the caller. The decline
  // path below is the exception: there is no original error to surface,
  // so a rollback failure must propagate (see the `!fresh` branch).
  Future<void> rollback() async {
    try {
      await persist(rollbackLegs);
    } on Object {
      // Swallowed deliberately — the caller gets the original failure.
    }
  }

  await persist(newLegs);
  try {
    return await planController.generate(trip.id, settings: settings, confirmRegenerate: true);
  } on Object catch (error) {
    // Typed mismatch check (not a typed catch: the error extends StateError).
    if (error is! eng.PriorPlanMismatchError) {
      await rollback();
      rethrow;
    }
    final bool fresh;
    try {
      fresh = await onPriorMismatch();
    } on Object {
      // The confirmation callback failed: restore the original legs, then
      // surface the original mismatch (not the callback's error).
      await rollback();
      throw eng.PriorPlanMismatchError(error.toString());
    }
    if (!fresh) {
      // Strict rollback (fix round 2): the decline sentinel (null) claims
      // a clean cancel, so a failed rollback must throw instead of being
      // swallowed — otherwise the caller pops the modal as "canceled"
      // while the disrupted legs remain persisted against the old plan.
      // The throw propagates out of this handler to the caller/UI.
      await persist(rollbackLegs);
      return null;
    }
    try {
      return await planController.generate(
        trip.id,
        settings: settings,
        confirmRegenerate: true,
        freshSolveOnMismatch: true,
      );
    } on Object {
      await rollback();
      rethrow;
    }
  }
}

/// The explicit FR-07 preservation-loss confirmation. Returns true only on
/// "Regenerate fresh"; the cancel button ([cancelLabel]) keeps the plan.
Future<bool> confirmFreshRegenerate(
  BuildContext context, {
  String cancelLabel = 'Cancel disruption',
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text("Past plan can't be preserved"),
      content: const Text(
        "Past plan can't be preserved with these changes. Regenerate from scratch?",
      ),
      actions: [
        Semantics(
          identifier: 'disruption_fresh_cancel',
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancelLabel),
          ),
        ),
        Semantics(
          identifier: 'disruption_regenerate_fresh',
          child: FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Regenerate fresh'),
          ),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Opens the disruption modal (FR-07) over [trip] + its persisted [legs].
/// [settings] should be the current plan's locked snapshot settings
/// (`planSettingsFromSnapshotJson`); the timeline passes exactly those, never
/// profile defaults. [onApplied] fires after a successful replan so the
/// host can reload.
Future<void> showDisruptionModal(
  BuildContext context, {
  required Trip trip,
  required List<FlightLeg> legs,
  PlanSettings? settings,
  VoidCallback? onApplied,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) =>
        DisruptionModal(trip: trip, legs: legs, settings: settings, onApplied: onApplied),
  );
}

/// Disruption editor (FR-07): pick a leg, then delay/edit its times through
/// the shared [LegForm] (wall pickers + `validateLeg`), cancel it
/// (persisted `CANCELED`, excluded from the solve), or insert a rerouted
/// leg through a blank [LegForm]. Apply persists via [TripRepository] and
/// replans from now via [persistAndReplanDisruption] with the locked
/// snapshot settings.
class DisruptionModal extends ConsumerStatefulWidget {
  const new({required this.trip, required this.legs, this.settings, this.onApplied, super.key});

  final Trip trip;
  final List<FlightLeg> legs;

  /// Locked snapshot settings of the current plan (FR-02 governs replans).
  final PlanSettings? settings;
  final VoidCallback? onApplied;

  @override
  ConsumerState<DisruptionModal> createState() => _DisruptionModalState();
}

class _DisruptionModalState extends ConsumerState<DisruptionModal> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  int? _selectedIndex;
  _FormMode _formMode = _FormMode.none;
  List<_PendingLeg> _pending = const [];
  List<LegUpsert> _rollbackLegs = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Builds the staged legs from the persisted rows, resolving IANA zones
  /// from the airport DB (the stored rows carry walls + UTC, not zone names).
  Future<void> _load() async {
    final airports = ref.read(airportRepositoryProvider);
    final pending = <_PendingLeg>[];
    for (final row in widget.legs) {
      final origin = await airports.byIata(row.originIata);
      final dest = await airports.byIata(row.destIata);
      pending.add(
        _PendingLeg(
          id: row.id,
          status: row.status,
          carrierIata: row.carrierIata,
          flightNumber: row.flightNumber,
          resolved: ResolvedLeg(
            originIata: row.originIata,
            destIata: row.destIata,
            depIanaTz: origin?.ianaTimezone ?? widget.trip.homeIanaTz,
            depWall: row.depLocalWall,
            arrIanaTz: dest?.ianaTimezone ?? widget.trip.homeIanaTz,
            arrWall: row.arrLocalWall,
            depUtcMs: row.depUtcMs,
            arrUtcMs: row.arrUtcMs,
            depTzOffsetMin: row.depTzOffsetMin,
            arrTzOffsetMin: row.arrTzOffsetMin,
            tzdataVersion: row.tzdataVersion,
          ),
        ),
      );
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _pending = pending;
      _rollbackLegs = _upsertsOf(pending, sortByDeparture: false);
      _loading = false;
    });
  }

  List<LegUpsert> _upsertsOf(List<_PendingLeg> legs, {required bool sortByDeparture}) {
    final ordered = sortByDeparture
        ? ([...legs]..sort((a, b) => a.resolved.depUtcMs.compareTo(b.resolved.depUtcMs)))
        : legs;
    return [
      for (var i = 0; i < ordered.length; i++)
        LegUpsert(
          id: ordered[i].id,
          legOrder: i,
          carrierIata: ordered[i].carrierIata,
          flightNumber: ordered[i].flightNumber,
          status: ordered[i].status,
          resolved: ordered[i].resolved,
        ),
    ];
  }

  void _selectLeg(int index) {
    setState(() {
      _selectedIndex = index;
      _formMode = _FormMode.none;
      _error = null;
    });
  }

  /// History guard (I3): a leg that has already fully elapsed
  /// (`arr <= now`) is history — editing, inserting, or canceling it would
  /// rewrite the frozen past. An in-flight leg (`dep < now < arr`) remains
  /// editable/delayable.
  bool _isEntirelyPast(ResolvedLeg leg) => leg.arrUtcMs <= ref.read(nowUtcMsProvider)();

  static const _pastLegError = 'This leg is entirely in the past and cannot be changed.';

  void _toggleCancelLeg() {
    final index = _selectedIndex;
    if (index == null) {
      return;
    }
    final leg = _pending[index];
    if (!leg.isCanceled && _isEntirelyPast(leg.resolved)) {
      setState(() => _error = _pastLegError);
      return;
    }
    setState(() {
      if (leg.isCanceled) {
        leg.status = leg.statusBeforeCancel ?? 'SCHEDULED';
        leg.statusBeforeCancel = null;
      } else {
        leg.statusBeforeCancel = leg.status;
        leg.status = 'CANCELED';
      }
      _error = null;
    });
  }

  /// Stages a validated leg from the shared form: edits replace the selected
  /// leg (a time change marks it DELAYED unless it is canceled), inserts
  /// append a new SCHEDULED leg. Entirely-past arrivals are rejected inline
  /// (form stays open) per the history guard.
  void _stageLeg(ResolvedLeg leg, String? carrier, String? number) {
    if (_isEntirelyPast(leg)) {
      setState(() => _error = _pastLegError);
      return;
    }
    setState(() {
      if (_formMode == _FormMode.insert) {
        _pending = [
          ..._pending,
          _PendingLeg(
            resolved: leg,
            status: 'SCHEDULED',
            carrierIata: carrier,
            flightNumber: number,
          ),
        ];
      } else if (_selectedIndex != null) {
        final pending = _pending[_selectedIndex!];
        final timesChanged =
            pending.resolved.depUtcMs != leg.depUtcMs || pending.resolved.arrUtcMs != leg.arrUtcMs;
        pending
          ..resolved = leg
          ..carrierIata = carrier
          ..flightNumber = number;
        if (timesChanged && !pending.isCanceled) {
          pending.status = 'DELAYED';
        }
      }
      _formMode = _FormMode.none;
      _error = null;
    });
  }

  Future<void> _apply() async {
    if (_busy || _loading) {
      return;
    }
    if (_formMode != _FormMode.none) {
      setState(() => _error = 'Save or cancel the leg form before applying.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final outcome = await persistAndReplanDisruption(
        tripRepository: ref.read(tripRepositoryProvider),
        planController: ref.read(planControllerProvider),
        trip: widget.trip,
        newLegs: _upsertsOf(_pending, sortByDeparture: true),
        rollbackLegs: _rollbackLegs,
        settings: widget.settings,
        onPriorMismatch: () async {
          if (!mounted) {
            return false;
          }
          return await confirmFreshRegenerate(context);
        },
      );
      if (!mounted) {
        return;
      }
      if (outcome == null) {
        Navigator.of(context).pop();
        return;
      }
      widget.onApplied?.call();
      Navigator.of(context).pop();
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not apply these changes. Your previous plan is unchanged.';
        });
      }
    }
  }

  Widget _legTile(int index) {
    final leg = _pending[index];
    final selected = _selectedIndex == index;
    final statusSuffix = leg.isCanceled
        ? ' · CANCELED'
        : leg.status == 'DELAYED'
        ? ' · DELAYED'
        : '';
    return Semantics(
      identifier: 'disruption_leg_$index',
      child: Card(
        child: ListTile(
          selected: selected,
          title: Text(
            'Leg ${index + 1}: ${leg.resolved.originIata} → ${leg.resolved.destIata}$statusSuffix',
          ),
          subtitle: Text('${leg.resolved.depWall} → ${leg.resolved.arrWall}'),
          onTap: () => _selectLeg(index),
        ),
      ),
    );
  }

  Widget _selectedActions() {
    final index = _selectedIndex;
    if (index == null || _formMode != _FormMode.none) {
      return const SizedBox.shrink();
    }
    final leg = _pending[index];
    return Row(
      children: [
        Semantics(
          identifier: 'disruption_edit_leg',
          child: FilledButton(
            onPressed: () => setState(() => _formMode = _FormMode.edit),
            child: const Text('Edit times'),
          ),
        ),
        const SizedBox(width: 8),
        Semantics(
          identifier: 'disruption_cancel_leg',
          child: OutlinedButton(
            onPressed: _toggleCancelLeg,
            child: Text(leg.isCanceled ? 'Restore leg' : 'Cancel leg'),
          ),
        ),
      ],
    );
  }

  Widget _editForm() {
    final leg = _pending[_selectedIndex!];
    return LegForm(
      key: ValueKey('disruption_edit_$_selectedIndex'),
      legNumber: _selectedIndex! + 1,
      headingLabel: 'Edit leg ${_selectedIndex! + 1}',
      initialOriginIata: leg.resolved.originIata,
      initialDestIata: leg.resolved.destIata,
      initialDepWall: leg.resolved.depWall,
      initialArrWall: leg.resolved.arrWall,
      initialCarrierIata: leg.carrierIata,
      initialFlightNumber: leg.flightNumber,
      saveSemanticsId: 'disruption_save_leg',
      cancelSemanticsId: 'disruption_form_cancel',
      saveLabel: 'Save leg changes',
      cancelLabel: 'Cancel',
      onSaved: _stageLeg,
      onCancel: () => setState(() => _formMode = _FormMode.none),
    );
  }

  Widget _insertForm() {
    return LegForm(
      key: const ValueKey('disruption_insert'),
      legNumber: _pending.length + 1,
      headingLabel: 'Insert rerouted leg',
      saveSemanticsId: 'disruption_save_leg',
      cancelSemanticsId: 'disruption_form_cancel',
      saveLabel: 'Save leg changes',
      cancelLabel: 'Cancel',
      onSaved: _stageLeg,
      onCancel: () => setState(() => _formMode = _FormMode.none),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(padding: EdgeInsets.all(24), child: Text('Loading legs…'));
    }
    return Semantics(
      identifier: 'disruption_modal',
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Flight disrupted', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Delay or edit a leg, cancel it, or insert a rerouted leg. '
                'Applying replans from now and keeps everything before now unchanged.',
              ),
              const SizedBox(height: 16),
              for (var i = 0; i < _pending.length; i++) _legTile(i),
              const SizedBox(height: 8),
              _selectedActions(),
              const SizedBox(height: 8),
              if (_formMode == _FormMode.edit) _editForm(),
              if (_formMode == _FormMode.insert) _insertForm(),
              const SizedBox(height: 8),
              Semantics(
                identifier: 'disruption_insert_leg',
                child: TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _formMode = _FormMode.insert;
                          _error = null;
                        }),
                  child: const Text('Insert rerouted leg'),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Semantics(
                    identifier: 'disruption_error',
                    child: Text(
                      _error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Semantics(
                    identifier: 'disruption_close',
                    child: TextButton(
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Semantics(
                    identifier: 'disruption_apply',
                    child: FilledButton(
                      onPressed: _busy ? null : () => unawaited(_apply()),
                      child: const Text('Apply disruption changes'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
