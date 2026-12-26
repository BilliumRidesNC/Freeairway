import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/airport_visibility.dart';

void main() {
  test('protected waypoints win even if overlapping; detail and opt-out restore all', () {
    const points = [
      LabelCandidate('KATL', 33.64, -84.43, priority: 3),
      LabelCandidate('route', 33.64, -84.43, protected: true),
      LabelCandidate('selected', 33.64, -84.43, protected: true),
    ];
    final index = MarkerIndex(points);
    final overview = index.layout(4, smart: true);
    expect(overview.symbols, {'route', 'selected'});
    expect(overview.labels, overview.symbols);
    expect(index.layout(9, smart: true).symbols.length, 3);
    expect(index.layout(4, smart: false).labels.length, 3);
    expect(index.layout(4, smart: false).symbols.length, 3);
  });

  test('priority and ID produce stable winners independent of pack order', () {
    const points = [
      LabelCandidate('BBB', 35, -80, priority: 2),
      LabelCandidate('AAA', 35, -80, priority: 2),
      LabelCandidate('KXYZ', 35, -80.01, priority: 3),
      LabelCandidate('CCC', 35, -90, priority: 2),
      LabelCandidate('DDD', 35, -90, priority: 2),
    ];
    for (final input in [points, points.reversed]) {
      expect(MarkerIndex(input).layout(4, smart: true).symbols, {'KXYZ', 'CCC'});
    }
  });

  test('nationwide overview bounds symbol count before building widgets', () {
    final index = MarkerIndex([
      for (var i = 0; i < 20000; i++)
        LabelCandidate('W$i', 25 + (i ~/ 200) * .24, -125 + (i % 200) * .3),
    ]);
    final overview = index.layout(4, smart: true);
    expect(overview.symbols.length, inInclusiveRange(1, 350));
    expect(overview.symbols.containsAll(overview.labels), isTrue);
    expect(index.layout(7, smart: true).symbols.length, greaterThan(overview.symbols.length));
    expect(index.layout(9, smart: true).symbols.length, 20000);
  });
}
