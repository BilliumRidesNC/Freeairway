import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/main.dart';
import 'package:latlong2/latlong.dart';

Waypoint airport(String id, double latitude) => Waypoint(
      id: id,
      name: id,
      city: '',
      isVor: false,
      pos: LatLng(latitude, -80),
    );

void main() {
  final nc = airport('KHBI', 35.65);
  final sc = airport('KCAE', 33.94);

  group('restoreRoute', () {
    test('preserves a cross-region route and repeated nonadjacent waypoints', () {
      final restored = restoreRoute(['KHBI', 'KCAE', 'KHBI'], [nc, sc]);
      expect(restored, [nc, sc, nc]);
    });

    test('rejects a missing waypoint instead of returning a partial route', () {
      expect(
        () => restoreRoute(['KHBI', 'KCAE'], [nc]),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('Missing: KCAE'))),
      );
    });

    test('rejects duplicate identifiers instead of choosing arbitrary coordinates', () {
      expect(
        () => restoreRoute(['KHBI'], [nc, airport('KHBI', 34)]),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('Ambiguous: KHBI'))),
      );
    });

    test('allows an intentionally empty route', () {
      expect(restoreRoute([], [nc, sc]), isEmpty);
    });
  });
}
