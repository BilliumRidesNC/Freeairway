import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/aircraft_fuel.dart';
import 'package:freeairway/models/aircraft_planning.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:freeairway/widgets/cruise_inputs.dart';

const a = AircraftProfile(id: 'a', name: 'A', source: 'Synthetic',
  ktas: 100, gph: 5, usableGal: 30, taxiGal: .8, extraClimbGal: 1.2,
  otherGal: .5, reserveMinutes: 45);
const b = AircraftProfile(id: 'b', name: 'B', source: 'Synthetic',
  ktas: 140, gph: 14, usableGal: 30, taxiGal: .8, extraClimbGal: 1.2,
  otherGal: .5, reserveMinutes: 45);
final book = AircraftBook.empty().save(a).save(b);
const distance = 120.08092146523745;

class MemoryPreferences {
  final values = <String, Object>{};
  final writes = <String>[];
  bool failNext = false;
  Completer<void>? holdNext;
  AircraftPlanningStore store() => AircraftPlanningStore(
    (k) async => values[k] as String?, (k) async => values[k] as double?,
    (k,v) async {
      writes.add(k);
      final hold = holdNext;
      holdNext = null;
      if (hold != null) await hold.future;
      if (failNext) {
        failNext = false;
        throw StateError('simulated write failure before commit');
      }
      values[k] = v;
    });
}

FuelPlan? plan(AircraftPlanning state) => estimateFuelPlan(
  profile: state.book.active,
  cruiseFuelGal: estimateStillAir(distance, state.effectiveKtas,
    state.effectiveGph)?.cruiseFuelGal,
  cruiseGph: state.effectiveGph, departureGal: 20);

void main() {
  // A second tester.enterText would reopen a lost keyboard, hiding the bug.
  // Drive each edit through one existing input connection, like a phone IME.
  for (final isTas in [false, true]) {
    final label = isTas ? 'KTAS' : 'GPH';
    testWidgets('NAVLOG $label keeps focus, caret and position on first backspace',
        (tester) async {
      var state = AircraftPlanning.empty().useBook(book.select('b'));
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: Align(alignment: Alignment.bottomCenter, child: SizedBox(
          width: 340, height: 300, child: SingleChildScrollView(
            child: StatefulBuilder(builder: (context, update) => CruiseInputs(
              planning: state, revision: 0, enabled: true,
              onTasChanged: (v) => update(() => state = state.edit(v, state.gph)),
              onRateChanged: (v) => update(() => state = state.edit(state.ktas, v)),
              onConfirm: () => update(() => state = state.confirmReview()),
            )),
          ),
        )),
      )));
      final field = find.byType(EditableText).at(isTas ? 0 : 1);
      await tester.showKeyboard(field);
      await tester.pumpAndSettle();
      final original = tester.state<EditableTextState>(field);
      final position = tester.getRect(field);
      final keyboard = tester.testTextInput;
      expect(keyboard.isVisible, isTrue);

      Future<void> edit(String text, int caret) async {
        final value = TextEditingValue(text: text,
            selection: TextSelection.collapsed(offset: caret));
        keyboard.updateEditingValue(value);
        await tester.pumpAndSettle();
        expect(tester.state<EditableTextState>(field), same(original));
        expect(original.widget.focusNode.hasFocus, isTrue);
        expect(keyboard.isVisible, isTrue);
        expect(original.widget.controller.value, value);
        expect(tester.getRect(field), position);
        expect(state.needsReview, isTrue);
        expect(state.effectiveGph, isNull);
        expect(state.effectiveKtas, isNull);
      }

      // Deleting the trailing zero must preserve the decimal and cursor.
      await edit(isTas ? '140.' : '14.', isTas ? 4 : 3);
      await edit('', 0);
      final confirm = find.widgetWithText(OutlinedButton, 'Confirm both cruise inputs');
      expect(tester.widget<OutlinedButton>(confirm).onPressed, isNull);
      await edit('1', 1);
      await edit(isTas ? '120' : '12', 1);
      await edit(isTas ? '125' : '12.5', isTas ? 3 : 4);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(state.needsReview, isFalse);
      expect(state.effectiveKtas, isTas ? 125 : 140);
      expect(state.effectiveGph, isTas ? 14 : 12.5);
    });
  }

  test('first launch has no implicit aircraft performance', () async {
    final prefs = MemoryPreferences();
    final store = prefs.store();
    final loaded = (await store.load()).state;
    expect(loaded.ktas, isNull);
    expect(loaded.gph, isNull);
    expect(estimateStillAir(distance, loaded.effectiveKtas, loaded.effectiveGph), isNull);
    expect(await store.save(loaded), isTrue);
    expect(prefs.writes, [AircraftPlanningStore.key]);
  });

  for (final (activeId, staleTas, staleRate) in [('b',100.0,5.0), ('a',140.0,14.0)]) {
    test('legacy split write ($activeId) withholds estimates until reviewed', () async {
      final prefs = MemoryPreferences();
      prefs.values[AircraftPlanningStore.legacyBookKey] = jsonEncode(book.select(activeId).toJson());
      prefs.values[AircraftPlanningStore.legacyCruiseKey] = jsonEncode({'ktas':staleTas,'gph':staleRate});
      final store = prefs.store();
      final state = (await store.load()).state;
      expect(state.book.activeId, activeId);
      expect(state.ktas, staleTas);
      expect(state.needsReview, isTrue);
      expect(plan(state), isNull);
      expect(plan(state.edit(staleTas+1, staleRate)), isNull);
      expect(await store.save(state), isTrue);
      final restored = (await prefs.store().load()).state;
      expect(restored.needsReview, isTrue);
      expect(plan(restored), isNull);
      final defaults = restored.useBook(restored.book);
      expect(defaults.origin, CruiseOrigin.profileDefaults);
      expect(defaults.effectiveKtas, defaults.book.active!.ktas);
      expect(plan(defaults), isNotNull);
      expect(restored.confirmReview().origin, CruiseOrigin.navlogOverride);
      expect(restored.confirmReview().effectiveKtas, staleTas);
    });
  }

  test('single-key commits cannot restore new aircraft with old cruise inputs', () async {
    final prefs = MemoryPreferences();
    final store = prefs.store();
    await store.load();
    final old = AircraftPlanning.empty().useBook(book.select('a'));
    final next = old.useBook(book.select('b'));
    expect(await store.save(old), isTrue);
    prefs.failNext = true;
    expect(await store.save(next), isFalse);
    final afterFailure = (await prefs.store().load()).state;
    expect(afterFailure.book.activeId, 'a');
    expect(afterFailure.effectiveKtas, 100);
    expect(afterFailure.effectiveGph, 5);
    expect(await store.save(next), isTrue);
    final restored = (await prefs.store().load()).state;
    expect(restored.book.activeId, 'b');
    expect(restored.effectiveKtas, 140);
    expect(restored.effectiveGph, 14);
    expect(plan(restored)!.reserveMarginGal, closeTo(-5.008092146524, 1e-9));
    expect(prefs.writes.toSet(), {AircraftPlanningStore.key});
  });

  test('ordered rapid saves and simulated restart retain explicit override', () async {
    final prefs = MemoryPreferences();
    final store = prefs.store();
    await store.load();
    final old = AircraftPlanning.empty().useBook(book.select('a'));
    await store.save(old);
    final next = old.useBook(book.select('b'));
    final hold = Completer<void>();
    prefs.holdNext = hold;
    final pending = store.save(next);
    final latest = store.save(next.edit(150, 13).confirmReview());
    await Future<void>.delayed(Duration.zero);
    final beforeCommit = (await prefs.store().load()).state;
    expect(beforeCommit.book.activeId, 'a');
    expect(beforeCommit.effectiveGph, 5);
    hold.complete();
    expect(await pending, isTrue);
    expect(await latest, isTrue);
    final restored = (await prefs.store().load()).state;
    expect(restored.book.activeId, 'b');
    expect(restored.origin, CruiseOrigin.navlogOverride);
    expect(restored.effectiveKtas, 150);
    expect(restored.effectiveGph, 13);
  });

  test('corrupt authoritative record does not fall back or overwrite', () async {
    final prefs = MemoryPreferences();
    prefs.values[AircraftPlanningStore.key] = '{bad';
    prefs.values[AircraftPlanningStore.legacyBookKey] = jsonEncode(book.toJson());
    final store = prefs.store();
    await expectLater(store.load(), throwsFormatException);
    expect(await store.save(AircraftPlanning.empty()), isFalse);
    expect(prefs.values[AircraftPlanningStore.key], '{bad');
    expect(prefs.writes, isEmpty);
    final state = AircraftPlanning.empty().useBook(book);
    expect(AircraftPlanning.fromJson({...state.toJson(), 'ktas':100}), isNull);
  });

  test('legacy custom defaults are unconfirmed and malformed v2 never falls back', () async {
    final prefs = MemoryPreferences();
    prefs.values[AircraftPlanningStore.legacyTasKey] = 100.0;
    prefs.values[AircraftPlanningStore.legacyGphKey] = 5.0;
    final imported = (await prefs.store().load()).state;
    expect(imported.needsReview, isTrue);
    expect(imported.effectiveKtas, isNull);
    expect(imported.confirmReview().effectiveKtas, 100);
    prefs.values[AircraftPlanningStore.legacyCruiseKey] = '{malformed';
    final invalid = (await prefs.store().load()).state;
    expect(invalid.ktas, isNull);
    expect(invalid.gph, isNull);
  });

  testWidgets('retained NAVLOG fields synchronize when profile defaults change', (tester) async {
    var state = AircraftPlanning.empty().useBook(book.select('a'));
    var revision = 0;
    var visible = true;
    late StateSetter change;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context,setState) {
        change = setState;
        return Column(children: [
          if (visible) CruiseInputs(planning: state, revision: revision, enabled: true,
            onTasChanged: (v) => setState(() => state = state.edit(v,state.gph)),
            onRateChanged: (v) => setState(() => state = state.edit(state.ktas,v)),
            onConfirm: () => setState(() => state = state.confirmReview())),
          Text('Fuel ${plan(state)?.cruiseGal.toStringAsFixed(2) ?? "—"}'),
        ]);
      }))));
    String value(int index) => tester.widget<TextFormField>(find.byType(TextFormField).at(index)).controller?.text
        ?? tester.widget<EditableText>(find.byType(EditableText).at(index)).controller.text;
    expect(value(0), '100.0');
    expect(value(1), '5.0');
    expect(find.text('Fuel 6.00'), findsOneWidget);
    change(() { state = state.useBook(book.select('b')); revision++; });
    await tester.pump();
    expect(value(0), '140.0');
    expect(value(1), '14.0');
    expect(find.text('Fuel 12.01'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), '13');
    await tester.pump();
    expect(state.needsReview, isTrue);
    expect(find.text('Fuel —'), findsOneWidget);
    await tester.tap(find.text('Confirm both cruise inputs'));
    await tester.pump();
    expect(state.origin, CruiseOrigin.navlogOverride);
    expect(state.ktas, 140);
    expect(state.gph, 13);
    change(() { visible = false; });
    await tester.pump();
    change(() { state = state.useBook(state.book); revision++; visible = true; });
    await tester.pump();
    expect(value(0), '140.0');
    expect(value(1), '14.0');
    expect(find.text('Fuel 12.01'), findsOneWidget);
  });

  test('v1 manual settings require review once, profile defaults remain effective', () async {
    final defaults = AircraftPlanning.empty().useBook(book.select('a'));
    for (final base in [AircraftPlanning.empty(), defaults]) {
      final prefs = MemoryPreferences();
      final old = base.edit(120, 1).confirmReview();
      prefs.values[AircraftPlanningStore.key] = jsonEncode({...old.toJson(), 'version': 1});
      final store = prefs.store();
      final loaded = await store.load();
      expect(loaded.migrated, isTrue);
      expect(loaded.state.book.activeId, base.book.activeId);
      expect(loaded.state.gph, 1);
      expect(loaded.state.needsReview, isTrue);
      expect(loaded.state.effectiveGph, isNull);
      expect(await store.save(loaded.state), isTrue);
      final restored = (await prefs.store().load()).state;
      expect(restored.needsReview, isTrue);
      expect(restored.edit(1, 12).effectiveKtas, isNull);
      expect(restored.edit(null, 12).confirmReview().needsReview, isTrue);
      expect(restored.edit(120, .001).confirmReview().needsReview, isTrue);
      expect(await store.save(restored.edit(120, 12).confirmReview()), isTrue);
      final valid = await prefs.store().load();
      expect(valid.migrated, isFalse);
      expect(valid.state.effectiveGph, 12);
      expect(valid.state.effectiveKtas, 120);
      expect(valid.state.origin, old.origin);
    }
    final profile = AircraftPlanning.fromJson({...defaults.toJson(), 'version': 1})!;
    expect(profile.effectiveGph, 5);
    expect(profile.effectiveKtas, 100);
    expect(AircraftPlanning.fromJson({...defaults.toJson(), 'version': 3}), isNull);
  });
}
