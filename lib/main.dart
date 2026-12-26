import 'package:connectivity_plus/connectivity_plus.dart';
import 'widgets/chart_prompt.dart';
import 'widgets/network_basemap.dart';
import 'services/cycle_updates.dart';
import 'services/region_chart.dart';
import 'services/east_pack.dart';
import 'widgets/chart_manager.dart';
import 'widgets/outline_cache.dart';
import 'widgets/render_window.dart';
import 'widgets/map_info_panel.dart';
import 'widgets/route_summary_metrics.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show compute, listEquals;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'models/database_currency.dart';
import 'models/region_selection.dart';
import 'widgets/region_controls.dart';
import 'models/airport_visibility.dart';
import 'widgets/airport_visibility_controls.dart';
import 'models/chart_pack.dart';
import 'models/airspace_pack.dart';
import 'models/route_airspace.dart';
import 'models/navigation.dart';
import 'models/wind_navigation.dart';
import 'models/aircraft_fuel.dart';
import 'widgets/aircraft_fuel_widgets.dart';
import 'models/station_weather.dart';
import 'services/metar_service.dart';
import 'widgets/map_overlays.dart';
import 'widgets/flight_weather_page.dart';
import 'widgets/airspace_layer_controls.dart';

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
  final AirportType airportType;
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
    this.airportType = AirportType.unknown,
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
        airportType: AirportType.parse(j['airportType']),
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

// ============================================================================
// UI
// ============================================================================

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});
  @override
  State<MapScreen> createState() => _MapScreenState();
}

enum _SheetTab { route, navlog, fuel, airport }

class _MapScreenState extends State<MapScreen> {
  final MapController _mapCtrl = MapController();
  final TextEditingController _searchCtrl = TextEditingController();

  final SharedPreferencesAsync _prefs = SharedPreferencesAsync();
  static const _kRouteKey = 'freeairway_route_v1';
  static const _kSnapKey = 'freeairway_snapshot_v1';
  static const _kKtasKey = 'freeairway_ktas_v1';
  static const _kGphKey = 'freeairway_gph_v1';
  static const _kCruiseSettingsKey = 'freeairway_cruise_settings_v2';
  static const _kAircraftBookKey = 'freeairway_aircraft_book_v1';
  AircraftBook _aircraftBook = AircraftBook.empty();
  bool _aircraftLoadFailed = true, _aircraftSaveFailed = false;
  Future<void> _aircraftSaveQueue = Future<void>.value();
  String _departureFuel = ''; // Session only; never assume full tanks.
  int _departureRevision = 0;
  bool _fuelUsesWind = false; // Session only, explicit choice.
  static const _kEnabledStatesKey = 'freeairway_enabled_states_v1';
  static const _kAirportVisibilityKey = 'freeairway_airport_visibility_v1';
  AirportVisibility _airportVisibility = AirportVisibility.defaults();
  Future<void> _visibilitySaveQueue = Future<void>.value();
  bool _visibilitySaveFailed = false;

  bool _initializing = true;
  String? _routeRestoreError;
  bool _saveFailed = false;
  Future<void> _saveQueue = Future<void>.value();

  String? _nasrCycle;
  String? _databaseLoadIssue;
  bool _databaseLoading = true;
  int _packLoadGeneration = 0;
  Timer? _statusTimer;
  bool _pendingWxRefresh = false;
  Map<String, String> _stateById = const {};
  int _searchGeneration = 0;
  List<RegionPack> _availablePacks = [];
  RegionSelection _selection = RegionSelection.restore(const [], const []);
  Future<void> _regionWrites = Future.value();
  List<Waypoint> _activeWaypoints = List<Waypoint>.from(kWaypoints);

  Map<String, StationWeather> _liveWx = {};
  bool _loadingWx = false;
  bool _demoMode = false;
  bool _routeOnly = false;
  String? _lastWxError;

  // Reuse the filtered list and label layout across weather and UI updates.
  Object? _markerKey;
  late List<Waypoint> _eligibleWaypoints;
  late MarkerIndex _markerIndex;
  int? _densityBand;
  late List<Waypoint> _orderedWaypoints;
  late Set<String> _labelIds;
  double _zoom = 7.4;
  bool _showWarning = true;
  bool _tapToAdd = false;
  bool _sheetExpanded = false;
  _SheetTab _activeTab = _SheetTab.route;
  String _basemap = 'street'; // street, sat, sectional
  final _updates = CycleUpdates();
  StreamSubscription<List<ConnectivityResult>>? _networkWatch;
  bool _offlineNetwork = false, _tileFailure = false, _promptHidden = false;
  bool _mapReady = false;
  String? _centerPack;

  RegionChart? _packHere(LatLng point) {
    RegionChart? available;
    for (final p in _regions) {
      if (!_containsPoint(p.bounds, point)) continue;
      if (p.store.installed) return p;
      available ??= p;
    }
    return available;
  }

  bool _containsPoint(List<double> b, LatLng point) =>
      point.longitude >= b[0] && point.longitude <= b[2] &&
      point.latitude >= b[1] && point.latitude <= b[3];
  int _layerGeneration = 0;
  Timer? _errorReset;
  int _tileErrors = 0;

  void _networkChanged(List<ConnectivityResult> values) {
    final down = values.contains(ConnectivityResult.none);
    if (!mounted || down == _offlineNetwork) return;
    setState(() {
      _offlineNetwork = down;
      _resetPrompt();
    });
  }

  Future<void> _watchMapNetwork() async {
    try {
      final network = Connectivity();
      _networkWatch = network.onConnectivityChanged.listen(_networkChanged,
          onError: (Object _) {});
      _networkChanged(await network.checkConnectivity());
    } catch (_) {
      // Tile failures can still offer charts if platform status is unavailable.
    }
  }

  void _resetPrompt() {
    _tileFailure = _promptHidden = false;
    _tileErrors = 0;
    _errorReset?.cancel();
    _layerGeneration++;
  }

  void _tileFailed(int generation) {
    if (!mounted || generation != _layerGeneration || _basemap == 'sectional' ||
        _tileFailure || _promptHidden || _offlineNetwork) return;
    if (++_tileErrors == 1) {
      _errorReset = Timer(const Duration(seconds: 6), () => _tileErrors = 0);
    }
    if (_tileErrors != 2) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _layerGeneration) {
        setState(() => _tileFailure = true);
        _errorReset?.cancel();
        _errorReset = Timer(const Duration(seconds: 15), () {
          if (mounted) setState(() { _tileFailure = false; _tileErrors = 0; });
        });
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  ChartPack? _chartPack;
  EastPack? _east;
  bool get _extended => _east?.installed == true;
  List<RegionChart> _regions = const [];
  final _verifying = ValueNotifier<bool>(true);
  bool get _checkingCharts => _verifying.value;

  void _refreshExtent() {
    if (!_mapReady) return;
    final b = _mapCtrl.camera.visibleBounds;
    _chartExtent = coverage(_regions, b.southWest.latitude, b.southWest.longitude,
        b.northEast.latitude, b.northEast.longitude);
  }
  Iterable<RegionChart> get _offline => _regions.where((p) => p.store.installed);
  OutlineCache? _outlines;
  AirspacePack? _airspacePack;
  bool _showAirspace = false;
  bool _airspaceViewportOutside = false;
  String _chartExtent = 'Blank areas: no chart coverage.';
  final Set<String> _airspaceClasses = {'B', 'C', 'D'};
  static const double _airspaceMinZoom = 7;
  double? _cruiseMsl; // Session preview only; no implied default or saved-plan altitude.
  AirspacePack? _reviewPack;
  List<LatLng> _reviewPoints = const [];
  List<LegAirspaceReview>? _routeReview;
  bool _reviewFailed = false;
  Timer? _reviewTimer;
  int _reviewGeneration = 0;

  final List<Waypoint> _route = [];
  Waypoint? _selected;
  int? _highlightedLegIndex;
  RouteSnapshot? _snapshot;

  double? _ktas = 100;
  double? _gph = 5.0;
  String _windDirection = '', _windSpeed = '', _windSourceNote = '';
  DateTime? _windEditedUtc; // Entry time, never a weather validity timestamp.

  @override
  void initState() {
    super.initState();
    _updates.addListener(_cycleChanged);
    unawaited(_watchMapNetwork());
    _statusTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _checkCycle();
      if (mounted) setState(() {});
    });
    _initApp();
  }

  void _cycleChanged() {
    final edition = _updates.current;
    if (!mounted || edition == null || identical(_regions, edition.regions)) return;
    setState(() {
      _chartPack = edition.chart;
      _regions = edition.regions;
      _east = _regions.firstWhere((p) => p.id == 'NC-East').store;
      _refreshExtent();
    });
  }

  void _checkCycle() {
    if (!_checkingCharts && !_initializing && !_demoMode && _chartPack != null) {
      unawaited(_updates.check(_chartPack!, _regions));
    }
  }

  Future<void> _restoreCharts() async {
    try {
      await _updates.restore();
    } catch (_) {
      _updates.status = 'Could not verify saved edition • using bundled charts';
    }
    if (!mounted) return;
    if (_updates.current != null) {
      _cycleChanged();
      setState(() { _verifying.value = false; });
      _checkCycle();
      return;
    }
    final east = await EastPack.open();
    List<RegionChart> packs;
    try {
      packs = await RegionChart.load(east);
    } catch (_) {
      packs = const [];
    }
    if (!mounted) return;
    setState(() {
      _east = east;
      _regions = packs;
      _refreshExtent();
      _verifying.value = false;
    });
    _checkCycle();
  }

  Future<void> _initApp() async {
    try {
      _chartPack = await ChartPack.load();
      unawaited(_restoreCharts());
      _airspacePack = await AirspacePack.load();
      if (_airspacePack != null) _outlines = OutlineCache(_airspacePack!);
      await _loadRegionManifest();
      await _loadPersistedState();
    } catch (_) {
      if (mounted) {
        setState(() => _routeRestoreError = 'Saved state could not be read.');
      }
    } finally {
      if (mounted) {
        setState(() => _initializing = false);
        _checkCycle();
        _fetchLiveMetars();
      }
    }
  }

  @override
  void dispose() {
    _networkWatch?.cancel();
    _errorReset?.cancel();
    _verifying.dispose();
    _updates.removeListener(_cycleChanged);
    _statusTimer?.cancel();
    _reviewTimer?.cancel();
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
        _stateById = Map<String, String>.from(decoded['stateById'] as Map? ?? const {});
        _selection = RegionSelection.restore(packs.map((p) => p.state), savedStates ?? const []);
      });
      await _reloadActivePacks();
    } catch (_) {
      if (mounted) {
        setState(() {
          _databaseLoading = false;
          _databaseLoadIssue = 'FAA manifest unavailable — alpha fallback';
        });
      }
    }
  }

  Future<List<Waypoint>> _readRegionPack(RegionPack pack) async {
    final raw = await rootBundle.loadString('assets/data/${pack.file}');
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    if (decoded['cycle'] != _nasrCycle || decoded['state'] != pack.state ||
        decoded['count'] != pack.count || pack.count <= 0) {
      throw const FormatException('Regional pack metadata mismatch');
    }
    final items = (decoded['waypoints'] as List)
        .map((e) => Waypoint.fromJson(e as Map<String, dynamic>)).toList();
    final ids = items.map((w) => w.id).toSet();
    if (items.length != pack.count || ids.length != items.length ||
        items.any((w) => w.id.trim().isEmpty || !w.pos.latitude.isFinite ||
            !w.pos.longitude.isFinite || w.pos.latitude.abs() > 90 ||
            w.pos.longitude.abs() > 180)) {
      throw const FormatException('Regional pack data mismatch');
    }
    return items;
  }

  Future<void> _reloadActivePacks({bool refreshWx = false}) async {
    if (!mounted) return;
    final generation = ++_packLoadGeneration;
    final enabled = _selection.enabled;
    setState(() => _databaseLoading = true);
    final loaded = <Waypoint>[];
    final loadedIds = <String>{};
    final failures = enabled.difference(_availablePacks.map((p) => p.state).toSet());
    for (final pack in _availablePacks) {
      if (!mounted || generation != _packLoadGeneration) return;
      if (!enabled.contains(pack.state)) continue;
      try {
        final items = await _readRegionPack(pack);
        final ids = items.map((w) => w.id).toSet();
        if (ids.any(loadedIds.contains)) {
          throw const FormatException('Duplicate regional waypoint identifier');
        }
        loaded.addAll(items);
        loadedIds.addAll(ids);
      } catch (_) {
        failures.add(pack.state);
      }
    }
    if (!mounted || generation != _packLoadGeneration) return;
    setState(() {
      _databaseLoading = false;
      _activeWaypoints = loaded.isEmpty ? List<Waypoint>.from(kWaypoints) : loaded;
      _databaseLoadIssue = loaded.isEmpty
          ? 'FAA packs unavailable — alpha fallback'
          : failures.isNotEmpty ? 'FAA packs unavailable: ${failures.join(", ")}' : null;
    });
    if (refreshWx) {
      if (_loadingWx) {
        _pendingWxRefresh = true;
      } else {
        _fetchLiveMetars();
      }
    }
  }

  void _applyRegions(RegionSelection next) {
    if (listEquals(next.saved, _selection.saved)) return;
    _selection = next;
    _regionWrites = _regionWrites.then((_) async {
      try {
        await _prefs.setStringList(_kEnabledStatesKey, next.saved);
      } catch (_) {
        if (mounted && identical(_selection, next)) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Region changes apply for this session only. Could not save settings.')));
        }
      }
    });
    unawaited(_reloadActivePacks(refreshWx: true));
  }

  /// The enabled region filter is for discovery, not route restoration.
  Future<List<Waypoint>> _restoreCatalog(List<String> routeIds) async {
    if (_availablePacks.isEmpty) return kWaypoints;
    final catalog = <Waypoint>[];
    final wanted = routeIds.toSet();
    final states = wanted.map((id) => _stateById[id]).toSet();
    for (final pack in _availablePacks) {
      if (_stateById.isNotEmpty && !states.contains(pack.state)) continue;
      try {
        catalog.addAll((await _readRegionPack(pack)).where((w) => wanted.contains(w.id)));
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
    double? loadedTas = ktas != null && ktas.isFinite && ktas > 0 ? ktas : _ktas;
    double? loadedGph = gph != null && gph.isFinite && gph > 0 ? gph : _gph;
    try {
      final raw = await _prefs.getString(_kCruiseSettingsKey);
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final tas = data['ktas'];
        final rate = data['gph'];
        loadedTas = tas is num && tas.isFinite && tas > 0 ? tas.toDouble() : null;
        loadedGph = rate is num && rate.isFinite && rate > 0 ? rate.toDouble() : null;
      }
    } catch (_) { loadedTas = null; loadedGph = null; }
    AircraftBook aircraftBook = AircraftBook.empty();
    bool aircraftLoadFailed = false;
    try {
      final raw = await _prefs.getString(_kAircraftBookKey);
      if (raw != null) {
        final parsed = AircraftBook.fromJson(jsonDecode(raw));
        if (parsed == null) { aircraftLoadFailed = true; } else { aircraftBook = parsed; }
      }
    } catch (_) { aircraftLoadFailed = true; }
    AirportVisibility visibility = AirportVisibility.defaults();
    try {
      final raw = await _prefs.getString(_kAirportVisibilityKey);
      if (raw != null) visibility = AirportVisibility.fromJson(jsonDecode(raw));
    } catch (_) { /* Malformed preferences must not affect saved routes. */ }

    List<Waypoint> restored = [];
    String? restoreError;
    if (routeIds != null && routeIds.isNotEmpty) {
      try {
        restored = restoreRoute(routeIds, await _restoreCatalog(routeIds));
      } on FormatException catch (e) {
        restoreError = e.message;
      }
    }
    if (!mounted) return;
    setState(() {
      _routeRestoreError = restoreError;
      _airportVisibility = visibility;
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
      _ktas = loadedTas;
      _gph = loadedGph;
      _aircraftBook = aircraftBook;
      _aircraftLoadFailed = aircraftLoadFailed;
    });
  }

  void _setAirportVisibility(AirportVisibility value) {
    setState(() => _airportVisibility = value);
    final raw = jsonEncode(value.toJson());
    _visibilitySaveQueue = _visibilitySaveQueue.then((_) async {
      try {
        await _prefs.setString(_kAirportVisibilityKey, raw);
        if (mounted && _visibilitySaveFailed) setState(() => _visibilitySaveFailed = false);
      } catch (_) {
        if (mounted) setState(() => _visibilitySaveFailed = true);
      }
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
        await _prefs.setString(_kCruiseSettingsKey, jsonEncode({'ktas': ktas, 'gph': gph}));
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
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        routeEditSnackBar(
          message: 'Added ${w.id} to route',
          onUndo: () {
            if (insertIndex < _route.length && _route[insertIndex].id == w.id) {
              setState(() => _route.removeAt(insertIndex));
              _persistState();
            }
          },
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
        obsTime: null, // Synthetic reports have no real observation time.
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

      if (oldWx.isDemo != newWx.isDemo) {
        diffs.add(DiffItem(
          title: '${w.id} weather source changed',
          detail: oldWx.isDemo ? 'Demo → live mode' : 'Live → demo mode',
          isWarning: true,
        ));
      } else if (oldWx.freshnessAt(snap.savedAt) == WxFreshness.current &&
          (newWx.freshness == WxFreshness.stale || newWx.freshness == WxFreshness.cached)) {
        diffs.add(DiffItem(
          title: '${w.id} weather no longer current',
          detail: _freshnessText(newWx.freshness),
          isWarning: true,
        ));
      } else if (oldWx.freshness != WxFreshness.unavailable &&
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
    if (!mounted || _loadingWx) return;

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
    // Keep bulk weather bounded even with the entire country enabled.
    // Route and selected stations above never count against the local allowance.
    final localLimit = orderedIds.length + 300;
    final nearby = _activeWaypoints.where((w) => !w.isVor && icaoPattern.hasMatch(w.weatherId.toUpperCase()));
    Iterable<Waypoint> stations = nearby;
    final limitWeather = _selection.enabled.length > 5;
    if (limitWeather) {
      final center = _mapReady ? _mapCtrl.camera.center : const LatLng(35.65, -79.4);
      final ranked = nearby.map((w) => (distNm(center, w.pos), w)).toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
      stations = ranked.map((entry) => entry.$2);
    }
    for (final w in stations) {
      if (limitWeather && orderedIds.length >= localLimit) break;
      final id = w.weatherId.toUpperCase();
      if (icaoPattern.hasMatch(id)) orderedIds.add(id);
    }

    if (orderedIds.isEmpty) return;

    setState(() {
      _loadingWx = true;
      _lastWxError = null;
    });

    try {
      final result = await refreshMetars(
        stationIds: orderedIds,
        previous: _liveWx,
        request: (url) => http.get(url, headers: {'User-Agent': 'FreeAirway/0.5-alpha'}),
      );
      if (mounted) {
        setState(() {
          _liveWx = result.reports;
          _lastWxError = result.failedBatches == 0 ? null
              : '${result.failedBatches}/${result.totalBatches} batches failed';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loadingWx = false);
        if (_pendingWxRefresh) {
          _pendingWxRefresh = false;
          _fetchLiveMetars();
        }
      }
    }
  }

  Color _catColor(Waypoint w, StationWeather wx) {
    if (w.isVor) return const Color(0xFF00E5FF);
    if (wx.freshness == WxFreshness.unavailable) return Colors.grey;
    if (wx.freshness == WxFreshness.demo) return Colors.cyanAccent;
    if (wx.freshness == WxFreshness.stale || wx.freshness == WxFreshness.cached) {
      return Colors.amberAccent;
    }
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
      case WxFreshness.cached:
        return 'CACHED';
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
      case WxFreshness.cached:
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
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      routeEditSnackBar(
        message: 'Removed ${removed.id}',
        onUndo: () {
          setState(() {
            final target = index <= _route.length ? index : _route.length;
            _route.insert(target, removed);
          });
          _persistState();
        },
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _handleSearch(String raw) async {
    final generation = ++_searchGeneration;
    final q = raw.trim().toLowerCase();
    if (q.isEmpty) return;

    final exact = _activeWaypoints.where((w) => w.id.toLowerCase() == q).toList();
    final state = _stateById[q.toUpperCase()];
    if (exact.isEmpty && state != null) {
      // Load just the matching pack without enabling its markers or weather.
      try {
        final pack = _availablePacks.singleWhere((p) => p.state == state);
        final points = await _readRegionPack(pack);
        exact.add(points.singleWhere((w) => w.id == q.toUpperCase()));
      } catch (_) {
        if (mounted && generation == _searchGeneration && _searchCtrl.text == raw) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Could not verify $state waypoint data. Route unchanged.')));
        }
        return;
      }
      if (!mounted || generation != _searchGeneration || _searchCtrl.text != raw) return;
    }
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
    final generation = _layerGeneration;
    _refreshRouteAirspace();
    double totalNm = 0;
    for (int i = 0; i < _route.length - 1; i++) {
      totalNm += distNm(_route[i].pos, _route[i + 1].pos);
    }
    final estimate = _route.length >= 2 && _routeRestoreError == null
        ? estimateStillAir(totalNm, _ktas, _gph) : null;
    final totalHours = estimate?.hours;
    final totalFuel = estimate?.cruiseFuelGal;
    final diffs = _computeDiffs(totalNm, totalFuel);

    final routeIds = _route.map((w) => w.id).toSet();
    // Search and route restoration retain the unfiltered catalog.
    final protectedWaypoints = <String, Waypoint>{
      for (final w in _route) w.id: w,
      if (_selected != null) _selected!.id: _selected!,
    };
    final markerKey = (_activeWaypoints, _airportVisibility, _routeOnly,
        _selected, _route.map((w) => w.id).join(','));
    if (_markerKey != markerKey) {
      _markerKey = markerKey;
      _eligibleWaypoints = [
        for (final w in _activeWaypoints)
          if (!protectedWaypoints.containsKey(w.id) &&
              _airportVisibility.shows(type: w.airportType, isVor: w.isVor,
                protected: false, routeOnly: _routeOnly)) w,
        ...protectedWaypoints.values,
      ];
      _markerIndex = MarkerIndex(_eligibleWaypoints.map((w) {
        // Favor larger paved fields at overview scales. Length is only
        // a display ranking, never a runway suitability assessment.
        final paved = w.airportType == AirportType.publicPaved;
        final feet = paved ? int.tryParse((w.runway ?? '').split(' ').first.replaceAll(',', '')) : null;
        return LabelCandidate(w.id, w.pos.latitude, w.pos.longitude,
          protected: protectedWaypoints.containsKey(w.id),
          priority: w.isVor ? 2 : !paved ? 0 : (feet ?? 0) >= 8000 ? 3 : 1);
      }));
      _densityBand = null;
    }
    final band = _airportVisibility.smartLabels ? (_zoom * 2).floor() : -1;
    if (_densityBand != band) {
      final layout = _markerIndex.layout(band / 2, smart: _airportVisibility.smartLabels);
      _orderedWaypoints = _eligibleWaypoints.where((w) => layout.symbols.contains(w.id)).toList();
      _labelIds = layout.labels;
      _densityBand = band;
    }
    final orderedWaypoints = _orderedWaypoints;
    final labelIds = _labelIds;

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              backgroundColor: _basemap == 'sectional'
                  ? const Color(0xFF27333C) : const Color(0xFFE0E0E0),
              initialCenter: const LatLng(35.65, -79.4),
              initialZoom: 7.4,
              onMapReady: () { if (mounted) setState(() { _mapReady = true; _refreshExtent(); }); },
              onTap: (_, point) {
                if (_showAirspace && !_tapToAdd && _zoom >= _airspaceMinZoom) {
                  _showAirspaceDetails(point);
                }
              },
              onPositionChanged: (pos, _) {
                final bounds = pos.visibleBounds;
                final promptActive = _offlineNetwork || _tileFailure || _basemap == 'sectional';
                final centerPack = !promptActive ? null : _containsPoint(ChartPack.bounds, pos.center)
                    ? 'core' : _packHere(pos.center)?.id;
                final extent = coverage(_regions, bounds.southWest.latitude,
                    bounds.southWest.longitude, bounds.northEast.latitude, bounds.northEast.longitude);
                final pack = _airspacePack;
                final outside = pack != null &&
                    (!pack.covers(bounds.southWest) || !pack.covers(bounds.northEast));
                if (mounted && ((pos.zoom - _zoom).abs() >= 0.25 ||
                    (pos.zoom * 2).floor() != (_zoom * 2).floor() ||
                    centerPack != _centerPack || extent != _chartExtent || outside != _airspaceViewportOutside ||
                    (pos.zoom >= _airspaceMinZoom) != (_zoom >= _airspaceMinZoom))) {
                  setState(() {
                    _centerPack = centerPack;
                    _zoom = pos.zoom;
                    _chartExtent = extent;
                    _airspaceViewportOutside = outside;
                  });
                }
              },
            ),
            children: [
              if (_basemap == 'sectional' && _chartPack != null)
                TileLayer(
                  key: ValueKey('sectional-$_extended-${_chartPack!.effective}'),
                  urlTemplate: 'assets/charts/tiles/{z}/{x}/{y}.png',
                  tileProvider: ChartTileProvider(_chartPack!,
                    folder: _extended ? _east!.live.path : null,
                    extra: _extended ? _east!.index : null),
                  keepBuffer: 1,
                  minNativeZoom: 7,
                  maxNativeZoom: 12,
                )
              else
                NetworkBasemap(
                  key: ValueKey(_basemap),
                  url: _tileUrl,
                  satellite: _basemap == 'sat',
                  onFailure: () => _tileFailed(generation),
                ),
              if (_basemap == 'sectional' && _chartPack != null)
                for (final p in _offline.where((p) => p.id != 'NC-East'))
                  TileLayer(
                    key: ValueKey('region-${p.id}-${p.tag}'),
                    tileBounds: LatLngBounds(LatLng(p.bounds[1], p.bounds[0]), LatLng(p.bounds[3], p.bounds[2])),
                    urlTemplate: 'offline/${p.id}/{z}/{x}/{y}.png',
                    tileProvider: ChartTileProvider(_chartPack!, folder: p.store.live.path,
                      extra: p.store.index, overlay: true),
                    keepBuffer: 1,
                    minNativeZoom: 7, maxNativeZoom: 12,
                  ),
              if (_showAirspace && _airspacePack != null && _zoom >= _airspaceMinZoom)
                Builder(builder: (context) => _outlines!.layer(context, _airspaceClasses)),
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
              if (_showAirspace && _zoom >= _airspaceMinZoom && _routeReview != null) ...[
                PolylineLayer(polylines: [
                  for (final item in _reviewSpans())
                    if (item.first != item.last)
                      Polyline(points: item, strokeWidth: 5, color: Colors.amberAccent),
                ]),
                CircleLayer(circles: [
                  for (final item in _reviewSpans())
                    if (item.first == item.last)
                      CircleMarker(point: item.first, radius: 5, color: Colors.amberAccent),
                ]),
              ],
              bufferedMarkers<Waypoint>(orderedWaypoints, (w) => w.pos, (w) {
                  final inRoute = routeIds.contains(w.id);
                  final wx = _weatherFor(w);
                  final c = _catColor(w, wx);
                  final isStale = !w.isVor &&
                      (wx.freshness == WxFreshness.stale || wx.freshness == WxFreshness.cached);
                  final displayLabel = labelIds.contains(w.id);
                  return Marker(
                    point: w.pos,
                    width: displayLabel ? 68 : 28,
                    height: displayLabel ? 52 : 28,
                    alignment: Alignment.center,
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
                        label: isStale ? '${w.id} ${w.name} ${_freshnessText(wx.freshness).toLowerCase()} weather' : '${w.id} ${w.name}',
                        button: true,
                        child: AnchoredWaypointMarker(
                          label: displayLabel
                              ? Container(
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
                              ) : null,
                          symbol: Container(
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
                        ),
                      ),
                    ),
                  );
              }),
            ],
          ),

          // Search and map controls share a layout so they cannot overlap.
          MapHeaderLayout(
            warning: _showWarning
                ? Container(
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
                  ) : null,
            search: Container(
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
                decoration: InputDecoration(
                  hintText: _stateById.isEmpty ? 'Search airport or navaid' : 'US ID or regional name',
                  hintStyle: const TextStyle(fontSize: 14, color: Colors.white54),
                  prefixIcon: const Icon(Icons.search, size: 22, color: Color(0xFF00E5FF)),
                  border: InputBorder.none,
                  isDense: true,
                ),
                onSubmitted: _handleSearch,
              ),
            ),
            tapHint: _tapToAdd
                ? Container(
                    margin: const EdgeInsets.fromLTRB(10, 0, 8, 0),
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
                  ) : null,
            controls: Column(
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
                  tooltip: 'Layers, Airport Filters, Regions & Weather Mode',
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
                _chartPrompt(),
                _mapNotices(),
                if (_visibilitySaveFailed)
                  TextButton(onPressed: () => _setAirportVisibility(_airportVisibility),
                    child: const Text('Airport filter save failed — retry', style: TextStyle(color: Colors.amberAccent))),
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

  String get _databaseStatus {
    if (_databaseLoading) return 'FAA database loading';
    if (_databaseLoadIssue != null) return _databaseLoadIssue!;
    return databaseCurrencyLabel(databaseCurrency(_nasrCycle, DateTime.now()));
  }

  Widget _mapNotices() {
    final now = DateTime.now().toUtc();
    final inWindow = !_databaseLoading && _databaseLoadIssue == null &&
        databaseCurrency(_nasrCycle, now) == DatabaseCurrency.withinCycle;
    final chart = _chartPack;
    final air = _airspacePack;
    final summary = [
      if (!inWindow) _databaseStatus,
      if (_basemap == 'sectional' && chart != null) ...[
        if (chart.currency(now) != 'WITHIN PUBLISHED DATES') 'Chart: ${chart.currency(now)}',
        _checkingCharts ? 'Verifying offline charts… • Ground test' :
        _chartExtent.startsWith('Inside') ? 'FAA excerpts • Ground test' : _chartExtent,
      ] else if (_basemap == 'sectional') 'Chart unavailable'
      else if (_basemap == 'sat') '© Esri World Imagery'
      else '© OpenStreetMap contributors',
      if (_showAirspace && air == null) 'Airspace unavailable',
      if (_showAirspace && air != null) ...[
        if (now.isBefore(air.effective) || !now.isBefore(air.expires)) air.notice(now).split('\n').first,
        if (_airspaceViewportOutside) 'Incomplete airspace coverage',
        _zoom < _airspaceMinZoom ? 'Zoom in for B/C/D only' : 'B/C/D only • Amber: possible overlap',
      ],
    ].join('\n');
    return MapInfoPanel(
      summary: summary,
      verifying: _checkingCharts && _basemap == 'sectional' && chart != null,
      onCharts: _basemap == 'sectional' && !_checkingCharts && chart != null &&
          !_chartExtent.startsWith('Inside') ? _manageCharts : null,
      details: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text('$_databaseStatus${_nasrCycle == null ? '' : ' • $_nasrCycle'}',
            style: TextStyle(fontSize: 10, color: inWindow ? Colors.white70 : Colors.amberAccent)),
          Text(_basemap == 'sectional' && _chartPack != null
              ? _chartPack!.notice(now, extent: _checkingCharts ? 'Verifying offline charts…' : _chartExtent)
              : _basemap == 'sat' ? '© Esri World Imagery' : '© OpenStreetMap contributors',
            style: TextStyle(fontSize: 9.5, color: _basemap == 'sectional' ? Colors.amberAccent : Colors.white70)),
          if (_showAirspace && _airspacePack == null)
            const Text('Airspace unavailable — no coverage', style: TextStyle(fontSize: 10, color: Colors.amberAccent)),
          if (_showAirspace && _airspacePack != null)
            Text(
              '${_airspacePack!.notice(now)}\n'
              '${_zoom < _airspaceMinZoom ? "Zoom in to display boundaries" : "B/C/D only • Tap inside outlines"}\n'
              '${_airspaceViewportOutside ? "VIEW EXTENDS BEYOND COVERAGE — incomplete" : "Outside outlined regional coverage: incomplete"}\n'
              'Class E, special-use & SFRA/FRZ not shown\n'
              'Amber route: possible or unresolved preview overlap',
              style: const TextStyle(fontSize: 9.5, color: Colors.amberAccent)),
        ],
      ),
    );
  }

  Widget _catPill(Waypoint w) {
    final wx = _weatherFor(w);
    final c = _catColor(w, wx);
    final label = w.isVor ? 'VOR'
        : wx.freshness == WxFreshness.current ? (wx.fltCat ?? 'N/A')
        : wx.freshness == WxFreshness.unavailable ? 'N/A'
        : _freshnessText(wx.freshness);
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
                  Expanded(child: RouteSummaryMetrics(
                    distance: _routeRestoreError != null || _route.length < 2 ? '—' : '${totalNm.toStringAsFixed(1)} NM',
                    ete: totalHours != null ? formatEte(totalHours) : '—',
                    fuel: totalFuel != null ? '${totalFuel.toStringAsFixed(1)} gal' : '—',
                  )),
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
                'WX refresh: $_lastWxError; failed stations may show cached observations.',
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
                _tabButton('FUEL', _SheetTab.fuel),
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
                        : _activeTab == _SheetTab.fuel
                            ? _buildFuelTab(totalNm)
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

  void _openFlightWeather(List<Waypoint> waypoints) {
    final stations = [
      for (final w in waypoints)
        WeatherWaypoint(w.id, w.isVor ? null : w.weatherId.toUpperCase(), lat: w.pos.latitude, lon: w.pos.longitude),
    ];
    final initial = <String, StationWeather>{
      for (final w in waypoints.where((w) => !w.isVor))
        w.weatherId.toUpperCase(): _weatherFor(w),
    };
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FlightWeatherPage(
        waypoints: stations, demo: _demoMode, initial: initial),
    ));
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
        OutlinedButton.icon(
          onPressed: () => _openFlightWeather(List.of(_route)),
          icon: const Icon(Icons.cloud_outlined),
          label: const Text('Route weather'),
        ),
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

  void _refreshRouteAirspace() {
    final pack = _airspacePack;
    final points = _routeRestoreError == null
        ? _route.map((w) => w.pos).toList() : <LatLng>[];
    if (identical(pack, _reviewPack) && listEquals(points, _reviewPoints)) return;
    _reviewPack = pack;
    _reviewPoints = points;
    _routeReview = null; // Never show results for an earlier route.
    _reviewFailed = false;
    _reviewTimer?.cancel();
    final generation = ++_reviewGeneration;
    if (pack == null || points.length < 2) return;
    _reviewTimer = Timer(const Duration(milliseconds: 180), () async {
      try {
        final result = await compute(reviewRouteAirspace, RouteAirspaceRequest(pack, points));
        if (mounted && generation == _reviewGeneration) {
          setState(() => _routeReview = result);
        }
      } catch (_) {
        if (mounted && generation == _reviewGeneration) {
          setState(() => _reviewFailed = true);
        }
      }
    });
  }

  Iterable<List<LatLng>> _reviewSpans() sync* {
    for (final leg in _routeReview ?? const <LegAirspaceReview>[]) {
      for (final encounter in leg.encounters) {
        final assessment = encounter.assess(_cruiseMsl);
        if (assessment == AltitudeAssessment.possibleOverlap ||
            assessment == AltitudeAssessment.unresolved) {
          yield* encounter.spans;
        }
      }
    }
  }

  String _assessmentLabel(AirspaceEncounter encounter) =>
      switch (encounter.assess(_cruiseMsl)) {
        AltitudeAssessment.possibleOverlap => 'Cruise at/within reported MSL limits',
        AltitudeAssessment.outsideReportedMsl => 'Cruise outside reported MSL limits only',
        AltitudeAssessment.unresolved => 'Altitude overlap unresolved — verify limits',
        AltitudeAssessment.exclusion => 'FAA exclusion record — verify separately',
      };

  Widget _reviewForLeg(int index) {
    final reviews = _routeReview;
    if (reviews == null || index >= reviews.length) return const SizedBox.shrink();
    final review = reviews[index];
    final coverage = switch (review.coverage) {
      RouteCoverage.withinRegion => 'Within regional selection envelope',
      RouteCoverage.partial => 'Partial regional coverage — only covered portion reviewed',
      RouteCoverage.outside => 'Outside regional coverage — not reviewed',
      RouteCoverage.unsupported => 'Route geometry unsupported — not reviewed',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 6),
      Text(coverage, style: const TextStyle(fontSize: 10.5, color: Colors.white60)),
      if (review.encounters.isEmpty &&
          (review.coverage == RouteCoverage.withinRegion || review.coverage == RouteCoverage.partial))
        const Text('No B/C/D record intersections in reviewed segment. Not a clearance.',
            style: TextStyle(fontSize: 10.5, color: Colors.white60)),
      for (final encounter in review.encounters) ...[
        const SizedBox(height: 5),
        Text('Class ${encounter.airspaceClass} • ${encounter.name}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
        Text(_assessmentLabel(encounter), style: const TextStyle(fontSize: 11, color: Colors.amberAccent)),
        Text('${encounter.lower} → ${encounter.upper} • Hours: ${encounter.hours}',
            style: const TextStyle(fontSize: 10.5, color: Colors.white70)),
        if (encounter.remarks.isNotEmpty)
          Text(encounter.remarks, style: const TextStyle(fontSize: 10.5, color: Colors.white60)),
      ],
    ]);
  }

  Widget _buildWindInputs(ManualWind? wind, WindRouteTotals totals) {
    final edited = _windEditedUtc;
    final empty = _windDirection.trim().isEmpty && _windSpeed.trim().isEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('MANUAL CRUISE WIND • GROUND TEST',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white70)),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: TextFormField(
          key: const ValueKey('wind-direction'),
          initialValue: _windDirection,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Wind FROM (°T)', isDense: true,
              border: OutlineInputBorder()),
          onChanged: (value) => setState(() {
            _windDirection = value;
            _windEditedUtc = DateTime.now().toUtc();
          }),
        )),
        const SizedBox(width: 10),
        Expanded(child: TextFormField(
          key: const ValueKey('wind-speed'),
          initialValue: _windSpeed,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Wind speed (kt)', isDense: true,
              border: OutlineInputBorder()),
          onChanged: (value) => setState(() {
            _windSpeed = value;
            _windEditedUtc = DateTime.now().toUtc();
          }),
        )),
      ]),
      const SizedBox(height: 5),
      Text(empty ? 'Not entered — wind estimates unavailable.'
          : wind == null ? 'Enter direction 0–360° true and nonnegative speed; explicit 0 kt permits blank direction.'
          : 'Manual wind applied to every leg. Session only.',
          style: TextStyle(fontSize: 10.5, color: wind == null ? Colors.amberAccent : Colors.white70)),
      const SizedBox(height: 6),
      TextFormField(
        key: const ValueKey('wind-source-note'),
        initialValue: _windSourceNote,
        decoration: const InputDecoration(labelText: 'Wind source / valid time (optional)',
            isDense: true, border: OutlineInputBorder()),
        onChanged: (value) => setState(() => _windSourceNote = value),
      ),
      const SizedBox(height: 4),
      Text('Source: manual, unverified • Weather currency unknown'
          '${edited == null ? "" : "\nValues last edited: ${edited.toIso8601String().substring(0,16).replaceFirst("T"," ")} UTC"}',
          style: const TextStyle(fontSize: 10.5, color: Colors.amberAccent)),
      const Text('No automatic winds aloft or surface METAR substitution. Constant wind and initial true course per leg; no magnetic correction, gust, climb, descent, taxi or reserve.',
          style: TextStyle(fontSize: 10.5, color: Colors.white60)),
      if (wind != null && _route.length >= 2) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 14, runSpacing: 5, children: [
          _stat('ROUTE ETE WIND', totals.hours == null ? '—' : formatEte(totals.hours!)),
          _stat('ROUTE FUEL WIND', totals.cruiseFuelGal == null ? '—' : '${totals.cruiseFuelGal!.toStringAsFixed(1)} gal'),
        ]),
        if (totals.hours == null || totals.cruiseFuelGal == null)
          const Text('A complete route total requires a valid estimate on every leg. No partial total or still-air substitution.',
              style: TextStyle(fontSize: 10.5, color: Colors.amberAccent)),
      ],
    ]);
  }

  Widget _buildWindLeg(WindLegEstimate leg) {
    final triangle = leg.triangle;
    if (triangle == null) {
      return const Text('Wind estimate unavailable: invalid course/TAS or no supported forward solution.',
          style: TextStyle(fontSize: 10.5, color: Colors.amberAccent));
    }
    final wca = triangle.correctionDegrees;
    final correction = wca.abs() < 0.05 ? '0.0°'
        : '${wca.abs().toStringAsFixed(1)}° ${wca < 0 ? "L" : "R"}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 6),
      const Text('MANUAL WIND ESTIMATE', style: TextStyle(fontSize: 10.5, color: Colors.cyanAccent)),
      Wrap(spacing: 14, runSpacing: 5, children: [
        _stat('WCA', correction),
        _stat('TRUE HDG', '${(triangle.trueHeading.round()%360).toString().padLeft(3,"0")}°T'),
        _stat('GS EST.', '${triangle.groundSpeedKt.toStringAsFixed(1)} kt'),
        _stat('ETE WIND', leg.hours == null ? '—' : formatEte(leg.hours!)),
        _stat('FUEL WIND', leg.cruiseFuelGal == null ? '—' : '${leg.cruiseFuelGal!.toStringAsFixed(1)} gal'),
      ]),
    ]);
  }

  void _saveAircraftBook() {
    if (_aircraftLoadFailed) return;
    final raw = jsonEncode(_aircraftBook.toJson());
    _aircraftSaveQueue = _aircraftSaveQueue.then((_) async {
      try {
        await _prefs.setString(_kAircraftBookKey, raw);
        if (mounted && _aircraftSaveFailed) setState(() => _aircraftSaveFailed = false);
      } catch (_) {
        if (mounted) setState(() => _aircraftSaveFailed = true);
      }
    });
  }

  void _applyAircraftBook(AircraftBook book) {
    if (_aircraftLoadFailed) return;
    final aircraft = book.active;
    setState(() {
      _aircraftBook = book;
      _departureFuel = '';
      _departureRevision++;
      if (aircraft != null) {
        _ktas = aircraft.ktas;
        _gph = aircraft.gph;
      }
    });
    _saveAircraftBook();
    if (aircraft != null) _persistState();
  }

  Future<void> _editAircraft(AircraftProfile? previous) async {
    if (_aircraftLoadFailed) return;
    var serial = DateTime.now().microsecondsSinceEpoch;
    while (_aircraftBook.profiles.any((p) => p.id == 'aircraft-$serial')) { serial++; }
    final profile = await showDialog<AircraftProfile>(
      context: context,
      builder: (_) => AircraftProfileDialog(previous: previous, newId: 'aircraft-$serial',
        existingNames: _aircraftBook.profiles.where((p) => p.id != previous?.id).map((p) => p.name).toList()),
    );
    if (!mounted || profile == null) return;
    _applyAircraftBook(_aircraftBook.save(profile));
  }

  Future<void> _deleteAircraft(AircraftProfile profile) async {
    final accepted = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Delete aircraft profile?'),
      content: Text('Remove ${profile.name}? Current route cruise inputs will be retained.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
      ],
    ));
    if (!mounted || accepted != true) return;
    _applyAircraftBook(_aircraftBook.delete(profile.id));
  }

  Widget _buildFuelTab(double totalNm) {
    final aircraft = _aircraftBook.active;
    final routeValid = _route.length >= 2 && _routeRestoreError == null && totalNm > 0;
    final still = routeValid ? estimateStillAir(totalNm, _ktas, _gph) : null;
    final wind = ManualWind.parse(_windDirection, _windSpeed);
    final windTotal = routeValid && _fuelUsesWind && wind != null ? sumWindLegs([
      for (var i=1; i<_route.length; i++)
        estimateWindLeg(_route[i-1].pos, _route[i].pos, _ktas, _gph, wind),
    ]) : null;
    final departure = parseFuelNumber(_departureFuel);
    final departureInvalid = _departureFuel.trim().isNotEmpty &&
      (departure == null || (aircraft != null && departure > aircraft.usableGal));
    final plan = estimateFuelPlan(profile: aircraft,
      cruiseFuelGal: _fuelUsesWind ? windTotal?.cruiseFuelGal : still?.cruiseFuelGal,
      cruiseGph: _gph, departureGal: departureInvalid ? null : departure);
    final overridden = aircraft != null && (_ktas != aircraft.ktas || _gph != aircraft.gph);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('AIRCRAFT & FUEL • GROUND TEST', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
      const SizedBox(height: 5),
      if (_aircraftLoadFailed)
        const Text('Saved aircraft profiles could not be read. Editing is disabled to protect stored data.',
          style: TextStyle(color: Colors.amberAccent))
      else ...[
        DropdownButton<String>(
          isExpanded: true,
          value: aircraft?.id,
          hint: const Text('Select saved aircraft'),
          items: [for (final p in _aircraftBook.profiles)
            DropdownMenuItem(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis))],
          onChanged: _aircraftBook.profiles.isEmpty ? null : (id) {
            if (id != _aircraftBook.activeId) _applyAircraftBook(_aircraftBook.select(id));
          },
        ),
        Wrap(spacing: 6, runSpacing: 4, children: [
          OutlinedButton.icon(onPressed: () => _editAircraft(null), icon: const Icon(Icons.add, size: 16),
            label: const Text('New aircraft')),
          if (aircraft != null) ...[
            OutlinedButton(onPressed: () => _editAircraft(aircraft), child: const Text('Edit')),
            OutlinedButton(onPressed: () => _deleteAircraft(aircraft), child: const Text('Delete')),
            OutlinedButton(onPressed: () => _applyAircraftBook(_aircraftBook.select(null)),
              child: const Text('Use custom cruise')),
            if (overridden) OutlinedButton(onPressed: () => _applyAircraftBook(_aircraftBook),
              child: const Text('Apply cruise defaults')),
          ],
        ]),
        if (_aircraftSaveFailed)
          TextButton(onPressed: _saveAircraftBook, child: const Text('Profile save failed — retry',
            style: TextStyle(color: Colors.amberAccent))),
      ],
      if (aircraft == null)
        const Text('Create or select a user-entered profile to calculate a fuel estimate. Existing navlog inputs are unchanged until you use a profile.',
          style: TextStyle(fontSize: 11, color: Colors.white70))
      else ...[
        const SizedBox(height: 4),
        Text('User-entered, unverified • ${aircraft.source.isEmpty ? "Source not recorded" : aircraft.source}',
          style: const TextStyle(fontSize: 11, color: Colors.amberAccent)),
        Text('Route cruise: ${_ktas?.toString() ?? "—"} KTAS / ${_gph?.toString() ?? "—"} US gal/hr'
          '${overridden ? " • Navlog override" : " • Profile defaults"}',
          style: const TextStyle(fontSize: 12)),
        Text('Usable capacity: ${aircraft.usableGal} US gal • Reserve target: ${aircraft.reserveMinutes} min',
          style: const TextStyle(fontSize: 11, color: Colors.white70)),
        const Divider(),
        const Text('CRUISE BASIS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
        DropdownButton<bool>(
          isExpanded: true, value: _fuelUsesWind,
          items: const [
            DropdownMenuItem(value: false, child: Text('Still air — wind excluded')),
            DropdownMenuItem(value: true, child: Text('Manual wind — unverified')),
          ],
          onChanged: (value) { if (value != null) setState(() => _fuelUsesWind = value); },
        ),
        if (_fuelUsesWind)
          Text(wind == null ? 'Enter valid manual wind in NAVLOG. No still-air fallback.'
            : 'Manual FROM ${wind.fromTrue.toStringAsFixed(0)}°T at ${wind.speedKt} kt • Currency unverified',
            style: const TextStyle(fontSize: 11, color: Colors.amberAccent)),
        TextFormField(
          key: ValueKey('departure-fuel-$_departureRevision'), initialValue: _departureFuel,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Usable fuel before taxi (US gal)',
            helperText: 'Session only • never assumed full',
            errorText: departureInvalid ? 'Enter 0 to profile usable capacity' : null,
            border: const OutlineInputBorder(), isDense: true),
          onChanged: (value) => setState(() => _departureFuel = value),
        ),
        const SizedBox(height: 8),
        if (plan != null)
          FuelPlanSummary(plan: plan, reserveMinutes: aircraft.reserveMinutes)
        else
          const Text('Complete route and valid cruise estimate required. No partial or alternate-basis fuel total.',
            style: TextStyle(color: Colors.amberAccent, fontSize: 12)),
        if (departure == null || departureInvalid)
          const Text('Enter measured/planned usable fuel to compare with the estimate. No fuel remaining or margin is assumed.',
            style: TextStyle(fontSize: 11, color: Colors.white70)),
        const Divider(),
        const Text('One departure, one arrival; intermediate waypoints are not fuel stops. Full-route cruise plus explicit allowances; no modeled climb/descent, alternate, weight & balance, weather or regulatory compliance determination. Verify actual AFM/POH, measured fuel, official weather and requirements.',
          style: TextStyle(fontSize: 11, color: Colors.amberAccent)),
      ],
    ]);
  }

  Widget _buildNavLogTab() {
    final valid = validPerformance(_ktas, _gph);
    final wind = ManualWind.parse(_windDirection, _windSpeed);
    final windLegs = [
      for (var i=1; i<_route.length; i++)
        estimateWindLeg(_route[i-1].pos, _route[i].pos, _ktas, _gph, wind),
    ];
    final windTotals = sumWindLegs(windLegs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        if (_aircraftBook.active != null)
          Text('Aircraft: ${_aircraftBook.active!.name} • Cruise inputs editable for this route',
            style: const TextStyle(fontSize: 11, color: Colors.white70)),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                initialValue: _ktas?.toString() ?? '',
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
                initialValue: _gph?.toString() ?? '',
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
              ? 'Initial true course (°T), spherical distance. Still-air estimates and saved comparisons exclude wind, magnetic correction, taxi, climb and reserves. Tap a leg to highlight.'
              : 'Enter valid finite numbers > 0 for KTAS and GPH to calculate ETE/fuel.',
          style: TextStyle(
            fontSize: 10.5,
            color: valid ? Colors.white60 : Colors.amberAccent,
          ),
        ),
        const SizedBox(height: 8),
        _buildWindInputs(wind, windTotals),
        const Divider(height: 16),
        const Text('ROUTE AIRSPACE REVIEW • GROUND TEST',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white70)),
        const SizedBox(height: 6),
        TextFormField(
          initialValue: _cruiseMsl?.toString() ?? '',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Planned cruise altitude (ft MSL)',
            helperText: 'Optional • session only',
            isDense: true,
            border: OutlineInputBorder(),
          ),
          onChanged: (value) {
            final altitude = double.tryParse(value);
            setState(() => _cruiseMsl = altitude != null && altitude.isFinite && altitude >= 0
                ? altitude : null);
          },
        ),
        const SizedBox(height: 4),
        Text(_airspacePack?.notice(DateTime.now().toUtc()) ?? 'Airspace data unavailable in this build.',
            style: const TextStyle(fontSize: 10.5, color: Colors.amberAccent)),
        const Text('All regional B/C/D records, independent of class filters. Displayed straight map legs only; not geodesic, terrain, climb/descent, active status or clearance. Class E, special-use airspace and SFRA/FRZ excluded. Verify current FAA sources and NOTAMs. Enable airspace overlay to see amber portions.',
            style: TextStyle(fontSize: 10.5, color: Colors.white60)),
        if (_route.length >= 2 && _airspacePack != null && _routeReview == null)
          Text(_reviewFailed ? 'Airspace calculation unavailable.' : 'Reviewing route…',
              style: const TextStyle(color: Colors.amberAccent, fontSize: 11)),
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
              final estimate = estimateStillAir(d, _ktas, _gph);
              final h = estimate?.hours;
              final f = estimate?.cruiseFuelGal;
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(a.id, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          _catPill(a),
                          const Icon(Icons.arrow_forward, size: 12, color: Color(0xFFFF2EE6)),
                          Text(b.id, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          _catPill(b),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 14,
                        runSpacing: 5,
                        children: [
                          _stat('INIT COURSE', tc == null ? '—' : '${tc.toString().padLeft(3, '0')}°T'),
                          _stat('DIST', '${d.toStringAsFixed(1)} NM'),
                          _stat('ETE STILL', h == null ? '—' : formatEte(h)),
                          _stat('FUEL STILL', f == null ? '—' : '${f.toStringAsFixed(1)} gal'),
                        ],
                      ),
                      if (valid && estimate == null)
                        const Text('Estimate unavailable: check performance inputs.',
                            style: TextStyle(color: Colors.amberAccent, fontSize: 10.5)),
                      if (wind != null) _buildWindLeg(windLegs[i]),
                      _reviewForLeg(i),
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
          Text('Marker category: ${w.airportType.label} • Not runway suitability or access permission',
            style: const TextStyle(fontSize: 11, color: Colors.white70)),
          OutlinedButton.icon(
            onPressed: () => _openFlightWeather([w]),
            icon: const Icon(Icons.cloud_outlined),
            label: const Text('METAR / TAF / Winds aloft'),
          ),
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

  void _showAirspaceDetails(LatLng point) {
    final pack = _airspacePack;
    if (pack == null || !pack.covers(point)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Outside available regional airspace coverage. Verify official FAA data.')));
      return; // No detail claims outside the regional preview.
    }
    final matches = pack.at(point, _airspaceClasses).toList();
    if (matches.isEmpty) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101820),
      builder: (_) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.65),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Expanded(child: Text('Airspace at selected point', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ]),
                Text(pack.notice(DateTime.now().toUtc()), style: const TextStyle(color: Colors.amberAccent)),
                const Text('Selected B/C/D records only. Boundaries, hours and NOTAMs must be checked against official FAA sources. No clearance or airspace status is inferred.'),
                for (final feature in matches) ...[
                  const Divider(),
                  Text('Class ${feature.airspaceClass} • ${feature.name}',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: airspaceColor(feature.airspaceClass))),
                  if (feature.exclusion) const Text('FAA exclusion record — not an included airspace volume', style: TextStyle(color: Colors.amberAccent)),
                  Text('Lower: ${feature.lower}'),
                  Text('Upper: ${feature.upper}'),
                  Text('Hours: ${feature.hours}'),
                  if (feature.remarks.isNotEmpty) Text(feature.remarks),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _manageCharts() async {
    final view = _mapCtrl.camera.visibleBounds;
    final show = await Navigator.of(context).push<RegionChart>(MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        listenable: _updates,
        builder: (_, child) => ChartManager(_chartPack!, _regions, _updates, _demoMode,
          view: view),
      ),
    ));
    if (!mounted) return;
    final b = _mapCtrl.camera.visibleBounds;
    setState(() {
      _chartExtent = coverage(_regions, b.southWest.latitude, b.southWest.longitude,
          b.northEast.latitude, b.northEast.longitude);
      if (show != null) { _resetPrompt(); _basemap = 'sectional'; }
    });
    if (show != null) {
      final box = show.bounds;
      _mapCtrl.move(LatLng((box[1]+box[3])/2, (box[0]+box[2])/2), 9.0);
    }
  }

  Widget _chartPrompt() {
    if (_basemap == 'sectional' || _promptHidden || _checkingCharts || _chartPack == null ||
        !(_offlineNetwork || _tileFailure)) {
      return const SizedBox.shrink();
    }
    if (!_mapReady) return const SizedBox.shrink();
    final point = _mapCtrl.camera.center;
    final here = _packHere(point);
    final local = _containsPoint(ChartPack.bounds, point) || here?.store.installed == true;
    final offer = local;
    final reason = _offlineNetwork ? 'Offline' : 'Tile errors';
    final gap = here != null ? 'Available: ${here.name}' : 'No local chart here';
    return ChartPrompt(
      message: offer ? '$reason • Chart stored here' : '$reason • $gap',
      label: offer ? 'Use sectional' : 'Charts',
      onAction: offer ? () => _selectSectional(closeSheet: false) : _manageCharts,
      onClose: () => setState(() => _promptHidden = true),
    );
  }

  void _selectSectional({bool closeSheet = true}) {
    final b = _mapCtrl.camera.visibleBounds;
    final extent = coverage(_regions, b.southWest.latitude, b.southWest.longitude,
        b.northEast.latitude, b.northEast.longitude);
    setState(() {
      _resetPrompt();
      _basemap = 'sectional';
      _chartExtent = extent;
    });
    if (closeSheet) Navigator.pop(context);
  }

  void _showLayerSheet() async {
    RegionSelection? draft;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF101820),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .80,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 8),
              child: Row(children: [
                const Expanded(child: Text('Layers', style: TextStyle(fontWeight: FontWeight.bold))),
                TextButton(onPressed: () => Navigator.pop(sheetContext), child: const Text('Done')),
              ]),
            ),
            const Divider(height: 1),
            Expanded(child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('BASEMAP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54)),
                for (final entry in [('street', 'Street (OpenStreetMap)'), ('sat', 'Satellite (Esri)')])
                  ListTile(
                    title: Text(entry.$2),
                    trailing: _basemap == entry.$1 ? const Icon(Icons.check, color: Color(0xFF00E5FF)) : null,
                    onTap: () {
                      setState(() { _resetPrompt(); _basemap = entry.$1; });
                      Navigator.pop(context);
                    },
                  ),
                ListTile(
                  title: const Text('FAA sectionals (preview)'),
                  subtitle: Text(_chartPack?.notice(DateTime.now().toUtc()) ??
                      'Chart pack not included in this build'),
                  enabled: _chartPack != null,
                  trailing: _basemap == 'sectional'
                      ? const Icon(Icons.check, color: Color(0xFF00E5FF)) : null,
                  onTap: _chartPack == null ? null : _selectSectional,
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: _verifying,
                  builder: (_, checking, child) => ListTile(
                    leading: checking
                        ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.offline_pin_outlined),
                    title: const Text('Regional charts'),
                    subtitle: Text(checking ? 'Verifying offline charts…' : '${_offline.length} installed • Manage downloads'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: checking || _chartPack == null ? null : () {
                      Navigator.pop(context);
                      _manageCharts();
                    },
                  ),
                ),
                const Divider(),
                AirspaceLayerControls(
                  available: _airspacePack != null,
                  enabled: _showAirspace,
                  classes: _airspaceClasses,
                  onEnabledChanged: (value) => setState(() => _showAirspace = value),
                  onClassesChanged: (classes) => setState(() {
                    _airspaceClasses
                      ..clear()
                      ..addAll(classes);
                  }),
                ),
                const Divider(),
                AirportVisibilityControls(
                  initial: _airportVisibility,
                  onChanged: _setAirportVisibility,
                ),
                const Divider(),
                SwitchListTile(
                  title: const Text('Route-Only Map View'),
                  subtitle: const Text('Hide all except route and selected waypoints'),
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
                const Divider(),
                Text(_databaseStatus, style: const TextStyle(color: Colors.amberAccent)),
                const Text('Airport regions affect airport/navaid discovery; airspace uses its separate regional envelope. DC accompanies VA. B/C/D only; Class E, special-use and Washington SFRA/FRZ not represented. Verify official FAA data before flight.',
                    style: TextStyle(fontSize: 11, color: Colors.white70)),
                if (_availablePacks.isNotEmpty) ...[
                  Text(
                    'DATABASES / REGIONS${_nasrCycle != null ? ' (FAA $_nasrCycle)' : ''}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54),
                  ),
                  const SizedBox(height: 4),
                  if (_stateById.isNotEmpty)
                    const Text('50 states + DC • Search by exact airport or VOR ID nationwide. Enable states for markers and name search. With 6+ regions, weather refresh prioritizes the route and up to 300 stations near map center. Charts and airspace remain regional.',
                      style: TextStyle(fontSize: 12, color: Colors.white70)),
                  RegionControls(
                    initial: draft ?? _selection,
                    descriptions: {
                      for (final pack in _availablePacks)
                        pack.state: '${pack.airports} airports • ${pack.navaids} VORs • ${pack.sizeKb} KB',
                    },
                    onChanged: (next) => draft = next,
                  ),
                ],
              ]),
            )),
          ]),
        ),
      ),
    );
    if (mounted && draft != null) _applyRegions(draft!);
  }
}