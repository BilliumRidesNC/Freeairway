import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/region_selection.dart';

void main() {
  const available = ['NC', 'SC', 'VA', 'GA', 'DC'];
  test('Virginia includes DC once, with standalone DC selection preserved', () {
    expect(effectiveRegionStates({'NC', 'VA'}, available), {'NC', 'VA', 'DC'});
    expect(effectiveRegionStates({'VA','DC'}, available), {'VA','DC'});
    expect(effectiveRegionStates({'DC'}, available), {'DC'});
    expect(effectiveRegionStates({'NC', 'GA'}, available), {'NC','GA'});
    expect(effectiveRegionStates({'VA'}, ['VA']), {'VA'});
    expect(regionIsRequired('DC', {'VA'}, available), isTrue);
    expect(regionIsRequired('DC', {'NC'}, available), isFalse);
  });
  test('bundled catalog is synchronized, unique, and includes important airports', () {
    final manifest = jsonDecode(File('assets/data/manifest.json').readAsStringSync()) as Map;
    expect(manifest['cycle'], '2026-12-24');
    final index = manifest['stateById'] as Map?;
    final ids = <String>{};
    final states = <String>{};
    for (final meta in manifest['packs'] as List) {
      final doc = jsonDecode(File('assets/data/${meta['file']}').readAsStringSync()) as Map;
      expect(doc['cycle'], manifest['cycle']);
      expect(doc['state'], meta['state']);
      expect(doc['count'], meta['count']);
      states.add(doc['state'] as String);
      for (final row in doc['waypoints'] as List) {
        expect(ids.add(row['id'] as String), isTrue);
        if (index != null) expect(index[row['id']], doc['state']);
        final regional = available.contains(doc['state']);
        expect(row['lat'], regional ? inInclusiveRange(30.0, 40.0) : inInclusiveRange(17.0, 72.0));
        expect(row['lon'], regional ? inInclusiveRange(-86.0, -74.0) : inInclusiveRange(-180.0, 180.0));
      }
    }
    if (index != null) {
      expect(states.length, 51);
      expect(index.keys.toSet(), ids);
      expect(ids, containsAll(['PANC','PHNL','KSEA','KLAX','KDFW','KORD','KDEN','KJFK','KMIA']));
    } else {
      expect(states, available.toSet());
      expect(ids.length, 1646);
    }
    expect(ids, containsAll(['KIAD','KDCA','KATL','KRIC','KROA','KCHS','KCLT','KRDU']));
  });
}
