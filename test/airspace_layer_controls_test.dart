import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/airspace_layer_controls.dart';

void main() {
  testWidgets('multiple airspace toggles update the map without closing layer sheet', (tester) async {
    var enabled = false;
    var classes = {'B', 'C', 'D'};
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        onPressed: () => showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          builder: (_) => AirspaceLayerControls(
            available: true, enabled: enabled, classes: classes,
            onEnabledChanged: (v) => enabled = v,
            onClassesChanged: (v) => classes = v,
          ),
        ),
        child: const Text('Open layers'),
      ),
    ))));
    await tester.tap(find.text('Open layers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(enabled, isTrue);
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    await tester.tap(find.text('Class B — solid blue'));
    await tester.pumpAndSettle();
    expect(classes, {'C', 'D'});
    await tester.tap(find.text('Class C — solid magenta'));
    await tester.pumpAndSettle();
    expect(classes, {'D'});
    await tester.tap(find.text('Class B — solid blue'));
    await tester.pumpAndSettle();
    expect(classes, {'B', 'D'});
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(enabled, isFalse);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.byType(SwitchListTile), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(enabled, isTrue);
    expect(tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Class C — solid magenta')).value, isFalse);
  });

  testWidgets('unavailable pack disables the overlay', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AirspaceLayerControls(
      available: false, enabled: false, classes: const {'B', 'C', 'D'},
      onEnabledChanged: (_) => fail('Disabled control was invoked'),
      onClassesChanged: (_) => fail('Disabled control was invoked'),
    ))));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged, isNull);
  });
}
