import 'dart:convert';
import 'package:http/http.dart' as http;

import '../models/station_weather.dart' show observationTime;

enum TafStatus { validWindow, notYetValid, expired, unknown, cancelled }

DateTime? _utc(Object? value) =>
    observationTime(value is String ? value.replaceFirst(' ', 'T') : value);

final _header = RegExp(
    r'^(?:TAF )?(?:(AMD|COR) )?([A-Z]{4}) (\d{6})Z (.+)$');
final _period = RegExp(r'^(\d{4})/(\d{4}) (.+)$');
String _two(int n) => n.toString().padLeft(2, '0');
String _hour(DateTime t) => _two(t.day) + _two(t.hour);

String _normalized(String text) => text.trim().replaceFirst(RegExp(r'=$'), '')
    .trim().replaceAll(RegExp(r'\s+'), ' ');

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
    final issue = _utc(row['issueTime']);
    final header = _header.firstMatch(_normalized(raw));
    if (header == null || !isWeatherStation(station) || header[2] != station ||
        issue == null || header[3] != _hour(issue) + _two(issue.minute)) {
      throw const FormatException('Invalid TAF station or issue time');
    }
    final body = header[4]!;
    if (body == 'NIL' || body == 'CNL') {
      return TerminalForecast(station, raw, issue, null, null);
    }
    final period = _period.firstMatch(body);
    final first = _utc(row['validTimeFrom']), last = _utc(row['validTimeTo']);
    if (period == null || first == null || last == null ||
        first != DateTime.utc(first.year, first.month, first.day, first.hour) ||
        last != DateTime.utc(last.year, last.month, last.day, last.hour) ||
        period[1] != _hour(first) ||
        (period[2] != _hour(last) && !(last.hour == 0 &&
          period[2] == _two(last.subtract(const Duration(days: 1)).day) + '24')) ||
        !first.isBefore(last) || !issue.isBefore(last) ||
        last.difference(first) > const Duration(hours: 30) ||
        issue.difference(first).abs() > const Duration(hours: 30)) {
      throw const FormatException('Invalid or conflicting TAF period');
    }
    final text = period[3]!;
    if (text != 'CNL' && text != 'NIL' &&
        (!RegExp(r'^(?:VRB|\d{3})\d{2,3}(?:G\d{2,3})?(?:KT|MPS)\s').hasMatch(text) ||
        RegExp(r'\b(CNL|NIL)\b').hasMatch(text.split(' RMK ').first))) {
      throw const FormatException('Incomplete TAF body');
    }
    return TerminalForecast(station, raw, issue, first, last);
  }

  bool get nil => _normalized(raw).endsWith(' NIL');
  bool get _withdrawn => RegExp(r'^\d{4}/\d{4} (?:CNL|NIL)$|^(?:CNL|NIL)$')
      .hasMatch(_header.firstMatch(_normalized(raw))?[4] ?? '');
  String? get revision => _header.firstMatch(_normalized(raw))?[1];

  TafStatus statusAt(DateTime now) {
    final i = issued, f = from, u = until;
    if (i == null || i.isAfter(now.add(const Duration(minutes: 5)))) {
      return TafStatus.unknown;
    }
    if (_withdrawn) return TafStatus.cancelled;
    if (f == null || u == null || !f.isBefore(u) || !i.isBefore(u)) {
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
  final Set<String> rejected;
  const TafResult(this.reports, {required this.failed, this.rejected = const {}});
}

bool isWeatherStation(String id) => RegExp(r'^[A-Z]{4}$').hasMatch(id);

/// Limited explicit requests; an empty successful response clears prior data.
Future<TafResult> fetchTafs(Iterable<String> stationIds,
    Map<String, TerminalForecast> previous,
    Future<http.Response> Function(Uri) request, {DateTime Function()? clock}) async {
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
    final now = (clock ?? DateTime.now)().toUtc();
    final reports = <String, TerminalForecast>{};
    final invalid = <String>{};
    final conflicts = <String>{};
    for (final row in decoded) {
      if (row is! Map || row['icaoId'] is! String || !isWeatherStation(row['icaoId'])) {
        throw const FormatException('Unidentified TAF row');
      }
      final id = row['icaoId'] as String;
      if (!ids.contains(id)) continue;
      try {
        final report = TerminalForecast.fromJson(row);
        if (report.statusAt(now) == TafStatus.unknown) {
          invalid.add(id);
          continue;
        }
        final current = reports[id];
        if (current == null || report.issued!.isAfter(current.issued!)) {
          reports[id] = report;
          conflicts.remove(id);
        } else if (report.issued == current.issued &&
            _normalized(report.raw) != _normalized(current.raw)) {
          // A withdrawal at the same issue time supersedes a forecast.
          // Never use response order to choose between active versions.
          if (report._withdrawn && !current._withdrawn) {
            reports[id] = report;
            conflicts.remove(id);
          } else if (current._withdrawn == report._withdrawn) {
            conflicts.add(id);
          }
        }
      } on FormatException {
        invalid.add(id);
      }
    }
    invalid.addAll(conflicts);
    for (final id in ids) {
      final next = reports[id], old = previous[id];
      if (old != null && old.issued != null && next != null &&
          !old.issued!.isAfter(now.add(const Duration(minutes: 5)))) {
        final sameTime = next.issued == old.issued;
        final replacement = next._withdrawn || (!old._withdrawn &&
            (next.revision == 'COR' && old.revision != 'COR' ||
             next.revision == 'AMD' && old.revision == null));
        if (next.issued!.isBefore(old.issued!) || (sameTime && !replacement &&
            _normalized(next.raw) != _normalized(old.raw))) {
          invalid.add(id);
        }
      }
      if (invalid.contains(id)) {
        reports.remove(id);
        if (old != null) reports[id] = old.asCached();
      }
    }
    return TafResult(reports, failed: invalid.isNotEmpty, rejected: invalid);
  } catch (_) {
    return TafResult({
      for (final id in ids)
        if (previous.containsKey(id)) id: previous[id]!.asCached()
    }, failed: true);
  }
}

