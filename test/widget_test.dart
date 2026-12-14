import 'package:flutter_test/flutter_test.dart';

import 'package:monoblock_app/main.dart';

void main() {
  testWidgets('App starts on port screen', (WidgetTester tester) async {
    await tester.pumpWidget(MultiToolApp());
    expect(find.text('Моноблок КСЛ СМ3 Eth-Lite'), findsAny);
  });
}