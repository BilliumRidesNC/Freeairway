import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/station_weather.dart';

class MetarRefreshResult {
  final Map<String, StationWeather> reports;
  final int failedBatches;
  final int totalBatches;
  const MetarRefreshResult(this.reports, this.failedBatches, this.totalBatches);
}

/// Fetches independent station batches. A valid empty response removes old
/// observations; a failed batch retains only explicitly marked cached reports.
Future<MetarRefreshResult> refreshMetars({
  required Iterable<String> stationIds,
  required Map<String, StationWeather> previous,
  required Future<http.Response> Function(Uri) request,
  void Function(Set<String>, Map<String, StationWeather>, bool)? onBatch,
  int batchSize = 50,
  Future<void> Function(Duration)? wait,
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (batchSize <= 0) throw ArgumentError.value(batchSize);
  final ids = stationIds.toSet().toList();
  final updated = Map<String, StationWeather>.from(previous);
  // Bound extra time during an outage even with nationwide coverage.
  var retriesLeft = 2;
  var throttled = false;
  Future<http.Response> fetch(Uri url) async {
    if (throttled) throw StateError('METAR service throttled');
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await request(url).timeout(timeout);
        final code = response.statusCode;
        if (!const {408, 429, 500, 502, 503, 504}.contains(code)) {
          return response;
        }
        final hint = response.headers['retry-after'];
        if (hint != null) {
          final seconds = int.tryParse(hint);
          // Defer long or date-based instructions to a later refresh.
          if (seconds == null || seconds < 0 || seconds > 5 ||
              retriesLeft == 0 || attempt > 0) {
            throttled = true;
            return response;
          }
          retriesLeft--;
          final delay = Duration(seconds: seconds == 0 ? 1 : seconds);
          await (wait?.call(delay) ?? Future<void>.delayed(delay));
          continue;
        }
        if (attempt > 0 || retriesLeft == 0) {
          if (code == 429) throttled = true;
          return response;
        }
      } on TimeoutException {
        if (attempt > 0 || retriesLeft == 0) rethrow;
      } on http.ClientException {
        if (attempt > 0 || retriesLeft == 0) rethrow;
      }
      final delay = Duration(seconds: 3 - retriesLeft);
      retriesLeft--;
      await (wait?.call(delay) ?? Future<void>.delayed(delay));
    }
  }

  var failed = 0;
  var total = 0;
  for (var i = 0; i < ids.length; i += batchSize) {
    total++;
    final batch = ids.skip(i).take(batchSize).toSet();
    var batchFailed = false;
    final url = Uri.https('aviationweather.gov', '/api/data/metar',
        {'ids': batch.join(','), 'format': 'json'});
    try {
      final response = await fetch(url);
      if (response.statusCode != 200 && response.statusCode != 204) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final parsed = <String, StationWeather>{};
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is! List) throw const FormatException('METAR response not a list');
        for (final item in data) {
          if (item is! Map) throw const FormatException('Invalid METAR record');
          final id = item['icaoId'];
          if (id is! String) throw const FormatException('Missing METAR station identifier');
          if (!batch.contains(id)) continue;
          final wx = parseMetar(id, item);
          final older = parsed[id];
          if (older == null || (wx.obsTime != null &&
              (older.obsTime == null || wx.obsTime!.isAfter(older.obsTime!)))) {
            parsed[id] = wx;
          }
        }
      }
      // Apply atomically only after this batch is successfully decoded.
      for (final id in batch) {
        updated.remove(id);
      }
      updated.addAll(parsed);
    } catch (_) {
      batchFailed = true;
      failed++;
      for (final id in batch) {
        final cached = updated[id];
        if (cached != null) updated[id] = cached.asCached();
      }
    }
    onBatch?.call(batch, updated, batchFailed);
  }
  return MetarRefreshResult(updated, failed, total);
}

StationWeather parseMetar(String id, Map item) {
  final obsRaw = item['obsTime'];
  DateTime? obsTime;
  if (obsRaw is num && obsRaw.isFinite) {
    obsTime = DateTime.fromMillisecondsSinceEpoch(obsRaw.toInt() * 1000, isUtc: true);
  } else if (obsRaw is String && RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(obsRaw)) {
    obsTime = DateTime.tryParse(obsRaw)?.toUtc();
  }

  final dir = item['wdir'];
  final spd = item['wspd'];
  final gst = item['wgst'];
  String? wind;
  if (spd is num) {
    final dLabel = dir == null ? 'Unknown dir' : dir == 'VRB' ? 'VRB' : '$dir°';
    wind = gst is num ? '$dLabel at ${spd}G$gst kt' : '$dLabel at $spd kt';
  }
  final hpa = item['altim'];
  final altim = hpa is num ? '${(hpa * 0.02953).toStringAsFixed(2)} inHg' : null;
  final visRaw = item['visib'];
  final vis = visRaw != null ? '$visRaw SM' : null;

  String? ceiling;
  final clouds = item['clouds'];
  if (clouds is List && clouds.isNotEmpty) {
    // A missing or unrecognized layer could conceal a lower ceiling.
    const nonCeiling = {'CLR', 'SKC', 'FEW', 'SCT', 'NSC', 'NCD'};
    const ceilingCovers = {'BKN', 'OVC', 'VV'};
    final unresolved = clouds.any((layer) =>
        layer is! Map ||
        (!nonCeiling.contains(layer['cover']) &&
            !ceilingCovers.contains(layer['cover'])));
    final ceilingLayers = clouds.whereType<Map>().where(
      (c) => ceilingCovers.contains(c['cover']),
    ).toList();
    if (unresolved) {
      ceiling = 'Unknown cloud layer';
    } else if (ceilingLayers.isNotEmpty) {
      final known = ceilingLayers.where((c) => c['base'] is num).toList()
        ..sort((a, b) => (a['base'] as num).compareTo(b['base'] as num));
      if (known.length != ceilingLayers.length) {
        ceiling = 'Unknown ceiling base';
      } else {
        final layer = known.first;
        ceiling = "${layer['cover']} ${layer['base']} ft";
      }
    } else if (clouds.first is Map) {
      final first = clouds.first as Map;
      final cover = first['cover'];
      final base = first['base'];
      if (nonCeiling.contains(cover)) {
        ceiling = base != null ? 'None ($cover $base)' : 'None ($cover)';
      }
    }
  }

  return StationWeather(stationId: id, fltCat: item['fltCat'] as String?,
      rawOb: item['rawOb'] as String?, wind: wind, altimeter: altim,
      visibility: vis, ceiling: ceiling, obsTime: obsTime);
}
