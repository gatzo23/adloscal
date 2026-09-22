import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:adlos_calendar/main.dart';

void main() {
  testWidgets('AdlosCalendarApp smoke test', (WidgetTester tester) async {
    await initializeDateFormatting('de_DE', null);
    await tester.pumpWidget(const AdlosCalendarApp());
    expect(find.text('AdlosCal'), findsOneWidget);
  });
}
