import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/features/trip_builder/leg_form.dart';
import 'package:jetlag_manager/features/trip_builder/ticket_text_parser.dart';
import 'package:material_ui/material_ui.dart';

/// One selected leg from the scan review sheet, ready to append to a trip.
typedef ScannedLegSelection = ({ResolvedLeg resolved, String? carrierIata, String? flightNumber});

const String _statusReady = 'Ready';
const String _statusNeedsReview = 'Needs review';
const String _statusInvalid = 'Incomplete / Invalid';

/// Human-readable badge label for an inferred parser field.
String inferredFieldLabel(InferredField field, {String? depLocalWall, String? arrLocalWall}) =>
    switch (field) {
      InferredField.depYear => 'Year inferred',
      InferredField.arrYear => 'Arrival year inferred',
      InferredField.arrDateOffset => _arrivalOffsetLabel(depLocalWall, arrLocalWall),
      InferredField.carrierOrFlight => 'Flight check',
      InferredField.route => 'Route check',
    };

String _arrivalOffsetLabel(String? depLocalWall, String? arrLocalWall) {
  final days = _arrivalDateOffsetDays(depLocalWall, arrLocalWall);
  if (days == null || days <= 0) {
    return 'Arrival date inferred';
  }
  final unit = days == 1 ? 'day' : 'days';
  return '+$days $unit inferred';
}

int? _arrivalDateOffsetDays(String? depLocalWall, String? arrLocalWall) {
  final depDate = _wallDate(depLocalWall);
  final arrDate = _wallDate(arrLocalWall);
  if (depDate == null || arrDate == null) {
    return null;
  }
  return arrDate.difference(depDate).inDays;
}

DateTime? _wallDate(String? wall) {
  if (wall == null) {
    return null;
  }
  final datePart = wall.trim().split('T').first;
  final parts = datePart.split('-');
  if (parts.length != 3) {
    return null;
  }
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) {
    return null;
  }
  return DateTime.utc(year, month, day);
}

/// Human-readable explanation for a failed leg validation.
String legInvalidReasonMessage(LegInvalidReason reason) => switch (reason) {
  LegInvalidReason.departureNonexistent =>
    'Departure time does not exist in this timezone (DST gap)',
  LegInvalidReason.departureAmbiguous => 'Departure time is ambiguous (DST overlap)',
  LegInvalidReason.departureUnresolvable => 'Invalid departure date/time',
  LegInvalidReason.arrivalNonexistent => 'Arrival time does not exist in this timezone (DST gap)',
  LegInvalidReason.arrivalAmbiguous => 'Arrival time is ambiguous (DST overlap)',
  LegInvalidReason.arrivalUnresolvable => 'Invalid arrival date/time',
  LegInvalidReason.arrivalNotAfterDeparture => 'Arrival must be after departure',
  LegInvalidReason.durationTooShort => 'Flight duration must be at least 20 minutes',
  LegInvalidReason.durationTooLong => 'Flight must not exceed 22 hours',
};

/// Review UI for OCR-extracted flight legs.
///
/// Validates every candidate against the bundled airport DB and `validateLeg`,
/// lets the user pick legs (bounded by [maxSelectableCount]), edit any row via
/// the existing [LegForm], inspect the raw OCR text, and hand the chosen legs
/// to [onAddLegs]. Invalid or incomplete rows stay unchecked and disabled
/// until edited.
///
/// The sheet dismisses itself via `Navigator.maybePop` after a successful add
/// (calling [onAddLegs] exactly once), cancel, or manual-entry request, so a
/// host presenting it in a modal route does not need to pop it in callback.
class TicketScanReviewSheet extends ConsumerStatefulWidget {
  const new({
    required this.rawText,
    required this.initialCandidates,
    required this.maxSelectableCount,
    required this.onAddLegs,
    this.onEnterManually,
    super.key,
  });

  final String rawText;
  final List<ParsedLegCandidate> initialCandidates;
  final int maxSelectableCount;
  final void Function(List<ScannedLegSelection> legs) onAddLegs;
  final VoidCallback? onEnterManually;

  @override
  ConsumerState<TicketScanReviewSheet> createState() => _TicketScanReviewSheetState();
}

class _TicketScanReviewSheetState extends ConsumerState<TicketScanReviewSheet> {
  bool _validating = false;
  bool _submitted = false;
  List<_ReviewRow>? _rows;
  int? _editingIndex;

  @override
  void initState() {
    super.initState();
    if (widget.initialCandidates.isEmpty) {
      _rows = const [];
    } else {
      _validating = true;
      unawaited(_validateCandidates());
    }
  }

  int get _selectedCount {
    final rows = _rows;
    if (rows == null) {
      return 0;
    }
    return rows.where((row) => row.selected && row.isValid).length;
  }

  Future<void> _validateCandidates() async {
    final rows = <_ReviewRow>[];
    try {
      final repository = ref.read(airportRepositoryProvider);
      for (final candidate in widget.initialCandidates) {
        rows.add(await _validateCandidateResilient(candidate, repository));
      }
    } on Object {
      while (rows.length < widget.initialCandidates.length) {
        final candidate = widget.initialCandidates[rows.length];
        rows.add(_baseRow(candidate).withError('Validation failed. Enter this leg manually.'));
      }
    }
    if (!mounted) {
      return;
    }
    var selectedCount = 0;
    final initialized = <_ReviewRow>[];
    for (final row in rows) {
      final select = row.isValid && selectedCount < widget.maxSelectableCount;
      if (select) {
        selectedCount++;
      }
      initialized.add(row.withSelected(selected: select));
    }
    setState(() {
      _rows = initialized;
      _validating = false;
    });
  }

  Future<_ReviewRow> _validateCandidateResilient(
    ParsedLegCandidate candidate,
    AirportRepository repository,
  ) async {
    try {
      return await _validateCandidate(candidate, repository);
    } on Object {
      return _baseRow(candidate)
          .withError('Validation failed. Try again or enter this leg manually.');
    }
  }

  _ReviewRow _baseRow(ParsedLegCandidate candidate) {
    return _ReviewRow(
      originIata: _normalizeCode(candidate.originIata),
      destIata: _normalizeCode(candidate.destIata),
      depLocalWall: candidate.depLocalWall?.trim(),
      arrLocalWall: candidate.arrLocalWall?.trim(),
      carrierIata: _normalizeCarrier(candidate.carrierIata),
      flightNumber: _normalizeOptionalText(candidate.flightNumber),
      inferredFields: candidate.inferredFields,
    );
  }

  Future<_ReviewRow> _validateCandidate(
    ParsedLegCandidate candidate,
    AirportRepository repository,
  ) async {
    final originCode = _normalizeCode(candidate.originIata);
    final destCode = _normalizeCode(candidate.destIata);
    final depWall = candidate.depLocalWall?.trim();
    final arrWall = candidate.arrLocalWall?.trim();
    var row = _baseRow(candidate);
    if (originCode == null) {
      return row.withError('Missing origin airport');
    }
    if (destCode == null) {
      return row.withError('Missing destination airport');
    }
    final origin = await repository.byIata(originCode);
    if (origin == null) {
      return row.withError('Unknown origin airport $originCode');
    }
    final dest = await repository.byIata(destCode);
    if (dest == null) {
      return row.withError('Unknown destination airport $destCode');
    }
    if (depWall == null || depWall.isEmpty) {
      return row.withError('Missing departure date/time');
    }
    if (arrWall == null || arrWall.isEmpty) {
      return row.withError('Missing arrival date/time');
    }
    final result = validateLeg(
      originIata: origin.iataCode,
      destIata: dest.iataCode,
      depIanaTz: origin.ianaTimezone,
      depLocalWall: depWall,
      arrIanaTz: dest.ianaTimezone,
      arrLocalWall: arrWall,
    );
    row = row.copyWithOriginDest(originIata: origin.iataCode, destIata: dest.iataCode);
    return switch (result) {
      Valid(:final leg) => row.withResolved(leg),
      Invalid(:final reason) => row.withError(legInvalidReasonMessage(reason)),
    };
  }

  bool _canToggle(int index) {
    final rows = _rows;
    if (rows == null || index < 0 || index >= rows.length) {
      return false;
    }
    final row = rows[index];
    if (!row.isValid) {
      return false;
    }
    return row.selected || _selectedCount < widget.maxSelectableCount;
  }

  void _setSelected(int index, {required bool selected}) {
    final rows = _rows;
    if (rows == null || index < 0 || index >= rows.length) {
      return;
    }
    final row = rows[index];
    if (!row.isValid) {
      return;
    }
    if (selected && !row.selected && _selectedCount >= widget.maxSelectableCount) {
      return;
    }
    final updated = [...rows];
    updated[index] = row.withSelected(selected: selected);
    setState(() => _rows = updated);
  }

  void _openEditor(int index) {
    setState(() => _editingIndex = index);
  }

  void _closeEditor() {
    setState(() => _editingIndex = null);
  }

  void _onEdited(int index, ResolvedLeg leg, String? carrierIata, String? flightNumber) {
    final rows = _rows;
    if (rows == null || index < 0 || index >= rows.length) {
      return;
    }
    final current = rows[index];
    final select = current.selected || _selectedCount < widget.maxSelectableCount;
    final replacement = _ReviewRow(
      originIata: leg.originIata,
      destIata: leg.destIata,
      depLocalWall: leg.depWall,
      arrLocalWall: leg.arrWall,
      carrierIata: _normalizeCarrier(carrierIata),
      flightNumber: _normalizeOptionalText(flightNumber),
      inferredFields: const {},
      resolved: leg,
      selected: select,
    );
    final updated = [...rows];
    updated[index] = replacement;
    setState(() {
      _rows = updated;
      _editingIndex = null;
    });
  }

  void _addSelected() {
    if (_submitted) {
      return;
    }
    final rows = _rows;
    if (rows == null) {
      return;
    }
    final selections = <ScannedLegSelection>[];
    for (final row in rows) {
      if (selections.length >= widget.maxSelectableCount) {
        break;
      }
      final resolved = row.resolved;
      if (row.selected && resolved != null) {
        selections.add((
          resolved: resolved,
          carrierIata: row.carrierIata,
          flightNumber: row.flightNumber,
        ));
      }
    }
    if (selections.isEmpty) {
      return;
    }
    setState(() => _submitted = true);
    widget.onAddLegs(selections);
    if (mounted) {
      Navigator.maybePop(context).ignore();
    }
  }

  void _cancel() {
    Navigator.maybePop(context).ignore();
  }

  void _enterManually() {
    widget.onEnterManually?.call();
    Navigator.maybePop(context).ignore();
  }

  @override
  Widget build(BuildContext context) {
    if (_validating) {
      return const SafeArea(
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 3)),
              ],
            ),
          ),
        ),
      );
    }
    final rows = _rows ?? const <_ReviewRow>[];
    if (rows.isEmpty) {
      return _buildEmptyState(context);
    }
    final editingIndex = _editingIndex;
    if (editingIndex != null && editingIndex >= 0 && editingIndex < rows.length) {
      return _buildEditor(context, editingIndex, rows[editingIndex]);
    }
    return _buildReviewList(context, rows);
  }

  Widget _buildReviewList(BuildContext context, List<_ReviewRow> rows) {
    final selectedCount = _selectedCount;
    final canAdd = !_submitted && selectedCount > 0 && widget.maxSelectableCount > 0;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                      child: Text(
                        'Review scanned legs',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        _selectionHint(selectedCount, rows),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    _rawTextTile(context),
                    for (var i = 0; i < rows.length; i++) _buildReviewRow(context, i, rows[i]),
                  ],
                ),
              ),
            ),
            _bottomBar(selectedCount: selectedCount, canAdd: canAdd),
          ],
        ),
      ),
    );
  }

  String _selectionHint(int selectedCount, List<_ReviewRow> rows) {
    final max = widget.maxSelectableCount;
    if (max <= 0) {
      return 'This trip cannot accept more legs.';
    }
    final hasUnselectedValid = rows.any((row) => row.isValid && !row.selected);
    if (selectedCount >= max && hasUnselectedValid) {
      return 'Maximum $max legs selected. Uncheck one to choose another.';
    }
    return 'Selected $selectedCount of up to $max legs.';
  }

  Widget _buildReviewRow(BuildContext context, int index, _ReviewRow row) {
    final theme = Theme.of(context);
    final statusColor = switch (row.statusLabel) {
      _statusReady => theme.colorScheme.primary,
      _statusNeedsReview => theme.colorScheme.tertiary,
      _ => theme.colorScheme.error,
    };
    final canToggle = _canToggle(index);
    final meta = _metaLine(row);
    final error = row.errorMessage;
    return Semantics(
      identifier: 'scan_review_leg_$index',
      container: true,
      child: Card(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 10),
              child: Semantics(
                label: 'Select ${_routeTitle(row)}',
                child: Checkbox(
                  value: row.selected,
                  onChanged: canToggle
                      ? (value) => _setSelected(index, selected: value ?? false)
                      : null,
                ),
              ),
            ),
            Expanded(
              child: InkWell(
                onTap: () => _openEditor(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_routeTitle(row), style: theme.textTheme.titleMedium),
                      if (meta != null) Text(meta, style: theme.textTheme.bodySmall),
                      const SizedBox(height: 4),
                      Text(
                        row.statusLabel,
                        style: theme.textTheme.labelLarge?.copyWith(color: statusColor),
                      ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            error,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      if (row.isValid && row.inferredFields.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final field in InferredField.values)
                                if (row.inferredFields.contains(field))
                                  Chip(
                                    label: Text(
                                      inferredFieldLabel(
                                        field,
                                        depLocalWall: row.depLocalWall,
                                        arrLocalWall: row.arrLocalWall,
                                      ),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    padding: EdgeInsets.zero,
                                  ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 4),
              child: Semantics(
                identifier: 'scan_review_edit_$index',
                child: IconButton(
                  tooltip: 'Edit leg ${index + 1}',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _openEditor(index),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _routeTitle(_ReviewRow row) => '${row.originIata ?? '???'} → ${row.destIata ?? '???'}';

  String? _metaLine(_ReviewRow row) {
    final parts = <String>[];
    final carrier = row.carrierIata;
    final number = row.flightNumber;
    if (carrier != null || number != null) {
      parts.add([?carrier, ?number].join(' '));
    }
    final dep = row.depLocalWall;
    final arr = row.arrLocalWall;
    if (dep != null && arr != null) {
      parts.add('$dep → $arr');
    } else if (dep != null) {
      parts.add('Dep $dep');
    } else if (arr != null) {
      parts.add('Arr $arr');
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _bottomBar({required int selectedCount, required bool canAdd}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          Semantics(
            identifier: 'scan_review_cancel',
            child: TextButton(onPressed: _cancel, child: const Text('Cancel')),
          ),
          Semantics(
            identifier: 'scan_review_add',
            child: FilledButton(
              onPressed: canAdd ? _addSelected : null,
              child: Text('Add selected legs ($selectedCount)'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rawTextTile(BuildContext context) {
    final baseStyle = Theme.of(context).textTheme.bodySmall ?? const TextStyle();
    return ExpansionTile(
      title: const Text('View detected text'),
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        Semantics(
          identifier: 'scan_review_raw_text',
          container: true,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              widget.rawText,
              style: baseStyle.copyWith(fontFamily: 'monospace'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEditor(BuildContext context, int index, _ReviewRow row) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: LegForm(
                  key: ValueKey('scan_review_editor_$index'),
                  legNumber: index + 1,
                  headingLabel: 'Edit leg ${index + 1}',
                  initialOriginIata: row.originIata,
                  initialDestIata: row.destIata,
                  initialDepWall: row.depLocalWall,
                  initialArrWall: row.arrLocalWall,
                  initialCarrierIata: row.carrierIata,
                  initialFlightNumber: row.flightNumber,
                  onSaved: (leg, carrierIata, flightNumber) =>
                      _onEdited(index, leg, carrierIata, flightNumber),
                  onCancel: _closeEditor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
                      child: Text(
                        'No flight legs were detected in the scanned text.',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'You can enter the flight details manually instead.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    _rawTextTile(context),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Semantics(
                    identifier: 'scan_review_cancel',
                    child: TextButton(onPressed: _cancel, child: const Text('Cancel')),
                  ),
                  Semantics(
                    identifier: 'scan_review_add',
                    child: const FilledButton(
                      onPressed: null,
                      child: Text('Add selected legs (0)'),
                    ),
                  ),
                  Semantics(
                    identifier: 'scan_review_manual',
                    child: FilledButton.tonal(
                      onPressed: _enterManually,
                      child: const Text('Enter manually'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _ReviewRow {
  const new({
    required this.originIata,
    required this.destIata,
    required this.depLocalWall,
    required this.arrLocalWall,
    required this.carrierIata,
    required this.flightNumber,
    required this.inferredFields,
    this.resolved,
    this.errorMessage,
    this.selected = false,
  });

  final String? originIata;
  final String? destIata;
  final String? depLocalWall;
  final String? arrLocalWall;
  final String? carrierIata;
  final String? flightNumber;
  final Set<InferredField> inferredFields;
  final ResolvedLeg? resolved;
  final String? errorMessage;
  final bool selected;

  bool get isValid => resolved != null;

  String get statusLabel {
    if (!isValid) {
      return _statusInvalid;
    }
    return inferredFields.isEmpty ? _statusReady : _statusNeedsReview;
  }

  _ReviewRow withSelected({required bool selected}) => _ReviewRow(
    originIata: originIata,
    destIata: destIata,
    depLocalWall: depLocalWall,
    arrLocalWall: arrLocalWall,
    carrierIata: carrierIata,
    flightNumber: flightNumber,
    inferredFields: inferredFields,
    resolved: resolved,
    errorMessage: errorMessage,
    selected: selected,
  );

  _ReviewRow withError(String message) => _ReviewRow(
    originIata: originIata,
    destIata: destIata,
    depLocalWall: depLocalWall,
    arrLocalWall: arrLocalWall,
    carrierIata: carrierIata,
    flightNumber: flightNumber,
    inferredFields: inferredFields,
    errorMessage: message,
  );

  _ReviewRow withResolved(ResolvedLeg leg) => _ReviewRow(
    originIata: leg.originIata,
    destIata: leg.destIata,
    depLocalWall: leg.depWall,
    arrLocalWall: leg.arrWall,
    carrierIata: carrierIata,
    flightNumber: flightNumber,
    inferredFields: inferredFields,
    resolved: leg,
  );

  _ReviewRow copyWithOriginDest({required String originIata, required String destIata}) =>
      _ReviewRow(
        originIata: originIata,
        destIata: destIata,
        depLocalWall: depLocalWall,
        arrLocalWall: arrLocalWall,
        carrierIata: carrierIata,
        flightNumber: flightNumber,
        inferredFields: inferredFields,
        errorMessage: errorMessage,
      );
}

String? _normalizeCode(String? raw) {
  final trimmed = raw?.trim().toUpperCase();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

String? _normalizeCarrier(String? raw) => _normalizeOptionalText(raw)?.toUpperCase();

String? _normalizeOptionalText(String? raw) {
  final trimmed = raw?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}
