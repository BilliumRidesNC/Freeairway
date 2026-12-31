import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/station_weather.dart';
import 'flight_weather_service.dart';
import 'metar_interpretation.dart' show isCorrection, sameObservation;
import 'metar_service.dart';

/// One live METAR source per map session. Snapshots keep immutable reports.
class StationStore extends ChangeNotifier {
  final Future<http.Response> Function(Uri) request;
  final DateTime Function() clock;
  final Future<void> Function(Duration) _wait;
  late final _cooldown = MetarCooldown(clock);

  StationStore(this.request, {DateTime Function()? clock,
      Future<void> Function(Duration)? wait})
      : clock = clock ?? DateTime.now,
        _wait = wait ?? ((d) => Future<void>.delayed(d));

  Timer? _expiry;

  // Repaint map and weather detail together after the inclusive age cutoff.
  // This is a presentation change only. No request or timestamp is updated.
  void _scheduleExpiry() {
    _expiry?.cancel();
    if (_closed || !hasListeners) return;
    final now = clock().toUtc();
    DateTime? earliest;
    for (final report in _reports.values) {
      final time = report.obsTime;
      if (time == null) continue;
      final end = time.add(StationWeather.maxAge);
      if (!end.isBefore(now) && (earliest == null || end.isBefore(earliest))) {
        earliest = end;
      }
    }
    if (earliest == null) return;
    _expiry = Timer(earliest.difference(now) + const Duration(milliseconds: 1), () {
      if (_closed) return;
      notifyListeners();
      _scheduleExpiry();
    });
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_expiry?.isActive != true) _scheduleExpiry();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _expiry?.cancel();
  }

  final _reports = <String, StationWeather>{};
  final _checked = <String, DateTime>{};
  final _failed = <String>{};
  final _invalid = <String>{};
  final _deferred = <String>{};

  // One completion per station. A non-null token identifies one failed batch
  // even when several callers share some or all of its stations.
  final _pending = <String, Completer<Object?>>{};
  final _queue = <String>{};
  final _priority = <String>{};
  final _viewportOnly = <String>{};
  final _mapPriority = <String>{};
  Set<String> _targets = const {};
  int _added = 0, _removed = 0, _unresolved = 0;

  // A changed target set is not evidence of a successful retrieval.
  Set<String> get mapTargets => _targets;
  ({int targets, int added, int removed, int unresolved, int deferred}) get scope => (
    targets: _targets.length, added: _added, removed: _removed,
    unresolved: _unresolved, deferred: _targets.where(deferred).length,
  );

  bool _trackTargets(Set<String> ids) {
    if (setEquals(ids, _targets)) return false;
    final dropped = _targets.difference(ids);
    _added = ids.difference(_targets).length;
    _removed = dropped.length;
    _unresolved = dropped.where((id) => failed(id) || deferred(id)).length;
    _targets = Set.unmodifiable(ids);
    return true;
  }
  DateTime? _lastStart;
  int _generation = 0;
  bool _draining = false;
  bool _closed = false;
  bool _paused = false;

  bool get busy => _pending.isNotEmpty;
  bool get coolingDown => _cooldown.active;
  bool get paused => _paused || _closed;
  StationWeather? operator [](String id) => _reports[id];
  bool attempted(String id) => _checked.containsKey(id);
  bool failed(String id) => _failed.contains(id);
  bool pending(String id) => _pending.containsKey(id);
  bool deferred(String id) => _deferred.contains(id);

  String missing(String id) {
    if (!isWeatherStation(id)) return 'No eligible weather station';
    if (pending(id)) return 'Retrieving METAR…';
    if (deferred(id)) return 'METAR refresh deferred';
    if (_invalid.contains(id)) return 'Invalid or conflicting METAR';
    if (failed(id)) return 'Request failed';
    if (!attempted(id)) return 'Not yet retrieved';
    return _reports.containsKey(id) ? 'Incomplete report' : 'No report returned';
  }

  String? warning(Iterable<String> targets) {
    final failures = targets.where((id) => failed(id) && !deferred(id) && !_invalid.contains(id)).length;
    final invalid = targets.where((id) => _invalid.contains(id) && !deferred(id)).length;
    final delayed = targets.where(deferred).length;
    final parts = [
      if (failures > 0) 'Failed stations: $failures',
      if (invalid > 0) 'Invalid or conflicting METARs: $invalid',
      if (delayed > 0) 'Deferred stations: $delayed',
    ];
    return parts.isEmpty ? null : parts.join(' • ');
  }

  void pause(bool value) {
    _paused = value;
    if (!value) return;
    _generation++;
    for (final pending in _pending.values) {
      pending.complete(null);
    }
    _pending.clear();
    _priority.clear();
    _mapPriority.clear();
    _queue.clear();
    _viewportOnly.clear();
  }

  bool _due(String id, DateTime now) {
    final last = _checked[id];
    if (deferred(id) || last == null || last.isAfter(now)) return true;
    final current = _reports[id]?.freshnessAt(now) == WxFreshness.current;
    final empty = !failed(id) && !_reports.containsKey(id);
    return now.difference(last) >= Duration(minutes: current || empty ? 10 : 1);
  }

  /// A forced refresh bypasses the local freshness interval only. Joins wait
  /// for the same result, including the failure of a shared batch.
  Future<int> refresh(Iterable<String> targets, {bool force = false,
      Iterable<String> priority = const [], bool viewport = false}) async {
    if (paused) return 0;
    final now = clock().toUtc();
    final ids = targets.where(isWeatherStation).toSet();
    final preferred = priority.toSet();
    final changed = viewport && _trackTargets(ids);
    if (viewport) {
      // Discard obsolete unsent map work without cancelling route-page joins.
      for (final id in _viewportOnly.difference(ids)) {
        _queue.remove(id);
        _priority.remove(id);
        _viewportOnly.remove(id);
        _pending.remove(id)?.complete(null);
      }
    }
    final waits = <Future<Object?>>[];
    for (final id in ids) {
      if (!_pending.containsKey(id)) {
        if (!force && !_due(id, now)) continue;
        _pending[id] = Completer<Object?>();
        _queue.add(id);
        if (viewport) _viewportOnly.add(id);
      }
      if (!viewport) _viewportOnly.remove(id);
      if (!viewport && _queue.contains(id) && preferred.contains(id)) _priority.add(id);
      waits.add(_pending[id]!.future);
    }
    if (viewport) {
      // Replace map priorities and distance order even when all IDs overlap.
      // Explicit page requests keep their place, including joins during a pan.
      _mapPriority
        ..clear()
        ..addAll(ids.where((id) => _queue.contains(id) && preferred.contains(id)));
      _queue
        ..removeAll(_viewportOnly)
        ..addAll(ids.where(_viewportOnly.contains));
    }
    if (waits.isEmpty) {
      if (changed) notifyListeners();
      return 0;
    }
    notifyListeners();
    if (!_draining) unawaited(_drain());
    final results = await Future.wait(waits);
    return results.whereType<Object>().toSet().length;
  }

  Future<void> _drain() async {
    _draining = true;
    try {
      final budget = MetarRetryBudget();
      while (!paused && _queue.isNotEmpty) {
        // Pace the whole session. Retry delays already wait at least a second.
        final last = _lastStart;
        if (!coolingDown && last != null) {
          final elapsed = clock().toUtc().difference(last);
          const spacing = Duration(seconds: 1);
          if (elapsed < spacing) {
            await _wait(elapsed.isNegative ? spacing : spacing - elapsed);
            if (paused || _queue.isEmpty) break;
          }
        }
        final generation = _generation;
        final batch = coolingDown
            ? _queue.toSet()
            : <String>{..._priority, ..._mapPriority, ..._queue}.take(50).toSet();
        _queue.removeAll(batch);
        _priority.removeAll(batch);
        _mapPriority.removeAll(batch);
        _viewportOnly.removeAll(batch);
        final result = await refreshMetars(
          stationIds: batch, previous: const {}, budget: budget,
          cooldown: _cooldown, wait: _wait,
          cancelled: () => generation != _generation,
          request: (uri) {
            _lastStart = clock().toUtc();
            return request(uri);
          },
        );
        if (generation != _generation) continue;
        final batchToken = Object();
        for (final id in batch) {
          final next = result.reports[id];
          final prior = _reports[id];
          final conflict = prior != null && next != null &&
              prior.obsTime == next.obsTime && !sameObservation(prior, next) &&
              !isCorrection(next);
          final invalid = result.rejected.contains(id) || conflict;
          final failed = invalid || result.failedBatches > 0;
          if (result.deferred.contains(id)) {
            // Keep the previous attempt and observation times intact.
            _deferred.add(id);
            _cache(id);
          } else {
            _deferred.remove(id);
            if (invalid) {
              _invalid.add(id);
            } else {
              _invalid.remove(id);
            }
            _apply(id, next, failed);
          }
          _pending.remove(id)!.complete(failed ? batchToken : null);
        }
        _scheduleExpiry();
        notifyListeners();
      }
    } finally {
      _draining = false;
    }
  }

  void _cache(String id) {
    final old = _reports[id];
    if (old != null) _reports[id] = old.asCached();
  }

  void _apply(String id, StationWeather? next, bool error) {
    final time = clock().toUtc();
    _checked[id] = time;
    if (error) {
      _failed.add(id);
      _cache(id);
      return;
    }
    _failed.remove(id);
    final oldTime = _reports[id]?.obsTime;
    if (next == null) {
      _reports.remove(id);
    } else if (oldTime != null &&
        !oldTime.isAfter(time.add(const Duration(minutes: 5))) &&
        (next.obsTime == null || next.obsTime!.isBefore(oldTime))) {
      _cache(id);
    } else {
      _reports[id] = next;
    }
  }

  @override
  void dispose() {
    _closed = true;
    _expiry?.cancel();
    pause(true);
    super.dispose();
  }
}
