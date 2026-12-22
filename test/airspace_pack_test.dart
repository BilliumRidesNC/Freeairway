import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/airspace_pack.dart';
import 'package:latlong2/latlong.dart';

Map<String, dynamic> feature(String id, String cls) => {
  'id': id, 'name': 'Fixture', 'class': cls, 'lower': 'SFC',
  'upper': '5000 FT MSL', 'hours': 'NOTAM', 'remarks': '', 'exclusion': false,
  'geometry': {'type': 'MultiPolygon', 'coordinates': [
    [
      [[-81, 35], [-79, 35], [-79, 37], [-81, 37], [-81, 35]],
      [[-80.5, 35.5], [-80.5, 36.5], [-79.5, 36.5], [-79.5, 35.5], [-80.5, 35.5]],
    ],
    [
      [[-78, 35], [-77, 35], [-77, 36], [-78, 36], [-78, 35]],
    ],
  ]},
};

Map<String, dynamic> fixture() => {
  'schema': 1, 'available': true, 'sourceSha256': List.filled(64, 'a').join(),
  'effective': '2026-12-24T09:01:00Z', 'expires': '2027-01-21T09:01:00Z',
  'bounds': [-82, 34, -76, 37], 'features': [feature('a', 'B'), feature('b', 'C')],
};

void main() {
  final generated = File('assets/data/airspace_preview.json.gz');
  test('generated FAA pack decodes and matches audited counts and control points', () {
    final raw = utf8.decode(gzip.decode(generated.readAsBytesSync()));
    final pack = AirspacePack.parse(raw);
    expect(pack.features.length, 79);
    for (final entry in {'B': 20, 'C': 29, 'D': 30}.entries) {
      expect(pack.features.where((f) => f.airspaceClass == entry.key).length, entry.value);
    }
    expect(pack.at(const LatLng(35.214, -80.9431), {'B'}), isNotEmpty);
    expect(pack.at(const LatLng(36.0978, -79.9373), {'C'}), isNotEmpty);
    expect(pack.at(const LatLng(36.1337, -80.2220), {'D'}), isNotEmpty);
    expect(pack.at(const LatLng(35.3878, -80.7091), {'B','D'}).map((f) => f.airspaceClass).toSet(), {'B','D'});
  }, skip: !generated.existsSync());
  test('lon/lat, disjoint parts, holes and class filter', () {
    final pack = AirspacePack.parse(jsonEncode(fixture()));
    expect(pack.features.first.polygons.first.first.first, const LatLng(35, -81));
    expect(pack.at(const LatLng(35.2, -80), {'B','C'}).length, 2);
    expect(pack.at(const LatLng(35.2, -80), {'C'}).single.id, 'b');
    expect(pack.at(const LatLng(36, -80), {'B','C'}), isEmpty);
    expect(pack.at(const LatLng(35.5, -77.5), {'B','C'}).length, 2);
    expect(pack.at(const LatLng(38, -80), {'B','C'}), isEmpty);
  });
  test('cycle transitions use exact UTC boundaries', () {
    final pack = AirspacePack.parse(jsonEncode(fixture()));
    expect(pack.notice(DateTime.parse('2026-12-24T09:00:59Z')), contains('NOT YET EFFECTIVE'));
    expect(pack.notice(pack.effective), contains('Within date window'));
    expect(pack.notice(pack.expires), contains('EXPIRED'));
  });
  test('unavailable and duplicate records are rejected', () {
    final unavailable = fixture()..['available'] = false;
    expect(() => AirspacePack.parse(jsonEncode(unavailable)), throwsFormatException);
    final duplicate = fixture()..['features'] = [feature('a','B'), feature('a','C')];
    expect(() => AirspacePack.parse(jsonEncode(duplicate)), throwsFormatException);
  });
  test('unclosed ring rejected', () {
    final broken = feature('a','B');
    broken['geometry'] = {'type': 'Polygon', 'coordinates': [
      [[-81, 35], [-79,35], [-79,37], [-81,37]]
    ]};
    final doc = fixture()..['features'] = [broken];
    expect(() => AirspacePack.parse(jsonEncode(doc)), throwsFormatException);
  });
}
