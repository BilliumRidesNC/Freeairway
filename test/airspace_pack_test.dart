import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:freeairway/widgets/outline_cache.dart';
import 'package:freeairway/widgets/map_info_panel.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/airspace_pack.dart';
import 'package:latlong2/latlong.dart';

Map<String, dynamic> feature(String id, String cls) => {
      'id': id,
      'name': 'Fixture',
      'class': cls,
      'lower': 'SFC',
      'upper': '5000 FT MSL',
      'hours': 'NOTAM',
      'remarks': '',
      'exclusion': false,
      'geometry': {
        'type': 'MultiPolygon',
        'coordinates': [
          [
            [
              [-81, 35],
              [-79, 35],
              [-79, 37],
              [-81, 37],
              [-81, 35]
            ],
            [
              [-80.5, 35.5],
              [-80.5, 36.5],
              [-79.5, 36.5],
              [-79.5, 35.5],
              [-80.5, 35.5]
            ],
          ],
          [
            [
              [-78, 35],
              [-77, 35],
              [-77, 36],
              [-78, 36],
              [-78, 35]
            ],
          ],
        ]
      },
    };

Map<String, dynamic> fixture() => {
      'schema': 1,
      'available': true,
      'sourceSha256': List.filled(64, 'a').join(),
      'effective': '2026-12-24T09:01:00Z',
      'expires': '2027-01-21T09:01:00Z',
      'bounds': [-82, 34, -76, 37],
      'features': [feature('a', 'B'), feature('b', 'C')],
    };

void main() {
  test('buffered bounds reuse rings, retain holes and respect class changes',
      () {
    final pack = AirspacePack.parse(jsonEncode(fixture()));
    final cache = OutlineCache(pack);
    final view =
        LatLngBounds(const LatLng(35.7, -80.2), const LatLng(36.1, -80));
    final classes = {'B'};
    final first = cache.select(view, classes);
    classes.clear();
    expect(cache.select(view, classes).length, 1);
    final restored = cache.select(view, {'B'});
    expect(first.length, 3);
    expect(identical(restored, cache.select(view, {'B'})), isTrue);
    expect(identical(first.last, cache.select(view, {'C'}).last), isFalse);
    expect(cache.select(view, {}).length, 1);
    final shifted =
        LatLngBounds(const LatLng(35.1, -77.9), const LatLng(35.3, -77.5));
    expect(cache.select(shifted, {'B', 'C'}).length, 3);
    expect(identical(first.last, cache.select(view, {'B'}).last), isTrue);
    expect(pack.at(const LatLng(36, -80), {'B'}), isEmpty);
  });

  testWidgets('compact notices expand and collapse without losing warnings',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: Align(
                alignment: Alignment.bottomRight,
                child: MapInfoPanel(
                    summary: 'PARTIAL CHART',
                    details: Text('Full details'))))));
    expect(find.text('Full details'), findsNothing);
    await tester.tap(find.text('PARTIAL CHART'));
    await tester.pumpAndSettle();
    expect(find.text('Full details'), findsOneWidget);
    await tester.tap(find.text('Map information'));
    await tester.pumpAndSettle();
    expect(find.text('PARTIAL CHART'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  final generated = File('assets/data/airspace_preview.json.gz');
  test('production decoder rejects regional assets and truncated input',
      () async {
    final old =
        Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(fixture()))));
    await expectLater(AirspacePack.decodeNational(old), throwsFormatException);
    await expectLater(
        AirspacePack.decodeNational(Uint8List(0)), throwsA(anything));
  });
  test(
      'generated FAA pack decodes and matches audited counts and control points',
      () async {
    final timer = Stopwatch()..start();
    final full = await compute(
        AirspacePack.decodeNational, await generated.readAsBytes());
    debugPrint(
        'National pack decode and index ${timer.elapsedMilliseconds} ms');
    expect(full.national, isTrue);
    final pack = full.subset(full.features
        .where((f) => const {'B', 'C', 'D'}.contains(f.airspaceClass))
        .toList());
    final all = pack.features
        .expand((f) => f.polygons)
        .expand((p) => p)
        .fold<int>(0, (n, ring) => n + ring.length);
    final local = OutlineCache(pack).select(
        LatLngBounds(const LatLng(35.1, -81.1), const LatLng(36.2, -79.5)),
        {'B', 'C', 'D'});
    final kept = local.fold<int>(0, (n, line) => n + line.points.length);
    expect(kept, greaterThan(0));
    expect(kept, lessThan(all ~/ 2));
    final cache = OutlineCache(pack);
    final view =
        LatLngBounds(const LatLng(35.1, -81.1), const LatLng(36.2, -79.5));
    final low = cache.select(view, {'B', 'C', 'D'}, overview: true);
    expect(low.length, local.length);
    expect(low.fold<int>(0, (n, l) => n + l.points.length), lessThan(kept));
    expect(cache.select(view, {'B', 'C', 'D'}).first.points,
        same(local.first.points));
    expect(cache.select(view, {}), isEmpty);
    debugPrint('NC outline sample $kept of $all vertices');
    expect(all, 4151323);
    expect(pack.features.where((f) => f.exclusion).length, 5);
    const counts = {'B': 369, 'C': 340, 'D': 578};
    expect(pack.features.length, counts.values.reduce((a, b) => a + b));
    for (final entry in counts.entries) {
      expect(pack.features.where((f) => f.airspaceClass == entry.key).length,
          entry.value);
    }
    expect(pack.at(const LatLng(35.214, -80.9431), {'B'}), isNotEmpty);
    expect(pack.at(const LatLng(36.0978, -79.9373), {'C'}), isNotEmpty);
    expect(pack.at(const LatLng(36.1337, -80.2220), {'D'}), isNotEmpty);
    expect(
        pack
            .at(const LatLng(35.3878, -80.7091), {'B', 'D'})
            .map((f) => f.airspaceClass)
            .toSet(),
        {'B', 'D'});
    {
      expect(
          pack.at(const LatLng(36.1245, -86.6782), {'C'}).where(
              (f) => f.name.contains('NASHVILLE')),
          isNotEmpty);
      expect(
          pack.at(const LatLng(33.5629, -86.7535), {'C'}).where(
              (f) => f.name.contains('BIRMINGHAM')),
          isNotEmpty);
      expect(pack.covers(const LatLng(36, -87.26)), isTrue);
      final required = {
        'KIAD': ('DC', 'B'),
        'KDCA': ('DC', 'B'),
        'KATL': ('GA', 'B'),
        'KRIC': ('VA', 'C'),
        'KROA': ('VA', 'C'),
        'KCHO': ('VA', 'D'),
        'KPHF': ('VA', 'D'),
        'KORF': ('VA', 'C'),
        'KCHS': ('SC', 'C'),
      };
      for (final entry in required.entries) {
        final (state, cls) = entry.value;
        final doc =
            jsonDecode(File('assets/data/packs/$state.json').readAsStringSync())
                as Map;
        final row = (doc['waypoints'] as List)
            .singleWhere((r) => r['id'] == entry.key) as Map;
        final point = LatLng(
            (row['lat'] as num).toDouble(), (row['lon'] as num).toDouble());
        expect(pack.covers(point), isTrue, reason: entry.key);
        expect(pack.at(point, {cls}).where((f) => !f.exclusion), isNotEmpty,
            reason: entry.key);
      }
    }
    // Independent OGR point-in-polygon checks against the pinned source.
    // A horizontal match can be a shelf above the airport.
    const controls = {
      'AK': ('PANC', 'C'),
      'AL': ('KBFM', 'C'),
      'AR': ('KAWM', 'B'),
      'AZ': ('KCHD', 'B'),
      'CA': ('KCPM', 'B'),
      'CO': ('KAPA', 'B'),
      'CT': ('KBDL', 'C'),
      'DC': ('KDCA', 'B'),
      'DE': ('KILG', 'B'),
      'FL': ('KBKV', 'B'),
      'GA': ('KATL', 'B'),
      'HI': ('PHJR', 'B'),
      'IA': ('KCBF', 'C'),
      'ID': ('KBOI', 'C'),
      'IL': ('KALN', 'B'),
      'IN': ('4IN2', 'B'),
      'KS': ('KFLV', 'B'),
      'KY': ('KCVG', 'B'),
      'LA': ('KAPS', 'B'),
      'MA': ('KBED', 'B'),
      'MD': ('KADW', 'B'),
      'ME': ('KBGR', 'C'),
      'MI': ('KARB', 'B'),
      'MN': ('KANE', 'B'),
      'MO': ('KGPH', 'B'),
      'MS': ('KOLV', 'B'),
      'MT': ('KBIL', 'C'),
      'NC': ('KAKH', 'B'),
      'ND': ('KBIS', 'D'),
      'NE': ('KLNK', 'C'),
      'NH': ('KASH', 'C'),
      'NJ': ('KCDW', 'B'),
      'NM': ('KABQ', 'C'),
      'NV': ('KBVU', 'B'),
      'NY': ('KFRG', 'B'),
      'OH': ('KBKL', 'B'),
      'OK': ('KOKC', 'C'),
      'OR': ('KPDX', 'C'),
      'PA': ('KAGC', 'B'),
      'RI': ('KOQU', 'C'),
      'SC': ('KDCM', 'B'),
      'SD': ('KFSD', 'D'),
      'TN': ('KMEM', 'B'),
      'TX': ('KADS', 'B'),
      'UT': ('KBTF', 'B'),
      'VA': ('KDAA', 'B'),
      'VT': ('KBTV', 'C'),
      'WA': ('KBFI', 'B'),
      'WI': ('21WI', 'B'),
      'WV': ('40WV', 'B'),
      'WY': ('KCPR', 'D')
    };
    expect(controls.length, 51);
    var total = 0, facilities = 0;
    for (final entry in controls.entries) {
      final doc = jsonDecode(
          File('assets/data/packs/${entry.key}.json').readAsStringSync());
      final (id, cls) = entry.value;
      var found = false;
      for (final row in doc['waypoints']) {
        final pt = LatLng(row['lat'].toDouble(), row['lon'].toDouble());
        total++;
        if (!row['isVor']) facilities++;
        expect(pack.covers(pt), isTrue, reason: row['id']);
        if (row['id'] == id) {
          found = pack.at(pt, {cls}).any((f) => !f.exclusion);
        }
      }
      expect(found, isTrue, reason: id);
    }
    expect(total, 19727);
    expect(facilities, 18954);
    expect(pack.covers(const LatLng(41, -77)), isTrue);
    expect(pack.covers(const LatLng(0, 0)), isFalse);
    expect(pack.at(const LatLng(15.12, 145.73), {'D'}), isNotEmpty);
  }, skip: !generated.existsSync());
  test('lon/lat, disjoint parts, holes and class filter', () {
    final pack = AirspacePack.parse(jsonEncode(fixture()));
    expect(
        pack.features.first.polygons.first.first.first, const LatLng(35, -81));
    expect(pack.at(const LatLng(35.2, -80), {'B', 'C'}).length, 2);
    expect(pack.at(const LatLng(35.2, -80), {'C'}).single.id, 'b');
    expect(pack.at(const LatLng(36, -81), {'B'}), isNotEmpty);
    expect(pack.at(const LatLng(36, -80.5), {'B'}), isNotEmpty);
    expect(pack.at(const LatLng(36, -80), {'B', 'C'}), isEmpty);
    expect(pack.at(const LatLng(35.5, -77.5), {'B', 'C'}).length, 2);
    expect(pack.at(const LatLng(38, -80), {'B', 'C'}), isEmpty);
  });
  test('cycle transitions use exact UTC boundaries', () {
    final pack = AirspacePack.parse(jsonEncode(fixture()));
    expect(pack.notice(DateTime.parse('2026-12-24T09:00:59Z')),
        contains('NOT YET EFFECTIVE'));
    expect(pack.notice(pack.effective), contains('Within date window'));
    expect(pack.notice(pack.expires), contains('EXPIRED'));
  });
  test('unavailable and duplicate records are rejected', () {
    final unavailable = fixture()..['available'] = false;
    expect(() => AirspacePack.parse(jsonEncode(unavailable)),
        throwsFormatException);
    final duplicate = fixture()
      ..['features'] = [feature('a', 'B'), feature('a', 'C')];
    expect(
        () => AirspacePack.parse(jsonEncode(duplicate)), throwsFormatException);
  });
  test('unclosed ring rejected', () {
    final broken = feature('a', 'B');
    broken['geometry'] = {
      'type': 'Polygon',
      'coordinates': [
        [
          [-81, 35],
          [-79, 35],
          [-79, 37],
          [-81, 37]
        ]
      ]
    };
    final doc = fixture()..['features'] = [broken];
    expect(() => AirspacePack.parse(jsonEncode(doc)), throwsFormatException);
  });
}
