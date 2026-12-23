import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';
import 'package:jetlag_manager/features/trip_builder/leg_form.dart';
import 'package:jetlag_manager/features/trip_builder/ocr_sample_pool.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_ocr_service.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_scan_review_sheet.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_text_parser.dart';
import 'package:material_ui/material_ui.dart';

/// Layover length that splits a trip into distinct segments (FR-05):
/// strictly greater than 36 h splits; exactly 36 h does not. Mirrors the
/// engine's `segmentSplitLayoverMs` (Task 4/5 `trip_segments.dart`): the
/// builder recomputes the same labels for its preview from the legs it
/// already holds — persistence here stays trip+legs only, no plan rows
/// (plan generation is Task 10's `PlanController`).
const int segmentSplitLayoverMs = 36 * Duration.millisecondsPerHour;

/// Per-leg FR-05 segment labels (`OUTBOUND` / `STOPOVER` / `HOMEBOUND`) for
/// [legs] in trip order, using the same rule as the engine's
/// `splitTripSegments`: a new segment starts after every layover exceeding
/// [segmentSplitLayoverMs]; a single-segment trip is all `OUTBOUND`, in a
/// multi-segment trip the first run is `OUTBOUND`, the last `HOMEBOUND`,
/// and every middle run `STOPOVER`. Empty input yields an empty list.
///
/// Canceled legs are excluded by callers before calling this: the builder
/// labels them `CANCELED` (badged/struck on their row) and the solver
/// excludes them from its input likewise — a canceled leg never contributes
/// a segment (C1).
List<String> segmentLabelsForLegs(List<ResolvedLeg> legs) {
  if (legs.isEmpty) {
    return const [];
  }
  final runOfLeg = <int>[];
  var runIndex = 0;
  for (var i = 0; i < legs.length; i++) {
    if (i > 0 && legs[i].depUtcMs - legs[i - 1].arrUtcMs > segmentSplitLayoverMs) {
      runIndex++;
    }
    runOfLeg.add(runIndex);
  }
  final runCount = runIndex + 1;
  return [
    for (final run in runOfLeg)
      if (runCount == 1 || run == 0)
        'OUTBOUND'
      else if (run == runCount - 1)
        'HOMEBOUND'
      else
        'STOPOVER',
  ];
}

/// Human status label for the trips list: the CHECK values are shown in
/// title case so the list never renders a raw enum. Unknown values fall
/// back to the raw string.
String _tripStatusLabel(String status) {
  return switch (status) {
    'DRAFT' => 'Draft',
    'UPCOMING' => 'Upcoming',
    'ACTIVE' => 'Active',
    'COMPLETED' => 'Completed',
    _ => status,
  };
}

/// Reactive trips list for the `/trips` route: soft-deleted trips are
/// already excluded by [TripRepository.watchActiveTrips].
final tripsListProvider = StreamProvider<List<Trip>>(
  (ref) => ref.watch(tripRepositoryProvider).watchActiveTrips(),
);

/// Trips list (Task 9, replaces the placeholder): every active trip, newest
/// edits first-class via the watch stream, plus the `trips_create` entry
/// point into the builder. Tapping a trip opens it for editing.
class TripsListScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tripsAsync = ref.watch(tripsListProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Trips')),
      body: tripsAsync.when(
        data: (trips) => Column(
          children: [
            Expanded(
              child: trips.isEmpty
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('No trips yet'),
                          SizedBox(height: 8),
                          Text('Create a trip to generate your first plan.'),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: trips.length,
                      itemBuilder: (context, index) {
                        final trip = trips[index];
                        return ListTile(
                          title: Text(trip.title),
                          subtitle: Text(
                            '${_tripStatusLabel(trip.status)} · Home ${trip.homeIanaTz}',
                          ),
                          onTap: () => context.push('/trips/${trip.id}'),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Semantics(
                identifier: 'trips_create',
                child: FilledButton(
                  onPressed: () => context.push('/trips/new'),
                  child: const Text('Create trip'),
                ),
              ),
            ),
          ],
        ),
        loading: () => const Center(child: Text('Loading trips…')),
        error: (error, stackTrace) =>
            const Center(child: Text('Could not load trips. Please reopen the app.')),
      ),
    );
  }
}

/// A leg as held by the builder before the trip is written: the resolved
/// dual-store leg plus its optional carrier/flight number, its persisted id
/// (null for a newly added leg) and its persisted status. Status and id are
/// carried through load → save verbatim (C1): a leg canceled in the
/// disruption modal stays CANCELED across a builder save — the builder never
/// implicitly resurrects it (un-cancel happens only via the disruption
/// modal's explicit restore).
final class _SavedLeg {
  const new({
    required this.resolved,
    this.carrierIata,
    this.flightNumber,
    this.id,
    this.status = 'SCHEDULED',
  });

  final ResolvedLeg resolved;
  final String? carrierIata;
  final String? flightNumber;
  final String? id;

  /// SCHEDULED | DELAYED | CANCELED (persisted leg status).
  final String status;
}

/// Create/edit trip screen (FR-03/FR-04/FR-05): title + home IANA timezone,
/// 1–12 offline legs built one at a time through [LegForm] (each leg must
/// pass `validateLeg` — DST gaps rejected, ambiguous times explicitly
/// chosen — before it joins the saved list), a segment preview computed
/// from the saved legs' layovers, and one transactional save through
/// [TripRepository] (create inserts trip+legs; edit replaces the leg set).
///
/// The home timezone defaults to the device zone when it reports an IANA
/// name, else `UTC` (the profile schema carries no home-tz field), and is
/// always editable. `trip_generate_plan` navigates to the plan route
/// (`/trips/:id/plan`, Task 10) for an already-saved trip; that screen
/// presents the generate-confirm sheet when no current plan exists.
class TripBuilderScreen extends ConsumerStatefulWidget {
  const new({this.tripId, super.key});

  /// Null creates a new trip; otherwise edits the trip with this id.
  final String? tripId;

  @override
  ConsumerState<TripBuilderScreen> createState() => _TripBuilderScreenState();
}

class _TripBuilderScreenState extends ConsumerState<TripBuilderScreen> {
  final _titleController = TextEditingController();
  final _homeTzController = TextEditingController();

  String? _profileId;
  String? _status;
  bool _loading = true;
  bool _tripMissing = false;
  bool _loadError = false;
  bool _saving = false;
  bool _scanning = false;
  bool _showLegForm = false;
  bool _homeTzTouched = false;
  List<_SavedLeg> _savedLegs = const [];
  String? _titleError;
  String? _homeTzError;
  String? _saveError;

  static const _maxLegs = 12;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _titleController.dispose();
    _homeTzController.dispose();
    super.dispose();
  }

  String _defaultHomeTz() {
    final name = DateTime.now().timeZoneName;
    return name.contains('/') ? name : 'UTC';
  }

  Future<List<_SavedLeg>> _savedLegsFromRows(List<FlightLeg> legs, String homeTz) async {
    final airports = ref.read(airportRepositoryProvider);
    final saved = <_SavedLeg>[];
    for (final leg in legs) {
      final origin = await airports.byIata(leg.originIata);
      final dest = await airports.byIata(leg.destIata);
      saved.add(
        _SavedLeg(
          id: leg.id,
          status: leg.status,
          carrierIata: leg.carrierIata,
          flightNumber: leg.flightNumber,
          resolved: ResolvedLeg(
            originIata: leg.originIata,
            destIata: leg.destIata,
            depIanaTz: origin?.ianaTimezone ?? homeTz,
            depWall: leg.depLocalWall,
            arrIanaTz: dest?.ianaTimezone ?? homeTz,
            arrWall: leg.arrLocalWall,
            depUtcMs: leg.depUtcMs,
            arrUtcMs: leg.arrUtcMs,
            depTzOffsetMin: leg.depTzOffsetMin,
            arrTzOffsetMin: leg.arrTzOffsetMin,
            tzdataVersion: leg.tzdataVersion,
          ),
        ),
      );
    }
    return saved;
  }

  /// Loads profile (+ trip/legs when editing). Any repository failure
  /// lands in [_loadError] instead of escaping unhandled and leaving the
  /// loading placeholder up forever; the error UI offers retry/back.
  Future<void> _load() async {
    try {
      final profile = await ref.read(profileRepositoryProvider).getSingle();
      if (!mounted) {
        return;
      }
      final id = widget.tripId;
      if (id == null) {
        setState(() {
          _profileId = profile?.id;
          _homeTzController.text = _defaultHomeTz();
          _loading = false;
        });
        return;
      }
      final trips = ref.read(tripRepositoryProvider);
      final trip = await trips.getById(id);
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
      final legs = await trips.getLegsForTrip(id);
      final saved = await _savedLegsFromRows(legs, trip.homeIanaTz);
      if (!mounted) {
        return;
      }
      setState(() {
        _profileId = profile?.id;
        _status = trip.status;
        _titleController.text = trip.title;
        _homeTzController.text = trip.homeIanaTz;
        _savedLegs = saved;
        _loading = false;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _loadError = true;
        _loading = false;
      });
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    unawaited(_load());
  }

  void _onLegSaved(ResolvedLeg leg, String? carrierIata, String? flightNumber) {
    // UI-10: on iOS the device zone name is not IANA, so an untouched home
    // field defaults to UTC. The first saved leg's origin airport is a
    // better default, but only for a new trip, while the user has not
    // edited the field, and before any leg exists. In edit mode the loaded
    // trip's home timezone is already meaningful: never auto-replace it,
    // even after its legs are removed and re-added.
    final fillHomeTz = widget.tripId == null && _savedLegs.isEmpty && !_homeTzTouched;
    setState(() {
      _savedLegs = [
        ..._savedLegs,
        _SavedLeg(resolved: leg, carrierIata: carrierIata, flightNumber: flightNumber),
      ];
      _showLegForm = false;
      _saveError = null;
    });
    if (fillHomeTz) {
      unawaited(_fillHomeTzFromOrigin(leg.originIata));
    }
  }

  /// Sets the home timezone from [originIata]'s airport when it is known
  /// and the field is still untouched (it may have been edited while the
  /// lookup was in flight).
  Future<void> _fillHomeTzFromOrigin(String originIata) async {
    final airport = await ref.read(airportRepositoryProvider).byIata(originIata);
    if (!mounted || airport == null || _homeTzTouched) {
      return;
    }
    setState(() {
      _homeTzController.text = airport.ianaTimezone;
      _homeTzError = null;
    });
  }

  void _removeLeg(int index) {
    setState(() {
      _savedLegs = [..._savedLegs]..removeAt(index);
    });
  }

  /// Captures or picks a ticket, runs on-device OCR, parses candidate legs
  /// and opens the review sheet. Every failure path lands in [_saveError]
  /// without touching [_savedLegs]; cancel is a silent no-op.
  Future<void> _scanTicket() =>
      _runOcr(() => ref.read(ticketOcrServiceProvider).captureAndRecognize());

  /// Picks a ticket PDF or image through the system document picker and runs
  /// the same OCR review flow as [_scanTicket].
  Future<void> _uploadTicket() =>
      _runOcr(() => ref.read(ticketOcrServiceProvider).pickAndRecognize());

  /// Debug-only entry point over the committed sample pool: lists the samples
  /// in a sheet, materializes the chosen one to a temp file, runs it through
  /// the real [TicketOcrService.recognizeFile] path and deletes the temp file
  /// afterwards (success or failure).
  Future<void> _openOcrSamples() async {
    final List<OcrSample> samples;
    try {
      samples = await loadOcrSamples();
    } on Object {
      if (mounted) {
        setState(() {
          _saveError = _unavailableScanMessage('could not load the OCR sample pool');
        });
      }
      return;
    }
    if (!mounted) {
      return;
    }
    final sample = await showModalBottomSheet<OcrSample>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('OCR samples')),
            for (final entry in samples)
              Semantics(
                identifier: entry.id,
                child: ListTile(
                  title: Text(entry.file),
                  subtitle: Text(entry.mime),
                  onTap: () => Navigator.of(sheetContext).pop(entry),
                ),
              ),
          ],
        ),
      ),
    );
    if (sample == null || !mounted) {
      return;
    }
    await _runOcr(() async {
      final File file;
      try {
        file = await materializeOcrSample(sample);
      } on Object {
        return const TicketOcrUnavailable('could not materialize the sample file');
      }
      try {
        return await ref.read(ticketOcrServiceProvider).recognizeFile(file.path);
      } finally {
        final dir = file.parent;
        if (dir.existsSync()) {
          dir.deleteSync(recursive: true);
        }
      }
    });
  }

  Future<void> _runOcr(Future<TicketOcrResult> Function() request) async {
    if (_scanning) {
      return;
    }
    setState(() {
      _scanning = true;
      _saveError = null;
    });
    try {
      final result = await request();
      if (!mounted) {
        return;
      }
      switch (result) {
        case TicketOcrCancelled():
          return;
        case TicketOcrPermissionDenied():
          setState(() {
            _saveError =
                'Camera permission is needed to scan a ticket. '
                'You can still add legs manually.';
          });
        case TicketOcrUnavailable(:final reason):
          setState(() {
            _saveError = _unavailableScanMessage(reason);
          });
        case TicketOcrSuccess(:final rawText):
          await _openScanReview(rawText);
      }
    } on Object {
      if (mounted) {
        setState(() {
          _saveError = 'Ticket scanning failed. Please try again or add the leg manually.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  String _unavailableScanMessage(String? reason) {
    final trimmed = reason?.trim();
    final detail = trimmed == null || trimmed.isEmpty ? '' : ' ($trimmed)';
    return 'Ticket scanning is unavailable on this device$detail. '
        'You can still add legs manually.';
  }

  Future<void> _openScanReview(String rawText) async {
    // The parser reads year/month/day as local calendar fields, so resolve
    // the injected UTC instant to the device's local calendar here.
    final candidates = await parseTicketText(
      rawText,
      ref.read(airportRepositoryProvider),
      DateTime.fromMillisecondsSinceEpoch(ref.read(nowUtcMsProvider)()).toLocal(),
    );
    if (!mounted) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => TicketScanReviewSheet(
        rawText: rawText,
        initialCandidates: candidates,
        maxSelectableCount: _maxLegs - _savedLegs.length,
        onAddLegs: _appendScannedLegs,
        onEnterManually: _enterManualFromScan,
      ),
    );
  }

  void _appendScannedLegs(List<ScannedLegSelection> selections) {
    if (!mounted) {
      return;
    }
    final remaining = _maxLegs - _savedLegs.length;
    if (remaining <= 0) {
      return;
    }
    final additions = [
      for (final selection in selections.take(remaining))
        _SavedLeg(
          resolved: selection.resolved,
          carrierIata: selection.carrierIata,
          flightNumber: selection.flightNumber,
        ),
    ];
    if (additions.isEmpty) {
      return;
    }
    // UI-10: mirror manual leg entry — the first saved leg on a new trip
    // supplies the home timezone while the field is still untouched.
    final fillHomeTz = widget.tripId == null && _savedLegs.isEmpty && !_homeTzTouched;
    final firstOrigin = additions.first.resolved.originIata;
    setState(() {
      _savedLegs = [..._savedLegs, ...additions];
      _saveError = null;
    });
    if (fillHomeTz) {
      unawaited(_fillHomeTzFromOrigin(firstOrigin));
    }
  }

  void _enterManualFromScan() {
    if (!mounted) {
      return;
    }
    if (_showLegForm || _savedLegs.length >= _maxLegs) {
      return;
    }
    setState(() {
      _showLegForm = true;
      _saveError = null;
    });
  }

  bool _isUnknownZone(String tz) {
    final resolution = resolveWall(ianaTz: tz, wallIso: '2026-01-01T12:00');
    return resolution is InvalidTime && resolution.error == WallTimeError.unknownTimezone;
  }

  /// Writes the trip (+legs) through [TripRepository]: create inserts,
  /// edit replaces the leg set. Caller ([_saveTrip]) owns busy/error state.
  Future<void> _persistTrip(String title, String homeTz, String profileId) async {
    final legUpserts = [
      for (var i = 0; i < _savedLegs.length; i++)
        LegUpsert(
          id: _savedLegs[i].id,
          legOrder: i,
          resolved: _savedLegs[i].resolved,
          carrierIata: _savedLegs[i].carrierIata,
          flightNumber: _savedLegs[i].flightNumber,
          status: _savedLegs[i].status,
        ),
    ];
    final repository = ref.read(tripRepositoryProvider);
    final id = widget.tripId;
    if (id == null) {
      await repository.createTrip(
        TripUpsert(profileId: profileId, title: title, status: 'UPCOMING', homeIanaTz: homeTz),
        legs: legUpserts,
      );
    } else {
      await repository.updateTrip(
        id,
        TripUpsert(
          profileId: profileId,
          title: title,
          status: _status ?? 'UPCOMING',
          homeIanaTz: homeTz,
        ),
        legs: legUpserts,
      );
    }
  }

  Future<void> _saveTrip() async {
    if (_saving) {
      return;
    }
    // An open leg form holds an unvalidated, possibly half-typed leg:
    // saving now would silently discard it, so block until it is
    // finished (leg_save) or cancelled.
    if (_showLegForm) {
      setState(() => _saveError = 'Finish or cancel the current leg before saving the trip.');
      return;
    }
    final title = _titleController.text.trim();
    final homeTz = _homeTzController.text.trim();
    final titleError = title.isEmpty ? 'Enter a trip title' : null;
    final homeError = homeTz.isEmpty || _isUnknownZone(homeTz)
        ? 'Enter a valid IANA timezone (e.g. Asia/Kolkata)'
        : null;
    final legsError = _savedLegs.isEmpty ? 'Add at least one flight leg' : null;
    if (titleError != null || homeError != null || legsError != null) {
      setState(() {
        _titleError = titleError;
        _homeTzError = homeError;
        _saveError = legsError;
      });
      return;
    }
    final profileId = _profileId;
    if (profileId == null) {
      setState(() => _saveError = 'Set up your profile first, then save the trip.');
      return;
    }
    // Busy from here: the button disables (and this guard ignores any
    // second tap) so a double-tap cannot create duplicate trips.
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await _persistTrip(title, homeTz, profileId);
    } on Object {
      if (mounted) {
        setState(() => _saveError = 'Could not save trip. Please try again.');
      }
      return;
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
    if (!mounted) {
      return;
    }
    context.go('/trips');
  }

  /// Per-leg display labels: segment labels computed over the non-canceled
  /// legs only; canceled legs are labeled `CANCELED` and excluded from the
  /// segment computation (mirroring solver exclusion, C1).
  List<String> _displayLabels() {
    final activeLabels = segmentLabelsForLegs([
      for (final saved in _savedLegs)
        if (saved.status != 'CANCELED') saved.resolved,
    ]);
    final labels = <String>[];
    var activeIndex = 0;
    for (final saved in _savedLegs) {
      if (saved.status == 'CANCELED') {
        labels.add('CANCELED');
      } else {
        labels.add(activeLabels[activeIndex++]);
      }
    }
    return labels;
  }

  Widget _savedLegCard(int index, String segmentLabel) {
    final saved = _savedLegs[index];
    final leg = saved.resolved;
    final isCanceled = saved.status == 'CANCELED';
    return Semantics(
      identifier: 'saved_leg_$index',
      child: Card(
        child: ListTile(
          title: Text(
            '${leg.originIata} → ${leg.destIata}',
            style: isCanceled ? const TextStyle(decoration: TextDecoration.lineThrough) : null,
          ),
          subtitle: Text('${leg.depWall} → ${leg.arrWall}'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (saved.status == 'DELAYED') const Chip(label: Text('DELAYED')),
              Chip(label: Text(segmentLabel)),
              Semantics(
                identifier: 'leg_remove_$index',
                child: IconButton(
                  tooltip: 'Remove leg',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _removeLeg(index),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: Text('Loading trip…')));
    }
    if (_tripMissing) {
      return const Scaffold(body: Center(child: Text('Trip not found')));
    }
    if (_loadError) {
      return Scaffold(
        appBar: AppBar(title: const Text('Trip builder')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                identifier: 'trip_load_error',
                child: const Text('Could not load this trip.'),
              ),
              const SizedBox(height: 16),
              Semantics(
                identifier: 'trip_load_retry',
                child: FilledButton(onPressed: _retryLoad, child: const Text('Retry')),
              ),
              const SizedBox(height: 8),
              Semantics(
                identifier: 'trip_load_back',
                child: TextButton(
                  onPressed: () => context.go('/trips'),
                  child: const Text('Back to trips'),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final labels = _displayLabels();
    final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);
    final canAddLeg = _savedLegs.length < _maxLegs && !_showLegForm;
    final canScan = canAddLeg && !_scanning;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.tripId == null ? 'New trip' : 'Trip builder'),
        actions: [
          if (kDebugMode)
            Semantics(
              identifier: 'ocr_samples_menu',
              child: IconButton(
                key: const ValueKey('ocr_samples_menu'),
                tooltip: 'OCR samples',
                icon: const Icon(Icons.science_outlined),
                onPressed: _scanning ? null : () => unawaited(_openOcrSamples()),
              ),
            ),
        ],
      ),
      // SingleChildScrollView (not ListView) so every leg card and control
      // is built eagerly: the builder is a form, not a long list, and
      // Maestro/widget tests must be able to find below-fold legs.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              identifier: 'trip_title',
              child: TextFormField(
                key: const ValueKey('trip_title'),
                controller: _titleController,
                decoration: InputDecoration(labelText: 'Trip title', errorText: _titleError),
                onChanged: (_) => setState(() => _titleError = null),
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              identifier: 'trip_home_tz',
              child: TextFormField(
                key: const ValueKey('trip_home_tz'),
                controller: _homeTzController,
                decoration: InputDecoration(
                  labelText: 'Home timezone (IANA)',
                  errorText: _homeTzError,
                ),
                onChanged: (_) => setState(() {
                  _homeTzError = null;
                  _homeTzTouched = true;
                }),
              ),
            ),
            const SizedBox(height: 16),
            if (_savedLegs.isNotEmpty) ...[
              Text('Legs', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              for (var i = 0; i < _savedLegs.length; i++) _savedLegCard(i, labels[i]),
              const SizedBox(height: 12),
            ],
            if (_showLegForm)
              LegForm(
                legNumber: _savedLegs.length + 1,
                onSaved: _onLegSaved,
                onCancel: () => setState(() => _showLegForm = false),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Semantics(
                  identifier: 'trip_add_leg',
                  child: FilledButton(
                    onPressed: canAddLeg ? () => setState(() => _showLegForm = true) : null,
                    child: const Text('Add leg'),
                  ),
                ),
                Semantics(
                  identifier: 'trip_scan_ticket',
                  child: FilledButton(
                    onPressed: canScan ? () => unawaited(_scanTicket()) : null,
                    child: const Text('Scan ticket'),
                  ),
                ),
                Semantics(
                  identifier: 'trip_upload_ticket',
                  child: FilledButton(
                    onPressed: canScan ? () => unawaited(_uploadTicket()) : null,
                    child: const Text('Upload ticket'),
                  ),
                ),
              ],
            ),
            if (_savedLegs.length >= _maxLegs)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Maximum of 12 legs reached'),
              ),
            if (_saveError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  identifier: 'trip_save_error',
                  child: Text(_saveError!, style: errorStyle),
                ),
              ),
            const SizedBox(height: 24),
            Semantics(
              identifier: 'trip_generate_plan',
              child: FilledButton(
                onPressed: widget.tripId == null
                    ? null
                    : () => context.push('/trips/${widget.tripId}/plan'),
                child: const Text('Generate plan'),
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              identifier: 'trip_save',
              child: FilledButton(
                onPressed: _saving ? null : () => unawaited(_saveTrip()),
                child: const Text('Save trip'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
