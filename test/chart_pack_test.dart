import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/chart_pack.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bundled chart manifest and actual tile assets agree', () async {
    final manifest = jsonDecode(await rootBundle.loadString('assets/charts/manifest.json'));
    final pack = await ChartPack.load();
    if (manifest['available'] == true) {
      expect(pack, isNotNull);
      expect(pack!.tiles.length, greaterThan(100));
    } else {
      expect(pack, isNull);
    }
  });
  final tiles = [for (int z = 7; z <= 12; z++) 'assets/charts/tiles/$z/1/2.png'];
  final manifest = <String, dynamic>{
    'available': true,
    'source': ChartPack.source,
    'sourceSha256': ChartPack.digest,
    'bounds': ChartPack.bounds,
    'effective': ChartPack.effectiveStamp,
    'expires': ChartPack.expiresStamp,
    'tiles': tiles,
  };
  test('chart currency uses inclusive start and exclusive expiration UTC', () {
    final pack = ChartPack.fromJson(manifest, tiles.toSet())!;
    expect(pack.currency(DateTime.parse('2026-12-24T09:00:59Z')), 'NOT YET EFFECTIVE');
    expect(pack.currency(DateTime.parse('2026-12-24T09:01:00Z')), 'WITHIN PUBLISHED DATES');
    expect(pack.currency(DateTime.parse('2027-02-18T09:00:59Z')), 'WITHIN PUBLISHED DATES');
    expect(pack.currency(DateTime.parse('2027-02-18T09:01:00Z')), 'EXPIRED');
    expect(pack.notice(DateTime.now()), contains('Ground test only'));
    expect(pack.containsTile(7, 1, 2), isTrue);
    expect(pack.containsTile(7, 2, 2), isFalse);
  });
  test('viewport distinguishes the Triad, edge and Atlanta', () {
    expect(ChartPack.viewNotice(35.19, -81, 36.16, -78.70), startsWith('Inside'));
    expect(ChartPack.viewNotice(36, -80, 37, -79), startsWith('PARTIAL'));
    expect(ChartPack.viewNotice(33, -85, 34, -84), startsWith('OUTSIDE'));
    for (final invalid in [
      {...manifest, 'sourceSha256': 'bad'},
      {...manifest, 'bounds': [-81.1, 35.1, -78.8, 36.0]},
      {...manifest, 'tiles': [...tiles, tiles.first]},
    ]) {
      expect(ChartPack.fromJson(invalid, tiles.toSet()), isNull);
    }
  });
  test('absent, incomplete or unexpected chart packs are unavailable', () {
    expect(ChartPack.fromJson({'available': false}, {}), isNull);
    expect(ChartPack.fromJson(manifest, tiles.skip(1).toSet()), isNull);
    expect(ChartPack.fromJson({...manifest, 'expires': '2099-01-01'}, tiles.toSet()), isNull);
    expect(ChartPack.fromJson({...manifest, 'tiles': [tiles.first]}, tiles.toSet()), isNull);
  });
}
