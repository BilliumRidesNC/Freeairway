import 'dart:convert';
import 'package:http/http.dart' as http;

enum TafStatus { validWindow, notYetValid, expired, unknown, cancelled }

DateTime? _utc(dynamic value) {
  if (value is int && value >= 0 && value < 4102444800) {
    return DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true);
  }
  if (value is String && RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(value)) {
    return DateTime.tryParse(value)?.toUtc();
  }
  return null;
}

class TerminalForecast {
  final String station;
  final String raw;
  final DateTime? issued, from, until;
  final bool cached;
  const TerminalForecast(this.station, this.raw, this.issued, this.from,
      this.until, {this.cached = false});

  factory TerminalForecast.fromJson(Map row) {
    final station = row['icaoId'], raw = row['rawTAF'];
    if (station is! String || raw is! String || raw.trim().isEmpty) {
      throw const FormatException('Incomplete TAF');
    }
    return TerminalForecast(station, raw, _utc(row['issueTime']),
        _utc(row['validTimeFrom']), _utc(row['validTimeTo']));
  }

  TafStatus statusAt(DateTime now) {
    if (RegExp(r'\b(CNL|NIL)\b').hasMatch(raw)) return TafStatus.cancelled;
    final i = issued, f = from, u = until;
    if (i == null || f == null || u == null || !f.isBefore(u) ||
        !i.isBefore(u) || i.isAfter(now.add(const Duration(minutes: 5)))) {
      return TafStatus.unknown;
    }
    if (now.isBefore(f)) return TafStatus.notYetValid;
    if (!now.isBefore(u)) return TafStatus.expired;
    return TafStatus.validWindow;
  }

  TerminalForecast asCached() =>
      TerminalForecast(station, raw, issued, from, until, cached: true);
}

class TafResult {
  final Map<String, TerminalForecast> reports;
  final bool failed;
  const TafResult(this.reports, {required this.failed});
}

bool isWeatherStation(String id) => RegExp(r'^[A-Z]{4}$').hasMatch(id);

/// Limited explicit requests; an empty successful response clears prior data.
Future<TafResult> fetchTafs(Iterable<String> stationIds,
    Map<String, TerminalForecast> previous,
    Future<http.Response> Function(Uri) request) async {
  final ids = stationIds.where(isWeatherStation).toSet();
  if (ids.isEmpty) return const TafResult({}, failed: false);
  if (ids.length > 30) throw ArgumentError('At most 30 stations per request');
  try {
    final response = await request(Uri.https('aviationweather.gov',
        '/api/data/taf', {'ids': ids.join(','), 'format': 'json'}))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 204) return const TafResult({}, failed: false);
    if (response.statusCode != 200) throw StateError('HTTP failure');
    final decoded = jsonDecode(response.body);
    if (decoded is! List) throw const FormatException('Expected TAF list');
    final reports = <String, TerminalForecast>{};
    for (final row in decoded) {
      if (row is! Map || row['icaoId'] is! String) {
        throw const FormatException('Invalid TAF row');
      }
      if (!ids.contains(row['icaoId'])) continue;
      final report = TerminalForecast.fromJson(row);
      final existing = reports[report.station];
      // Do not pick an older forecast, or guess between conflicting amendments.
      if (existing == null) {
        reports[report.station] = report;
      } else if (report.issued == null || existing.issued == null ||
          (report.issued == existing.issued && report.raw != existing.raw)) {
        throw const FormatException('Ambiguous TAF versions');
      } else if (report.issued!.isAfter(existing.issued!)) {
        reports[report.station] = report;
      }
    }
    return TafResult(reports, failed: false);
  } catch (_) {
    return TafResult({
      for (final id in ids)
        if (previous.containsKey(id)) id: previous[id]!.asCached()
    }, failed: true);
  }
}

class WindReference {
  final String raw;
  final DateTime retrieved;
  const WindReference(this.raw, this.retrieved);
}

/// Raw official FD table only: no inference of station, altitude or validity.
Future<WindReference> fetchWindReference(String region, String period,
    Future<http.Response> Function(Uri) request) async {
  if (!const {'bos', 'mia'}.contains(region) ||
      !const {'06', '12', '24'}.contains(period)) {
    throw ArgumentError('Unsupported wind table selection');
  }
  final result = await request(Uri.https('aviationweather.gov',
      '/api/data/windtemp', {'region': region, 'level': 'low', 'fcst': period}))
      .timeout(const Duration(seconds: 12));
  final body = result.body.trim();
  if (result.statusCode != 200 || body.length > 100000 ||
      !RegExp(r'\bVALID\b', caseSensitive: false).hasMatch(body) ||
      !RegExp(r'\bFT\b').hasMatch(body) ||
      body.contains('<') || body.startsWith('{')) {
    throw const FormatException('Wind table unavailable or unrecognized');
  }
  return WindReference(body, DateTime.now().toUtc());
}
