import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';

/// An intentionally limited offline chart preview. The asset index is checked
/// at load time; a missing or invalid pack is never offered as a basemap.
class ChartPack {
  ChartPack._(this.effective, this.expires, this.tiles);
  final DateTime effective;
  final DateTime expires;
  final Set<String> tiles;

  static const source =
      'https://aeronav.faa.gov/visual/12-24-2026/sectional-files/Charlotte.zip';
  static const effectiveStamp = '2026-12-24T09:01:00Z';
  static const expiresStamp = '2027-02-18T09:01:00Z';

  static ChartPack? fromJson(Map<String, dynamic> json, Set<String> assets) {
    if (json['available'] != true ||
        json['source'] != source ||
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
      tiles.add(entry);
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

  String notice(DateTime now) =>
      'FAA Charlotte • ${currency(now)}\n'
      '24 Dec 2026–18 Feb 2027 (0901Z)\n'
      'LIMITED NC PREVIEW • Ground test only\n'
      'Blank areas: no chart coverage.';

  bool containsTile(int z, int x, int y) =>
      tiles.contains('assets/charts/tiles/$z/$x/$y.png');
}

/// Missing tiles deliberately do not fall back to a non-aeronautical map.
class ChartTileProvider extends TileProvider {
  ChartTileProvider(this.pack);
  final ChartPack pack;
  static final _blank = MemoryImage(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII='));

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final z = coordinates.z.toInt();
    final x = coordinates.x.toInt();
    final y = coordinates.y.toInt();
    if (!pack.containsTile(z, x, y)) return _blank;
    return AssetImage('assets/charts/tiles/$z/$x/$y.png');
  }
}
