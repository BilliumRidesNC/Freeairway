import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/map_overlays.dart';

void main() {
  testWidgets('airport and VOR symbol stay at the geographic marker center',
      (tester) async {
    const marker = Key('marker');
    const symbol = Key('symbol');
    const label = Key('label');
    for (final size in [12.0, 14.0]) {
      for (final showLabel in [false, true]) {
        await tester.pumpWidget(MaterialApp(
          home: Center(
            child: SizedBox(
              key: marker, width: 68, height: 52,
              child: AnchoredWaypointMarker(
                symbol: SizedBox(key: symbol, width: size, height: size),
                label: showLabel ? const SizedBox(key: label, height: 14, width: 30) : null,
              ),
            ),
          ),
        ));
        expect(tester.getCenter(find.byKey(symbol)),
            tester.getCenter(find.byKey(marker)));
        if (showLabel) {
          expect(tester.getBottomLeft(find.byKey(label)).dy,
              lessThan(tester.getTopLeft(find.byKey(symbol)).dy));
        }
      }
    }
  });

  testWidgets('controls maintain a gap below search at different header heights',
      (tester) async {
    const searchKey = Key('search');
    const controlsKey = Key('controls');

    for (final warningHeight in [0.0, 44.0, 100.0]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: MapHeaderLayout(
              warning: warningHeight == 0
                  ? null
                  : SizedBox(height: warningHeight),
              search: const SizedBox(key: searchKey, height: 52),
              controls: const SizedBox(
                key: controlsKey,
                height: 260,
                width: 50,
              ),
            ),
          ),
        ),
      ));
      expect(
        tester.getTopLeft(find.byKey(controlsKey)).dy -
            tester.getBottomLeft(find.byKey(searchKey)).dy,
        greaterThanOrEqualTo(8),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('route notification disappears even with Undo present',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
              routeEditSnackBar(message: 'Added KHBI to route', onUndo: () {}),
            ),
            child: const Text('Add'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Added KHBI to route'), findsOneWidget);
    expect(find.text('UNDO'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Added KHBI to route'), findsNothing);
  });

  testWidgets('Undo works before timeout', (tester) async {
    var undone = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
              routeEditSnackBar(
                message: 'Added KHBI to route',
                onUndo: () => undone = true,
              ),
            ),
            child: const Text('Add'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UNDO'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
    expect(find.text('Added KHBI to route'), findsNothing);
  });
}
