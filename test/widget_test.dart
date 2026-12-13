import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dropdown.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('ArcaneCard hosts keyboard and pointer actions', (
    WidgetTester tester,
  ) async {
    var presses = 0;
    await tester.pumpWidget(
      DesktopApp(
        home: SizedBox.expand(
          child: ArcaneCard(
            child: ActionRow(title: const Text('item'), onTap: () => presses++),
          ),
        ),
      ),
    );

    await tester.tap(find.text('item'));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(presses, 3);
    expect(tester.takeException(), isNull);
    expect(find.text('item'), findsOneWidget);
  });

  testWidgets('ArcaneDropdown overlay hosts keyboard and pointer actions', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      DesktopApp(
        home: SizedBox.expand(
          child: Center(
            child: ArcaneDropdown(
              builder: (context) =>
                  ActionRow(title: const Text('item'), onTap: () {}),
              child: const SizedBox(
                width: 120,
                height: 40,
                child: Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('item'), findsOneWidget);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(find.text('item'), findsNothing);
    // The dropdown wraps its child in AbsorbPointer, so the text itself is
    // "missed" by hit testing even though the tap reaches the GestureDetector.
    await tester.tap(find.text('open'), warnIfMissed: false);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('item'), findsOneWidget);
  });
}
