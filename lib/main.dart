import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const FreeAirwayApp());

class FreeAirwayApp extends StatelessWidget {
  const FreeAirwayApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FreeAirway',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A0F14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFFFF2EE6),
          surface: Color(0xFF101820),
        ),
      ),
      home: const MapScreen(),
    );
  }
}

// ============================================================================
// PURE DART MODELS & NAV MATH (Ready to extract to lib/models & lib/services)
// ============================================================================

class Waypoint {
  final String id;
  final String? wxStationId; // Separate from airport ID when needed
  final String name;
  final String city;
  final bool isVor;
  final LatLng pos;
  final String? runway;
  final String? freq;
  final String? elev;

  const Waypoint({
    required this.id,
    this.wxStationId,
    required this.name,
    required this.city,
    required this.isVor,
    required this.pos,
    this.runway,
    this.freq,
    this.elev,
  });

  String get weatherId => wxStationId ?? id;

  factory Waypoint.fromJson(Map<String, dynamic> j) => Waypoint(
        id: j['id'] as String,
        wxStationId: j['wxStationId'] as String?,
        name: j['name'] as String? ?? (j['id'] as String),
        city: j['city'] as String? ?? '',
        isVor: (j['isVor'] as bool?) ?? false,
        pos: LatLng(
          (j['lat'] as num).toDouble(),
          (j['lon'] as num).toDouble(),
        ),
        runway: j['runway'] as String?,
        freq: j['freq'] as String?,
        elev: j['elev'] as String?,
      );
}

/// Restores every saved waypoint in its original order, or fails without
/// returning a shortened route. The catalog may include disabled regions.
List<Waypoint> restoreRoute(List<String> ids, Iterable<Waypoint> catalog) {
  final byId = <String, List<Waypoint>>{};
  for (final waypoint in catalog) {
    byId.putIfAbsent(waypoint.id, () => []).add(waypoint);
  }
  final missing = ids.toSet().where((id) => !byId.containsKey(id)).toList();
  final ambiguous = ids.toSet().where((id) => (byId[id]?.length ?? 0) > 1).toList();
  if (missing.isNotEmpty || ambiguous.isNotEmpty) {
    throw FormatException([
      if (missing.isNotEmpty) 'Missing: ${missing.join(', ')}',
      if (ambiguous.isNotEmpty) 'Ambiguous: ${ambiguous.join(', ')}',
    ].join('; '));
  }
  return ids.map((id) => byId[id]!.single).toList();
}

enum WxFreshness { current, stale, unavailable, demo }

class StationWeather {
  final String stationId;
  final String? fltCat;
  final String? rawOb;
  final String? wind;
  final String? altimeter;
  final String? visibility;
  final String? ceiling;
  final DateTime? obsTime;
  final bool isDemo;

  const StationWeather({
    required this.stationId,
    this.fltCat,
    this.rawOb,
    this.wind,
    this.altimeter,
    this.visibility,
    this.ceiling,
    this.obsTime,
    this.isDemo = false,
  });

  WxFreshness get freshness {
    if (isDemo) return WxFreshness.demo;
    if (obsTime == null) return WxFreshness.unavailable;
    final age = DateTime.now().toUtc().difference(obsTime!);
    // Allow small clock-skew buffer (-5 min); reject far-future or >90m old
    if (age.inMinutes >= -5 && age.inMinutes <= 90) {
      return WxFreshness.current;
    }
    return WxFreshness.stale;
  }

  String get obsLabel {
    if (obsTime == null) return 'NO TIME';
    final hh = obsTime!.hour.toString().padLeft(2, '0');
    final mm = obsTime!.minute.toString().padLeft(2, '0');
    return '${hh}${mm}Z';
  }

  Map<String, dynamic> toJson() => {
        'stationId': stationId,
        'fltCat': fltCat,
        'rawOb': rawOb,
        'wind': wind,
        'altimeter': altimeter,
        'visibility': visibility,
        'ceiling': ceiling,
        'obsTime': obsTime?.toUtc().toIso8601String(),
        'isDemo': isDemo,
      };

  factory StationWeather.fromJson(Map<String, dynamic> j) => StationWeather(
        stationId: j['stationId'] as String,
        fltCat: j['fltCat'] as String?,
        rawOb: j['rawOb'] as String?,
        wind: j['wind'] as String?,
        altimeter: j['altimeter'] as String?,
        visibility: j['visibility'] as String?,
        ceiling: j['ceiling'] as String?,
        obsTime: j['obsTime'] != null ? DateTime.tryParse(j['obsTime'] as String)?.toUtc() : null,
        isDemo: (j['isDemo'] as bool?) ?? false,
      );
}

class RouteSnapshot {
  final DateTime savedAt;
  final List<String> waypointIds;
  final double? ktas;
  final double? gph;
  final double totalNm;
  final double? totalFuel;
  final Map<String, StationWeather> wxByStation;

  const RouteSnapshot({
    required this.savedAt,
    required this.waypointIds,
    required this.ktas,
    required this.gph,
    required this.totalNm,
    required this.totalFuel,
    required this.wxByStation,
  });

  String get savedTimeLabel {
    final hh = savedAt.hour.toString().padLeft(2, '0');
    final mm = savedAt.minute.toString().padLeft(2, '0');
    return '${hh}${mm}Z';
  }

  Map<String, dynamic> toJson() => {
        'savedAt': savedAt.toUtc().toIso8601String(),
        'waypointIds': waypointIds,
        'ktas': ktas,
        'gph': gph,
        'totalNm': totalNm,
        'totalFuel': totalFuel,
        'wxByStation': wxByStation.map((k, v) => MapEntry(k, v.toJson())),
      };

  factory RouteSnapshot.fromJson(Map<String, dynamic> j) => RouteSnapshot(
        savedAt: DateTime.tryParse(j['savedAt'] as String? ?? '')?.toUtc() ?? DateTime.now().toUtc(),
        waypointIds: List<String>.from(j['waypointIds'] as List? ?? const []),
        ktas: (j['ktas'] as num?)?.toDouble(),
        gph: (j['gph'] as num?)?.toDouble(),
        totalNm: (j['totalNm'] as num?)?.toDouble() ?? 0.0,
        totalFuel: (j['totalFuel'] as num?)?.toDouble(),
        wxByStation: (j['wxByStation'] as Map<String, dynamic>? ?? const {})
            .map((k, v) => MapEntry(k, StationWeather.fromJson(v as Map<String, dynamic>))),
      );
}

class DiffItem {
  final String title;
  final String detail;
  final bool isWarning;

  const DiffItem({
    required this.title,
    required this.detail,
    this.isWarning = false,
  });
}

class RegionPack {
  final String state;
  final String file;
  final int count;
  final int airports;
  final int navaids;
  final double sizeKb;

  const RegionPack({
    required this.state,
    required this.file,
    required this.count,
    required this.airports,
    required this.navaids,
    required this.sizeKb,
  });

  factory RegionPack.fromJson(Map<String, dynamic> j) => RegionPack(
        state: (j['state'] as String).toUpperCase(),
        file: j['file'] as String,
        count: (j['count'] as num?)?.toInt() ?? 0,
        airports: (j['airports'] as num?)?.toInt() ?? 0,
        navaids: (j['navaids'] as num?)?.toInt() ?? 0,
        sizeKb: (j['sizeKb'] as num?)?.toDouble() ?? 0.0,
      );
}

// Fallback NC alpha catalog (used automatically until assets/data/manifest.json is bundled)
const List<Waypoint> kWaypoints = [
  // Piedmont / Triad / Triangle / Charlotte
  Waypoint(
    id: 'KHBI', name: 'Asheboro Regional', city: 'Asheboro, NC', isVor: false,
    pos: LatLng(35.6545, -79.8947), runway: '5,501 ft', freq: '122.800', elev: '671 ft',
  ),
  Waypoint(
    id: 'KGSO', name: 'Piedmont Triad Intl', city: 'Greensboro, NC', isVor: false,
    pos: LatLng(36.0978, -79.9373), runway: '10,001 ft', freq: '119.100', elev: '926 ft',
  ),
  Waypoint(
    id: 'KINT', name: 'Smith Reynolds', city: 'Winston-Salem, NC', isVor: false,
    pos: LatLng(36.1337, -80.2220), runway: '6,655 ft', freq: '123.750', elev: '969 ft',
  ),
  Waypoint(
    id: 'KRDU', name: 'Raleigh-Durham Intl', city: 'Raleigh, NC', isVor: false,
    pos: LatLng(35.8776, -78.7875), runway: '10,000 ft', freq: '127.450', elev: '435 ft',
  ),
  Waypoint(
    id: 'KCLT', name: 'Charlotte Douglas Intl', city: 'Charlotte, NC', isVor: false,
    pos: LatLng(35.2140, -80.9431), runway: '10,000 ft', freq: '118.100', elev: '748 ft',
  ),
  Waypoint(
    id: 'KBUY', name: 'Burlington-Alamance', city: 'Burlington, NC', isVor: false,
    pos: LatLng(36.0485, -79.4749), runway: '6,405 ft', freq: '122.700', elev: '617 ft',
  ),
  Waypoint(
    id: 'KEXX', name: 'Davidson County', city: 'Lexington, NC', isVor: false,
    pos: LatLng(35.7811, -80.3038), runway: '5,004 ft', freq: '122.800', elev: '733 ft',
  ),
  Waypoint(
    id: 'KSOP', name: 'Moore County', city: 'Pinehurst, NC', isVor: false,
    pos: LatLng(35.2376, -79.3888), runway: '6,502 ft', freq: '123.000', elev: '461 ft',
  ),
  Waypoint(
    id: 'KSCR', name: 'Siler City Municipal', city: 'Siler City, NC', isVor: false,
    pos: LatLng(35.7042, -79.5042), runway: '5,000 ft', freq: '122.700', elev: '615 ft',
  ),
  Waypoint(
    id: 'KSVH', name: 'Statesville Regional', city: 'Statesville, NC', isVor: false,
    pos: LatLng(35.7653, -80.9539), runway: '7,006 ft', freq: '122.800', elev: '965 ft',
  ),
  Waypoint(
    id: 'KJQF', name: 'Concord-Padgett Regional', city: 'Concord, NC', isVor: false,
    pos: LatLng(35.3878, -80.7091), runway: '7,400 ft', freq: '126.250', elev: '705 ft',
  ),
  Waypoint(
    id: 'KRUQ', name: 'Mid-Carolina Regional', city: 'Salisbury, NC', isVor: false,
    pos: LatLng(35.6457, -80.4856), runway: '5,501 ft', freq: '122.800', elev: '773 ft',
  ),
  Waypoint(
    id: 'KTTA', name: 'Raleigh Executive Jetport', city: 'Sanford, NC', isVor: false,
    pos: LatLng(35.5825, -79.1035), runway: '6,500 ft', freq: '122.725', elev: '246 ft',
  ),
  Waypoint(
    id: 'KJNX', name: 'Johnston Regional', city: 'Smithfield, NC', isVor: false,
    pos: LatLng(35.5407, -78.3894), runway: '5,501 ft', freq: '122.800', elev: '167 ft',
  ),

  // Sandhills & Southern NC
  Waypoint(
    id: 'KFAY', name: 'Fayetteville Regional', city: 'Fayetteville, NC', isVor: false,
    pos: LatLng(34.9912, -78.8803), runway: '7,709 ft', freq: '118.300', elev: '189 ft',
  ),
  Waypoint(
    id: 'KLBT', name: 'Lumberton Municipal', city: 'Lumberton, NC', isVor: false,
    pos: LatLng(34.6095, -79.0609), runway: '5,001 ft', freq: '122.800', elev: '126 ft',
  ),
  Waypoint(
    id: 'KRCZ', name: 'Richmond County', city: 'Rockingham, NC', isVor: false,
    pos: LatLng(34.8923, -79.7601), runway: '5,001 ft', freq: '122.700', elev: '358 ft',
  ),
  Waypoint(
    id: 'KMEB', name: 'Laurinburg-Maxton', city: 'Maxton, NC', isVor: false,
    pos: LatLng(34.7917, -79.3663), runway: '5,500 ft', freq: '122.800', elev: '218 ft',
  ),

  // Mountains & Foothills
  Waypoint(
    id: 'KAVL', name: 'Asheville Regional', city: 'Asheville, NC', isVor: false,
    pos: LatLng(35.4362, -82.5418), runway: '8,001 ft', freq: '121.100', elev: '2,165 ft',
  ),
  Waypoint(
    id: 'KHKY', name: 'Hickory Regional', city: 'Hickory, NC', isVor: false,
    pos: LatLng(35.7412, -81.3896), runway: '6,600 ft', freq: '122.800', elev: '1,189 ft',
  ),
  Waypoint(
    id: 'KTNB', name: 'Boone / Watauga County', city: 'Boone, NC', isVor: false,
    pos: LatLng(36.1815, -81.5892), runway: '4,300 ft', freq: '122.700', elev: '3,182 ft',
  ),
  Waypoint(
    id: 'KMRN', name: 'Foothills Regional', city: 'Morganton, NC', isVor: false,
    pos: LatLng(35.8199, -81.6119), runway: '5,000 ft', freq: '122.800', elev: '1,270 ft',
  ),
  Waypoint(
    id: 'KRHP', wxStationId: 'KRHP', name: 'Western Carolina Regional', city: 'Andrews, NC', isVor: false,
    pos: LatLng(35.1951, -83.8644), runway: '5,500 ft', freq: '122.800', elev: '1,698 ft',
  ),

  // Coastal Plain & Outer Banks
  Waypoint(
    id: 'KILM', name: 'Wilmington Intl', city: 'Wilmington, NC', isVor: false,
    pos: LatLng(34.2706, -77.9026), runway: '8,016 ft', freq: '119.900', elev: '32 ft',
  ),
  Waypoint(
    id: 'KFFA', name: 'First Flight', city: 'Kill Devil Hills, NC', isVor: false,
    pos: LatLng(36.0176, -75.6716), runway: '3,000 ft', freq: '122.800', elev: '13 ft',
  ),
  Waypoint(
    id: 'KPGV', name: 'Pitt-Greenville', city: 'Greenville, NC', isVor: false,
    pos: LatLng(35.6353, -77.3853), runway: '6,500 ft', freq: '122.950', elev: '63 ft',
  ),
  Waypoint(
    id: 'KEWN', name: 'Coastal Carolina Regional', city: 'New Bern, NC', isVor: false,
    pos: LatLng(35.0730, -77.0429), runway: '6,500 ft', freq: '125.000', elev: '19 ft',
  ),
  Waypoint(
    id: 'KOAJ', name: 'Albert J Ellis', city: 'Jacksonville, NC', isVor: false,
    pos: LatLng(34.8291, -77.6121), runway: '7,100 ft', freq: '123.700', elev: '94 ft',
  ),
  Waypoint(
    id: 'KMRH', name: 'Michael J Smith Field', city: 'Beaufort, NC', isVor: false,
    pos: LatLng(34.7337, -76.6605), runway: '5,406 ft', freq: '122.800', elev: '7 ft',
  ),
  Waypoint(
    id: 'KISO', name: 'Kinston Regional Jetport', city: 'Kinston, NC', isVor: false,
    pos: LatLng(35.3314, -77.6088), runway: '11,500 ft', freq: '122.800', elev: '94 ft',
  ),
  Waypoint(
    id: 'KRWI', name: 'Rocky Mount-Wilson Regional', city: 'Rocky Mount, NC', isVor: false,
    pos: LatLng(35.8563, -77.8919), runway: '7,100 ft', freq: '122.700', elev: '158 ft',
  ),
  Waypoint(
    id: 'KMQI', name: 'Dare County Regional', city: 'Manteo, NC', isVor: false,
    pos: LatLng(35.9193, -75.6952), runway: '4,303 ft', freq: '122.800', elev: '14 ft',
  ),
  Waypoint(
    id: 'KSUT', name: 'Cape Fear Regional', city: 'Southport / Oak Island, NC', isVor: false,
    pos: LatLng(33.9288, -78.0757), runway: '5,500 ft', freq: '122.800', elev: '25 ft',
  ),
  Waypoint(
    id: 'KHNZ', name: 'Henderson-Oxford', city: 'Oxford, NC', isVor: false,
    pos: LatLng(36.3612, -78.5294), runway: '5,000 ft', freq: '122.800', elev: '532 ft',
  ),

  // Statewide VOR / VORTACs (verify all against 28-day FAA NASR CSV import)
  Waypoint(
    id: 'LIB', name: 'Liberty VORTAC', city: 'Liberty, NC', isVor: true,
    pos: LatLng(35.8117, -79.6126), freq: '113.00',
  ),
  Waypoint(
    id: 'GSO', name: 'Greensboro VORTAC', city: 'Greensboro, NC', isVor: true,
    pos: LatLng(36.0457, -79.9764), freq: '116.20',
  ),
  Waypoint(
    id: 'RDU', name: 'Raleigh VORTAC', city: 'Raleigh, NC', isVor: true,
    pos: LatLng(35.8725, -78.7833), freq: '117.20',
  ),
  // Fixed: Fayetteville VOR/DME frequency is 114.85 MHz (Chan 95Y)
  Waypoint(
    id: 'FAY', name: 'Fayetteville VOR/DME', city: 'Fayetteville, NC', isVor: true,
    pos: LatLng(34.9855, -78.8751), freq: '114.85',
  ),
  Waypoint(
    id: 'CLT', name: 'Charlotte VOR/DME', city: 'Charlotte, NC', isVor: true,
    pos: LatLng(35.1916, -80.9557), freq: '115.00',
  ),
  Waypoint(
    id: 'SUG', name: 'Sugarloaf Mountain VORTAC', city: 'Asheville / Hendersonville, NC', isVor: true,
    pos: LatLng(35.4872, -82.2781), freq: '112.20',
  ),
  Waypoint(
    id: 'ILM', name: 'Wilmington VORTAC', city: 'Wilmington, NC', isVor: true,
    pos: LatLng(34.3507, -77.8719), freq: '117.00',
  ),
  Waypoint(
    id: 'ISO', name: 'Kinston VORTAC', city: 'Kinston, NC', isVor: true,
    pos: LatLng(35.3325, -77.6097), freq: 'N/A (verify NASR)',
  ),
  Waypoint(
    id: 'TYI', name: 'Tar River VORTAC', city: 'Rocky Mount, NC', isVor: true,
    pos: LatLng(35.9767, -77.7033), freq: '117.80',
  ),
  // Fixed: Cofield NC is CVI (OTT is in Maryland); verify status against NASR
  Waypoint(
    id: 'CVI', name: 'Cofield VORTAC', city: 'Cofield, NC', isVor: true,
    pos: LatLng(36.3742, -76.8733), freq: 'N/A (verify NASR)',
  ),
];

double distNm(LatLng a, LatLng b) {
  const r = 3440.065; // Earth radius in NM
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}

int trueCourse(LatLng a, LatLng b) {
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final y = math.sin(dLon) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
  return ((math.atan2(y, x) * 180 / math.pi) + 360).round() % 360;
}

// ============================================================================
// UI
// ============================================================================

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});
  @override
  State<MapScreen> createState() => _MapScreenState();
}

enum _SheetTab { route, navlog, airport }

class _MapScreenState extends State<MapScreen> {
  final MapController _mapCtrl = MapController();
  final TextEditingController _searchCtrl = TextEditingController();

  final SharedPreferencesAsync _prefs = SharedPreferencesAsync();
  static const _kRouteKey = 'freeairway_route_v1';
  static const _kSnapKey = 'freeairway_snapshot_v1';
  static const _kKtasKey = 'freeairway_ktas_v1';
  static const _kGphKey = 'freeairway_gph_v1';
  static const _kEnabledStatesKey = 'freeairway_enabled_states_v1';

  bool _initializing = true;
  String? _routeRestoreError;
  bool _saveFailed = false;
  Future<void> _saveQueue = Future<void>.value();

  String? _nasrCycle;
  List<RegionPack> _availablePacks = [];
  Set<String> _enabledStates = {'NC'};
  List<Waypoint> _activeWaypoints = List<Waypoint>.from(kWaypoints);

  Map<String, StationWeather> _liveWx = {};
  bool _loadingWx = false;
  bool _demoMode = false;
  bool _routeOnly = false;
  String? _lastWxError;

  double _zoom = 7.4;
  bool _showWarning = true;
  bool _tapToAdd = false;
  bool _sheetExpanded = false;
  _SheetTab _activeTab = _SheetTab.route;
  String _basemap = 'street'; // street, sat

  final List<Waypoint> _route = [];
  Waypoint? _selected;
  int? _highlightedLegIndex;
  RouteSnapshot? _snapshot;

  double? _ktas = 100;
  double? _gph = 5.0;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    try {
      await _loadRegionManifest();
      await _loadPersistedState();
    } catch (_) {
      if (mounted) {
        setState(() => _routeRestoreError = 'Saved state could not be read.');
      }
    } finally {
      if (mounted) {
        setState(() => _initializing = false);
        _fetchLiveMetars();
      }
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRegionManifest() async {
    try {
      final raw = await rootBundle.loadString('assets/data/manifest.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final packs = (decoded['packs'] as List? ?? const [])
          .map((e) => RegionPack.fromJson(e as Map<String, dynamic>))
          .toList();
      final savedStates = await _prefs.getStringList(_kEnabledStatesKey);

      if (!mounted) return;
      setState(() {
        _nasrCycle = decoded['cycle'] as String?;
        _availablePacks = packs;
        if (savedStates != null && savedStates.isNotEmpty) {
          _enabledStates = savedStates.map((s) => s.toUpperCase()).toSet();
        } else if (packs.any((p) => p.state == 'NC')) {
          _enabledStates = {'NC'};
        } else if (packs.isNotEmpty) {
          _enabledStates = {packs.first.state};
        }
      });
      await _reloadActivePacks();
    } catch (_) {
      // No bundled manifest.json yet — keep built-in alpha NC catalog
    }
  }

  Future<void> _reloadActivePacks({bool refreshWx = false}) async {
    if (_availablePacks.isEmpty) return;
    final loaded = <Waypoint>[];
    for (final pack in _availablePacks) {
      if (!_enabledStates.contains(pack.state)) continue;
      try {
        final raw = await rootBundle.loadString('assets/data/${pack.file}');
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final items = (decoded['waypoints'] as List? ?? const [])
            .map((e) => Waypoint.fromJson(e as Map<String, dynamic>));
        loaded.addAll(items);
      } catch (_) {
        // Skip unreadable pack cleanly
      }
    }
    if (!mounted || loaded.isEmpty) return;
    setState(() => _activeWaypoints = loaded);
    if (refreshWx) _fetchLiveMetars();
  }

  Future<void> _toggleStatePack(String stateCode, bool enabled) async {
    setState(() {
      if (enabled) {
        _enabledStates.add(stateCode);
      } else if (_enabledStates.length > 1) {
        _enabledStates.remove(stateCode);
      }
    });
    await _prefs.setStringList(_kEnabledStatesKey, _enabledStates.toList());
    await _reloadActivePacks(refreshWx: true);
  }

  /// The enabled region filter is for discovery, not route restoration.
  Future<List<Waypoint>> _restoreCatalog() async {
    if (_availablePacks.isEmpty) return kWaypoints;
    final catalog = <Waypoint>[];
    for (final pack in _availablePacks) {
      try {
        final raw = await rootBundle.loadString('assets/data/${pack.file}');
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final items = (decoded['waypoints'] as List)
            .map((e) => Waypoint.fromJson(e as Map<String, dynamic>))
            .toList();
        catalog.addAll(items);
      } catch (_) {
        // A waypoint from an unreadable pack must fail restoration rather
        // than be silently replaced with legacy fallback coordinates.
      }
    }
    return catalog;
  }

  Future<void> _loadPersistedState() async {
    final routeIds = await _prefs.getStringList(_kRouteKey);
    final snapRaw = await _prefs.getString(_kSnapKey);
    final ktas = await _prefs.getDouble(_kKtasKey);
    final gph = await _prefs.getDouble(_kGphKey);

    List<Waypoint> restored = [];
    String? restoreError;
    if (routeIds != null && routeIds.isNotEmpty) {
      try {
        restored = restoreRoute(routeIds, await _restoreCatalog());
      } on FormatException catch (e) {
        restoreError = e.message;
      }
    }
    if (!mounted) return;
    setState(() {
      _routeRestoreError = restoreError;
      _route
        ..clear()
        ..addAll(restored);
      if (snapRaw != null) {
        try {
          _snapshot = RouteSnapshot.fromJson(
            jsonDecode(snapRaw) as Map<String, dynamic>,
          );
        } catch (_) {
          _snapshot = null;
        }
      }
      if (ktas != null && ktas.isFinite && ktas > 0) _ktas = ktas;
      if (gph != null && gph.isFinite && gph > 0) _gph = gph;
    });
  }

  Future<void> _persistState() {
    // Capture values before queuing I/O. Rapid edits cannot overwrite a newer
    // route with an earlier one, and a failed restore never overwrites storage.
    final routeIds = _route.map((w) => w.id).toList();
    final snapshot = _snapshot;
    final ktas = _ktas;
    final gph = _gph;
    final canSaveRoute = _routeRestoreError == null;
    _saveQueue = _saveQueue.then((_) async {
      try {
        if (canSaveRoute) {
          await _prefs.setStringList(_kRouteKey, routeIds);
          if (snapshot != null) {
            await _prefs.setString(_kSnapKey, jsonEncode(snapshot.toJson()));
          } else {
            await _prefs.remove(_kSnapKey);
          }
        }
        if (ktas != null) await _prefs.setDouble(_kKtasKey, ktas);
        if (gph != null) await _prefs.setDouble(_kGphKey, gph);
        if (mounted && _saveFailed) setState(() => _saveFailed = false);
      } catch (_) {
        if (mounted) setState(() => _saveFailed = true);
      }
    });
    return _saveQueue;
  }

  bool _canEditRoute() {
    if (_initializing) return false;
    if (_routeRestoreError == null) return true;
    setState(() {
      _activeTab = _SheetTab.route;
      _sheetExpanded = true;
    });
    return false;
  }

  Future<void> _discardUnrestoredRoute() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard saved route?'),
        content: const Text('This removes the route and snapshot that could not be restored. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Discard')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _routeRestoreError = null;
      _route.clear();
      _snapshot = null;
      _highlightedLegIndex = null;
    });
    await _persistState();
  }

  void _addWaypointSafely(Waypoint w, {bool showSnack = false}) {
    if (!_canEditRoute()) return;
    if (_route.isNotEmpty && _route.last.id == w.id) return;
    final insertIndex = _route.length;
    setState(() => _route.add(w));
    _persistState();
    if (showSnack && mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added ${w.id} to route'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () {
              if (insertIndex < _route.length && _route[insertIndex].id == w.id) {
                setState(() => _route.removeAt(insertIndex));
                _persistState();
              }
            },
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  StationWeather _weatherFor(Waypoint w) {
    if (_demoMode) {
      return StationWeather(
        stationId: w.weatherId,
        fltCat: 'VFR',
        rawOb: 'DEMO METAR ${w.weatherId} 211500Z AUTO 23008KT 10SM FEW055 12/03 A3012',
        wind: '230° at 8 kt',
        altimeter: '30.12 inHg',
        visibility: '10 SM',
        ceiling: 'FEW 5,500 ft',
        obsTime: DateTime.now().toUtc(),
        isDemo: true,
      );
    }
    return _liveWx[w.weatherId] ?? StationWeather(stationId: w.weatherId);
  }

  void _saveSnapshot(double totalNm, double? totalFuel) {
    final wxMap = <String, StationWeather>{};
    for (final w in _route.where((w) => !w.isVor)) {
      wxMap[w.weatherId] = _weatherFor(w);
    }
    setState(() {
      _snapshot = RouteSnapshot(
        savedAt: DateTime.now().toUtc(),
        waypointIds: _route.map((w) => w.id).toList(),
        ktas: _ktas,
        gph: _gph,
        totalNm: totalNm,
        totalFuel: totalFuel,
        wxByStation: wxMap,
      );
    });
    _persistState();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Snapshot saved at ${_snapshot!.savedTimeLabel}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  bool _sameOrder(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  List<DiffItem> _computeDiffs(double totalNm, double? totalFuel) {
    final snap = _snapshot;
    if (snap == null || _routeRestoreError != null) return const [];
    final diffs = <DiffItem>[];

    // 1. Compare route waypoint order directly (catches reversals & reorders)
    final currentIds = _route.map((w) => w.id).toList();
    if (!_sameOrder(snap.waypointIds, currentIds)) {
      diffs.add(DiffItem(
        title: 'Route order changed',
        detail: '${snap.waypointIds.join(' → ')}  ⇒  ${currentIds.join(' → ')}',
        isWarning: false,
      ));
    }

    // 2. Compare aircraft performance inputs directly
    if (snap.ktas != _ktas || snap.gph != _gph) {
      diffs.add(DiffItem(
        title: 'Aircraft inputs changed',
        detail:
            '${snap.ktas?.toStringAsFixed(0) ?? '—'} KTAS / ${snap.gph?.toStringAsFixed(1) ?? '—'} GPH  ⇒  '
            '${_ktas?.toStringAsFixed(0) ?? '—'} KTAS / ${_gph?.toStringAsFixed(1) ?? '—'} GPH',
        isWarning: false,
      ));
    }

    // 3. Compare fuel estimate shift
    if (snap.totalFuel != null && totalFuel != null) {
      final delta = totalFuel - snap.totalFuel!;
      if (delta.abs() >= 0.2) {
        diffs.add(DiffItem(
          title: 'Fuel estimate changed',
          detail: '${snap.totalFuel!.toStringAsFixed(1)} gal → ${totalFuel.toStringAsFixed(1)} gal',
          isWarning: delta > 0,
        ));
      }
    }

    // 4. Compare actual weather changes only (never flag unchanged reports as diffs)
    final seenStations = <String>{};
    for (final w in _route.where((w) => !w.isVor)) {
      if (!seenStations.add(w.weatherId)) continue;
      final oldWx = snap.wxByStation[w.weatherId];
      if (oldWx == null) continue;
      final newWx = _weatherFor(w);

      if (oldWx.freshness != WxFreshness.unavailable &&
          newWx.freshness == WxFreshness.unavailable) {
        diffs.add(DiffItem(
          title: '${w.id} weather unavailable',
          detail: 'Was ${oldWx.fltCat ?? 'N/A'} (${oldWx.obsLabel})',
          isWarning: true,
        ));
      } else if (oldWx.fltCat != newWx.fltCat) {
        diffs.add(DiffItem(
          title: '${w.id} flight category changed',
          detail: '${oldWx.fltCat ?? 'N/A'} → ${newWx.fltCat ?? 'N/A'} (${newWx.obsLabel})',
          isWarning: true,
        ));
      } else if (oldWx.ceiling != newWx.ceiling) {
        diffs.add(DiffItem(
          title: '${w.id} ceiling changed',
          detail: '${oldWx.ceiling ?? 'N/A'} → ${newWx.ceiling ?? 'N/A'}',
          isWarning: false,
        ));
      }
    }

    return diffs;
  }

  Future<void> _fetchLiveMetars() async {
    if (_loadingWx) return;

    // Only query 4-letter ICAO station IDs (skips VORs & private strips like 7NC9/45NR)
    final icaoPattern = RegExp(r'^[A-Z]{4}$');
    final orderedIds = <String>{};

    // Prioritize selected airport and active route waypoints first
    if (_selected != null && !_selected!.isVor) {
      final id = _selected!.weatherId.toUpperCase();
      if (icaoPattern.hasMatch(id)) orderedIds.add(id);
    }
    for (final w in _route.where((w) => !w.isVor)) {
      final id = w.weatherId.toUpperCase();
      if (icaoPattern.hasMatch(id)) orderedIds.add(id);
    }
    for (final w in _activeWaypoints.where((w) => !w.isVor)) {
      final id = w.weatherId.toUpperCase();
      if (icaoPattern.hasMatch(id)) orderedIds.add(id);
    }

    if (orderedIds.isEmpty) return;

    setState(() {
      _loadingWx = true;
      _lastWxError = null;
    });

    final allIds = orderedIds.toList();
    final updated = Map<String, StationWeather>.from(_liveWx);
    String? chunkError;
    int successfulChunks = 0;

    try {
      // Batch in chunks of 50 to stay well under AviationWeather.gov URL / result caps
      const chunkSize = 50;
      for (var i = 0; i < allIds.length; i += chunkSize) {
        final chunk = allIds.sublist(
          i,
          (i + chunkSize > allIds.length) ? allIds.length : i + chunkSize,
        );
        final url = Uri.parse(
          'https://aviationweather.gov/api/data/metar?ids=${chunk.join(",")}&format=json',
        );

        final res = await http
            .get(url, headers: {'User-Agent': 'FreeAirway/0.5-alpha'})
            .timeout(const Duration(seconds: 10));

        if (res.statusCode == 204) {
          // Valid response, just no METARs reported for this chunk
          successfulChunks++;
          continue;
        }
        if (res.statusCode != 200) {
          chunkError = 'HTTP ${res.statusCode}';
          continue;
        }

        successfulChunks++;
        final List data = jsonDecode(res.body);
        for (final item in data) {
          if (item is! Map) continue;
          final icao = item['icaoId'] as String?;
          if (icao == null) continue;

          DateTime? obsTime;
          final obsRaw = item['obsTime'];
          if (obsRaw is num) {
            obsTime = DateTime.fromMillisecondsSinceEpoch(
              obsRaw.toInt() * 1000,
              isUtc: true,
            );
          }

          final dir = item['wdir'];
          final spd = item['wspd'];
          final gst = item['wgst'];
          String? wind;
          if (spd is num) {
            final dLabel = dir == null ? 'VRB' : '$dir°';
            wind = gst is num ? '$dLabel at ${spd}G$gst kt' : '$dLabel at $spd kt';
          }

          final hpa = item['altim'];
          final altim = hpa is num ? '${(hpa * 0.02953).toStringAsFixed(2)} inHg' : null;

          final visRaw = item['visib'];
          final vis = visRaw != null ? '$visRaw SM' : null;

          String? ceiling;
          final clouds = item['clouds'];
          if (clouds is List && clouds.isNotEmpty) {
            for (final c in clouds) {
              if (c is Map) {
                final cover = c['cover'] as String?;
                final base = c['base'];
                if (cover == 'BKN' || cover == 'OVC' || cover == 'VV') {
                  ceiling = base != null ? '$cover $base ft' : cover;
                  break;
                }
              }
            }
            if (ceiling == null && clouds.first is Map) {
              final first = clouds.first as Map;
              final cover = first['cover'] ?? 'CLR';
              final base = first['base'];
              ceiling = base != null ? 'None ($cover $base)' : cover.toString();
            }
          }

          updated[icao] = StationWeather(
            stationId: icao,
            fltCat: item['fltCat'] as String?,
            rawOb: item['rawOb'] as String?,
            wind: wind,
            altimeter: altim,
            visibility: vis,
            ceiling: ceiling,
            obsTime: obsTime,
          );
        }
      }

      if (mounted) {
        setState(() {
          _liveWx = updated;
          _lastWxError = successfulChunks == 0 ? (chunkError ?? 'Unavailable') : null;
        });
      }
    } on TimeoutException {
      if (mounted) setState(() => _lastWxError = 'Request timed out');
    } catch (_) {
      if (mounted) setState(() => _lastWxError = 'Offline or unavailable');
    } finally {
      if (mounted) setState(() => _loadingWx = false);
    }
  }
  Color _catColor(Waypoint w, StationWeather wx) {
    if (w.isVor) return const Color(0xFF00E5FF);
    if (wx.freshness == WxFreshness.unavailable) return Colors.grey;
    if (wx.freshness == WxFreshness.stale) return Colors.amberAccent;
    switch (wx.fltCat) {
      case 'VFR':
        return Colors.greenAccent;
      case 'MVFR':
        return Colors.lightBlueAccent;
      case 'IFR':
        return Colors.redAccent;
      case 'LIFR':
        return Colors.purpleAccent;
      default:
        return Colors.grey;
    }
  }

  String _freshnessText(WxFreshness f) {
    switch (f) {
      case WxFreshness.current:
        return 'CURRENT';
      case WxFreshness.stale:
        return 'STALE';
      case WxFreshness.demo:
        return 'DEMO';
      case WxFreshness.unavailable:
        return 'UNAVAILABLE';
    }
  }

  Color _freshnessColor(WxFreshness f) {
    switch (f) {
      case WxFreshness.current:
        return Colors.greenAccent;
      case WxFreshness.stale:
        return Colors.amberAccent;
      case WxFreshness.demo:
        return Colors.cyanAccent;
      case WxFreshness.unavailable:
        return Colors.white54;
    }
  }

  String get _tileUrl {
    return _basemap == 'sat'
        ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
        : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  }

  void _fitRoute() {
    if (_route.isEmpty) {
      _mapCtrl.move(const LatLng(35.65, -79.4), 7.4);
      return;
    }
    if (_route.length == 1) {
      _mapCtrl.move(_route.first.pos, 9.5);
      return;
    }
    final bounds = LatLngBounds.fromPoints(_route.map((w) => w.pos).toList());
    _mapCtrl.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.fromLTRB(48, 120, 76, 210),
      ),
    );
  }

  void _loadSampleRoute() {
    if (!_canEditRoute()) return;
    final matches = ['KHBI', 'KILM', 'KFFA']
        .map((id) => _activeWaypoints.where((w) => w.id == id))
        .where((m) => m.isNotEmpty)
        .map((m) => m.first)
        .toList();
    if (matches.length != 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enable the North Carolina database to load the complete sample route.')),
      );
      return;
    }
    setState(() {
      _route
        ..clear()
        ..addAll(matches);
      _highlightedLegIndex = null;
      _activeTab = _SheetTab.route;
    });
    _persistState();
    _fitRoute();
  }

  void _moveWaypoint(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _route.length) return;
    setState(() {
      final item = _route.removeAt(index);
      _route.insert(target, item);
      _highlightedLegIndex = null;
    });
    _persistState();
  }

  void _removeAtWithUndo(int index) {
    final removed = _route[index];
    setState(() {
      _route.removeAt(index);
      _highlightedLegIndex = null;
    });
    _persistState();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed ${removed.id}'),
        action: SnackBarAction(
          label: 'UNDO',
          onPressed: () {
            setState(() {
              final target = index <= _route.length ? index : _route.length;
              _route.insert(target, removed);
            });
            _persistState();
          },
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  void _handleSearch(String raw) {
    final q = raw.trim().toLowerCase();
    if (q.isEmpty) return;

    final exact = _activeWaypoints.where((w) => w.id.toLowerCase() == q).toList();
    if (exact.isNotEmpty) {
      setState(() {
        _selected = exact.first;
        _activeTab = _SheetTab.route;
      });
      _addWaypointSafely(exact.first, showSnack: true);
      _searchCtrl.clear();
      return;
    }

    final matches = _activeWaypoints
        .where((w) =>
            w.id.toLowerCase().contains(q) ||
            w.city.toLowerCase().contains(q) ||
            w.name.toLowerCase().contains(q))
        .toList();

    if (matches.length == 1) {
      setState(() {
        _selected = matches.first;
        _activeTab = _SheetTab.route;
      });
      _addWaypointSafely(matches.first, showSnack: true);
      _searchCtrl.clear();
    } else if (matches.length > 1) {
      showModalBottomSheet(
        context: context,
        backgroundColor: const Color(0xFF101820),
        builder: (_) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.55,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${matches.length} MATCHES FOR "${raw.trim().toUpperCase()}"',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, idx) {
                        final w = matches[idx];
                        return ListTile(
                          leading: _catPill(w),
                          title: Text('${w.id} — ${w.name}',
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text(w.city),
                          onTap: () {
                            Navigator.pop(context);
                            setState(() {
                              _selected = w;
                              _activeTab = _SheetTab.route;
                            });
                            _addWaypointSafely(w, showSnack: true);
                            _searchCtrl.clear();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No waypoint found for "$raw"'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  bool get _validPerf =>
      _ktas != null && _ktas!.isFinite && _ktas! > 0 && _gph != null && _gph!.isFinite && _gph! > 0;

  String _formatEte(double hours) {
    final mins = (hours * 60).round();
    final h = mins ~/ 60;
    final m = mins % 60;
    return '$h:${m.toString().padLeft(2, '0')}';
  }

  Widget _floatingControl({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    Color? color,
    bool loading = false,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: const Color(0xEE0E161E),
        border: Border.all(color: Colors.white12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: IconButton(
        tooltip: tooltip,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: loading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon, color: color ?? Colors.white),
        onPressed: onPressed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    double totalNm = 0;
    for (int i = 0; i < _route.length - 1; i++) {
      totalNm += distNm(_route[i].pos, _route[i + 1].pos);
    }
    final validPerf = _validPerf;
    final totalHours = validPerf && _route.length >= 2 && _routeRestoreError == null
        ? totalNm / _ktas! : null;
    final totalFuel = totalHours != null ? totalHours * _gph! : null;
    final diffs = _computeDiffs(totalNm, totalFuel);

    final showAllLabels = _zoom >= 8.0;
    final nonRouteWaypoints = _activeWaypoints.where((w) => !_route.any((r) => r.id == w.id)).toList();
    // Route markers must stay visible even when their region is disabled.
    final routeWaypoints = <String, Waypoint>{for (final w in _route) w.id: w}.values.toList();
    final orderedWaypoints = _routeOnly
        ? routeWaypoints
        : [...nonRouteWaypoints, ...routeWaypoints];

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: const LatLng(35.65, -79.4),
              initialZoom: 7.4,
              onPositionChanged: (pos, _) {
                if ((pos.zoom - _zoom).abs() >= 0.25 && mounted) {
                  setState(() => _zoom = pos.zoom);
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: _tileUrl,
                userAgentPackageName: 'com.billium.freeairway',
              ),
              if (_route.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _route.map((w) => w.pos).toList(),
                      strokeWidth: 4.0,
                      color: const Color(0xFFFF2EE6),
                    ),
                    if (_highlightedLegIndex != null &&
                        _highlightedLegIndex! >= 0 &&
                        _highlightedLegIndex! < _route.length - 1)
                      Polyline(
                        points: [
                          _route[_highlightedLegIndex!].pos,
                          _route[_highlightedLegIndex! + 1].pos,
                        ],
                        strokeWidth: 6.0,
                        color: const Color(0xFF00E5FF),
                      ),
                  ],
                ),
              MarkerLayer(
                markers: orderedWaypoints.map((w) {
                  final inRoute = _route.any((r) => r.id == w.id);
                  final wx = _weatherFor(w);
                  final c = _catColor(w, wx);
                  final isStale = !w.isVor && wx.freshness == WxFreshness.stale;
                  final displayLabel = showAllLabels || inRoute;
                  return Marker(
                    point: w.pos,
                    width: 68,
                    height: 52,
                    child: GestureDetector(
                      onTap: () {
                        if (_tapToAdd) {
                          _addWaypointSafely(w, showSnack: true);
                          setState(() => _activeTab = _SheetTab.route);
                        } else {
                          setState(() {
                            _selected = w;
                            _activeTab = _SheetTab.airport;
                            _sheetExpanded = true;
                          });
                        }
                      },
                      child: Semantics(
                        label: isStale ? '${w.id} ${w.name} stale weather' : '${w.id} ${w.name}',
                        button: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (displayLabel)
                              Container(
                                margin: const EdgeInsets.only(bottom: 3),
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: inRoute ? const Color(0xFFFF2EE6) : const Color(0xCC0A0F14),
                                  borderRadius: BorderRadius.circular(4),
                                  border: isStale ? Border.all(color: Colors.amberAccent, width: 1) : null,
                                ),
                                child: Text(
                                  isStale ? '${w.id}!' : w.id,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            Container(
                              width: w.isVor ? 14 : 12,
                              height: w.isVor ? 14 : 12,
                              decoration: BoxDecoration(
                                color: c.withOpacity(0.32),
                                border: Border.all(
                                  color: isStale ? Colors.amberAccent : c,
                                  width: isStale ? 3.0 : 2.5,
                                ),
                                shape: w.isVor ? BoxShape.rectangle : BoxShape.circle,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),

          // Full-Width Top Search Bar
          SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_showWarning)
                  Container(
                    margin: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xE6261E07),
                      border: Border.all(color: const Color(0xFFF59E0B)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: Color(0xFFF59E0B), size: 16),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'ALPHA PROTOTYPE — VERIFY AGAINST OFFICIAL FAA DATA',
                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFFCD34D)),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Dismiss warning',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          icon: const Icon(Icons.close, color: Color(0xFFFCD34D), size: 16),
                          onPressed: () => setState(() => _showWarning = false),
                        ),
                      ],
                    ),
                  ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xEE0E161E),
                    border: Border.all(color: Colors.white12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextField(
                    controller: _searchCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      hintText: 'Search airport or navaid',
                      hintStyle: TextStyle(fontSize: 14, color: Colors.white54),
                      prefixIcon: Icon(Icons.search, size: 22, color: Color(0xFF00E5FF)),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onSubmitted: _handleSearch,
                  ),
                ),
                if (_tapToAdd)
                  Container(
                    margin: const EdgeInsets.fromLTRB(10, 4, 68, 0),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF2EE6),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'TAP AN AIRPORT OR VOR TO ADD TO ROUTE',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),

          // Floating Right-Edge Map Controls
          Positioned(
            right: 10,
            top: MediaQuery.of(context).padding.top + (_showWarning ? 132 : 76),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _floatingControl(
                  icon: Icons.touch_app,
                  tooltip: 'Tap map to add waypoint',
                  color: _tapToAdd ? const Color(0xFFFF2EE6) : Colors.white,
                  onPressed: () => setState(() => _tapToAdd = !_tapToAdd),
                ),
                _floatingControl(
                  icon: Icons.fit_screen,
                  tooltip: 'Fit route',
                  onPressed: _fitRoute,
                ),
                _floatingControl(
                  icon: Icons.layers,
                  tooltip: 'Layers, Regions & Weather Mode',
                  onPressed: _showLayerSheet,
                ),
                _floatingControl(
                  icon: Icons.refresh,
                  tooltip: 'Refresh Live Weather',
                  loading: _loadingWx,
                  onPressed: _fetchLiveMetars,
                ),
                _floatingControl(
                  icon: Icons.my_location,
                  tooltip: 'Center on North Carolina',
                  onPressed: () => _mapCtrl.move(const LatLng(35.65, -79.4), 7.4),
                ),
              ],
            ),
          ),

          // Map Attribution + Unified Bottom Panel
          Positioned(
            left: 10,
            right: 10,
            bottom: 10 + MediaQuery.of(context).padding.bottom,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xCC0A0F14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _basemap == 'sat' ? '© Esri World Imagery' : '© OpenStreetMap contributors',
                    style: const TextStyle(fontSize: 9.5, color: Colors.white70),
                  ),
                ),
                if (_routeRestoreError != null || _saveFailed)
                  Material(
                    color: const Color(0xFF473019),
                    borderRadius: BorderRadius.circular(8),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.warning_amber, color: Colors.amberAccent),
                      title: Text(_routeRestoreError != null
                          ? 'Saved route could not be restored — tap to review'
                          : 'Save failed — tap to retry'),
                      onTap: () {
                        if (_routeRestoreError != null) {
                          _canEditRoute();
                        } else {
                          _persistState();
                        }
                      },
                    ),
                  ),
                _buildUnifiedBottomSheet(totalNm, totalHours, totalFuel, diffs),
              ],
            ),
          ),
          if (_initializing)
            const Positioned.fill(
              child: AbsorbPointer(
                child: ColoredBox(
                  color: Color(0xCC0A0F14),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _catPill(Waypoint w) {
    final wx = _weatherFor(w);
    final c = _catColor(w, wx);
    final isStale = !w.isVor && wx.freshness == WxFreshness.stale;
    final label = w.isVor
        ? 'VOR'
        : isStale
            ? '${wx.fltCat ?? 'N/A'} • STALE'
            : (wx.fltCat ?? 'N/A');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: c.withOpacity(0.18),
        border: Border.all(color: c, width: 1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: c),
      ),
    );
  }

  Widget _buildUnifiedBottomSheet(
    double totalNm,
    double? totalHours,
    double? totalFuel,
    List<DiffItem> diffs,
  ) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * (_sheetExpanded ? 0.50 : 0.16),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: const Color(0xF50E161E),
        border: Border.all(color: Colors.white12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _sheetExpanded = !_sheetExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  _stat('DIST', _routeRestoreError != null || _route.length < 2 ? '—' : '${totalNm.toStringAsFixed(1)} NM'),
                  const SizedBox(width: 14),
                  _stat('ETE STILL', totalHours != null ? _formatEte(totalHours) : '—'),
                  const SizedBox(width: 14),
                  _stat('FUEL EST.', totalFuel != null ? '${totalFuel.toStringAsFixed(1)} gal' : '—'),
                  const Spacer(),
                  if (diffs.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.amberAccent.withOpacity(0.2),
                        border: Border.all(color: Colors.amberAccent),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${diffs.length} CHG',
                        style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.amberAccent),
                      ),
                    ),
                  if (_demoMode)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.cyanAccent.withOpacity(0.2),
                        border: Border.all(color: Colors.cyanAccent),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text('DEMO WX', style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.cyanAccent)),
                    ),
                  Icon(_sheetExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up),
                ],
              ),
            ),
          ),

          if (_lastWxError != null && !_demoMode)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.redAccent.withOpacity(0.18),
                border: Border.all(color: Colors.redAccent),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'WX refresh failed: $_lastWxError (showing cached data if available)',
                style: const TextStyle(fontSize: 10, color: Colors.redAccent),
              ),
            ),

          if (_sheetExpanded) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                _tabButton('ROUTE', _SheetTab.route),
                const SizedBox(width: 6),
                _tabButton('NAVLOG', _SheetTab.navlog),
                const SizedBox(width: 6),
                _tabButton('AIRPORT', _SheetTab.airport),
              ],
            ),
            const Divider(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: _activeTab == _SheetTab.route
                    ? _buildRouteTab(totalNm, totalFuel, diffs)
                    : _activeTab == _SheetTab.navlog
                        ? _buildNavLogTab()
                        : _buildAirportTab(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tabButton(String label, _SheetTab tab) {
    final active = _activeTab == tab;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeTab = tab),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? const Color(0xFF00E5FF).withOpacity(0.18) : const Color(0xFF1A2633),
            border: Border.all(color: active ? const Color(0xFF00E5FF) : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: active ? const Color(0xFF00E5FF) : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRouteTab(double totalNm, double? totalFuel, List<DiffItem> diffs) {
    if (_routeRestoreError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Saved route not restored', style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold)),
          Text(_routeRestoreError!),
          const Text('The original saved route is retained. Restore the missing database records or explicitly discard the route before starting a new one.'),
          TextButton(onPressed: _discardUnrestoredRoute, child: const Text('Discard saved route…')),
        ],
      );
    }
    if (_route.isEmpty) {
      return Column(
        children: [
          const SizedBox(height: 8),
          const Text('No route yet. Search an airport above or tap the map.',
              style: TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            onPressed: _loadSampleRoute,
            icon: const Icon(Icons.route, size: 16),
            label: const Text('TRY A SAMPLE ROUTE (KHBI → KILM → KFFA)'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF2EE6),
              foregroundColor: Colors.white,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (diffs.isNotEmpty) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0x33F59E0B),
              border: Border.all(color: const Color(0xFFF59E0B)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'WHAT CHANGED SINCE ${_snapshot!.savedTimeLabel}',
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFFCD34D)),
                ),
                const SizedBox(height: 4),
                for (final d in diffs)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1.5),
                    child: Text(
                      '• ${d.title}: ${d.detail}',
                      style: const TextStyle(fontSize: 11, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
        ],
        for (int i = 0; i < _route.length; i++)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 2),
            leading: _catPill(_route[i]),
            title: Text('${_route[i].id} — ${_route[i].name}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            subtitle: Text(_route[i].city, style: const TextStyle(fontSize: 11)),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Move ${_route[i].id} up',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  icon: const Icon(Icons.arrow_upward, size: 16),
                  onPressed: i > 0 ? () => _moveWaypoint(i, -1) : null,
                ),
                IconButton(
                  tooltip: 'Move ${_route[i].id} down',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  icon: const Icon(Icons.arrow_downward, size: 16),
                  onPressed: i < _route.length - 1 ? () => _moveWaypoint(i, 1) : null,
                ),
                IconButton(
                  tooltip: 'Remove ${_route[i].id}',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _removeAtWithUndo(i),
                ),
              ],
            ),
            onTap: () => setState(() {
              _selected = _route[i];
              _activeTab = _SheetTab.airport;
            }),
          ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _saveSnapshot(totalNm, totalFuel),
                icon: const Icon(Icons.bookmark_border, size: 16),
                label: Text(_snapshot == null ? 'SAVE SNAPSHOT' : 'UPDATE SNAPSHOT (${_snapshot!.savedTimeLabel})',
                    style: const TextStyle(fontSize: 11)),
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () {
                setState(() {
                  _route.clear();
                  _highlightedLegIndex = null;
                  _snapshot = null;
                });
                _persistState();
              },
              icon: const Icon(Icons.delete_outline, size: 16),
              label: const Text('Clear'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNavLogTab() {
    final valid = _validPerf;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                initialValue: _ktas?.toStringAsFixed(0) ?? '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'KTAS',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) {
                  final parsed = double.tryParse(v);
                  setState(() => _ktas = (parsed != null && parsed.isFinite && parsed > 0) ? parsed : null);
                  _persistState();
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                initialValue: _gph?.toStringAsFixed(1) ?? '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'GPH',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) {
                  final parsed = double.tryParse(v);
                  setState(() => _gph = (parsed != null && parsed.isFinite && parsed > 0) ? parsed : null);
                  _persistState();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          valid
              ? 'ASSUMPTIONS: True course (°T) • Still-air estimates at ${_ktas!.toStringAsFixed(0)} KTAS, ${_gph!.toStringAsFixed(1)} GPH. Tap a leg to highlight.'
              : 'Enter valid finite numbers > 0 for KTAS and GPH to calculate ETE/fuel.',
          style: TextStyle(
            fontSize: 10.5,
            color: valid ? Colors.white60 : Colors.amberAccent,
          ),
        ),
        const SizedBox(height: 8),
        if (_route.length < 2)
          const Text('Add at least two waypoints to generate a navlog.',
              style: TextStyle(color: Colors.white54, fontSize: 12))
        else
          for (int i = 0; i < _route.length - 1; i++)
            Builder(builder: (_) {
              final a = _route[i];
              final b = _route[i + 1];
              final d = distNm(a.pos, b.pos);
              final tc = trueCourse(a.pos, b.pos);
              final h = valid ? d / _ktas! : null;
              final f = h != null ? h * _gph! : null;
              final selected = _highlightedLegIndex == i;
              return InkWell(
                onTap: () => setState(() => _highlightedLegIndex = selected ? null : i),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFF00E5FF).withOpacity(0.14) : Colors.transparent,
                    border: Border.all(color: selected ? const Color(0xFF00E5FF) : Colors.transparent),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Text(a.id, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5)),
                      const SizedBox(width: 3),
                      _catPill(a),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 3),
                        child: Icon(Icons.arrow_forward, size: 11, color: Color(0xFFFF2EE6)),
                      ),
                      Text(b.id, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5)),
                      const SizedBox(width: 3),
                      _catPill(b),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            '${tc.toString().padLeft(3, '0')}°T ${d.toStringAsFixed(1)}NM ${h != null ? _formatEte(h) : '—'} ${f != null ? '${f.toStringAsFixed(1)}g' : '—'}',
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
      ],
    );
  }

  Widget _buildAirportTab() {
    final w = _selected;
    if (w == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('Tap any airport or VOR on the map to inspect details.',
            style: TextStyle(color: Colors.white54)),
      );
    }
    final wx = _weatherFor(w);
    final freshness = wx.freshness;
    final fc = _freshnessColor(freshness);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(w.id, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(width: 8),
            _catPill(w),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: fc.withOpacity(0.15),
                border: Border.all(color: fc),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                w.isVor ? 'NAVAID' : '${_freshnessText(freshness)} • ${wx.obsLabel}',
                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: fc),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text('${w.name} • ${w.city}', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
        if (!w.isVor) ...[
          const SizedBox(height: 8),
          if (wx.rawOb != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF070B0E),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                wx.rawOb!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Color(0xFFFCD34D)),
              ),
            )
          else
            Text(
              _lastWxError != null
                  ? 'Weather unavailable ($_lastWxError)'
                  : 'No METAR report available for ${w.weatherId}.',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              _stat('STATION', wx.stationId),
              _stat('WIND', wx.wind ?? 'N/A'),
              _stat('ALTIMETER', wx.altimeter ?? 'N/A'),
              _stat('VIS', wx.visibility ?? 'N/A'),
              _stat('CEILING', wx.ceiling ?? 'N/A'),
              _stat('RWY', w.runway ?? 'N/A'),
              _stat('FREQ', w.freq ?? 'N/A'),
            ],
          ),
        ] else ...[
          const SizedBox(height: 8),
          _stat('FREQUENCY', w.freq ?? 'N/A'),
        ],
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () {
              _addWaypointSafely(w, showSnack: true);
              setState(() => _activeTab = _SheetTab.route);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF2EE6),
              foregroundColor: Colors.white,
            ),
            child: Text('+ ADD ${w.id} TO ROUTE', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  Widget _stat(String label, String val) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 9.5, color: Colors.white54)),
          Text(val, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        ],
      );

  void _showLayerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101820),
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('BASEMAP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54)),
                const SizedBox(height: 6),
                for (final entry in [('street', 'Street (OpenStreetMap)'), ('sat', 'Satellite (Esri)')])
                  ListTile(
                    title: Text(entry.$2),
                    trailing: _basemap == entry.$1 ? const Icon(Icons.check, color: Color(0xFF00E5FF)) : null,
                    onTap: () {
                      setState(() => _basemap = entry.$1);
                      Navigator.pop(context);
                    },
                  ),
                const Divider(),
                SwitchListTile(
                  title: const Text('Route-Only Map View'),
                  subtitle: const Text('Hide unrelated airports and VORs'),
                  value: _routeOnly,
                  onChanged: (v) {
                    setState(() => _routeOnly = v);
                    Navigator.pop(context);
                  },
                ),
                SwitchListTile(
                  title: const Text('Demo Weather Mode'),
                  subtitle: const Text('Show clearly labeled sample METARs when offline'),
                  value: _demoMode,
                  onChanged: (v) {
                    setState(() => _demoMode = v);
                    Navigator.pop(context);
                  },
                ),
                if (_availablePacks.isNotEmpty) ...[
                  const Divider(),
                  Text(
                    'DATABASES / REGIONS${_nasrCycle != null ? ' (FAA $_nasrCycle)' : ''}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54),
                  ),
                  const SizedBox(height: 4),
                  for (final pack in _availablePacks)
                    SwitchListTile(
                      dense: true,
                      title: Text('${pack.state} (${pack.count} waypoints)'),
                      subtitle: Text('${pack.airports} airports • ${pack.navaids} VORs • ${pack.sizeKb} KB'),
                      value: _enabledStates.contains(pack.state),
                      onChanged: (v) {
                        _toggleStatePack(pack.state, v);
                        Navigator.pop(context);
                      },
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}