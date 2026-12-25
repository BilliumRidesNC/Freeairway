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
  test('public regional index matches downloaded pack and reopens offline', () async {
    final doc = jsonDecode(await file.readAsString());
    expect(doc['regions'],hasLength(8));
    final item = (doc['regions'] as List).firstWhere((v) => v['id']=='coast');
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final store = EastPack(root,item['tiles'],item['bytes'],item['count']);
    await store.install(File('coast.fapack').openRead());
    await store.restore();
    expect(store.installed,isTrue);
  },skip: !file.existsSync());
}
