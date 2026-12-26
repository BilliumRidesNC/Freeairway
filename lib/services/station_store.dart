import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/station_weather.dart';
import 'flight_weather_service.dart';
import 'metar_service.dart';

/// One live METAR source per map session. Snapshots keep immutable reports.
class StationStore extends ChangeNotifier {
  final Future<http.Response> Function(Uri) request;
  final DateTime Function() clock;
  StationStore(this.request, {DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  final _reports = <String,StationWeather>{};
  final _checked = <String,DateTime>{};
  final _failed = <String>{};
  final _pending = <String,int>{};
  int _serial = 0;
  bool _closed = false;
  bool _paused = false;
  bool get busy => _pending.isNotEmpty;
  StationWeather? operator [](String id) => _reports[id];
  bool attempted(String id) => _checked.containsKey(id);
  bool failed(String id) => _failed.contains(id);
  bool pending(String id) => _pending.containsKey(id);

  String missing(String id) {
    if (!isWeatherStation(id)) return 'No eligible weather station';
    if (pending(id)) return 'Retrieving METAR…';
    if (failed(id)) return 'Request failed';
    if (!attempted(id)) return 'Not yet retrieved';
    return _reports.containsKey(id) ? 'Incomplete report' : 'No report returned';
  }

  void pause(bool value) {
    _paused = value;
    if (value) _pending.clear();
  }

  bool _due(String id, DateTime now) {
    if (pending(id)) return false;
    final last = _checked[id];
    if (last == null || last.isAfter(now)) return true;
    final current = _reports[id]?.freshnessAt(now) == WxFreshness.current;
    if (!failed(id) && !_reports.containsKey(id)) return now.difference(last) >= const Duration(minutes: 10);
    return now.difference(last) >= Duration(minutes: current ? 10 : 1);
  }

  Future<int> refresh(Iterable<String> targets, {bool force=false}) async {
    if (_paused || _closed) return 0;
    final now = clock().toUtc();
    final ids = targets.where(isWeatherStation)
        .where((id) => force || _due(id,now)).toSet();
    if (ids.isEmpty) return 0;
    final serial = ++_serial;
    for (final id in ids) {
      _pending[id] = serial;
    }
    notifyListeners();
    final result = await refreshMetars(stationIds: ids, previous: const {},
      request: (uri) {
        if (_closed || _paused || !ids.any((id) => _pending[id] == serial)) {
          return Future.value(http.Response('', 204));
        }
        return request(uri);
      },
      onBatch: (batch, reports, error) {
        if (_closed || _paused) return;
        for (final id in batch) {
          if (_pending[id] != serial) continue;
          _pending.remove(id);
          final time = clock().toUtc();
          _checked[id] = time;
          final old = _reports[id], next = reports[id];
          if (error) {
            _failed.add(id);
            if (old != null) _reports[id] = old.asCached();
            continue;
          }
          _failed.remove(id);
          if (next == null) {
            _reports.remove(id);
          } else if (old?.obsTime != null &&
              !old!.obsTime!.isAfter(time.add(const Duration(minutes: 5))) &&
              (next.obsTime == null || next.obsTime!.isBefore(old.obsTime!))) {
            _reports[id] = old.asCached();
          } else {
            _reports[id] = next;
          }
        }
        notifyListeners();
      });
    return result.failedBatches;
  }

  @override
  void dispose() {
    _closed = true;
    _pending.clear();
    super.dispose();
  }
}
