import 'package:jetlag_manager/core/time/clock_skew_guard.dart';
import 'package:material_ui/material_ui.dart';

/// Urgent clock-tamper banner (NFR-05, spec §5.4.3): shown when the
/// monotonic guard reports the wall clock was moved by hand. Hidden in
/// every other guard state (trusted, reset, unavailable).
class ClockSkewBanner extends StatelessWidget {
  const new({required this.result, super.key});

  final ClockGuardResult result;

  @override
  Widget build(BuildContext context) {
    if (result is! ClockTampered) {
      return const SizedBox.shrink();
    }
    return Semantics(
      identifier: 'clock_skew_banner',
      label: 'Device clock may have been changed manually',
      child: Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: const Padding(
          padding: EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.warning_amber_rounded),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Your device clock looks like it was changed manually, which '
                  'can shift your jet lag alerts. Re-enable Automatic date & '
                  'time in system settings, then reopen the app.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Non-blocking exact-alarm fallback banner (spec §5.4.2): shown when
/// Android denied `SCHEDULE_EXACT_ALARM`, so alerts may arrive a few
/// minutes late (inexact mode). Hidden when exact timing is available.
class ExactAlarmBanner extends StatelessWidget {
  const new({required this.denied, super.key});

  final bool denied;

  @override
  Widget build(BuildContext context) {
    if (!denied) {
      return const SizedBox.shrink();
    }
    return Semantics(
      identifier: 'exact_alarm_banner',
      label: 'Precise alert timing is off',
      child: Card(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: const Padding(
          padding: EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.schedule),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Exact alert timing is off, so alerts may arrive a few '
                  'minutes late. Enable precise alarms for this app in '
                  'system settings for exact timing.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
