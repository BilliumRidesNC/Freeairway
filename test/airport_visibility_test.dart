import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/airport_visibility.dart';
import 'package:freeairway/widgets/airport_visibility_controls.dart';
import 'package:flutter/material.dart';

void main() {
  test('default visibility is conservative and overrides preserve routes', () {
    final defaults = AirportVisibility.defaults();
    for (final type in AirportType.values) {
      final visible = defaults.shows(type: type, isVor: false, protected: false, routeOnly: false);
      expect(visible, type == AirportType.publicPaved || type == AirportType.unknown);
      expect(defaults.shows(type: type, isVor: false, protected: true, routeOnly: true), true);
      expect(defaults.shows(type: type, isVor: false, protected: false, routeOnly: true), false);
    }
    expect(defaults.shows(type: AirportType.unknown, isVor: true, protected: false, routeOnly: false), true);
    expect(AirportType.parse(null), AirportType.unknown);
    expect(AirportType.parse('invented'), AirportType.unknown);
  });

  test('preferences round trip, including all hidden and malformed input', () {
    final filter = AirportVisibility([], smartLabels: false);
    final restored = AirportVisibility.fromJson(jsonDecode(jsonEncode(filter.toJson())));
    expect(restored.types, isEmpty);
    expect(restored.smartLabels, false);
    expect(AirportVisibility.fromJson({'types':['future'], 'smartLabels':true}).types,
        AirportVisibility.defaults().types);
    expect(AirportVisibility.fromJson(null).types, AirportVisibility.defaults().types);
  });

  test('label spacing deterministic, route labels protected, zoom reveals more', () {
    const points = [
      LabelCandidate('route', 35, -80, protected: true),
      LabelCandidate('selected', 35, -80, protected: true),
      LabelCandidate('near', 35.001, -80.001, priority: 2),
      LabelCandidate('far', 36, -79),
    ];
    final small = visibleLabelIds(points, zoom: 8, smart: true);
    expect(small, {'route','selected','far'});
    expect(visibleLabelIds(points.reversed, zoom: 8, smart: true), small);
    expect(visibleLabelIds(points, zoom: 19, smart: true), contains('near'));
    expect(visibleLabelIds(points, zoom: 8, smart: false), points.map((p) => p.id).toSet());
  });

  testWidgets('controls change immediately and restore defaults without closing', (tester) async {
    AirportVisibility? latest;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: AirportVisibilityControls(initial: AirportVisibility.defaults(), onChanged: (v) => latest = v),
    ))));
    await tester.tap(find.text('Private-use airports'));
    await tester.pump();
    expect(latest!.types, contains(AirportType.privateUse));
    await tester.ensureVisible(find.text('Show all airports'));
    await tester.tap(find.text('Show all airports'));
    await tester.pump();
    expect(latest!.types, AirportType.values.toSet());
    await tester.tap(find.text('Restore defaults'));
    await tester.pump();
    expect(latest!.types, AirportVisibility.defaults().types);
    expect(find.text('AIRPORT VISIBILITY'), findsOneWidget);
  });
}
