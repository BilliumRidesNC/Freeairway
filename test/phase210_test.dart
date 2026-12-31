import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/widgets/route_summary_metrics.dart';
import 'package:freeairway/services/aloft_service.dart';

void main() {
  testWidgets('route values have equally spaced centers at narrow and wide widths', (tester) async {
    for (final width in [184.0, 283.0, 580.0]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SizedBox(
        width: width,
        child: const RouteSummaryMetrics(distance: '269.1 NM', ete: '2:22', fuel: '21.2 gal'),
      )))));
      final left = tester.getCenter(find.text('269.1 NM')).dx;
      final mid = tester.getCenter(find.text('2:22')).dx;
      final right = tester.getCenter(find.text('21.2 gal')).dx;
      expect(mid - left, closeTo(width / 3, .1));
      expect(right - mid, closeTo(width / 3, .1));
      expect(tester.takeException(), isNull);
    }
  });

  test('future UTC hours only, conversion, invalid units and terrain', () {
    final now = DateTime.utc(2026, 12, 25, 12, 30);
    final units = {'time': 'iso8601', 'geopotential_height_850hPa': 'm', 'temperature_850hPa': '°C',
      'wind_speed_850hPa': 'km/h', 'wind_direction_850hPa': '°'};
    final json = <String, dynamic>{
      'latitude': 36, 'longitude': -80, 'elevation': 250, 'utc_offset_seconds': 0,
      'hourly_units': units,
      'hourly': {
        'time': ['2026-12-25T12:00', '2026-12-25T13:00', '2026-12-25T14:00'],
        'geopotential_height_850hPa': [1524, 1524, 1524],
        'temperature_850hPa': [2, -3, null],
        'wind_direction_850hPa': [180, 240, 330],
        'wind_speed_850hPa': [10, 37.04, 30],
      },
    };
    final profile = parseAloft(json, now, 36, -80);
    expect(profile.keys.single, DateTime.utc(2026, 12, 25, 13));
    final row = profile.values.single.single;
    expect(row.feet, 5000);
    expect(row.knots, closeTo(20, .01));
    expect(row.direction, 240);
    expect(row.celsius, -3);
    json['elevation'] = 1600;
    expect(() => parseAloft(json, now, 36, -80), throwsFormatException);
    json['elevation'] = 250;
    units['wind_speed_850hPa'] = 'mph';
    expect(() => parseAloft(json, now, 36, -80), throwsFormatException);
  });
}
