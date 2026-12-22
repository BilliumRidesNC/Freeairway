import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/airspace_pack.dart';
import 'package:freeairway/models/route_airspace.dart';
import 'package:latlong2/latlong.dart';
import 'airspace_pack_test.dart' show feature, fixture;

AirspacePack pack() => AirspacePack.parse(jsonEncode(fixture()));
LegAirspaceReview leg(LatLng a, LatLng b, {AirspacePack? data}) =>
    reviewRouteAirspace(RouteAirspaceRequest(data ?? pack(), [a,b])).single;

AirspaceEncounter encounter(String lower, String upper, {bool exclusion=false}) =>
    AirspaceEncounter(AirspaceFeature.fromJson(feature('x','B')
      ..['lower']=lower ..['upper']=upper ..['exclusion']=exclusion), []);

void main() {
  test('crosses shells, skips hole and retains disjoint parts, all classes', () {
    final result=leg(const LatLng(36,-81.5),const LatLng(36,-77));
    expect(result.coverage,RouteCoverage.withinRegion);
    expect(result.encounters.map((x)=>x.airspaceClass).toSet(),{'B','C'});
    final spans=result.encounters.first.spans;
    expect(spans.length,3);
    expect(spans[0].first.longitude,closeTo(-81,1e-7));
    expect(spans[0].last.longitude,closeTo(-80.5,1e-7));
    expect(spans[1].first.longitude,closeTo(-79.5,1e-7));
    expect(spans[1].last.longitude,closeTo(-79,1e-7));
    expect(spans[2].first.longitude,closeTo(-78,1e-7));
  });
  test('entirely in a hole and entirely in a shell', () {
    expect(leg(const LatLng(36,-80.4),const LatLng(36,-79.6)).encounters,isEmpty);
    expect(leg(const LatLng(35.2,-80.8),const LatLng(35.2,-79.2)).encounters.length,2);
  });
  test('boundary following and endpoint-only contact are retained', () {
    expect(leg(const LatLng(35,-81.5),const LatLng(35,-79.5)).encounters.length,2);
    final contact=leg(const LatLng(34.5,-81.5),const LatLng(35,-81));
    expect(contact.encounters.length,2);
    final span=contact.encounters.first.spans.single;
    expect(span.first,span.last);
  });
  test('zero-length leg inside region does not divide by zero', () {
    final result=leg(const LatLng(35.2,-80),const LatLng(35.2,-80));
    expect(result.encounters.length,2);
    expect(result.encounters.first.spans.single.first,result.encounters.first.spans.single.last);
  });
  test('coverage is explicit and clips partial routes', () {
    expect(leg(const LatLng(38,-80),const LatLng(39,-80)).coverage,RouteCoverage.outside);
    final partial=leg(const LatLng(36,-83),const LatLng(36,-80.7));
    expect(partial.coverage,RouteCoverage.partial);
    expect(partial.encounters.first.spans.first.first.longitude,closeTo(-81,1e-7));
    expect(leg(const LatLng(36,170),const LatLng(36,-170)).coverage,RouteCoverage.unsupported);
  });
  test('route review preserves leg order and recomputes after edits', () {
    final result=reviewRouteAirspace(RouteAirspaceRequest(pack(),[
      const LatLng(34.5,-81.5),const LatLng(35.2,-80),const LatLng(36,-80)]));
    expect(result.length,2);
    expect(result.every((r)=>r.encounters.isNotEmpty),isTrue);
    final amended=leg(const LatLng(38,-80),const LatLng(39,-80));
    expect(amended.encounters,isEmpty);
  });
  test('MSL assessments are conservative at both boundaries', () {
    final e=encounter('2000 FT MSL • inclusive','5000 FT MSL • exclusive');
    for (final altitude in [2000.0,3500.0,5000.0]) {
      expect(e.assess(altitude),AltitudeAssessment.possibleOverlap);
    }
    expect(e.assess(1999),AltitudeAssessment.outsideReportedMsl);
    expect(e.assess(5001),AltitudeAssessment.outsideReportedMsl);
    expect(e.assess(null),AltitudeAssessment.unresolved);
    expect(e.assess(double.nan),AltitudeAssessment.unresolved);
    expect(encounter('2000 FT MSL','Unlimited').assess(9000),AltitudeAssessment.possibleOverlap);
  });
  test('terrain, pressure, NOTAM, unknown modifiers and exclusions not guessed', () {
    for (final limit in ['SFC','1000 FT SFC','180 FL STD','By NOTAM',
       '2000 FT MSL • and above','Unresolved FAA limit (verify official source)']) {
      expect(encounter(limit,'5000 FT MSL').assess(3000),AltitudeAssessment.unresolved);
    }
    expect(encounter('6000 FT MSL','5000 FT MSL').assess(3000),AltitudeAssessment.unresolved);
    expect(encounter('2000 FT MSL','5000 FT MSL',exclusion:true).assess(3000),
      AltitudeAssessment.exclusion);
  });
  final actual=File('assets/data/airspace_preview.json.gz');
  test('pinned actual route intersects GSO and INT records', () {
    final data=AirspacePack.parse(utf8.decode(gzip.decode(actual.readAsBytesSync())));
    final result=leg(const LatLng(36.0978,-79.9373),const LatLng(36.1337,-80.2220),data:data);
    expect(result.coverage,RouteCoverage.withinRegion);
    expect(result.encounters.map((e)=>e.airspaceClass).toSet(),containsAll(['C','D']));
  },skip:!actual.existsSync());
}
