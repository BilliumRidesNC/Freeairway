import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/aloft_service.dart';

class AloftPanel extends StatefulWidget {
  const AloftPanel(this.id, this.lat, this.lon, {super.key});
  final String id;
  final double lat, lon;

  @override
  State<AloftPanel> createState() => _AloftPanelState();
}

class _AloftPanelState extends State<AloftPanel> with AutomaticKeepAliveClientMixin {
  Profile data = {};
  DateTime? selected, requested;
  bool busy = false, failed = false;

  @override
  bool get wantKeepAlive => true;

  Future<void> load() async {
    if (busy) return;
    setState(() {
      requested = DateTime.now().toUtc();
      busy = true;
      failed = false;
      data = {};
      selected = null;
    });
    try {
      final response = await fetchAloft(widget.lat, widget.lon);
      if (!mounted) return;
      setState(() {
        data = response;
        selected = response.keys.first;
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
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
            const Text('Approx. height MSL • Wind from true north • Missing or below-ground levels omitted'),
            for (final row in data[selected]!)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Wrap(spacing: 12, children: [
                  Text('${row.feet} ft (${row.pressure} hPa)'),
                  Text(row.knots < .5 ? '<1 kt' : '${row.direction.toString().padLeft(3, "0")}°T / ${row.knots.round()} kt'),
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
