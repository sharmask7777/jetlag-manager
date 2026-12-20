import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/features/timeline/now_view.dart';

import 'golden_support.dart';
import 'now_view_visual_test.dart';

void main() {
  testWidgets(
    'golden: Now view mid-block in light theme',
    (tester) async {
      await pumpNow(
        tester,
        blocks: [blk('cur', at(8), at(9), 'SEEK_LIGHT'), blk('nxt', at(9), at(10), 'SLEEP')],
        nowMs: at(8, 30),
      );
      await expectGolden(tester, find.byType(NowView), 'goldens/now_view_seek.png');
    },
    // Same convention as plan_visual_test: the golden is rasterized on macOS,
    // so the ubuntu quality job skips it via JETLAG_SKIP_UI_GOLDENS=1.
    skip: Platform.environment['JETLAG_SKIP_UI_GOLDENS'] == '1',
  );
}
