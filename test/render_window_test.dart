import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/render_window.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const atl = LatLng(33.6367, -84.42786);
  const clt = LatLng(35.21, -80.94);

  test('keeps edge labels, refreshes on long pans and drops oversized windows', () {
    final view = LatLngBounds(const LatLng(33, -85), const LatLng(34, -84));
    final window = RenderWindow.around(view, margin: .1);
    expect(window.contains(const LatLng(33.5, -83.91)), isTrue);
    expect(window.contains(clt), isFalse);
    expect(window.covers(view, margin: .1), isTrue);
    expect(window.covers(view, margin: .3), isFalse);
    expect(window.covers(LatLngBounds(
        const LatLng(33.5, -84.5), const LatLng(33.7, -84.4))), isFalse);
    expect(window.covers(LatLngBounds(atl, clt)), isFalse);
  });

  testWidgets('ATL small pan reuses markers, distant pan replaces them and parent refreshes',
      (tester) async {
    final controller = MapController();
    final built = <LatLng>[];
    Widget map(List<LatLng> points) => MaterialApp(home: FlutterMap(
      mapController: controller,
      options: const MapOptions(initialCenter: atl, initialZoom: 11),
      children: [
        bufferedMarkers<LatLng>(points, (p) => p, (p) {
          built.add(p);
          return Marker(point: p, child: Text(p == atl ? 'ATL' : 'CLT'));
        }),
      ],
    ));

    await tester.pumpWidget(map([atl, clt]));
    await tester.pumpAndSettle();
    expect(built, [atl]);
    controller.move(const LatLng(33.64, -84.42), 11);
    await tester.pumpAndSettle();
    expect(built, [atl]);
    controller.move(clt, 11);
    await tester.pumpAndSettle();
    expect(built, [atl, clt]);
    expect(find.text('CLT'), findsOneWidget);
    expect(find.text('ATL'), findsNothing);
    await tester.pumpWidget(map([]));
    await tester.pumpAndSettle();
    expect(find.text('CLT'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
