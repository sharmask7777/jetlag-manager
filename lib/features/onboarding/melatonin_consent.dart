import 'package:material_ui/material_ui.dart';

/// Shows the first-time melatonin contraindication sheet (FR-12) and returns
/// `true` only on an explicit acknowledge tap. Declining, or dismissing the
/// sheet any other way (barrier tap), returns `false` and the caller must
/// leave the melatonin toggle off with no consent timestamp recorded.
Future<bool> showMelatoninConsent(BuildContext context) async {
  final acknowledged = await showModalBottomSheet<bool>(
    context: context,
    builder: (context) => const MelatoninConsentSheet(),
  );
  return acknowledged ?? false;
}

/// Contraindication acknowledgment sheet shown before melatonin can be
/// enabled for the first time. The contraindication list is the FR-12 set:
/// pregnancy, anticoagulants/SSRIs, and no driving/alcohol for 8 hours.
class MelatoninConsentSheet extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Melatonin safety check', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            const Text('Before melatonin can be used in a plan, please acknowledge:'),
            const SizedBox(height: 8),
            const Text('• Do not use during pregnancy or when trying to conceive.'),
            const Text(
              '• Melatonin can interact with anticoagulants (blood thinners) '
              'and SSRI antidepressants.',
            ),
            const Text('• Do not drive and do not drink alcohol for 8 hours after a dose.'),
            const SizedBox(height: 16),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 8,
              children: [
                Semantics(
                  identifier: 'consent_decline',
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Decline'),
                  ),
                ),
                Semantics(
                  identifier: 'consent_acknowledge',
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('I understand'),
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
