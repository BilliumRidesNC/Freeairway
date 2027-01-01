part of '../main.dart';

/// Resolve FAA local IDs for interactive search only. Never apply these aliases
/// to persisted waypoint IDs. Return every candidate or fail the entire lookup.
Future<List<Waypoint>> exactWaypointMatches(
  String query,
  Map<String, String> regions,
  Map<String, String> airports,
  List<Waypoint> active,
  Future<List<Waypoint>> Function(List<String>) load,
) async {
  final code = query.trim().toUpperCase();
  final airport = airports[code];
  final ids = <String>[
    if (airport != null) airport,
    if (regions.containsKey(code)) code,
  ];
  if (ids.isEmpty) return [];
  final points = active.where((w) => ids.contains(w.id)).toList();
  final missing = ids.where((id) => !points.any((w) => w.id == id)).toList();
  if (missing.isNotEmpty) points.addAll(await load(missing));
  final matches = restoreRoute(ids, points);
  if (airport != null && (matches.first.isVor || matches.first.faaId != code)) {
    throw const FormatException('Inconsistent local airport ID');
  }
  return matches;
}

class WaypointChoices extends StatelessWidget {
  const WaypointChoices(this.query, this.points, {super.key});
  final String query;
  final List<Waypoint> points;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Choose a waypoint for $query', style: Theme.of(context).textTheme.titleMedium),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: points.length,
              itemBuilder: (context, i) {
                final w = points[i];
                final kind = w.isVor ? 'NAVAID' : switch (w.airportType) {
                  AirportType.heliport => 'HELIPORT',
                  AirportType.seaplane => 'SEAPLANE BASE',
                  AirportType.unknown || AirportType.military => 'FACILITY',
                  _ => 'AIRPORT',
                };
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('$kind • ${w.id} — ${w.name}'),
                  subtitle: Text([
                    w.city,
                    if (w.isVor) w.navLabel else w.airportType.label,
                    if (!w.canAdd) 'Details only',
                  ].join(' • ')),
                  onTap: () => Navigator.pop(context, w),
                );
              },
            ),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ],
      ),
    ),
  );
}

class WaypointDetails extends StatelessWidget {
  const WaypointDetails(this.point, {super.key});
  final Waypoint point;

  @override
  Widget build(BuildContext context) {
    final w = point;
    const caution = TextStyle(color: Colors.amberAccent, fontSize: 12);
    if (w.isVor) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(w.navLabel, style: caution),
        if (w.canAdd) Text('Frequency • ${w.freq == null ? "Unavailable" : "${w.freq} MHz"}'),
        const Text('Published status only. Verify current restrictions and NOTAMs.'),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Elevation • ${w.elev == null ? "Unavailable" : "${w.elev} MSL"}'),
      Text('Runway • ${w.runway ?? "Unavailable"}'),
      Text('Surface codes • ${w.surfaces.isEmpty ? "Unavailable" : w.surfaces.map((s) => s.isEmpty ? "Unknown" : s).join(", ")}'),
      if (w.surfaces.length > 1)
        const Text('Maximum length is across all surfaces.', style: caution),
      Text('CTAF / UNICOM • ${w.freq ?? "No supported assignment shown"}'),
      for (final service in w.omittedServices)
        Text('$service assignment omitted • Verify published data', style: caution),
    ]);
  }
}
