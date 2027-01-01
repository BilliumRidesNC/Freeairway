import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/alpha_status.dart';
import 'package:freeairway/widgets/alpha_status_page.dart';
import 'package:freeairway/widgets/flight_weather_page.dart';
import 'package:freeairway/widgets/aloft_panel.dart';

void main() {
  final start = DateTime.utc(2026,12,24,9,1);
  final airEnd = DateTime.utc(2027,1,21,9,1);
  final air = DataWindow(start,airEnd);
  final chart = DataWindow(start,DateTime.utc(2027,2,18,9,1));
  final nasr = DataWindow.nasr('2026-12-24');

  test('independent UTC cutoffs and exact seven-day warning', () {
    expect(nasr.at(start),WindowState.transition);
    expect(nasr.at(DateTime.utc(2027,1,21)),WindowState.expired);
    expect(air.at(DateTime.utc(2027,1,21)),WindowState.soon);
    expect(air.at(airEnd.subtract(const Duration(days:7,seconds:1))),WindowState.active);
    expect(air.at(airEnd.subtract(const Duration(days:7))),WindowState.soon);
    expect(air.at(airEnd),WindowState.expired);
    expect(chart.at(airEnd),WindowState.active);
    expect(chart.at(chart.end!),WindowState.expired);
    expect(chart.at(start.subtract(const Duration(seconds:1))),WindowState.future);
  });

  test('missing, malformed and inverted windows fail closed', () {
    for (final w in [DataWindow.nasr(null),DataWindow.nasr('2026-02-30'),
        DataWindow(airEnd,start),DataWindow(start,start)]) {
      expect(w.at(start),WindowState.unknown);
      expect(w.dates(start),'No verified dates');
    }
  });

  test('diagnostics include independent expiry and fixed operational fields', () {
    final report = AlphaStatus(now:airEnd,nasr:nasr,airspace:air,charts:chart,
      registry:DateTime.utc(2026,12,21),online:false,demo:false,packIssue:false,
      checking:false,routeError:true,saveError:false,tileError:false,
      installed:4,damaged:1,failedWx:2).report;
    expect(report,contains('US static airspace • Expired'));
    expect(report,contains('VFR sectionals • Within dates'));
    expect(report,contains('Registry snapshot • 2026-12-21'));
    expect(report,contains('failed station requests 2'));
    expect(report,contains('Route restore error true'));
  });

  testWidgets('startup waits for the saved choice before building any map', (tester) async {
    final read=Completer<bool?>();
    final built=<bool>[];
    await tester.pumpWidget(MaterialApp(home:NetworkGate(
      read:()=>read.future,write:(_)async{},
      builder:(v){built.add(v);return const SizedBox();})));
    expect(built,isEmpty);
    read.complete(false);
    await tester.pumpAndSettle();
    expect(built,isNotEmpty);
    expect(built, everyElement(isFalse));
  });

  testWidgets('first use builds no map until local choice is persisted', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360,640);
    tester.view.padding = const FakeViewPadding(bottom:48);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    bool? choice;
    await tester.pumpWidget(MaterialApp(home:NetworkGate(
      read:()async=>null,write:(v)async{choice=v;},
      builder:(v)=>Text('map online $v'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('map online'),findsNothing);
    expect(find.text('Enable online services').hitTestable(),findsOneWidget);
    expect(find.text('Use local data only').hitTestable(),findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use local data only'));
    await tester.pumpAndSettle();
    expect(choice,isFalse);
    expect(find.text('map online false'),findsOneWidget);
  });

  testWidgets('storage error cannot enable online providers', (tester) async {
    await tester.pumpWidget(MaterialApp(home:NetworkGate(
      read:()async=>throw StateError('read'),
      write:(_)async=>throw StateError('write'),
      builder:(v)=>Text('map online $v'))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Enable online services'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enable online services'));
    await tester.pumpAndSettle();
    expect(find.text('map online true'),findsNothing);
    expect(find.textContaining('Preference storage unavailable'),findsOneWidget);
  });

  testWidgets('local mode prevents weather and wind requests without demo data', (tester) async {
    await tester.pumpWidget(const MaterialApp(home:FlightWeatherPage(
      online:false,demo:false,initial:{},waypoints:[
        WeatherWaypoint('KBDN','KBDN',lat:44.09,lon:-121.2),
      ])));
    await tester.pumpAndSettle();
    expect(find.byType(AloftPanel),findsNothing);
    final refresh=find.ancestor(of:find.text('Refresh METARs & TAFs'),
        matching:find.byType(OutlinedButton));
    expect(tester.widget<OutlinedButton>(refresh).onPressed,isNull);
    expect(find.textContaining('DEMO MODE'),findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
