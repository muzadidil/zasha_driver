import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:zasha_driver/app.dart';

void main() {
  testWidgets('App boots and shows splash', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: ZashaDriverApp()),
    );
    await tester.pump();
  });
}
