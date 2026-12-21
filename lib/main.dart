import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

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

class Waypoint {
  final String id;
  final String name;
  final String city;
  final bool isVor;
  final LatLng pos;
  final String? flightCat; // VFR, MVFR, IFR, LIFR
  final String? metar;
  final String? wind;
  final String? altimeter;
  final String? visibility;
  final String? ceiling;
  final String? runway;
  final String? freq;
  final String? elev;

  const Waypoint({
    required this.id,
    required this.name,
    required this.city,
    required this.isVor,
    required this.pos,
    this.flightCat,
    this.metar,
    this.wind,
    this.altimeter,
    this.visibility,
    this.ceiling,
    this.runway,
    this.freq,
    this.elev,
  });
}

const List<Waypoint> kWaypoints = [
  // Piedmont / Triad / Triangle / Charlotte
  Waypoint(
    id: 'KHBI', name: 'Asheboro Regional', city: 'Asheboro, NC', isVor: false,
    pos: LatLng(35.6545, -79.8947), flightCat: 'VFR',
    metar: 'MOCK METAR KHBI 201755Z AUTO 24008KT 10SM FEW055 12/02 A3012 RMK A02',
    wind: '240° at 8 kt', altimeter: '30.12 inHg', visibility: '10 SM',
    ceiling: 'None (FEW 5,500)', runway: '5,501 ft', freq: '122.800', elev: '671 ft',
  ),
  Waypoint(
    id: 'KGSO', name: 'Piedmont Triad Intl', city: 'Greensboro, NC', isVor: false,
    pos: LatLng(36.0978, -79.9373), flightCat: 'MVFR',
    metar: 'MOCK METAR KGSO 201754Z 22010KT 5SM BR BKN022 11/08 A3010',
    wind: '220° at 10 kt', altimeter: '30.10 inHg', visibility: '5 SM mist',
    ceiling: 'BKN 2,200', runway: '10,001 ft', freq: '119.100', elev: '926 ft',
  ),
  Waypoint(
    id: 'KINT', name: 'Smith Reynolds', city: 'Winston-Salem, NC', isVor: false,
    pos: LatLng(36.1337, -80.2220), flightCat: 'IFR',
    metar: 'MOCK METAR KINT 201754Z 21007KT 2SM BR OVC007 10/09 A3009 RMK A02',
    wind: '210° at 7 kt', altimeter: '30.09 inHg', visibility: '2 SM mist',
    ceiling: 'OVC 700', runway: '6,655 ft', freq: '123.750', elev: '969 ft',
  ),
  Waypoint(
    id: 'KRDU', name: 'Raleigh-Durham Intl', city: 'Raleigh, NC', isVor: false,
    pos: LatLng(35.8776, -78.7875), flightCat: 'VFR',
    metar: 'MOCK METAR KRDU 201751Z 23009KT 10SM FEW060 13/03 A3013',
    wind: '230° at 9 kt', altimeter: '30.13 inHg', visibility: '10 SM',
    ceiling: 'None (FEW 6,000)', runway: '10,000 ft', freq: '127.450', elev: '435 ft',
  ),
  Waypoint(
    id: 'KCLT', name: 'Charlotte Douglas Intl', city: 'Charlotte, NC', isVor: false,
    pos: LatLng(35.2140, -80.9431), flightCat: 'VFR',
    metar: 'MOCK METAR KCLT 201752Z 23012G19KT 10SM BKN045 14/04 A3011',
    wind: '230° at 12G19 kt', altimeter: '30.11 inHg', visibility: '10 SM',
    ceiling: 'BKN 4,500', runway: '10,000 ft', freq: '118.100', elev: '748 ft',
  ),
  Waypoint(
    id: 'KBUY', name: 'Burlington-Alamance', city: 'Burlington, NC', isVor: false,
    pos: LatLng(36.0485, -79.4749), flightCat: 'MVFR',
    metar: 'MOCK METAR KBUY 201755Z AUTO 24006KT 4SM BR SCT020 BKN030 11/08 A3011',
    wind: '240° at 6 kt', altimeter: '30.11 inHg', visibility: '4 SM mist',
    ceiling: 'BKN 3,000', runway: '6,405 ft', freq: '122.700', elev: '617 ft',
  ),
  Waypoint(
    id: 'KEXX', name: 'Davidson County', city: 'Lexington, NC', isVor: false,
    pos: LatLng(35.7811, -80.3038), flightCat: 'LIFR',
    metar: 'MOCK METAR KEXX 201755Z AUTO 20004KT 0.5SM FG OVC003 09/09 A3008',
    wind: '200° at 4 kt', altimeter: '30.08 inHg', visibility: '0.5 SM fog',
    ceiling: 'OVC 300', runway: '5,004 ft', freq: '122.800', elev: '733 ft',
  ),
  Waypoint(
    id: 'KSOP', name: 'Moore County', city: 'Pinehurst, NC', isVor: false,
    pos: LatLng(35.2376, -79.3888), flightCat: 'VFR',
    metar: 'MOCK METAR KSOP 201755Z AUTO 23007KT 10SM CLR 13/02 A3014',
    wind: '230° at 7 kt', altimeter: '30.14 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '6,502 ft', freq: '123.000', elev: '461 ft',
  ),
  Waypoint(
    id: 'KSCR', name: 'Siler City Municipal', city: 'Siler City, NC', isVor: false,
    pos: LatLng(35.7042, -79.5042), flightCat: 'VFR',
    metar: 'MOCK METAR KSCR 201755Z AUTO 23005KT 10SM CLR 12/03 A3012',
    wind: '230° at 5 kt', altimeter: '30.12 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,000 ft', freq: '122.700', elev: '615 ft',
  ),
  Waypoint(
    id: 'KSVH', name: 'Statesville Regional', city: 'Statesville, NC', isVor: false,
    pos: LatLng(35.7653, -80.9539), flightCat: 'VFR',
    metar: 'MOCK METAR KSVH 201755Z AUTO 22008KT 10SM CLR 12/04 A3011',
    wind: '220° at 8 kt', altimeter: '30.11 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '7,006 ft', freq: '122.800', elev: '965 ft',
  ),
  Waypoint(
    id: 'KJQF', name: 'Concord-Padgett Regional', city: 'Concord, NC', isVor: false,
    pos: LatLng(35.3878, -80.7091), flightCat: 'VFR',
    metar: 'MOCK METAR KJQF 201755Z AUTO 23010KT 10SM CLR 14/04 A3012',
    wind: '230° at 10 kt', altimeter: '30.12 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '7,400 ft', freq: '126.250', elev: '705 ft',
  ),
  Waypoint(
    id: 'KRUQ', name: 'Mid-Carolina Regional', city: 'Salisbury, NC', isVor: false,
    pos: LatLng(35.6457, -80.4856), flightCat: 'VFR',
    metar: 'MOCK METAR KRUQ 201755Z AUTO 22007KT 10SM CLR 13/03 A3012',
    wind: '220° at 7 kt', altimeter: '30.12 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,501 ft', freq: '122.800', elev: '773 ft',
  ),
  Waypoint(
    id: 'KTTA', name: 'Raleigh Executive Jetport', city: 'Sanford, NC', isVor: false,
    pos: LatLng(35.5825, -79.1035), flightCat: 'VFR',
    metar: 'MOCK METAR KTTA 201755Z AUTO 23007KT 10SM CLR 13/03 A3013',
    wind: '230° at 7 kt', altimeter: '30.13 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '6,500 ft', freq: '122.725', elev: '246 ft',
  ),
  Waypoint(
    id: 'KJNX', name: 'Johnston Regional', city: 'Smithfield, NC', isVor: false,
    pos: LatLng(35.5407, -78.3894), flightCat: 'VFR',
    metar: 'MOCK METAR KJNX 201755Z AUTO 22008KT 10SM CLR 14/04 A3014',
    wind: '220° at 8 kt', altimeter: '30.14 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,501 ft', freq: '122.800', elev: '167 ft',
  ),

  // Sandhills & Southern NC
  Waypoint(
    id: 'KFAY', name: 'Fayetteville Regional', city: 'Fayetteville, NC', isVor: false,
    pos: LatLng(34.9912, -78.8803), flightCat: 'VFR',
    metar: 'MOCK METAR KFAY 201753Z 21008KT 10SM FEW050 14/05 A3014',
    wind: '210° at 8 kt', altimeter: '30.14 inHg', visibility: '10 SM',
    ceiling: 'None (FEW 5,000)', runway: '7,709 ft', freq: '118.300', elev: '189 ft',
  ),
  Waypoint(
    id: 'KLBT', name: 'Lumberton Municipal', city: 'Lumberton, NC', isVor: false,
    pos: LatLng(34.6095, -79.0609), flightCat: 'VFR',
    metar: 'MOCK METAR KLBT 201755Z AUTO 21007KT 10SM CLR 15/06 A3015',
    wind: '210° at 7 kt', altimeter: '30.15 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,001 ft', freq: '122.800', elev: '126 ft',
  ),
  Waypoint(
    id: 'KRCZ', name: 'Richmond County', city: 'Rockingham, NC', isVor: false,
    pos: LatLng(34.8923, -79.7601), flightCat: 'VFR',
    metar: 'MOCK METAR KRCZ 201755Z AUTO 22008KT 10SM CLR 14/04 A3013',
    wind: '220° at 8 kt', altimeter: '30.13 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,001 ft', freq: '122.700', elev: '358 ft',
  ),
  Waypoint(
    id: 'KMEB', name: 'Laurinburg-Maxton', city: 'Maxton, NC', isVor: false,
    pos: LatLng(34.7917, -79.3663), flightCat: 'VFR',
    metar: 'MOCK METAR KMEB 201755Z AUTO 22007KT 10SM CLR 15/05 A3014',
    wind: '220° at 7 kt', altimeter: '30.14 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,500 ft', freq: '122.800', elev: '218 ft',
  ),

  // Mountains & Foothills
  Waypoint(
    id: 'KAVL', name: 'Asheville Regional', city: 'Asheville, NC', isVor: false,
    pos: LatLng(35.4362, -82.5418), flightCat: 'VFR',
    metar: 'MOCK METAR KAVL 201754Z 19010KT 10SM SCT060 11/02 A3010',
    wind: '190° at 10 kt', altimeter: '30.10 inHg', visibility: '10 SM',
    ceiling: 'None (SCT 6,000)', runway: '8,001 ft', freq: '121.100', elev: '2,165 ft',
  ),
  Waypoint(
    id: 'KHKY', name: 'Hickory Regional', city: 'Hickory, NC', isVor: false,
    pos: LatLng(35.7412, -81.3896), flightCat: 'VFR',
    metar: 'MOCK METAR KHKY 201755Z AUTO 21008KT 10SM CLR 12/03 A3011',
    wind: '210° at 8 kt', altimeter: '30.11 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '6,600 ft', freq: '122.800', elev: '1,189 ft',
  ),
  Waypoint(
    id: 'KTNB', name: 'Boone / Watauga County', city: 'Boone, NC', isVor: false,
    pos: LatLng(36.1815, -81.5892), flightCat: 'MVFR',
    metar: 'MOCK METAR KTNB 201755Z AUTO 20012KT 6SM BKN025 08/04 A3009',
    wind: '200° at 12 kt', altimeter: '30.09 inHg', visibility: '6 SM',
    ceiling: 'BKN 2,500', runway: '4,300 ft', freq: '122.700', elev: '3,182 ft',
  ),
  Waypoint(
    id: 'KMRN', name: 'Foothills Regional', city: 'Morganton, NC', isVor: false,
    pos: LatLng(35.8199, -81.6119), flightCat: 'VFR',
    metar: 'MOCK METAR KMRN 201755Z AUTO 21007KT 10SM CLR 11/03 A3011',
    wind: '210° at 7 kt', altimeter: '30.11 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,000 ft', freq: '122.800', elev: '1,270 ft',
  ),
  Waypoint(
    id: 'KDKV', name: 'Livermore Regional', city: 'Statesville / Mooresville, NC', isVor: false,
    pos: LatLng(35.9182, -81.9547), flightCat: 'VFR',
    metar: 'MOCK METAR KDKV 201755Z AUTO 20006KT 10SM CLR 10/02 A3010',
    wind: '200° at 6 kt', altimeter: '30.10 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '4,400 ft', freq: '122.800', elev: '1,515 ft',
  ),
  Waypoint(
    id: 'KAND', name: 'Western Carolina Regional', city: 'Andrews, NC', isVor: false,
    pos: LatLng(35.1951, -83.8644), flightCat: 'MVFR',
    metar: 'MOCK METAR KRHP 201755Z AUTO 18009KT 7SM BKN030 09/03 A3010',
    wind: '180° at 9 kt', altimeter: '30.10 inHg', visibility: '7 SM',
    ceiling: 'BKN 3,000', runway: '5,500 ft', freq: '122.800', elev: '1,698 ft',
  ),

  // Coastal Plain & Outer Banks
  Waypoint(
    id: 'KILM', name: 'Wilmington Intl', city: 'Wilmington, NC', isVor: false,
    pos: LatLng(34.2706, -77.9026), flightCat: 'VFR',
    metar: 'MOCK METAR KILM 201753Z 20011KT 10SM FEW045 16/09 A3016',
    wind: '200° at 11 kt', altimeter: '30.16 inHg', visibility: '10 SM',
    ceiling: 'None (FEW 4,500)', runway: '8,016 ft', freq: '119.900', elev: '32 ft',
  ),
  Waypoint(
    id: 'KFFA', name: 'First Flight', city: 'Kill Devil Hills, NC', isVor: false,
    pos: LatLng(36.0176, -75.6716), flightCat: 'VFR',
    metar: 'MOCK METAR KFFA 201755Z AUTO 21014KT 10SM CLR 15/10 A3015',
    wind: '210° at 14 kt', altimeter: '30.15 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '3,000 ft', freq: '122.800', elev: '13 ft',
  ),
  Waypoint(
    id: 'KPGV', name: 'Pitt-Greenville', city: 'Greenville, NC', isVor: false,
    pos: LatLng(35.6353, -77.3853), flightCat: 'VFR',
    metar: 'MOCK METAR KPGV 201755Z AUTO 21009KT 10SM CLR 15/07 A3015',
    wind: '210° at 9 kt', altimeter: '30.15 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '6,500 ft', freq: '122.950', elev: '63 ft',
  ),
  Waypoint(
    id: 'KEWN', name: 'Coastal Carolina Regional', city: 'New Bern, NC', isVor: false,
    pos: LatLng(35.0730, -77.0429), flightCat: 'VFR',
    metar: 'MOCK METAR KEWN 201755Z AUTO 20010KT 10SM CLR 16/08 A3016',
    wind: '200° at 10 kt', altimeter: '30.16 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '6,500 ft', freq: '125.000', elev: '19 ft',
  ),
  Waypoint(
    id: 'KOAJ', name: 'Albert J Ellis', city: 'Jacksonville, NC', isVor: false,
    pos: LatLng(34.8291, -77.6121), flightCat: 'VFR',
    metar: 'MOCK METAR KOAJ 201755Z AUTO 20009KT 10SM CLR 16/08 A3016',
    wind: '200° at 9 kt', altimeter: '30.16 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '7,100 ft', freq: '123.700', elev: '94 ft',
  ),
  Waypoint(
    id: 'KMRH', name: 'Michael J Smith Field', city: 'Beaufort, NC', isVor: false,
    pos: LatLng(34.7337, -76.6605), flightCat: 'VFR',
    metar: 'MOCK METAR KMRH 201755Z AUTO 20012KT 10SM CLR 16/09 A3016',
    wind: '200° at 12 kt', altimeter: '30.16 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,406 ft', freq: '122.800', elev: '7 ft',
  ),
  Waypoint(
    id: 'KISO', name: 'Kinston Regional Jetport', city: 'Kinston, NC', isVor: false,
    pos: LatLng(35.3314, -77.6088), flightCat: 'VFR',
    metar: 'MOCK METAR KISO 201755Z AUTO 21008KT 10SM CLR 15/07 A3015',
    wind: '210° at 8 kt', altimeter: '30.15 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '11,500 ft', freq: '122.800', elev: '94 ft',
  ),
  Waypoint(
    id: 'KRWI', name: 'Rocky Mount-Wilson Regional', city: 'Rocky Mount, NC', isVor: false,
    pos: LatLng(35.8563, -77.8919), flightCat: 'VFR',
    metar: 'MOCK METAR KRWI 201755Z AUTO 22008KT 10SM CLR 14/05 A3014',
    wind: '220° at 8 kt', altimeter: '30.14 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '7,100 ft', freq: '122.700', elev: '158 ft',
  ),
  Waypoint(
    id: 'KMQI', name: 'Dare County Regional', city: 'Manteo, NC', isVor: false,
    pos: LatLng(35.9193, -75.6952), flightCat: 'VFR',
    metar: 'MOCK METAR KMQI 201755Z AUTO 21013KT 10SM CLR 15/10 A3015',
    wind: '210° at 13 kt', altimeter: '30.15 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '4,303 ft', freq: '122.800', elev: '14 ft',
  ),
  Waypoint(
    id: 'KSUT', name: 'Cape Fear Regional', city: 'Southport / Oak Island, NC', isVor: false,
    pos: LatLng(33.9288, -78.0757), flightCat: 'VFR',
    metar: 'MOCK METAR KSUT 201755Z AUTO 20011KT 10SM CLR 17/10 A3016',
    wind: '200° at 11 kt', altimeter: '30.16 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,500 ft', freq: '122.800', elev: '25 ft',
  ),
  Waypoint(
    id: 'KHNZ', name: 'Henderson-Oxford', city: 'Oxford, NC', isVor: false,
    pos: LatLng(36.3612, -78.5294), flightCat: 'VFR',
    metar: 'MOCK METAR KHNZ 201755Z AUTO 22007KT 10SM CLR 13/04 A3013',
    wind: '220° at 7 kt', altimeter: '30.13 inHg', visibility: '10 SM',
    ceiling: 'Clear', runway: '5,000 ft', freq: '122.800', elev: '532 ft',
  ),

  // Statewide VOR / VORTACs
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
  Waypoint(
    id: 'FAY', name: 'Fayetteville VOR/DME', city: 'Fayetteville, NC', isVor: true,
    pos: LatLng(34.9855, -78.8751), freq: '108.80',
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
    pos: LatLng(35.3325, -77.6097), freq: '109.60',
  ),
  Waypoint(
    id: 'TYI', name: 'Tar River VORTAC', city: 'Rocky Mount, NC', isVor: true,
    pos: LatLng(35.9767, -77.7033), freq: '117.80',
  ),
  Waypoint(
    id: 'OTT', name: 'Cofield VORTAC', city: 'Elizabeth City, NC', isVor: true,
    pos: LatLng(36.3742, -76.8733), freq: '114.60',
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

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});
  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  Map<String, Map<String, dynamic>> _liveWx = {};
  bool _loadingWx = false;
  DateTime? _lastWxFetch;

  final MapController _mapCtrl = MapController();
  double _zoom = 8.2;
  bool _showWarning = true;
  bool _tapToAdd = false;
  bool _navLogExpanded = false;
  String _basemap = 'dark'; // dark, street, sat
  final List<Waypoint> _route = [kWaypoints[0], kWaypoints[34], kWaypoints[4]]; // KHBI -> LIB -> KCLT
  Waypoint? _selected;
  double _ktas = 100;
  double _gph = 5.0;
  final TextEditingController _identCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fetchLiveMetars();
  }

  @override
  void dispose() {
    _identCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchLiveMetars() async {
    final ids = kWaypoints.where((w) => !w.isVor).map((w) => w.id).join(',');
    final url = Uri.parse(
      'https://aviationweather.gov/api/data/metar?ids=$ids&format=json',
    );
    setState(() => _loadingWx = true);
    try {
      final res = await http.get(url, headers: {'User-Agent': 'FreeAirway/0.1'});
      if (res.statusCode == 200) {
        final List data = jsonDecode(res.body);
        final updated = <String, Map<String, dynamic>>{};
        for (final item in data) {
          final icao = item['icaoId'] as String?;
          if (icao != null) updated[icao] = Map<String, dynamic>.from(item);
        }
        if (mounted) {
          setState(() {
            _liveWx = updated;
            _lastWxFetch = DateTime.now().toUtc();
          });
        }
      }
    } catch (_) {
      // Keep mock/last-known values if offline or blocked
    } finally {
      if (mounted) setState(() => _loadingWx = false);
    }
  }

  String _wxTimestampLabel() {
    if (_lastWxFetch == null) return 'MOCK';
    final hh = _lastWxFetch!.hour.toString().padLeft(2, '0');
    final mm = _lastWxFetch!.minute.toString().padLeft(2, '0');
    return 'WX ${hh}${mm}Z';
  }

  ({int mh, double gs, bool usedWind}) _windCorrectedLeg(Waypoint from, int tc) {
    final wx = _liveWx[from.id];
    final wdirRaw = wx?['wdir'];
    final wspdRaw = wx?['wspd'];
    const magVarWest = 9.0; // West is best (+9°)

    if (wdirRaw is num && wspdRaw is num && _ktas > 0 && wspdRaw > 0) {
      final wdir = wdirRaw.toDouble();
      final wspd = wspdRaw.toDouble();
      final windAngleRad = (wdir - tc) * math.pi / 180;
      final sinWca = (wspd * math.sin(windAngleRad)) / _ktas;
      final clamped = sinWca.clamp(-0.99, 0.99);
      final wcaRad = math.asin(clamped);
      final wcaDeg = wcaRad * 180 / math.pi;
      final gs = _ktas * math.cos(wcaRad) - wspd * math.cos(windAngleRad);
      final mh = ((tc + wcaDeg + magVarWest).round() + 360) % 360;
      return (mh: mh, gs: gs > 10 ? gs : 10, usedWind: true);
    }

    final mh = ((tc + magVarWest).round() + 360) % 360;
    return (mh: mh, gs: _ktas, usedWind: false);
  }

  String? _flightCatFor(Waypoint w) =>
      _liveWx[w.id]?['fltCat'] as String? ?? w.flightCat;

  String? _metarFor(Waypoint w) =>
      _liveWx[w.id]?['rawOb'] as String? ?? w.metar;

  String _windFor(Waypoint w) {
    final wx = _liveWx[w.id];
    if (wx == null) return w.wind ?? '—';
    final dir = wx['wdir'] ?? 'VRB';
    final spd = wx['wspd'] ?? 0;
    final gst = wx['wgst'];
    return gst != null ? '$dir° at ${spd}G$gst kt' : '$dir° at $spd kt';
  }

  String _altimFor(Waypoint w) {
    final hpa = _liveWx[w.id]?['altim'];
    if (hpa == null) return w.altimeter ?? '—';
    final inHg = (hpa * 0.02953).toStringAsFixed(2);
    return '$inHg inHg';
  }

  String _visFor(Waypoint w) {
    final vis = _liveWx[w.id]?['visib'];
    return vis != null ? '$vis SM' : (w.visibility ?? '—');
  }

  String _ceilingFor(Waypoint w) {
    final clouds = _liveWx[w.id]?['clouds'];
    if (clouds is! List || clouds.isEmpty) {
      return _liveWx.containsKey(w.id) ? 'CLR' : (w.ceiling ?? '—');
    }
    for (final c in clouds) {
      final cover = c['cover'] as String?;
      final base = c['base'];
      if (cover == 'BKN' || cover == 'OVC' || cover == 'VV') {
        return base != null ? '$cover $base ft' : cover!;
      }
    }
    final first = clouds.first;
    final cover = first['cover'] ?? 'CLR';
    final base = first['base'];
    return base != null ? 'None ($cover $base)' : cover.toString();
  }

  Color _liveCatColor(Waypoint w) {
    if (w.isVor) return Colors.cyanAccent;
    switch (_flightCatFor(w)) {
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

  String get _tileUrl {
    switch (_basemap) {
      case 'street':
        return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
      case 'sat':
        return 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
      default:
        return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
    }
  }

  void _addByIdent(String raw) {
    final q = raw.trim().toLowerCase();
    if (q.isEmpty) return;

    final exact = kWaypoints.where((w) => w.id.toLowerCase() == q).toList();
    if (exact.isNotEmpty) {
      setState(() => _route.add(exact.first));
      _identCtrl.clear();
      return;
    }

    final matches = kWaypoints
        .where((w) =>
            w.id.toLowerCase().contains(q) ||
            w.city.toLowerCase().contains(q) ||
            w.name.toLowerCase().contains(q))
        .toList();

    if (matches.length == 1) {
      setState(() => _route.add(matches.first));
      _identCtrl.clear();
    } else if (matches.length > 1) {
      showModalBottomSheet(
        context: context,
        backgroundColor: const Color(0xFF101820),
        builder: (_) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'MATCHES FOR "${raw.trim().toUpperCase()}"',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54),
                ),
                const SizedBox(height: 8),
                for (final w in matches)
                  ListTile(
                    leading: _catPill(w),
                    title: Text('${w.id} — ${w.name}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(w.city),
                    onTap: () {
                      setState(() => _route.add(w));
                      _identCtrl.clear();
                      Navigator.pop(context);
                    },
                  ),
              ],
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

  String _formatEte(double hours) {
    final mins = (hours * 60).round();
    final h = mins ~/ 60;
    final m = mins % 60;
    return '$h:${m.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    double totalNm = 0;
    double totalHours = 0;
    for (int i = 0; i < _route.length - 1; i++) {
      final a = _route[i];
      final b = _route[i + 1];
      final d = distNm(a.pos, b.pos);
      final tc = trueCourse(a.pos, b.pos);
      final nav = _windCorrectedLeg(a, tc);
      totalNm += d;
      totalHours += nav.gs > 0 ? d / nav.gs : 0.0;
    }
    final totalFuel = totalHours * _gph;
    final showLabels = _zoom >= 8.0;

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
              TileLayer(urlTemplate: _tileUrl, userAgentPackageName: 'com.billium.freeairway'),
              if (_route.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _route.map((w) => w.pos).toList(),
                      strokeWidth: 4.0,
                      color: const Color(0xFFFF2EE6),
                    ),
                  ],
                ),
              MarkerLayer(
                markers: kWaypoints.map((w) {
                  final inRoute = _route.any((r) => r.id == w.id);
                  final c = _liveCatColor(w);
                  final displayLabel = showLabels || inRoute || !w.isVor;
                  return Marker(
                    point: w.pos,
                    width: 72,
                    height: 52,
                    child: GestureDetector(
                      onTap: () {
                        if (_tapToAdd) {
                          setState(() => _route.add(w));
                        } else {
                          setState(() => _selected = w);
                        }
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (displayLabel)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: inRoute ? const Color(0xFFFF2EE6) : const Color(0xCC0A0F14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                w.id,
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                              ),
                            ),
                          const SizedBox(height: 2),
                          Container(
                            width: w.isVor ? 15 : 13,
                            height: w.isVor ? 15 : 13,
                            decoration: BoxDecoration(
                              color: c.withOpacity(0.25),
                              border: Border.all(color: c, width: 2.5),
                              shape: w.isVor ? BoxShape.rectangle : BoxShape.circle,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),

          // Top HUD
          SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_showWarning)
                  Container(
                    margin: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xE6261E07),
                      border: Border.all(color: const Color(0xFFF59E0B)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: Color(0xFFF59E0B), size: 18),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'PROTOTYPE — CYCLE EXPIRED — NOT FOR REAL-WORLD NAVIGATION',
                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFFCD34D)),
                          ),
                        ),
                        GestureDetector(
                          onTap: () => setState(() => _showWarning = false),
                          child: const Icon(Icons.close, color: Color(0xFFFCD34D), size: 16),
                        ),
                      ],
                    ),
                  ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xE60E161E),
                    border: Border.all(color: Colors.white12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'FREEAIRWAY',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFFFF2EE6),
                                  letterSpacing: 1.1,
                                ),
                              ),
                              Text(
                                'FLIGHT PLAN',
                                style: TextStyle(fontSize: 10, color: Colors.white60, letterSpacing: 1),
                              ),
                            ],
                          ),
                          const Spacer(),
                          ElevatedButton.icon(
                            onPressed: () => setState(() => _tapToAdd = !_tapToAdd),
                            icon: const Icon(Icons.touch_app, size: 14),
                            label: const Text('ADD', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _tapToAdd ? const Color(0xFFFF2EE6) : const Color(0xFF1A2633),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                            icon: const Icon(Icons.layers, size: 20),
                            onPressed: _showLayerSheet,
                            style: IconButton.styleFrom(backgroundColor: const Color(0xFF1A2633)),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                            icon: const Icon(Icons.my_location, size: 20),
                            onPressed: () => _mapCtrl.move(const LatLng(35.65, -79.4), 7.4),
                            style: IconButton.styleFrom(backgroundColor: const Color(0xFF1A2633)),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                            tooltip: 'Refresh Live METARs',
                            icon: _loadingWx
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.refresh, size: 20),
                            onPressed: _fetchLiveMetars,
                            style: IconButton.styleFrom(backgroundColor: const Color(0xFF1A2633)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (int i = 0; i < _route.length; i++) ...[
                                    if (i > 0)
                                      const Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 4),
                                        child: Icon(Icons.arrow_forward, size: 14, color: Color(0xFFFF2EE6)),
                                      ),
                                    InputChip(
                                      label: Text(_route[i].id, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      onDeleted: () => setState(() => _route.removeAt(i)),
                                      deleteIconColor: Colors.white70,
                                      backgroundColor: const Color(0xFF1A2633),
                                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ],
                                  const SizedBox(width: 6),
                                  SizedBox(
                                    width: 100,
                                    child: TextField(
                                      controller: _identCtrl,
                                      textCapitalization: TextCapitalization.characters,
                                      decoration: const InputDecoration(
                                        hintText: '+ ID/CITY',
                                        hintStyle: TextStyle(fontSize: 11, color: Colors.white54),
                                        isDense: true,
                                        border: OutlineInputBorder(),
                                      ),
                                      onSubmitted: _addByIdent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 20),
                            onPressed: () => setState(() => _route.clear()),
                            style: IconButton.styleFrom(backgroundColor: const Color(0xFF1A2633)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_tapToAdd)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(color: const Color(0xFFFF2EE6), borderRadius: BorderRadius.circular(20)),
                    child: const Text(
                      'TAP AN AIRPORT OR VOR TO ADD IT TO THE ROUTE',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),

          // Airport / VOR Detail Card
          if (_selected != null)
            Positioned(
              left: 10,
              right: 10,
              bottom: 92 + MediaQuery.of(context).padding.bottom,
              child: _buildSelectedCard(_selected!),
            ),

          // Collapsible NavLog Drawer
          Positioned(
            left: 10,
            right: 10,
            bottom: 10 + MediaQuery.of(context).padding.bottom,
            child: _buildNavLog(totalNm, totalHours, totalFuel),
          ),
        ],
      ),
    );
  }

  Widget _catPill(Waypoint w) {
    final c = _liveCatColor(w);
    final label = w.isVor ? 'VOR' : (_flightCatFor(w) ?? '—');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: c.withOpacity(0.2),
        border: Border.all(color: c, width: 1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: c),
      ),
    );
  }

  Widget _buildSelectedCard(Waypoint w) {
    final c = _liveCatColor(w);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xF5101820),
        border: Border.all(color: Colors.white12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(w.id, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(5)),
                child: Text(
                  w.isVor ? 'VORTAC' : (_flightCatFor(w) ?? ''),
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black),
                ),
              ),
              const Spacer(),
              IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _selected = null)),
            ],
          ),
          Text('${w.name} • ${w.city}', style: const TextStyle(color: Colors.white70)),
          if (w.metar != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: const Color(0xFF070B0E), borderRadius: BorderRadius.circular(8)),
              child: Text(
                _metarFor(w)!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: Color(0xFFFCD34D)),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                _stat('WIND', _windFor(w)),
                _stat('ALTIMETER', _altimFor(w)),
                _stat('VIS', _visFor(w)),
                _stat('CEILING', _ceilingFor(w)),
                _stat('RWY', w.runway!),
                _stat('FREQ', w.freq!),
              ],
            ),
          ] else ...[
            const SizedBox(height: 8),
            _stat('FREQUENCY', w.freq!),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => setState(() {
                _route.add(w);
                _selected = null;
              }),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF2EE6), foregroundColor: Colors.white),
              child: Text('+ ADD ${w.id} TO ROUTE', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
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

  Widget _buildNavLog(double totalNm, double totalHours, double totalFuel) {
    final isLive = _lastWxFetch != null;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xF50E161E),
        border: Border.all(color: Colors.white12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () => setState(() => _navLogExpanded = !_navLogExpanded),
            child: Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'NAVLOG',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF00E5FF)),
                    ),
                    Text(
                      _wxTimestampLabel(),
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: isLive ? Colors.greenAccent : Colors.amberAccent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
                _stat('DIST', '${totalNm.toStringAsFixed(1)} NM'),
                const SizedBox(width: 14),
                _stat('ETE', _formatEte(totalHours)),
                const SizedBox(width: 14),
                _stat('FUEL', '${totalFuel.toStringAsFixed(1)} gal'),
                const Spacer(),
                Icon(_navLogExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up),
              ],
            ),
          ),
          if (_navLogExpanded) ...[
            const Divider(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: _ktas.toStringAsFixed(0),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'KTAS', isDense: true, border: OutlineInputBorder()),
                    onChanged: (v) => setState(() => _ktas = double.tryParse(v) ?? _ktas),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    initialValue: _gph.toStringAsFixed(1),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'GPH', isDense: true, border: OutlineInputBorder()),
                    onChanged: (v) => setState(() => _gph = double.tryParse(v) ?? _gph),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (int i = 0; i < _route.length - 1; i++) ...[
              Builder(builder: (_) {
                final a = _route[i];
                final b = _route[i + 1];
                final d = distNm(a.pos, b.pos);
                final tc = trueCourse(a.pos, b.pos);
                final nav = _windCorrectedLeg(a, tc);
                final h = nav.gs > 0 ? d / nav.gs : 0.0;
                final hdgLabel = '${nav.mh.toString().padLeft(3, '0')}°M';
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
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
                            '$hdgLabel ${d.toStringAsFixed(1)}NM ${_formatEte(h)} ${(h * _gph).toStringAsFixed(1)}g',
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ],
      ),
    );
  }

  void _showLayerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101820),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('BASEMAP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54)),
              const SizedBox(height: 8),
              for (final entry in [('dark', 'Dark Vector'), ('street', 'Street'), ('sat', 'Satellite')])
                ListTile(
                  title: Text(entry.$2),
                  trailing: _basemap == entry.$1 ? const Icon(Icons.check, color: Color(0xFF00E5FF)) : null,
                  onTap: () {
                    setState(() => _basemap = entry.$1);
                    Navigator.pop(context);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}