import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/core/time/tz_resolver.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';
import 'package:jetlag_manager/data/sync/flight_lookup_service.dart';
import 'package:jetlag_manager/features/trip_builder/flight_lookup_field.dart';
import 'package:material_ui/material_ui.dart';

/// Callback when a leg form validates cleanly: the resolved leg (dual-store
/// wall strings + UTC + offsets + tzdata stamp, FR-04) plus the optional
/// carrier/flight-number typed alongside the lookup fields.
typedef LegSavedCallback = void Function(
  ResolvedLeg leg,
  String? carrierIata,
  String? flightNumber,
);

bool _isLeapYear(int year) => year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

int _daysInMonth(int year, int month) {
  const lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  if (month == 2 && _isLeapYear(year)) {
    return 29;
  }
  return lengths[month - 1];
}

/// Formats a zone offset in minutes as `UTC-04:00` / `UTC+13:45` for the
/// ambiguous-time chooser, where the offset is the whole point of the pick.
String formatUtcOffset(int offsetMin) {
  final sign = offsetMin < 0 ? '-' : '+';
  final absolute = offsetMin.abs();
  final hours = (absolute ~/ 60).toString().padLeft(2, '0');
  final minutes = (absolute % 60).toString().padLeft(2, '0');
  return 'UTC$sign$hours:$minutes';
}

/// One editable flight leg (FR-03/FR-04): IATA autocomplete from the bundled
/// airport DB, wall-clock date/time fields with real pickers, an optional
/// flight lookup, and validation through Task 6's [validateLeg].
///
/// Nothing persists from here: on a clean validation the form calls
/// [LegSavedCallback] with the [ResolvedLeg] and the owning trip builder
/// decides when the whole trip is written (Task 7 repository). Unknown IATA
/// codes and unresolvable wall times are inline field errors and never
/// reach the callback. Ambiguous wall times (DST fall-back) pause the save
/// for an explicit candidate choice, re-validated with that choice.
class LegForm extends ConsumerStatefulWidget {
  const new({
    required this.onSaved,
    required this.onCancel,
    this.legNumber = 1,
    this.initialOriginIata,
    this.initialDestIata,
    this.initialDepWall,
    this.initialArrWall,
    this.initialCarrierIata,
    this.initialFlightNumber,
    this.saveSemanticsId = 'leg_save',
    this.cancelSemanticsId = 'leg_cancel',
    this.saveLabel = 'Save leg',
    this.cancelLabel = 'Cancel leg',
    this.headingLabel,
    super.key,
  });

  final LegSavedCallback onSaved;
  final VoidCallback onCancel;

  /// 1-based position shown in the heading (existing legs + this one).
  final int legNumber;

  /// Prefill values for editing an existing leg (Task 11 disruption modal);
  /// all null for a brand-new leg. IANA zones are re-resolved from the
  /// airport DB at save time, exactly as for a manually entered leg.
  final String? initialOriginIata;
  final String? initialDestIata;
  final String? initialDepWall;
  final String? initialArrWall;
  final String? initialCarrierIata;
  final String? initialFlightNumber;

  /// Semantics identifiers for the form's save/cancel buttons. The trip
  /// builder keeps the defaults; the disruption modal overrides them so its
  /// own apply flow stays unambiguous in tests/Maestro.
  final String saveSemanticsId;
  final String cancelSemanticsId;
  final String saveLabel;
  final String cancelLabel;

  /// Heading override (e.g. "Edit leg 2"); null shows `Flight leg <n>`.
  final String? headingLabel;

  @override
  ConsumerState<LegForm> createState() => _LegFormState();
}

class _LegFormState extends ConsumerState<LegForm> {
  final _originController = TextEditingController();
  final _destController = TextEditingController();
  final _depController = TextEditingController();
  final _arrController = TextEditingController();
  final _carrierController = TextEditingController();
  final _flightNumberController = TextEditingController();
  final _lookupDateController = TextEditingController();

  Airport? _selectedOrigin;
  Airport? _selectedDest;
  List<Airport> _originSuggestions = const [];
  List<Airport> _destSuggestions = const [];
  String? _originError;
  String? _destError;
  String? _depError;
  String? _arrError;
  int? _depChoiceUtcMs;
  int? _arrChoiceUtcMs;

  @override
  void initState() {
    super.initState();
    _originController.text = widget.initialOriginIata ?? '';
    _destController.text = widget.initialDestIata ?? '';
    _depController.text = widget.initialDepWall ?? '';
    _arrController.text = widget.initialArrWall ?? '';
    _carrierController.text = widget.initialCarrierIata ?? '';
    _flightNumberController.text = widget.initialFlightNumber ?? '';
    final now = DateTime.now();
    _lookupDateController.text =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _originController.dispose();
    _destController.dispose();
    _depController.dispose();
    _arrController.dispose();
    _carrierController.dispose();
    _flightNumberController.dispose();
    _lookupDateController.dispose();
    super.dispose();
  }

  Future<void> _refreshSuggestions({required bool isOrigin, required String value}) async {
    final repo = ref.read(airportRepositoryProvider);
    final text = value.trim();
    var suggestions = <Airport>[];
    if (text.isNotEmpty) {
      suggestions = await repo.search(text, limit: 5);
      if (text.length == 3) {
        final byCode = await repo.byIata(text);
        if (byCode != null && !suggestions.any((a) => a.iataCode == byCode.iataCode)) {
          suggestions = [byCode, ...suggestions];
        }
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      if (isOrigin) {
        _originSuggestions = suggestions;
      } else {
        _destSuggestions = suggestions;
      }
    });
  }

  void _onAirportChanged({required bool isOrigin, required String value}) {
    final code = value.trim().toUpperCase();
    setState(() {
      if (isOrigin) {
        _originError = null;
        if (_selectedOrigin != null && _selectedOrigin!.iataCode != code) {
          _selectedOrigin = null;
        }
      } else {
        _destError = null;
        if (_selectedDest != null && _selectedDest!.iataCode != code) {
          _selectedDest = null;
        }
      }
    });
    unawaited(_refreshSuggestions(isOrigin: isOrigin, value: value));
  }

  void _selectAirport({required bool isOrigin, required Airport airport}) {
    setState(() {
      if (isOrigin) {
        _originController.text = airport.iataCode;
        _selectedOrigin = airport;
        _originSuggestions = const [];
        _originError = null;
      } else {
        _destController.text = airport.iataCode;
        _selectedDest = airport;
        _destSuggestions = const [];
        _destError = null;
      }
    });
  }

  Future<({Airport? airport, String? error})> _resolveAirport(
    String text,
    Airport? selected,
  ) async {
    final code = text.trim().toUpperCase();
    if (code.length != 3) {
      return (airport: null, error: 'Enter a 3-letter airport code');
    }
    if (selected != null && selected.iataCode == code) {
      return (airport: selected, error: null);
    }
    final airport = await ref.read(airportRepositoryProvider).byIata(code);
    if (airport == null) {
      return (airport: null, error: 'Unknown airport code $code');
    }
    return (airport: airport, error: null);
  }

  /// Snapshot of everything the lookup result interacts with: the four
  /// manual leg fields AND the query fields (carrier, flight number,
  /// departure date), captured by the lookup field when a lookup starts
  /// (see `FlightLookupField.snapshotLegFields`). The query fields are
  /// part of the token because the leg persists the live carrier/number
  /// at save time — applying a result fetched for a different query
  /// would silently pair route/times from one flight with the carrier
  /// of another.
  String _legSnapshot() => [
    _originController.text,
    _destController.text,
    _depController.text,
    _arrController.text,
    _carrierController.text,
    _flightNumberController.text,
    _lookupDateController.text,
  ].join('|');

  /// Applies a lookup result only when the leg/query fields still match
  /// the snapshot taken at lookup start. Edits made while the lookup was
  /// in flight win: the result is dropped (the lookup field shows a
  /// non-blocking notice) instead of silently clobbering typed values
  /// or mismatching the queried flight.
  bool _applyLookupResult(FlightLookupResult result, String snapshot) {
    if (snapshot != _legSnapshot()) {
      return false;
    }
    setState(() {
      _originController.text = result.originIata;
      _destController.text = result.destIata;
      _depController.text = result.depLocalWall;
      _arrController.text = result.arrLocalWall;
      _selectedOrigin = null;
      _selectedDest = null;
      _originSuggestions = const [];
      _destSuggestions = const [];
      _originError = null;
      _destError = null;
      _depError = null;
      _arrError = null;
      _depChoiceUtcMs = null;
      _arrChoiceUtcMs = null;
    });
    return true;
  }

  void _onWallChanged({required bool departure}) {
    setState(() {
      if (departure) {
        _depError = null;
        _depChoiceUtcMs = null;
      } else {
        _arrError = null;
        _arrChoiceUtcMs = null;
      }
    });
  }

  String _candidateLabel(AmbiguousTime offending, int index) {
    // Invariant: the resolver only returns AmbiguousTime for a well-formed
    // wall time, so the timeline lookup cannot be null here.
    final timelineMs = parseWallTimelineMs(offending.wallIso)!;
    final candidateUtcMs = offending.candidatesUtcMs[index];
    final offsetMin = (timelineMs - candidateUtcMs) ~/ Duration.millisecondsPerMinute;
    return '${offending.wallIso} (${formatUtcOffset(offsetMin)})';
  }

  Future<int?> _chooseAmbiguous({required bool departure, required AmbiguousTime offending}) {
    return showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(departure ? 'Departure time occurs twice' : 'Arrival time occurs twice'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              departure
                  ? 'This departure wall time happens twice in its timezone '
                        '(DST fall-back). Choose the one you mean:'
                  : 'This arrival wall time happens twice in its timezone '
                        '(DST fall-back). Choose the one you mean:',
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < offending.candidatesUtcMs.length; i++)
              Semantics(
                identifier: 'ambiguous_choice_$i',
                child: TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(offending.candidatesUtcMs[i]),
                  child: Text(_candidateLabel(offending, i)),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  void _applyInvalid(LegInvalidReason reason) {
    setState(() {
      switch (reason) {
        case LegInvalidReason.departureNonexistent:
          _depError = 'Departure time does not exist in this timezone (DST gap)';
        case LegInvalidReason.arrivalNonexistent:
          _arrError = 'Arrival time does not exist in this timezone (DST gap)';
        case LegInvalidReason.departureUnresolvable:
          _depError = 'Enter a valid departure date/time (YYYY-MM-DDTHH:mm)';
        case LegInvalidReason.arrivalUnresolvable:
          _arrError = 'Enter a valid arrival date/time (YYYY-MM-DDTHH:mm)';
        case LegInvalidReason.arrivalNotAfterDeparture:
          _arrError = 'Arrival must be after departure';
        case LegInvalidReason.durationTooShort:
          _arrError = 'Flight duration must be at least 20 minutes';
        case LegInvalidReason.durationTooLong:
          _arrError = 'Flight must not exceed 22 hours';
        case LegInvalidReason.departureAmbiguous:
          _depError = 'Departure time is ambiguous — save again to choose.';
        case LegInvalidReason.arrivalAmbiguous:
          _arrError = 'Arrival time is ambiguous — save again to choose.';
      }
    });
  }

  /// Resolves both airport fields (selection cache, else repository
  /// lookup), surfacing unknown/malformed codes as field errors. Returns
  /// null when the save must stop (errors shown, or unmounted mid-lookup).
  Future<(Airport, Airport)?> _resolveAirports() async {
    final origin = await _resolveAirport(_originController.text, _selectedOrigin);
    final dest = await _resolveAirport(_destController.text, _selectedDest);
    if (!mounted) {
      return null;
    }
    if (origin.error != null || dest.error != null) {
      setState(() {
        _originError = origin.error;
        _destError = dest.error;
      });
      return null;
    }
    // Invariant: a null error implies the airport resolved above.
    return (origin.airport!, dest.airport!);
  }

  /// Shows the DST-overlap chooser for one endpoint and records the pick.
  /// Returns null when the user cancels (field error set) or the form
  /// unmounted while the dialog was up — either way the save stops.
  Future<int?> _pickAmbiguous({required bool departure, required AmbiguousTime offending}) async {
    final choice = await _chooseAmbiguous(departure: departure, offending: offending);
    if (!mounted || choice != null) {
      return choice;
    }
    setState(() {
      if (departure) {
        _depError = 'Choose which departure time you meant.';
      } else {
        _arrError = 'Choose which arrival time you meant.';
      }
    });
    return null;
  }

  /// Maps one [Invalid] validation outcome: ambiguous endpoints retry
  /// validation with the user's choice folded into the returned choices;
  /// every other reason becomes a field error via [_applyInvalid].
  Future<({int? depChoice, int? arrChoice, bool retry})> _handleInvalid({
    required LegInvalidReason reason,
    required TzResolution? offending,
    required int? depChoice,
    required int? arrChoice,
  }) async {
    if (reason == LegInvalidReason.departureAmbiguous && offending is AmbiguousTime) {
      final choice = await _pickAmbiguous(departure: true, offending: offending);
      if (choice == null) {
        return (depChoice: depChoice, arrChoice: arrChoice, retry: false);
      }
      _depChoiceUtcMs = choice;
      return (depChoice: choice, arrChoice: arrChoice, retry: true);
    }
    if (reason == LegInvalidReason.arrivalAmbiguous && offending is AmbiguousTime) {
      final choice = await _pickAmbiguous(departure: false, offending: offending);
      if (choice == null) {
        return (depChoice: depChoice, arrChoice: arrChoice, retry: false);
      }
      _arrChoiceUtcMs = choice;
      return (depChoice: depChoice, arrChoice: choice, retry: true);
    }
    _applyInvalid(reason);
    return (depChoice: depChoice, arrChoice: arrChoice, retry: false);
  }

  /// Runs [validateLeg], pausing for DST-overlap choices until the leg
  /// validates or the user aborts; returns the resolved leg or null.
  Future<ResolvedLeg?> _validateWithRecovery(Airport origin, Airport dest) async {
    var depChoice = _depChoiceUtcMs;
    var arrChoice = _arrChoiceUtcMs;
    while (true) {
      final result = validateLeg(
        originIata: origin.iataCode,
        destIata: dest.iataCode,
        depIanaTz: origin.ianaTimezone,
        depLocalWall: _depController.text.trim(),
        arrIanaTz: dest.ianaTimezone,
        arrLocalWall: _arrController.text.trim(),
        depAmbiguousChoiceUtcMs: depChoice,
        arrAmbiguousChoiceUtcMs: arrChoice,
      );
      switch (result) {
        case Valid(:final leg):
          return leg;
        case Invalid(:final reason, :final offending):
          final outcome = await _handleInvalid(
            reason: reason,
            offending: offending,
            depChoice: depChoice,
            arrChoice: arrChoice,
          );
          if (!mounted || !outcome.retry) {
            return null;
          }
          depChoice = outcome.depChoice;
          arrChoice = outcome.arrChoice;
      }
    }
  }

  Future<void> _save() async {
    final airports = await _resolveAirports();
    if (airports == null || !mounted) {
      return;
    }
    final leg = await _validateWithRecovery(airports.$1, airports.$2);
    if (leg == null || !mounted) {
      return;
    }
    final carrier = _carrierController.text.trim().toUpperCase();
    final number = _flightNumberController.text.trim();
    widget.onSaved(leg, carrier.isEmpty ? null : carrier, number.isEmpty ? null : number);
  }

  ({int y, int mo, int d, int h, int mi})? _parseComponents(String wall) {
    final parts = wall.trim().split('T');
    if (parts.length != 2) {
      return null;
    }
    final dateParts = parts[0].split('-');
    final timeParts = parts[1].split(':');
    final year = dateParts.length == 3 ? int.tryParse(dateParts[0]) : null;
    final month = dateParts.length == 3 ? int.tryParse(dateParts[1]) : null;
    final day = dateParts.length == 3 ? int.tryParse(dateParts[2]) : null;
    final hour = timeParts.length == 2 ? int.tryParse(timeParts[0]) : null;
    final minute = timeParts.length == 2 ? int.tryParse(timeParts[1]) : null;
    if (year == null || month == null || day == null || hour == null || minute == null) {
      return null;
    }
    // Range-validate before any picker use: `TimeOfDay` requires
    // 0–23 / 0–59 and `DateTime` silently rolls out-of-range fields over
    // (month 13 → next January), so a typo like `99:99` must read as
    // "no usable value" here, never reach a picker.
    if (month < 1 || month > 12 || day < 1 || day > _daysInMonth(year, month)) {
      return null;
    }
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      return null;
    }
    return (y: year, mo: month, d: day, h: hour, mi: minute);
  }

  DateTime _clampDate(DateTime date) {
    final first = DateTime(2000);
    final last = DateTime(2100, 12, 31);
    if (date.isBefore(first)) {
      return first;
    }
    if (date.isAfter(last)) {
      return last;
    }
    return date;
  }

  String _formatWall(DateTime date, TimeOfDay time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year.toString().padLeft(4, '0')}-${two(date.month)}-${two(date.day)}'
        'T${two(time.hour)}:${two(time.minute)}';
  }

  /// Opens the date+time pickers seeded from the field's current value.
  /// When the typed value is unusable (malformed or out of range — see
  /// [_parseComponents]), the seed falls back to the other endpoint's
  /// parsed value so the user fixes a typo from a sane starting point;
  /// with neither usable it falls back to today at 12:00.
  Future<void> _pickWall({required bool departure}) async {
    final controller = departure ? _depController : _arrController;
    final other = departure ? _arrController : _depController;
    final current = _parseComponents(controller.text) ?? _parseComponents(other.text);
    final initialDate = _clampDate(
      current == null ? DateTime.now() : DateTime(current.y, current.mo, current.d),
    );
    final date = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) {
      return;
    }
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current?.h ?? 12, minute: current?.mi ?? 0),
    );
    if (time == null || !mounted) {
      return;
    }
    setState(() {
      controller.text = _formatWall(date, time);
      if (departure) {
        _depError = null;
        _depChoiceUtcMs = null;
      } else {
        _arrError = null;
        _arrChoiceUtcMs = null;
      }
    });
  }

  bool _isBeyondTzdataHorizon(String wall) {
    final text = wall.trim();
    final year = text.length >= 4 ? int.tryParse(text.substring(0, 4)) : null;
    return year != null && year > 2037;
  }

  Widget _airportField({required bool isOrigin}) {
    final controller = isOrigin ? _originController : _destController;
    final id = isOrigin ? 'leg_origin' : 'leg_dest';
    final suggestions = isOrigin ? _originSuggestions : _destSuggestions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          identifier: id,
          child: TextFormField(
            key: ValueKey(id),
            controller: controller,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: isOrigin ? 'Origin (IATA)' : 'Destination (IATA)',
              errorText: isOrigin ? _originError : _destError,
              hintText: 'e.g. BLR',
            ),
            onChanged: (value) => _onAirportChanged(isOrigin: isOrigin, value: value),
          ),
        ),
        for (final airport in suggestions)
          Semantics(
            identifier: '${id}_suggestion_${airport.iataCode}',
            child: ListTile(
              dense: true,
              title: Text('${airport.iataCode} · ${airport.city}'),
              subtitle: Text(airport.name),
              onTap: () => _selectAirport(isOrigin: isOrigin, airport: airport),
            ),
          ),
      ],
    );
  }

  Widget _wallField({required bool departure}) {
    final controller = departure ? _depController : _arrController;
    final id = departure ? 'leg_dep_wall' : 'leg_arr_wall';
    return Row(
      children: [
        Expanded(
          child: Semantics(
            identifier: id,
            child: TextFormField(
              key: ValueKey(id),
              controller: controller,
              decoration: InputDecoration(
                labelText: departure ? 'Departure (origin local)' : 'Arrival (destination local)',
                hintText: 'YYYY-MM-DDTHH:mm',
                errorText: departure ? _depError : _arrError,
              ),
              onChanged: (_) => _onWallChanged(departure: departure),
            ),
          ),
        ),
        Semantics(
          identifier: departure ? 'leg_dep_picker' : 'leg_arr_picker',
          child: IconButton(
            tooltip: departure ? 'Pick departure date and time' : 'Pick arrival date and time',
            icon: const Icon(Icons.schedule),
            onPressed: () => unawaited(_pickWall(departure: departure)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final beyondHorizon =
        _isBeyondTzdataHorizon(_depController.text) || _isBeyondTzdataHorizon(_arrController.text);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.headingLabel ?? 'Flight leg ${widget.legNumber}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            FlightLookupField(
              carrierController: _carrierController,
              flightNumberController: _flightNumberController,
              depDateController: _lookupDateController,
              snapshotLegFields: _legSnapshot,
              onResult: _applyLookupResult,
            ),
            const SizedBox(height: 16),
            Text('Or enter it manually', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            _airportField(isOrigin: true),
            const SizedBox(height: 12),
            _airportField(isOrigin: false),
            const SizedBox(height: 12),
            _wallField(departure: true),
            const SizedBox(height: 12),
            _wallField(departure: false),
            if (beyondHorizon)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  identifier: 'tzdata_horizon_note',
                  child: Text(
                    'Dates after 2037 resolve at a fixed offset (bundled tzdata horizon).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Semantics(
                  identifier: widget.cancelSemanticsId,
                  child: TextButton(onPressed: widget.onCancel, child: Text(widget.cancelLabel)),
                ),
                const SizedBox(width: 8),
                Semantics(
                  identifier: widget.saveSemanticsId,
                  child: FilledButton(
                    onPressed: () => unawaited(_save()),
                    child: Text(widget.saveLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
