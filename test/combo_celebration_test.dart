import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/ui/combo_celebration.dart';

void main() {
  testWidgets('celebrates new counts above ten and lets taps through', (
    tester,
  ) async {
    var taps = 0;
    Future<void> showCombo(int combo) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComboCelebration(
            combo: combo,
            child: Center(
              child: TextButton(
                onPressed: () => taps++,
                child: const Text('练习'),
              ),
            ),
          ),
        ),
      ),
    );

    await showCombo(10);
    expect(find.text('10 连击'), findsNothing);
    await showCombo(11);
    expect(find.text('11 连击'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(find.text('练习'));
    expect(taps, 1);

    await showCombo(12);
    expect(find.text('11 连击'), findsNothing);
    expect(find.text('12 连击'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('12 连击'), findsNothing);
    await showCombo(12);
    expect(find.text('12 连击'), findsNothing);

    await showCombo(13);
    expect(find.text('13 连击'), findsOneWidget);
    await showCombo(0);
    expect(find.text('13 连击'), findsNothing);
  });
}
