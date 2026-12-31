import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/aloft_service.dart';

class AloftPanel extends StatefulWidget {
  const AloftPanel(this.id, this.lat, this.lon, {super.key, this.loader = fetchAloft});
  final Future<Profile> Function(double, double) loader;
  final String id;
  final double lat, lon;

  @override
  State<AloftPanel> createState() => _AloftPanelState();
}

class _AloftPanelState extends State<AloftPanel> with AutomaticKeepAliveClientMixin {
  Profile data = {};
  DateTime? selected, requested;
  bool busy = false, failed = false;
  int generation = 0;

  @override
  void didUpdateWidget(AloftPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.id != oldWidget.id || widget.lat != oldWidget.lat ||
        widget.lon != oldWidget.lon) {
      generation++;
      data = {};
      selected = requested = null;
      busy = failed = false;
    }
  }

  @override
  bool get wantKeepAlive => true;

  Future<void> load() async {
    if (busy) return;
    final ticket = ++generation;
    setState(() {
      requested = DateTime.now().toUtc();
      busy = true;
      failed = false;
      data = {};
      selected = null;
    });
    try {
      final response = await widget.loader(widget.lat, widget.lon);
      if (!mounted || ticket != generation) return;
      setState(() {
        data = response;
        selected = response.keys.first;
      });
    } catch (_) {
      if (mounted && ticket == generation) setState(() => failed = true);
    } finally {
      if (mounted && ticket == generation) setState(() => busy = false);
    }
  }

  String utc(DateTime t) => '${t.toUtc().toString().substring(0, 16)}Z';

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final now = DateTime.now().toUtc();
    final wait = requested != null && now.difference(requested!) < const Duration(minutes: 1);
    final times = data.keys.where((t) => !t.isBefore(now)).toList();
    final valid = times.contains(selected);
    return ExpansionTile(
      title: Text('Winds & temperature aloft • ${widget.id}'),
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Ground test only • GFS model point forecast. Loading sends this waypoint’s coordinates to Open-Meteo. No navlog changes.'),
        OutlinedButton(
          onPressed: busy || wait ? null : load,
          child: Text(busy ? 'Loading…' : wait ? 'Wait 60 seconds to reload' : 'Load forecast'),
        ),
        if (failed) const Text('Forecast unavailable. Check NOAA graphical winds below.', style: TextStyle(color: Colors.amberAccent)),
        if (data.isNotEmpty) ...[
          Text('Requested ${utc(requested!)} • Model run time unavailable'),
          if (!valid) const Text('Forecast time passed. Select a later time or reload.'),
          if (times.isNotEmpty) DropdownButton<DateTime>(
            isExpanded: true,
            value: valid ? selected : null,
            hint: const Text('Select valid time'),
            items: [for (final t in times) DropdownMenuItem(value: t, child: Text('Valid ${utc(t)}'))],
            onChanged: (t) => setState(() => selected = t),
          ),
          if (valid) ...[
            const Text('Approx. height MSL • Wind from true north • Missing levels and levels at or below model terrain omitted'),
            for (final row in data[selected]!)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Wrap(spacing: 12, children: [
                  Text('${row.feet} ft (${row.pressure} hPa)'),
                  Text(row.knots < 1 ? '<1 kt' : '${row.direction.toString().padLeft(3, "0")}°T / ${row.knots.round()} kt'),
                  Text('${row.celsius.toStringAsFixed(1)} °C'),
                ]),
              ),
          ],
        ],
        TextButton(
          onPressed: () async {
            try {
              if (await launchUrl(Uri.https('open-meteo.com', '/'), mode: LaunchMode.externalApplication)) return;
            } catch (_) {}
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('https://open-meteo.com/')));
          },
          child: const Text('Weather data by Open-Meteo • CC BY 4.0 • Units converted'),
        ),
      ],
    );
  }
}
