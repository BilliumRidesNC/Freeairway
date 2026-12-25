import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';

/// An intentionally limited offline chart preview. The asset index is checked
/// at load time; a missing or invalid pack is never offered as a basemap.
class ChartPack {
  ChartPack._(this.effective, this.expires, this.tiles) : folder = null;
  ChartPack.edition(this.effective, this.expires, this.folder, this.tiles);
  final String? folder;
  String get endLabel => expires.toUtc().toIso8601String().substring(0,10);
  String get dateLabel => '${effective.toUtc().toIso8601String().substring(0,10)} – $endLabel • 0901Z';
  final DateTime effective;
  final DateTime expires;
  final Set<String> tiles;

  static const source =
      'https://aeronav.faa.gov/visual/12-24-2026/sectional-files/Charlotte.zip';
  static const effectiveStamp = '2026-12-24T09:01:00Z';
  static const expiresStamp = '2027-02-18T09:01:00Z';

  static const bounds = [-81.2, 35.0, -78.55, 36.2];
  static const digest = '73f54ad52fe7900e4e7443d1f1514e242e9fe02da1aa895a4fd93075c672b6f9';

  static String viewNotice(double south, double west, double north, double east, {List<double> bounds = ChartPack.bounds}) {
    if (east <= bounds[0] || west >= bounds[2] || north <= bounds[1] || south >= bounds[3]) {
      return 'OUTSIDE CHART • No sectional coverage';
    }
    if (west < bounds[0] || south < bounds[1] || east > bounds[2] || north > bounds[3]) {
      return 'PARTIAL CHART • Blank areas uncovered';
    }
    return 'Inside chart excerpt • Ground test only';
  }

  static ChartPack? fromJson(Map<String, dynamic> json, Set<String> assets) {
    if (json['available'] != true ||
        json['source'] != source ||
        json['sourceSha256'] != digest ||
        jsonEncode(json['bounds']) != jsonEncode(bounds) ||
        json['effective'] != effectiveStamp ||
        json['expires'] != expiresStamp ||
        json['tiles'] is! List) return null;
    final entries = json['tiles'] as List;
    final tiles = <String>{};
    final pattern = RegExp(r'^assets/charts/tiles/(7|8|9|10|11|12)/[0-9]+/[0-9]+\.png$');
    for (final entry in entries) {
      if (entry is! String || !pattern.hasMatch(entry) || !assets.contains(entry)) {
        return null;
      }
      if (!tiles.add(entry)) return null;
    }
    if (tiles.isEmpty || ![7, 8, 9, 10, 11, 12].every(
        (z) => tiles.any((p) => p.startsWith('assets/charts/tiles/$z/')))) {
      return null;
    }
    return ChartPack._(DateTime.parse(effectiveStamp), DateTime.parse(expiresStamp),
        Set.unmodifiable(tiles));
  }

  static Future<ChartPack?> load({AssetBundle? bundle}) async {
    final b = bundle ?? rootBundle;
    try {
      final json = jsonDecode(await b.loadString('assets/charts/manifest.json'));
      if (json is! Map<String, dynamic> || json['available'] != true) return null;
      final manifest = await AssetManifest.loadFromAssetBundle(b);
      return fromJson(json, manifest.listAssets().toSet());
    } catch (_) {
      return null;
    }
  }

  String currency(DateTime now) {
    if (now.isBefore(effective)) return 'NOT YET EFFECTIVE';
    if (!now.isBefore(expires)) return 'EXPIRED';
    return 'WITHIN PUBLISHED DATES';
  }

  String notice(DateTime now, {String extent = 'Blank areas: no chart coverage.'}) =>
      'FAA VFR excerpts • ${currency(now)}\n'
      '$dateLabel\n'
      'Partial coverage • Ground test only\n'
      '$extent';

  bool containsTile(int z, int x, int y) =>
      tiles.contains('assets/charts/tiles/$z/$x/$y.png');
}

/// Missing tiles deliberately do not fall back to a non-aeronautical map.
class ChartTileProvider extends TileProvider {
  ChartTileProvider(this.pack, {this.folder, this.extra, this.overlay = false});
  final bool overlay;
  final String? folder;
  final Map<String, dynamic>? extra;
  final ChartPack pack;
  static final _blank = MemoryImage(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII='));

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final z = coordinates.z.toInt();
    final x = coordinates.x.toInt();
    final y = coordinates.y.toInt();
    final key = '$z/$x/$y.png';
    if (folder != null && extra?.containsKey(key) == true) {
      return FileImage(File('$folder/$key'));
    }
    if (overlay || !pack.containsTile(z, x, y)) return _blank;
    if (pack.folder != null) return FileImage(File('${pack.folder}/$key'));
    return AssetImage('assets/charts/tiles/$z/$x/$y.png');
  }
}
