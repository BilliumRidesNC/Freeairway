import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../models/chart_pack.dart';
import 'east_pack.dart';

// Constrain downloads to the reviewed windows for this client.
const southeastBounds = <String, List<double>>{
  'tennessee': [-85.65, 34.9, -83.4, 36.05],
  'alabama': [-87.85, 32.06, -85.1, 35.1],
  'gulf': [-87.85, 30.12, -84.82, 32.09],
  'northflorida': [-84.86, 29.45, -80.72, 30.7],
  'centralflorida': [-83.35, 28.12, -80.45, 29.6],
  'kentucky': [-84.9, 36.025, -82.95, 38.6],
};

class RegionChart {
  final String name, id, tag;
  final List<double> bounds;
  final EastPack store;
  final bool importOnly;
  RegionChart(this.name, this.id, this.tag, this.bounds, this.store,
      {this.importOnly = false});

  Uri get url => Uri.https('github.com', '/BilliumRidesNC/Freeairway/releases/download/$tag/$id.fapack');

  Future<void> download(http.Client client, void Function(int) progress) async {
    if (importOnly) throw const FormatException('Import-only pilot');
    final response = await client.send(http.Request('GET', url)).timeout(const Duration(seconds: 45));
    if (response.statusCode != 200 || (response.contentLength != null && response.contentLength != store.bytes)) {
      throw const HttpException('Pack unavailable');
    }
    var total = 0;
    await store.install(response.stream.timeout(const Duration(seconds: 45)).map((data) {
      total += data.length;
      progress(total);
      return data;
    }));
  }

  static Future<List<RegionChart>> load(EastPack? east) async {
    final raw = await rootBundle.loadString('assets/charts/regions.json');
    final doc = jsonDecode(raw);
    if (doc['effective'] != ChartPack.effectiveStamp || doc['expires'] != ChartPack.expiresStamp ||
        !RegExp(r'^charts-[0-9a-f]{40}$').hasMatch(doc['tag'])) throw const FormatException();
    final root = await getApplicationSupportDirectory();
    final result = <RegionChart>[];
    if (east != null) {
      result.add(RegionChart('NC East', 'NC-East', doc['tag'], [-78.55,35,-76.55,36.2], east));
    }
    for (final item in doc['regions']) {
      final id = item['id'] as String;
      if (!RegExp(r'^[a-z-]+$').hasMatch(id)) throw const FormatException();
      final bounds = (item['bounds'] as List).map((e) => (e as num).toDouble()).toList();
      final release = item['release'] as String?;
      final extra = southeastBounds.containsKey(id);
      if (extra != (release != null) || (extra && (release != 'se218-20261224' || !listEquals(bounds, southeastBounds[id])))) {
        throw const FormatException('Unexpected regional release');
      }
      final store = EastPack(Directory('${root.path}/regional/$id'), item['tiles'], item['bytes'], item['count']);
      await store.restore();
      result.add(RegionChart(item['name'], id, release ?? doc['tag'],
          bounds, store, importOnly: item['importOnly'] == true));
    }
    return result;
  }
}

// Sweep longitude strips. A corner test alone misses holes between packs.
String coverage(List<RegionChart> packs, double s, double w, double n, double e) {
  const partial = 'PARTIAL CHART • Check pack edges';
  const outside = 'OUTSIDE CHART • No sectional coverage';
  const inside = 'Inside chart excerpt • Ground test only';
  if (!(s < n && w < e)) return outside;
  final boxes = <List<double>>[];
  final cuts = {w, e};
  for (final b in [ChartPack.bounds, for (final p in packs) if (p.store.installed) p.bounds]) {
    if (b[0] >= e || b[2] <= w || b[1] >= n || b[3] <= s) continue;
    if (b[0] <= w && b[2] >= e && b[1] <= s && b[3] >= n) return inside;
    boxes.add(b);
    if (b[0] > w) cuts.add(b[0]);
    if (b[2] < e) cuts.add(b[2]);
  }
  if (boxes.isEmpty) return outside;
  boxes.sort((a, b) => a[1].compareTo(b[1]));
  final edges = cuts.toList()..sort();
  for (var i = 1; i < edges.length; i++) {
    var top = s;
    for (final b in boxes) {
      if (b[0] > edges[i - 1] || b[2] < edges[i]) continue;
      if (b[1] > top) return partial;
      if (b[3] > top) top = b[3];
      if (top >= n) break;
    }
    if (top < n) return partial;
  }
  return inside;
}
