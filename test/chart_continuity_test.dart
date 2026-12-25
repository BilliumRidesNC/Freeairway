import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/chart_storage.dart';
import 'package:freeairway/services/east_pack.dart';
import 'package:freeairway/services/region_chart.dart';
import 'package:freeairway/widgets/map_info_panel.dart';

RegionChart box(List<double> bounds) => RegionChart('test', 'test', 'test',
    bounds, EastPack(Directory.systemTemp, {}, 1, 0)..installed = true);

void main() {
  test('storage uses binary units at the GiB boundary', () {
    expect(size(0), '0.0 MiB');
    expect(size(128 * 1048576), '128.0 MiB');
    expect(size(1073741824), '1.00 GiB');
    expect(size(1356 * 1048576), '1.32 GiB');
    expect(size(309702 * 1048576), '302.44 GiB');
  });

  testWidgets('verification spinner clears on completion', (t) async {
    Widget panel(bool busy) => MaterialApp(home: Scaffold(body: MapInfoPanel(
      verifying: busy, summary: busy ? 'Verifying' : 'Ground test', details: const SizedBox())));
    await t.pumpWidget(panel(true));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await t.pumpWidget(panel(false));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Ground test'), findsOneWidget);
  });
  test('NC East joins the bundled core only while installed', () {
    final east = box([-78.55, 35, -76.55, 36.2]);
    String check() => coverage([east], 35.1, -79, 36, -77);
    expect(check(), startsWith('Inside'));
    east.store.installed = false;
    expect(check(), startsWith('PARTIAL'));
  });

  test('Alabama and Georgia overlap across a viewport', () {
    final al = box(southeastBounds['alabama']!);
    final ga = box([-85.65, 32.55, -81.05, 35.15]);
    expect(coverage([ga, al], 33, -87, 34, -84), startsWith('Inside'));
    expect(coverage([al, ga], 32.3, -87, 34, -84), startsWith('PARTIAL'));
  });

  test('a gap inside covered corners remains visible', () {
    final ring = [box([0,0,1,3]), box([2,0,3,3]), box([1,0,2,1]), box([1,2,2,3])];
    expect(coverage(ring, 0, 0, 3, 3), startsWith('PARTIAL'));
    expect(coverage(ring, 1, 1, 2, 2), startsWith('OUTSIDE'));
    ring.add(box([1,1,2,2]));
    expect(coverage(ring, 0, 0, 3, 3), startsWith('Inside'));
  });

  test('budget includes archive, extraction and overhead', () {
    expect(installBudget(1000000, 100), 2000000 + 409600 + 16 * 1048576);
  });

  testWidgets('single compact warning keeps both actions accessible', (t) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 280,
      child: MapInfoPanel(summary: 'PARTIAL CHART • Check pack edges',
        onCharts: () => taps++, details: const Text('Ground test only'))))));
    await t.tap(find.text('Charts'));
    expect(taps, 1);
    await t.tap(find.textContaining('PARTIAL'));
    await t.pumpAndSettle();
    expect(find.text('Ground test only'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
