import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:freeairway/services/region_chart.dart';
import 'package:freeairway/services/east_pack.dart';

void main() {
  test('direct chart download verifies bytes, rejects mismatches and survives restart', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final bytes = [5,4,3];
    final store = EastPack(root, {'7/1/1.png':[3,sha256.convert(bytes).toString()]},3,1);
    final p = RegionChart('Demo','demo','charts-test',[-85,31,-82,34],store);
    expect(coverage([p],32,-84,33,-83),startsWith('OUTSIDE'));
    final client = MockClient((req) async {
      expect(req.url.toString(),'https://github.com/BilliumRidesNC/Freeairway/releases/download/charts-test/demo.fapack');
      return http.Response.bytes(bytes,200);
    });
    var received = 0;
    await p.download(client,(n) => received=n);
    expect(received,3);
    expect(coverage([p],32,-84,33,-83),startsWith('Inside'));
    for (final bad in [http.Response('no',404),http.Response('wrong',200),http.Response('xxx',200)]) {
      await expectLater(p.download(MockClient((_) async => bad), (_) {}), throwsA(anything));
      await store.restore();
      expect(store.installed,isTrue);
    }
    await store.remove();
    expect(coverage([p],32,-84,33,-83),startsWith('OUTSIDE'));
    expect(coverage([p],35.5,-80,36,-79),startsWith('Inside'));
  });
  final file = File('assets/charts/regions.json');
  final pilot = File('tennessee.fapack');
  test('Southeast pack downloads, reopens offline and removes', () async {
    final doc = jsonDecode(await file.readAsString());
    final item = (doc['regions'] as List).singleWhere((v) => v['id'] == 'tennessee');
    expect(item['id'], 'tennessee');
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    EastPack open() => EastPack(root,item['tiles'],item['bytes'],item['count']);
    final bounds = (item['bounds'] as List).cast<double>();
    final request = RegionChart(item['name'], item['id'], item['release'], bounds, open());
    await request.download(MockClient((req) async {
      expect(req.url.pathSegments, contains(doc['southeast']));
      return http.Response.bytes(await pilot.readAsBytes(), 200);
    }), (_) {});
    final restored = open();
    await restored.restore();
    expect(restored.installed, isTrue);
    final p = RegionChart(item['name'], item['id'], item['release'], bounds, restored);
    expect(coverage([p],35.0,-85.3,35.95,-83.9),startsWith('Inside'));
    expect(p.url.pathSegments.last, 'tennessee.fapack');
    await restored.remove();
    expect(coverage([p],35.0,-85.3,35.95,-83.9),startsWith('OUTSIDE'));
  },skip: !pilot.existsSync());
  test('public regional index matches downloaded pack and reopens offline', () async {
    final doc = jsonDecode(await file.readAsString());
    final published = (doc['regions'] as List).where((v) => v['release'] == null);
    if (doc['southeast'] != null) {
      final extras = (doc['regions'] as List).where((v) => v['release'] == doc['southeast']);
      expect(extras.map((v) => v['id']), unorderedEquals(southeastBounds.keys));
      for (final e in extras) {
        expect(e['bounds'], southeastBounds[e['id']]);
      }
    }
    expect(published.map((v) => v['id']), unorderedEquals([
      'mountains','piedmont','coast','carolina','georgia','south','valley','capital',
    ]));
    final item = (doc['regions'] as List).firstWhere((v) => v['id']=='coast');
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final store = EastPack(root,item['tiles'],item['bytes'],item['count']);
    await store.install(File('coast.fapack').openRead());
    await store.restore();
    expect(store.installed,isTrue);
  },skip: !file.existsSync());
}
