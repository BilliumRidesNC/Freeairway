import 'aloft_panel.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../models/station_weather.dart';
import '../services/metar_service.dart';
import '../services/flight_weather_service.dart';

class WeatherWaypoint {
  final String id;
  final String? station;
  final double? lat, lon;
  const WeatherWaypoint(this.id, this.station, {this.lat, this.lon});
}

class FlightWeatherPage extends StatefulWidget {
  final List<WeatherWaypoint> waypoints;
  final bool demo;
  final Map<String, StationWeather> initial;
  final Future<bool> Function(Uri)? openExternal;
  const FlightWeatherPage({super.key, required this.waypoints,
    required this.demo, required this.initial, this.openExternal});
  @override
  State<FlightWeatherPage> createState() => _FlightWeatherPageState();
}

class _FlightWeatherPageState extends State<FlightWeatherPage> {
  late Map<String, StationWeather> _metars;
  Map<String, TerminalForecast> _tafs = {};
  bool _busy = false, _queried = false;
  String? _error, _gfaError;
  DateTime? _lastRequest;
  late final Timer _timer;
  Set<String> get _eligible => widget.waypoints
      .map((w) => w.station).whereType<String>().where(isWeatherStation).toSet();
  Set<String> get _requested => _eligible.take(30).toSet();

  @override
  void initState() {
    super.initState();
    _metars = Map.of(widget.initial);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }
  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  bool _cooldown(DateTime? stamp) => stamp != null &&
      DateTime.now().difference(stamp) < const Duration(minutes: 1);
  Future<http.Response> _request(Uri uri) =>
      http.get(uri, headers: {'User-Agent': 'FreeAirway/0.5-alpha'});

  Future<void> _refresh() async {
    if (_busy || widget.demo || _requested.isEmpty || _cooldown(_lastRequest)) return;
    setState(() {
      _busy = true;
      _lastRequest = DateTime.now();
      _error = null;
    });
    try {
      final metars = await refreshMetars(stationIds: _requested,
          previous: _metars, request: _request);
      final tafs = await fetchTafs(_requested, _tafs, _request);
      if (!mounted) return;
      setState(() {
        _metars = metars.reports;
        _tafs = tafs.reports;
        _queried = true;
        if (metars.failedBatches > 0 || tafs.failed) {
          _error = 'Refresh incomplete: '
              '${metars.failedBatches > 0 ? "METAR request failed. " : ""}'
              '${tafs.failed ? "TAF request failed. " : ""}'
              'Retained reports are marked cached; verify independently.';
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openGfa() async {
    if (widget.demo) return;
    setState(() => _gfaError = null);
    try {
      final uri = Uri.https('aviationweather.gov', '/gfa/');
      final opened = widget.openExternal != null
          ? await widget.openExternal!(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (opened) return;
    } catch (_) {
      // The official reference remains visible for manual access.
    }
    if (mounted) setState(() => _gfaError = 'Cannot open browser. Visit aviationweather.gov/gfa/ directly.');
  }

  String _time(DateTime? time) => time == null ? 'unknown' :
      '${time.toUtc().toIso8601String().substring(0, 16).replaceFirst("T", " ")}Z';

  String _tafLabel(TerminalForecast taf, DateTime now) {
    final label = switch (taf.statusAt(now)) {
      TafStatus.validWindow => 'Within stated validity window',
      TafStatus.notYetValid => 'Not yet valid',
      TafStatus.expired => 'Expired',
      TafStatus.unknown => 'Validity unknown',
      TafStatus.cancelled => 'Cancelled / NIL',
    };
    return '${taf.cached ? "CACHED • " : ""}$label';
  }

  Widget _raw(String value) => SelectableText(value,
      style: const TextStyle(fontFamily: 'monospace', fontSize: 12));

  Widget _station(WeatherWaypoint w, DateTime now) {
    final id = w.station;
    final supported = id != null && isWeatherStation(id);
    final metar = _metars[id];
    final taf = _tafs[id];
    final status = metar?.freshnessAt(now) ?? WxFreshness.unavailable;
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(w.id, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        if (!supported)
          const Text('No eligible ICAO weather station associated; not queried.')
        else ...[
          Text('Weather station: $id'),
          if (!_requested.contains(id)) const Text('Not included in 30-station refresh limit.'),
          const SizedBox(height: 8),
          Text('METAR • ${status.name.toUpperCase()}'
              '${status == WxFreshness.current && metar?.fltCat != null ? " • ${metar!.fltCat}" : ""}'),
          if (metar != null && metar.rawOb != null) ...[
            Text('Observed: ${_time(metar.obsTime)}'),
            _raw(metar.rawOb!),
          ] else const Text('Observation unavailable.'),
          const Divider(),
          const Text('TAF • Terminal forecast'),
          if (taf != null) ...[
            Text(_tafLabel(taf, now), style: const TextStyle(color: Colors.amberAccent)),
            Text('Issued: ${_time(taf.issued)}'),
            Text('Valid: ${_time(taf.from)} – ${_time(taf.until)}'),
            _raw(taf.raw),
          ] else Text(_queried && _requested.contains(id)
              ? 'No forecast available from refresh.' : 'Not retrieved.'),
        ],
      ],
    )));
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final current = _eligible.where((id) =>
        _metars[id]?.freshnessAt(now) == WxFreshness.current).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Flight weather')),
      body: SafeArea(top: false, child: ListView(padding: const EdgeInsets.all(12), children: [
        const Text('GROUND TEST • NOAA Aviation Weather Center',
            style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold)),
        const Text('Station reports and optional model point forecasts. Not a route corridor forecast, ETA forecast, complete weather briefing or flight safety determination.'),
        if (widget.demo) const Text('DEMO MODE — live forecasts disabled. Turn off demo mode to retrieve official reports.',
            style: TextStyle(color: Colors.amberAccent)),
        Text('Current METARs: $current / ${_eligible.length} unique eligible stations.'),
        if (_eligible.length > 30) const Text('Refresh limited to first 30 unique stations. Remaining stations are not refreshed.'),
        OutlinedButton.icon(
          onPressed: _busy || widget.demo || _requested.isEmpty || _cooldown(_lastRequest) ? null : _refresh,
          icon: const Icon(Icons.refresh),
          label: Text(_busy ? 'Retrieving…' : _cooldown(_lastRequest) ? 'Refresh (wait 60 sec)' : 'Refresh METARs & TAFs'),
        ),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.amberAccent)),
        for (final waypoint in widget.waypoints) ...[
          _station(waypoint, now),
          if (!widget.demo && waypoint.lat != null && waypoint.lon != null)
            AloftPanel(waypoint.id, waypoint.lat!, waypoint.lon!),
        ],
        const Divider(),
        const Text('Winds / temperatures aloft • NOAA GFA',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        const Text('NOAA discontinued the legacy U.S. FD wind tables after the NAM model retirement. Use the official graphical forecast for winds and temperature. Select the forecast time and altitude on NOAA’s site.'),
        const Text('External reference. Automatic navlog input is disabled. Internet required.'),
        OutlinedButton.icon(
          onPressed: widget.demo ? null : _openGfa,
          icon: const Icon(Icons.open_in_new),
          label: Text(widget.demo ? 'Official winds disabled in demo mode' : 'Open NOAA graphical winds'),
        ),
        const SelectableText('https://aviationweather.gov/gfa/'),
        if (_gfaError != null) Text(_gfaError!, style: const TextStyle(color: Colors.amberAccent)),
      ])),
    );
  }
}
