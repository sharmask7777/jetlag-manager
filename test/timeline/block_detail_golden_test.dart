import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/features/timeline/block_detail_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_support.dart';
import 'plan_visual_test.dart' show at, blk;

void main() {
  final neutralBlock = blk('neutral', at(0, 18, 30), at(0, 22, 45), 'NEUTRAL');

  testWidgets(
    'golden: detail sheet names its action, context, range and zone',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            guidanceCardsProvider.overrideWith(
              (ref) => {
                'NEUTRAL_GROUND_DAY': const GuidanceCard(
                  instruction: 'No special light instruction right now.',
                  whyNow: 'At this phase the engine is not trying to move your clock.',
                  tips: ['Normal daylight exposure is fine.'],
                ),
              },
            ),
            // Pin the clock so the adherence controls' enabled state (and so
            // every pixel) is deterministic: the block has started.
            nowUtcMsProvider.overrideWithValue(() => at(0, 18, 30)),
          ],
          child: MaterialApp(
            theme: ThemeData(),
            home: Scaffold(
              body: BlockDetailSheet(
                block: neutralBlock,
                whenLabel: '18:30 → 22:45',
                zoneLabel: 'Auto',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectGolden(tester, find.byType(BlockDetailSheet), 'goldens/block_detail_neutral.png');
    },
    // Same convention as plan_visual_test: the golden is rasterized on macOS,
    // so the ubuntu quality job skips it via JETLAG_SKIP_UI_GOLDENS=1.
    skip: Platform.environment['JETLAG_SKIP_UI_GOLDENS'] == '1',
  );
}
