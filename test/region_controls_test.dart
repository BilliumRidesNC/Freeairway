import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/region_selection.dart';
import 'package:freeairway/widgets/region_controls.dart';

void main() {
  const states = ['NC', 'GA', 'VA', 'DC', 'WA'];
  test('national override restores prior custom states even after restart', () {
    final previous = RegionSelection.restore(states, ['NC', 'VA']);
    final saved = previous.toggleAll(true).saved;
    final restored = RegionSelection.restore(states, saved);
    expect(restored.enabled, states.toSet());
    expect(restored.toggleAll(false).enabled, {'NC', 'VA', 'DC'});
    expect(restored.toggle('WA', false).enabled, {'NC', 'GA', 'VA', 'DC'});
  });

  test('last region stays active, VA requires DC and obsolete preferences recover', () {
    final single = RegionSelection.restore(states, ['VA', 'unknown']);
    expect(single.toggle('VA', false).enabled, {'VA', 'DC'});
    expect(single.toggle('DC', false).enabled, {'VA', 'DC'});
    expect(RegionSelection.restore(states, ['ZZ']).enabled, {'NC'});
    final almost = RegionSelection.restore(states, ['NC', 'GA', 'VA']);
    expect(almost.toggle('WA', true).all, isTrue);
  });

  testWidgets('multiple switches update in place and All States is reversible', (t) async {
    final available = [...states, for (var i = 0; i < 46; i++) 'test$i'];
    var current = RegionSelection.restore(available, ['NC']);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
      TextButton(onPressed: () => showModalBottomSheet<void>(
        context: context, isScrollControlled: true,
        builder: (_) => SingleChildScrollView(child: RegionControls(
          initial: current, descriptions: const {}, onChanged: (next) => current = next,
        )),
      ), child: const Text('Open'))))));
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    for (final label in ['GA', 'VA', 'All States']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(find.byType(RegionControls), findsOneWidget);
    }
    expect(current.enabled.length, 51);
    await t.tap(find.text('All States'));
    await t.pumpAndSettle();
    expect(current.enabled, {'NC', 'GA', 'VA', 'DC'});
    expect(t.takeException(), isNull);
  });
}
