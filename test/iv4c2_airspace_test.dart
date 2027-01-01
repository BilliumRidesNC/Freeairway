import 'dart:io';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:freeairway/models/airspace_pack.dart';
import 'package:freeairway/models/route_airspace.dart';
import 'package:freeairway/widgets/outline_cache.dart';
import 'airspace_pack_test.dart' show feature;

void main() {
  test('altitude rules never turn a flight level or AGL value into MSL', () {
    AirspaceEncounter encounter(String cls, String low, String high) =>
        AirspaceEncounter(
            AirspaceFeature.fromJson(feature('fixture', cls)
              ..['lower'] = low
              ..['upper'] = high),
            []);
    final a = encounter('A', '18000 FT MSL', 'FL600 inclusive');
    expect(a.assess(17999), AltitudeAssessment.outsideReportedMsl);
    for (final height in [18000.0, 60000.0, 60500.0, null]) {
      expect(a.assess(height), AltitudeAssessment.unresolved);
    }
    expect(a.highlight, isFalse);
    for (final datum in ['SFC', '700 FT AGL', 'FL180 STD']) {
      expect(encounter('E', datum, '7500 FT MSL').assess(2000),
          AltitudeAssessment.unresolved);
    }
    for (final cls in specialUse) {
      final item = encounter(cls, '1000 FT MSL', '2000 FT MSL');
      expect(item.assess(3000), AltitudeAssessment.unresolved);
      expect(item.highlight, isTrue);
      expect(airspaceLabel(cls), isNot(startsWith('Class ')));
    }
  });
  final file = File('assets/data/airspace_preview.json.gz');
  test('national static pack verifies Class A, E2–E7, airways and SUA',
      () async {
    final data = await AirspacePack.decodeNational(await file.readAsBytes());
    final ids = {for (final f in data.features) f.id: f};
    final kinds = inventory.keys.toSet();
    Set<String> at(double lat, double lon) =>
        data.at(LatLng(lat, lon), kinds).map((e) => e.id).toSet();
    for (final (lat, lon, id) in const [
      (56.39604, -142.79115, 'A-Control 1487H'),
      (56.29872, -153.25303, 'A-Woody Island High'),
      (59.14278, -147.26833, 'REF-Control 1487H'),
      (59.14278, -147.26833, 'REF-Woody Island High'),
      (28.49612, -97.56073, 'S-A632D-0'),
      (28.225245, -98.80806, 'S-R6312-1'),
      (39.8092, -118.38896, 'S-R4813A-0'),
      (63.7432, -145.24276, 'S-MBUFFALO-1'),
      (48.58270, -93.41736, 'AW-C-T797'),
      (62.64725, -163.72811, 'AW-A-T369'),
      (54.87892, -131.31177, 'REF-AW-A-V309'),
      (62.70991, -141.44329, 'REF-AW-A-V444'),
      (36.0978, -79.9373, 'A-US'),
      (61.17, -150.0, 'A-AK'),
      (64.5, -165.44, 'A-AK'),
      (55.3, -162.7, 'AK-EXCEPTION'),
      (52.0, 179.0, 'A-Control 1234H'),
      (23.0, -157.0, 'A-HI'),
      (18.46, -66.1, 'A-PR'),
      (28.0, -86.0, 'A-GULF-UPPER'),
      (39.679218, -104.757486, 'E-20'),
      (37.336231, -93.338577, 'E-27'),
      (43.754284, -72.337562, 'E-41'),
      (39.189414, -83.538889, 'E-0'),
      (43.405366, -98.8305, 'E-1436'),
      (57.772172, -154.692458, 'E-1372'),
      (31.408949, -85.8336, 'S-A211-3'),
      (32.895834, -115.28787, 'S-MABELBRAVO-0'),
      (33.264167, -81.63893, 'S-NAIKEN-0'),
      (38.89, -77.0365, 'S-P56A-0'),
      (33.710417, -85.95, 'S-R2102A-0'),
      (43.741666, -68.250751, 'S-W102H-0'),
      (53.223055, -171.619202, 'AW-A-G1'),
      (36.0978, -79.9373, 'AW-C-V103'),
    ]) {
      expect(at(lat, lon), contains(id), reason: id);
    }
    for (final id in ['REF-Control 1487H', 'REF-Woody Island High']) {
      expect(ids[id]!.airspaceClass, 'RULE');
      expect(ids[id]!.remarks, contains('149.5 NM'));
      expect(AirspaceEncounter(ids[id]!, []).assess(19000),
          AltitudeAssessment.unresolved);
    }
    expect(AirspaceEncounter(ids['A-GULF-UPPER']!, []).assess(17000),
        AltitudeAssessment.unresolved);
    expect(at(21.31, -157.92), isNot(contains('A-HI')));
    expect(at(55.3, -162.7), isNot(contains('A-AK')));
    expect(at(25.0, -86), isNot(contains('A-Gulf Of America High')));
    expect(ids['S-R6312-1']!.lower, startsWith('1000 FT AGL'));
    expect(ids['S-R6312-1']!.exclusion, isFalse);
    expect(ids['S-A381-1']!.exclusion, isTrue);
    expect(ids['AW-C-V9']!.boxes.every((b) => b.south > 23), isTrue);
    expect(ids['AW-C-T797']!.remarks, contains('Border links'));
    expect(at(49.1, -93.78), isNot(contains('AW-C-T797')));
    expect(ids['E-0']!.lower, '700 FT AGL');
    expect(ids['E-20']!.lower, 'SFC');
    expect(ids['E-20']!.upper, '7500 FT MSL • exclusive');
    expect(ids['E-4025']!.polygons.single.length, 2);
    expect(ids['S-W102H-0']!.upper, startsWith('FL600 STD'));
    expect(ids['S-MABELBRAVO-0']!.definition, isNotEmpty);
    expect(ids['S-MABELBRAVO-0']!.remarks, contains('Activity unknown'));
    expect(
        data.features
            .where((f) => specialUse.contains(f.airspaceClass))
            .map((e) => e.name)
            .toSet()
            .length,
        1240);
    expect(
        data.features
            .where((f) => f.exclusion && specialUse.contains(f.airspaceClass))
            .length,
        233);
    final outlines = OutlineCache(data);
    final view = LatLngBounds(
        const LatLng(32.86, -115.33), const LatLng(32.94, -115.25));
    expect(outlines.select(view, {'MOA'}), isNotEmpty);
    expect(outlines.select(view, {}), isEmpty);
    // Route review still finds special use and broad classes with every layer hidden.
    final cases =
        jsonDecode(File('test/fixtures/iv4c2-routes.json').readAsStringSync())
            as List;
    expect(cases.length, 9);
    LatLng point(List p) =>
        LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble());
    for (final row in cases) {
      final a = point(row['start']), b = point(row['end']);
      final timer = Stopwatch()..start();
      final request = RouteAirspaceRequest.indexed(data, [a, b, a]);
      final reviews = await compute(reviewRouteAirspace, request);
      final hits = reviews.first.encounters.map((e) => e.id).toSet();
      expect(
          hits,
          containsAll({
            ...at(a.latitude, a.longitude),
            ...at(b.latitude, b.longitude)
          }));
      expect(hits, unorderedEquals(row['ids']), reason: '$a → $b');
      expect(hits, reviews.last.encounters.map((e) => e.id).toSet());
      print(
          'IV-4C.2 $a → $b and return: ${hits.length} records from ${request.pack.features.length} candidates, ${timer.elapsedMilliseconds} ms');
    }
  }, skip: !file.existsSync(), timeout: const Timeout(Duration(minutes: 2)));
}
