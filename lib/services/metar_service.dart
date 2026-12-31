import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'package:http/http.dart' as http;
import '../models/station_weather.dart';
import 'metar_interpretation.dart';

export 'metar_interpretation.dart' show parseMetar;

// One cooldown per live station store. All times are UTC.
class MetarCooldown {
  final DateTime Function() clock;
  MetarCooldown(this.clock);

  DateTime? _until;
  bool get active => _until != null && clock().toUtc().isBefore(_until!);

  Duration delayFor(String hint) {
    const fallback = Duration(minutes: 1);
    final seconds = int.tryParse(hint.trim());
    if (seconds != null) {
      if (seconds < 0 || seconds > 253402300799) return fallback;
      return Duration(seconds: seconds == 0 ? 1 : seconds);
    }
    try {
      final delay = HttpDate.parse(hint.trim()).difference(clock().toUtc());
      return delay < const Duration(seconds: 1) ? const Duration(seconds: 1) : delay;
    } catch (_) {
      return fallback;
    }
  }

  void defer(Duration delay) {
    final until = clock().toUtc().add(delay);
    if (_until == null || until.isAfter(_until!)) _until = until;
  }
}

/// Shared across batches in one drain, including overlapping map refreshes.
class MetarRetryBudget {
  int remaining = 2;
}

class MetarRefreshResult {
  final Map<String, StationWeather> reports;
  final int failedBatches;
  final int totalBatches;
  final Set<String> deferred;
  final Set<String> rejected;
  const MetarRefreshResult(this.reports, this.failedBatches, this.totalBatches,
      {this.deferred = const {}, this.rejected = const {}});
}

/// Fetches independent station batches. A valid empty response removes old
/// observations; a failed batch retains only explicitly marked cached reports.
Future<MetarRefreshResult> refreshMetars({
  required Iterable<String> stationIds,
  required Map<String, StationWeather> previous,
  required Future<http.Response> Function(Uri) request,
  void Function(Set<String>, Map<String, StationWeather>, bool)? onBatch,
  int batchSize = 50,
  MetarCooldown? cooldown,
  MetarRetryBudget? budget,
  bool Function()? cancelled,
  Future<void> Function(Duration)? wait,
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (batchSize <= 0) throw ArgumentError.value(batchSize);
  final ids = stationIds.toSet().toList();
  final updated = Map<String, StationWeather>.from(previous);
  final retries = budget ?? MetarRetryBudget();
  final gate = cooldown ?? MetarCooldown(DateTime.now);
  final sleep = wait ?? ((Duration d) => Future<void>.delayed(d));
  Future<http.Response> fetch(Uri url) async {
    for (var attempt = 0; ; attempt++) {
      if (cancelled?.call() == true) throw StateError('Refresh cancelled');
      final canRetry = attempt == 0 && retries.remaining > 0;
      try {
        final response = await request(url).timeout(timeout);
        final code = response.statusCode;
        if (!const {408, 429, 500, 502, 503, 504}.contains(code)) {
          return response;
        }
        final hint = response.headers['retry-after'];
        if (hint != null) {
          final delay = gate.delayFor(hint);
          if (!canRetry || delay > const Duration(seconds: 5)) {
            gate.defer(delay);
            return response;
          }
          retries.remaining--;
          await sleep(delay);
          continue;
        }
        if (!canRetry) {
          if (code == 429) gate.defer(const Duration(minutes: 1));
          return response;
        }
      } on TimeoutException {
        if (!canRetry) rethrow;
      } on http.ClientException {
        if (!canRetry) rethrow;
      }
      final delay = Duration(seconds: 3 - retries.remaining);
      retries.remaining--;
      await sleep(delay);
    }
  }

  var failed = 0;
  var total = 0;
  final deferred = <String>{};
  final rejected = <String>{};
  for (var i = 0; i < ids.length; i += batchSize) {
    if (gate.active || cancelled?.call() == true) {
      deferred.addAll(ids.skip(i));
      for (final id in deferred) {
        final old = updated[id];
        if (old != null) updated[id] = old.asCached();
      }
      break;
    }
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
      final invalid = <String>{};
      final ambiguous = <String>{};
      final latest = gate.clock().toUtc().add(const Duration(minutes: 5));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is! List) throw const FormatException('METAR response not a list');
        for (final item in data) {
          if (item is! Map) throw const FormatException('Invalid METAR record');
          final id = item['icaoId'];
          if (id is! String) throw const FormatException('Missing METAR station identifier');
          if (!batch.contains(id)) continue;
          // Reject only the named station when the record can be attributed.
          // A malformed envelope or unidentified row still fails atomically.
          try {
            final wx = parseMetar(id, item);
            final time = wx.obsTime!;
            if (time.isAfter(latest)) {
              invalid.add(id);
              continue;
            }
            final prior = parsed[id];
            if (prior == null || time.isAfter(prior.obsTime!)) {
              parsed[id] = wx;
              ambiguous.remove(id);
            } else if (time == prior.obsTime && !sameObservation(wx, prior)) {
              ambiguous.add(id);
            }
          } on FormatException {
            invalid.add(id);
          }
        }
      }
      invalid.addAll(ambiguous);
      for (final id in batch) {
        final previous = updated[id];
        final next = parsed[id];
        if (invalid.contains(id)) {
          rejected.add(id);
          if (previous != null) updated[id] = previous.asCached();
        } else if (next == null) {
          updated.remove(id);
        } else {
          updated[id] = next;
        }
      }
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
  return MetarRefreshResult(updated, failed, total, deferred: deferred, rejected: rejected);
}
