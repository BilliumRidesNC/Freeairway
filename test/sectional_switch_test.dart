import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/services/region_chart.dart';

void main() {
  test('basemap selection reads coverage without moving or fitting the camera', () {
    final source = File('lib/main.dart').readAsStringSync();
    final handler = source.split('void _selectSectional({bool closeSheet = true}) {').last
        .split('void _showLayerSheet()').first;
    expect(source, contains('onTap: _chartPack == null ? null : _selectSectional,'));
    expect(handler, contains('camera.visibleBounds'));
    expect(handler, isNot(contains('.move(')));
    expect(handler, isNot(contains('.fitCamera(')));
    expect(handler, contains('_chartExtent = extent'));
    expect(coverage([], 33.5, -84.6, 33.8, -84.2), startsWith('OUTSIDE'));
    expect(coverage([], 35.55, -79.95, 35.65, -79.8), startsWith('Inside'));
  });
}
