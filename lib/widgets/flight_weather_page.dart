import 'aloft_panel.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../models/station_weather.dart';
import '../services/station_store.dart';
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
  final bool online;
  final StationStore? store;
  final List<String> corridor;
  final bool limitedCorridor;
  final Map<String, StationWeather> initial;
  final Future<bool> Function(Uri)? openExternal;
  final Future<http.Response> Function(Uri)? request;
  const FlightWeatherPage({super.key, required this.waypoints,
    required this.demo, required this.initial, this.online = true, this.store, this.corridor = const [], this.limitedCorridor = false, this.openExternal, this.request});
  @override
  State<FlightWeatherPage> createState() => _FlightWeatherPageState();
}

class _FlightWeatherPageState extends State<FlightWeatherPage> {
  late final StationStore _store;
  StationWeather? _report(String? id) => id == null ? null :
      widget.demo ? widget.initial[id] : _store[id];
  void _changed() { if (mounted) setState(() {}); }
  Map<String, TerminalForecast> _tafs = {};
  bool get _blocked => widget.demo || !widget.online;
  bool _busy = false, _queried = false;
  Set<String> _rejected = const {};
  String? _error, _gfaError;
  DateTime? _lastRequest;
  late final Timer _timer;
  Set<String> get _eligible => widget.waypoints
      .map((w) => w.station).whereType<String>().where(isWeatherStation).toSet();
  Set<String> get _nearbyIds =>
      widget.corridor.where(isWeatherStation).toSet().difference(_eligible);
  Set<String> get _observations => {..._eligible, ..._nearbyIds};
  Set<String> get _requested => _eligible.take(30).toSet();

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? StationStore(_request);
    _store.addListener(_changed);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }
  @override
  void dispose() {
    _store.removeListener(_changed);
    if (widget.store == null) _store.dispose();
    _timer.cancel();
    super.dispose();
  }

  bool _cooldown(DateTime? stamp) => stamp != null &&
      DateTime.now().difference(stamp) < const Duration(minutes: 1);
  Future<http.Response> _request(Uri uri) =>
      widget.request?.call(uri) ?? http.get(uri, headers: {'User-Agent': 'FreeAirway/0.5-alpha'});

  Future<void> _refresh() async {
    if (_busy || _blocked || _observations.isEmpty || _cooldown(_lastRequest)) return;
    setState(() {
      _busy = true;
      _lastRequest = DateTime.now();
      _error = null;
    });
    try {
      await _store.refresh(_observations,
          force: true, priority: _eligible);
      if (!mounted) return;
      if (_blocked || _store.paused || _store.coolingDown ||
          _observations.any(_store.deferred)) {
        setState(() {
          _tafs = _tafs.map((key, value) => MapEntry(key, value.asCached()));
          _queried = false;
          _rejected = const {};
          _error = _requested.isEmpty ? null :
              'Forecast refresh deferred. Check cached report times.';
        });
        return;
      }
      final tafs = await fetchTafs(_requested, _tafs, _request);
      if (!mounted) return;
      setState(() {
        _tafs = tafs.reports;
        _rejected = tafs.rejected;
        _queried = !tafs.failed || _rejected.isNotEmpty;
        if (tafs.failed) {
          _error = [
            'Refresh incomplete.',
            if (_rejected.isNotEmpty)
              'Rejected TAFs: ${_rejected.length}.'
            else 'TAF request failed.',
            'Check the times of cached reports.',
          ].join(' ');
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openGfa() async {
    if (_blocked) return;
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
      TafStatus.cancelled => taf.nil ? 'NIL • No forecast issued' : 'Cancelled',
    };
    return [
      if (taf.cached) 'CACHED',
      if (taf.revision == 'AMD') 'Amended',
      if (taf.revision == 'COR') 'Corrected',
      label,
      if (taf.statusAt(now) == TafStatus.validWindow &&
          now.difference(taf.issued!) >= const Duration(hours: 6))
        'Issued at least 6 hours ago. Check for updates.',
    ].join(' • ');
  }

  Widget _nearby(DateTime now) {
    final nearby = _nearbyIds;
    if (nearby.isEmpty) return const SizedBox.shrink();
    final current = nearby.where((id) => _store[id]?.freshnessAt(now) == WxFreshness.current).length;
    return ExpansionTile(
      title: const Text('Within 25 NM of route'),
      subtitle: Text('$current / ${nearby.length} additional stations current'),
      children: [
        Text(widget.limitedCorridor
            ? 'Both sides of mapped legs in loaded regions only.'
            : 'Both sides of mapped legs, including hidden states. Refresh includes these METARs. Station proximity does not establish airport suitability.'),
        for (final id in nearby) _corridorRow(id, now),
      ],
    );
  }

  Widget _corridorRow(String id, DateTime now) {
    final wx = _store[id];
    final label = wx == null ? _store.missing(id) :
        wx.freshnessAt(now) == WxFreshness.current ? wx.fltCat ?? 'CATEGORY UNAVAILABLE' :
        wx.freshnessAt(now).name.toUpperCase();
    return ListTile(title: Text('$id • $label'),
        subtitle: wx == null ? null : Text('${_time(wx.obsTime)}  ${wx.rawOb ?? ""}'));
  }

  Widget _raw(String value) => SelectableText(value,
      style: const TextStyle(fontFamily: 'monospace', fontSize: 12));

  Widget _station(WeatherWaypoint w, DateTime now) {
    final id = w.station;
    final supported = id != null && isWeatherStation(id);
    final metar = _report(id);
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
          if (!_requested.contains(id)) const Text('TAF outside the 30-station limit.'),
          const SizedBox(height: 8),
          Text('METAR • ${status.name.toUpperCase()}'
              '${status == WxFreshness.current && metar?.fltCat != null ? " • ${metar!.fltCat}" : ""}'),
          if (status == WxFreshness.current && metar?.fltCat == null)
            const Text('Category unavailable • Check the raw METAR.',
                style: TextStyle(color: Colors.amberAccent)),
          if (metar != null && metar.rawOb != null) ...[
            Text('Observed: ${_time(metar.obsTime)}'),
            _raw(metar.rawOb!),
          ] else Text(_store.missing(id)),
          const Divider(),
          const Text('TAF • Terminal forecast'),
          if (_rejected.contains(id))
            const Text('TAF rejected. Verify the latest forecast independently.',
                style: TextStyle(color: Colors.amberAccent)),
          if (taf != null) ...[
            Text(_tafLabel(taf, now), style: const TextStyle(color: Colors.amberAccent)),
            Text('Issued: ${_time(taf.issued)}'),
            if (taf.statusAt(now) != TafStatus.cancelled)
              Text('Valid: ${_time(taf.from)} – ${_time(taf.until)}'),
            _raw(taf.raw),
          ] else if (!_rejected.contains(id)) Text(_queried && _requested.contains(id)
              ? 'No forecast available from refresh.' : 'Not retrieved.'),
        ],
      ],
    )));
  }

  @override
  Widget build(BuildContext context) {
    final now = _store.clock().toUtc();
    final current = _eligible.where((id) =>
        _report(id)?.freshnessAt(now) == WxFreshness.current).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Flight weather')),
      body: SafeArea(top: false, child: ListView(padding: const EdgeInsets.all(12), children: [
        const Text('GROUND TEST • NOAA Aviation Weather Center',
            style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold)),
        const Text('Station reports and optional model point forecasts. Not a route corridor forecast, ETA forecast, complete weather briefing or flight safety determination.'),
        if (!widget.online) const Text('Local only • Online services off. Previously received reports may still appear.',
            style: TextStyle(color: Colors.amberAccent)),
        if (widget.demo) const Text('DEMO MODE — live forecasts disabled. Turn off demo mode to retrieve official reports.',
            style: TextStyle(color: Colors.amberAccent)),
        Text('Current METARs: $current / ${_eligible.length} unique eligible stations.'),
        if (_eligible.length > 30) const Text('TAFs limited to the first 30 route stations. METARs include all eligible stations.'),
        OutlinedButton.icon(
          onPressed: _busy || _blocked || _observations.isEmpty || _cooldown(_lastRequest) ? null : _refresh,
          icon: const Icon(Icons.refresh),
          label: Text(_busy ? 'Retrieving…' : _cooldown(_lastRequest) ? 'Refresh (wait 60 sec)' : 'Refresh METARs & TAFs'),
        ),
        if (!_busy && !widget.demo && _store.warning(_observations) != null)
          Text(_store.warning(_observations)!, style: const TextStyle(color: Colors.amberAccent)),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.amberAccent)),
        if (widget.limitedCorridor && !widget.demo)
          const Text('National weather index unavailable. Corridor limited to loaded regions.',
              style: TextStyle(color: Colors.amberAccent)),
        if (widget.corridor.isNotEmpty && !widget.demo) _nearby(now),
        for (final waypoint in widget.waypoints) ...[
          _station(waypoint, now),
          if (!_blocked && waypoint.lat != null && waypoint.lon != null)
            AloftPanel(waypoint.id, waypoint.lat!, waypoint.lon!),
        ],
        const Divider(),
        const Text('Winds / temperatures aloft • NOAA GFA',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        const Text('NOAA discontinued the legacy U.S. FD wind tables after the NAM model retirement. Use the official graphical forecast for winds and temperature. Select the forecast time and altitude on NOAA’s site.'),
        const Text('External reference. Automatic navlog input is disabled. Internet required.'),
        OutlinedButton.icon(
          onPressed: _blocked ? null : _openGfa,
          icon: const Icon(Icons.open_in_new),
          label: Text(!widget.online ? 'Online services off' : widget.demo ? 'Official winds disabled in demo mode' : 'Open NOAA graphical winds'),
        ),
        const SelectableText('https://aviationweather.gov/gfa/'),
        if (_gfaError != null) Text(_gfaError!, style: const TextStyle(color: Colors.amberAccent)),
      ])),
    );
  }
}
