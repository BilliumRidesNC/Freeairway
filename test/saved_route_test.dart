import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/main.dart';
import 'package:freeairway/models/navigation.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const airport = Waypoint(id: 'KISO', name: 'Kinston', city: 'NC',
      isVor: false, pos: LatLng(35.33143, -77.60883));
  const vor = Waypoint(id: 'ISO', name: 'Kinston VORTAC', city: 'NC',
      isVor: true, pos: LatLng(35.37095, -77.55832));
  const pack = RegionPack(state: 'NC', file: 'packs/NC.json',
      count: 2, airports: 1, navaids: 1, sizeKb: 1);
  const index = {'KISO': 'NC', 'ISO': 'NC'};
  const ids = ['KISO', 'ISO'];
  final snap = RouteSnapshot(savedAt: DateTime.utc(2026, 12, 25),
      waypointIds: ids, ktas: 100, gph: 8, totalNm: 3.43,
      totalFuel: 0.27, wxByStation: const {});
  late Map<String, String> db;
  late SavedRouteStore store;
  late bool failWrites;
  Future<List<Waypoint>> resolve(List<String> wanted) =>
      loadRoutePoints(wanted, [pack], index, (_) async => [vor, airport]);

  setUp(() {
    db = {SavedRouteStore.legacySnapshot: jsonEncode(snap.toJson())};
    failWrites = false;
    store = SavedRouteStore((k) async => db[k], (k) async => ids, (k, v) async {
      if (failWrites) throw StateError('Storage unavailable');
      db[k] = v;
    });
  });

  test('legacy IDs resolve to verified KISO to ISO and retain snapshot on upgrade', () async {
    final old = await store.load(resolve);
    expect(old.migrate, isTrue);
    expect(distNm(old.points.first.pos, old.points.last.pos), closeTo(3.43, .01));
    await store.save(old.points, old.snapshot);
    final saved = await store.load(resolve);
    expect(saved.migrate, isFalse);
    expect(saved.points, [airport, vor]);
    expect(saved.snapshot!.toJson(), snap.toJson());
  });

  test('missing catalog locks out writes until verified recovery', () async {
    final before = Map.of(db);
    await expectLater(store.load((x) => loadRoutePoints(x, [], {}, (_) async => [])),
        throwsFormatException);
    await expectLater(store.save([], null), throwsStateError);
    expect(db, before);
    expect((await store.load(resolve)).points, [airport, vor]);
  });

  test('unreadable pack, missing entry and wrong index never shorten route', () async {
    await expectLater(loadRoutePoints(ids, [pack], index,
        (_) async => throw const FormatException()), throwsFormatException);
    await expectLater(loadRoutePoints(ids, [pack], index,
        (_) async => [airport]), throwsFormatException);
    await expectLater(loadRoutePoints(ids, [pack], {...index, 'ISO': 'SC'},
        (_) async => [airport, vor]), throwsFormatException);
  });

  test('moved or reclassified waypoint blocks restore without replacing data', () async {
    await store.load(resolve);
    await store.save([airport, vor], snap);
    final before = Map.of(db);
    for (final alternate in [
      const Waypoint(id: 'ISO', name: 'ISO', city: '', isVor: true,
          pos: LatLng(35.3325, -77.6097)),
      Waypoint(id: 'ISO', name: 'ISO', city: '', isVor: false, pos: vor.pos),
    ]) {
      await expectLater(store.load((_) async => [airport, alternate]), throwsFormatException);
      await expectLater(store.save([], null), throwsStateError);
      expect(db, before);
    }
  });

  test('failed update preserves complete older bundle and snapshot', () async {
    await store.load(resolve);
    await store.save([airport, vor, airport], snap);
    failWrites = true;
    await expectLater(store.save([], null), throwsStateError);
    final recovered = await store.load(resolve);
    expect(recovered.points, [airport, vor, airport]);
    expect(recovered.snapshot!.waypointIds, ids);
  });

  test('damaged bundle never falls back to v1, discard requires successful write', () async {
    db[SavedRouteStore.key] = '{bad';
    await expectLater(store.load(resolve), throwsFormatException);
    failWrites = true;
    await expectLater(store.discard(), throwsStateError);
    expect(store.unlocked, isFalse);
    failWrites = false;
    await store.discard();
    final empty = await store.load(resolve);
    expect(empty.points, isEmpty);
    expect(empty.snapshot, isNull);
  });
}
