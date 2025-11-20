// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';

import 'package:rhythm_cop/main.dart';

void main() {
  testWidgets('App renders entry page', (WidgetTester tester) async {
    await tester.pumpWidget(const RhythmCopApp());
    expect(find.textContaining('Rhythm Cop'), findsOneWidget);
    expect(find.text('实时录音'), findsOneWidget);
    expect(find.text('导入音频'), findsOneWidget);
  });
}
