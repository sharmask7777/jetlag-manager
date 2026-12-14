import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/sync/flight_lookup_service.dart';
import 'package:material_ui/material_ui.dart';

/// Optional flight-number lookup row (FR-06): carrier + flight number +
/// departure date in, one tap to autofill the leg form.
///
/// The lookup is bounded by `flightLookupTimeoutProvider` (default 4 s,
/// FR-06). Success hands the [FlightLookupResult] to [onResult] (the leg
/// form fills its fields; nothing is saved until the user confirms via
/// the leg save button). Any failure — timeout, offline, or other —
/// shows a non-blocking notice and leaves every typed field untouched,
/// so manual entry continues exactly where the user left it.
///
/// In-flight edits win over the result: [snapshotLegFields] is captured
/// when the lookup starts and passed back to [onResult] with the result;
/// if the manual fields changed meanwhile, the owner keeps the user's
/// edits (returns false) and this field says so instead of overwriting.
class FlightLookupField extends ConsumerStatefulWidget {
  const new({
    required this.carrierController,
    required this.flightNumberController,
    required this.depDateController,
    required this.snapshotLegFields,
    required this.onResult,
    super.key,
  });

  /// Shared with the owning leg form: the carrier also persists on the leg.
  final TextEditingController carrierController;
  final TextEditingController flightNumberController;
  final TextEditingController depDateController;

  /// Opaque snapshot of the manual leg fields, taken at lookup start and
  /// handed back to [onResult] so the owner can detect in-flight edits.
  final String Function() snapshotLegFields;

  /// Applies [FlightLookupResult] against the `snapshot` taken at lookup
  /// start; returns true when the fields were filled, false when
  /// in-flight edits were kept.
  final bool Function(FlightLookupResult result, String snapshot) onResult;

  @override
  ConsumerState<FlightLookupField> createState() => _FlightLookupFieldState();
}

class _FlightLookupFieldState extends ConsumerState<FlightLookupField> {
  bool _busy = false;
  String? _notice;

  void _fail(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      _notice = message;
    });
  }

  Future<void> _lookup() async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    final service = ref.read(flightLookupServiceProvider);
    final timeout = ref.read(flightLookupTimeoutProvider);
    final snapshot = widget.snapshotLegFields();
    try {
      final result = await service
          .lookup(
            carrier: widget.carrierController.text.trim().toUpperCase(),
            number: widget.flightNumberController.text.trim(),
            depDate: widget.depDateController.text.trim(),
          )
          .timeout(timeout);
      if (!mounted) {
        return;
      }
      final applied = widget.onResult(result, snapshot);
      setState(() {
        _busy = false;
        _notice = applied
            ? 'Flight details filled in — review them, then save the leg.'
            : 'Flight lookup finished, but you edited the leg fields — your entries were kept.';
      });
    } on TimeoutException {
      _fail('Flight lookup timed out — enter the details manually.');
    } on FlightLookupTimeout {
      _fail('Flight lookup timed out — enter the details manually.');
    } on FlightLookupUnavailable {
      _fail('Flight lookup unavailable offline — enter the details manually.');
    } on Exception {
      _fail('Flight lookup failed — enter the details manually.');
    }
  }

  Widget _field({
    required String id,
    required String label,
    required TextEditingController controller,
  }) {
    return Expanded(
      child: Semantics(
        identifier: id,
        child: TextField(
          key: ValueKey(id),
          controller: controller,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: label),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Look up flight (optional)', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Row(
          children: [
            _field(id: 'lookup_carrier', label: 'Carrier', controller: widget.carrierController),
            const SizedBox(width: 8),
            _field(
              id: 'lookup_number',
              label: 'Flight no.',
              controller: widget.flightNumberController,
            ),
            const SizedBox(width: 8),
            _field(id: 'lookup_date', label: 'Dep date', controller: widget.depDateController),
          ],
        ),
        const SizedBox(height: 8),
        Semantics(
          identifier: 'lookup_button',
          child: FilledButton(
            onPressed: _busy ? null : () => unawaited(_lookup()),
            child: Text(_busy ? 'Looking up…' : 'Look up flight'),
          ),
        ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(identifier: 'lookup_notice', child: Text(_notice!)),
          ),
      ],
    );
  }
}
