import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/models/station_weather.dart';
import 'package:freeairway/services/station_store.dart';
import 'package:freeairway/services/weather_corridor.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

void main() {
  const bend = (id:'KBDN', pos:LatLng(44.09456,-121.20022));
  const redmond = (id:'KRDM', pos:LatLng(44.25407,-121.14997));
  const eugene = (id:'KEUG', pos:LatLng(44.12458,-123.21197));
  const north = LatLng(45.61936,-121.16828);
  const south = LatLng(42.15614,-121.73337);

  test('KDLS to KLMT includes off-route Bend and Redmond in either direction', () {
    for (final path in [[north,south],[south,north],[north,south,north]]) {
      expect(corridorStations(path,[bend,redmond,eugene,bend]), ['KBDN','KRDM']);
    }
    expect(corridorStations([north],[bend]),isEmpty);
    expect(corridorStations([north,north],[bend]),isEmpty);
  });

  test('inclusive 25 NM on either side, endpoint caps, no infinite extension', () {
    final edge = 25 / earthRadiusNm * 180 / math.pi;
    final result = corridorStations(const [LatLng(0,-1),LatLng(0,1)], [
      (id:'AAAA',pos:LatLng(edge,0)),
      (id:'BBBB',pos:LatLng(-edge,0)),
      (id:'CCCC',pos:LatLng(edge+.001,0)),
      (id:'DDDD',pos:LatLng(0,1+edge)),
      (id:'EEEE',pos:LatLng(0,2)),
    ]);
    expect(result,['AAAA','BBBB','DDDD']);
  });

  test('date line uses short wrap and ignores remote stations', () {
    expect(corridorStations(const [LatLng(52,179),LatLng(52,-179)],const [
      (id:'PAAA',pos:LatLng(52,180)),(id:'PBBB',pos:LatLng(52,0)),
    ]),['PAAA']);
  });

  test('route, selection, hidden-state corridor, visible then nearest with local cap', () {
    expect(weatherTargets(route:['KDLS','DLS','KLMT'], selected:'KATL',
        corridor:['KBDN','KRDM','KATL'],local:[eugene,bend,
          (id:'KHBI',pos:const LatLng(35.65,-79.4))],
        center:const LatLng(35.65,-79.4),visible:(p)=>p==eugene.pos,limit:1),
        ['KDLS','KLMT','KATL','KBDN','KRDM','KEUG']);
  });

  final time = DateTime.utc(2026,12,25,18);
  http.Response report(String cat, int minute) => http.Response(jsonEncode([{
    'icaoId':'KBDN','obsTime':time.add(Duration(minutes:minute)).toIso8601String(),
    'rawOb':'KBDN $cat','fltCat':cat,
  }]),200);

  test('automatic reuse, explicit change, cached failure and authoritative empty', () async {
    final replies = [report('VFR',-5),report('IFR',0),http.Response('',400),http.Response('',204)];
    final store = StationStore((_) async => replies.removeAt(0),clock:()=>time);
    expect(store.missing('KBDN'),'Not yet retrieved');
    await store.refresh(['KBDN']);
    final baseline = store['KBDN']!;
    await store.refresh(['KBDN']);
    expect(replies.length,3);
    await store.refresh(['KBDN'],force:true);
    expect(store['KBDN']!.fltCat,'IFR');
    expect(baseline.fltCat,'VFR');
    await store.refresh(['KBDN'],force:true);
    expect(store['KBDN']!.freshnessAt(time),WxFreshness.cached);
    await store.refresh(['KBDN'],force:true);
    expect(store['KBDN'],isNull);
    expect(store.missing('KBDN'),'No report returned');
  });

  test('late map batch cannot revert newer station refresh or erase other stations', () async {
    final late = Completer<http.Response>();
    var calls = 0;
    final store = StationStore((_) => ++calls==1 ? late.future :
        Future.value(report('IFR',0)), clock:()=>time);
    final first = store.refresh(['KBDN','KRDM']);
    // Invalidate the old generation and resume before its response arrives.
    // A forced refresh within the same generation now shares pending work.
    store.pause(true);
    store.pause(false);
    final resumed = store.refresh(['KBDN','KRDM'],force:true);
    late.complete(report('VFR',-10));
    await Future.wait([first, resumed]);
    expect(calls, 2);
    expect(store['KBDN']!.fltCat,'IFR');
    expect(store.missing('KRDM'),'No report returned');
    expect(store.busy,isFalse);
  });

  test('older observations, demo isolation and failed station without cache', () async {
    final replies = [report('IFR',0),report('VFR',-5),http.Response('',400)];
    final store = StationStore((_) async => replies.removeAt(0),clock:()=>time);
    await store.refresh(['KBDN']);
    await store.refresh(['KBDN'],force:true);
    expect(store['KBDN']!.fltCat,'IFR');
    store.pause(true);
    await store.refresh(['KRDM'],force:true);
    expect(store.attempted('KRDM'),isFalse);
    store.pause(false);
    await store.refresh(['KRDM']);
    expect(store.missing('KRDM'),'Request failed');
  });
}
