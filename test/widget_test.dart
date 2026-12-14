import 'package:flutter_test/flutter_test.dart';
import 'package:jetlag_manager/main.dart' as app;

void main() {
  testWidgets('boots to the placeholder home screen', (tester) async {
    app.main();
    await tester.pumpAndSettle();

    expect(find.text('Jetlag Manager'), findsOneWidget);
  });
}
