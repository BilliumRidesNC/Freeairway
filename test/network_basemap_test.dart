import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/network_basemap.dart';
import 'package:latlong2/latlong.dart';

class _Tiles extends TileProvider {
  final levels = <int>{};
  bool closed = false;
  static final pixel = MemoryImage(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII='));

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    levels.add(coordinates.z.toInt());
    return pixel;
  }

  @override
  void dispose() {
    closed = true;
    super.dispose();
  }
}

void main() {
  testWidgets('satellite keeps regional tiles across zoom and releases clients on switch',
      (tester) async {
    final created = <_Tiles>[];
    final controller = MapController();
    const atl = LatLng(33.64, -84.43);
    Widget map(bool sat) => MaterialApp(home: FlutterMap(
      mapController: controller,
      options: const MapOptions(initialCenter: atl, initialZoom: 11),
      children: [
        NetworkBasemap(
          key: ValueKey(sat),
          url: 'https://example.invalid/{z}/{x}/{y}',
          satellite: sat,
          onFailure: () => fail('unexpected tile failure'),
          createProvider: () {
            final tiles = _Tiles();
            created.add(tiles);
            return tiles;
          },
        ),
      ],
    ));
    await tester.pumpWidget(map(true));
    await tester.pumpWidget(map(true));
    controller.move(atl, 6);
    await tester.pump();
    expect(created, hasLength(2));
    expect(created.first.levels, {5});
    expect(created.last.levels, containsAll([11, 6]));
    final layers = tester.widgetList<TileLayer>(find.byType(TileLayer));
    expect(layers.first.panBuffer, 0);
    expect(layers.first.keepBuffer, 0);
    expect(layers.last.keepBuffer, 1);
    await tester.pumpWidget(map(false));
    expect(created, hasLength(3));
    expect(created.take(2).every((p) => p.closed), isTrue);
    expect(find.byType(TileLayer), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(created.last.closed, isTrue);
    controller.dispose();
  });
}
