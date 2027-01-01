import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/tfr_notice.dart';
import 'package:freeairway/services/simulated_tfr_feed.dart';

void main() {
  final fixture = File('test/fixtures/iv4c3b-tfr.json').readAsStringSync();
  final epoch = DateTime.utc(2026, 12, 31, 23, 45);
  late DateTime now;
  late Map<String, dynamic> batch;
  late Map<String, dynamic> issue;
  late SimulatedTfrFeed feed;
  late Future<String> Function() source;
  const limit = Duration(minutes: 10);

  setUp(() {
    now = epoch;
    batch = jsonDecode(fixture);
    issue = batch['events'].first;
    source = () async => jsonEncode(batch);
    feed = SimulatedTfrFeed(
      clock: () => now,
      scope: 'SIM-KGSO-KATL',
      maxAge: limit,
      timeout: const Duration(milliseconds: 50),
      retrieve: () => source(),
    );
  });

  void append(Map<String, dynamic> change) {
    final rows = batch['events'] as List;
    now = now.add(const Duration(minutes: 1));
    final stamp = now.toIso8601String().replaceFirst('.000Z', 'Z');
    rows.add({...change, 'issued': stamp, 'sequence': rows.length + 1});
    batch['asOf'] = stamp;
    batch['count'] = rows.length;
  }

  test('no initial result and no live status, even for a complete empty set',
      () async {
    expect(feed.status, TfrSync.unavailable);
    expect(feed.lastComplete, isNull);
    batch['events'] = [];
    batch['count'] = 0;
    await feed.refresh();
    expect(feed.status, TfrSync.simulated);
    expect(feed.lastComplete!.notices, isEmpty);
    expect(feed.lastComplete!.phaseAt('missing', now), isNull);
  });

  test('preserves original notice, UTC times, applicability and geometry',
      () async {
    await feed.refresh();
    final journal = feed.lastComplete!;
    final notice = journal.notices['SIM-001']!;
    expect(journal.asOf, epoch);
    expect(notice.issued, DateTime.utc(2026, 12, 31, 23, 30));
    expect(jsonDecode(notice.sourceJson), issue);
    expect(notice.text, issue['text']);
    expect(notice.exceptions, issue['exceptions']);
    expect(notice.applicability, issue['applicability']);
    expect(notice.lower, 'SFC');
    expect(notice.upper, '4500 FT MSL inclusive');
    final circle = notice.shape as TfrCircle;
    expect(circle.center.latitude, 34.8);
    expect(circle.center.longitude, -82.3);
    expect(circle.radiusNm, 6.5);
    expect(() => journal.notices.clear(), throwsUnsupportedError);
    expect(() => notice.windows.clear(), throwsUnsupportedError);
  });

  test('fixed intervals include start, exclude end and retain recurrence gaps',
      () async {
    await feed.refresh();
    final notice = feed.lastComplete!.notices.values.single;
    final first = notice.windows.first;
    final last = notice.windows.last;
    const tick = Duration(microseconds: 1);
    expect(notice.phaseAt(first.start.subtract(tick)), TfrPhase.upcoming);
    expect(notice.phaseAt(first.start), TfrPhase.withinWindow);
    expect(notice.phaseAt(first.end.subtract(tick)), TfrPhase.withinWindow);
    expect(notice.phaseAt(first.end), TfrPhase.betweenWindows);
    expect(notice.phaseAt(last.start), TfrPhase.withinWindow);
    expect(notice.phaseAt(last.end.subtract(tick)), TfrPhase.withinWindow);
    now = last.end;
    expect(notice.phaseAt(now), TfrPhase.expired);
    expect(feed.status, TfrSync.stale);
    expect(feed.lastComplete!.notices, contains('SIM-001'));
  });

  test('estimated ends and event-dependent times do not prove expiration',
      () async {
    issue['timing'] = 'estimatedEnd';
    await feed.refresh();
    final notice = feed.lastComplete!.notices.values.single;
    expect(notice.phaseAt(notice.windows.last.end), TfrPhase.uncertain);
    append({...issue, 'action': 'amend', 'timing': 'event', 'windows': []});
    await feed.refresh();
    expect(feed.lastComplete!.phaseAt('SIM-001', now), TfrPhase.uncertain);
    expect(feed.lastComplete!.phaseAt('SIM-001', DateTime.utc(2028)),
        TfrPhase.uncertain);
  });

  test('amend, replace and cancel preserve history and do not resurrect IDs',
      () async {
    await feed.refresh();
    append({...issue, 'action': 'amend', 'upper': 'FL180', 'lower': '700 FT AGL'});
    await feed.refresh();
    final amended = feed.lastComplete!.notices['SIM-001']!;
    expect(amended.upper, 'FL180');
    expect(amended.lower, '700 FT AGL');
    append({...issue, 'action': 'replace', 'replaces': 'SIM-001', 'id': 'SIM-002'});
    await feed.refresh();
    final replaced = feed.lastComplete!;
    expect(replaced.phaseAt('SIM-001', now), TfrPhase.replaced);
    expect(replaced.replacements['SIM-001'], 'SIM-002');
    expect(replaced.phaseAt('SIM-002', now), TfrPhase.upcoming);
    append({'action': 'cancel', 'id': 'SIM-002', 'text': 'SIM cancellation'});
    await feed.refresh();
    final cancelled = feed.lastComplete!;
    expect(cancelled.phaseAt('SIM-002', now), TfrPhase.cancelled);
    expect(cancelled.cancellations['SIM-002'], 'SIM cancellation');
    expect(cancelled.events, hasLength(4));
    append({...issue, 'action': 'amend', 'id': 'SIM-002'});
    await feed.refresh();
    expect(feed.status, TfrSync.invalid);
    expect(feed.lastComplete, same(cancelled));
  });

  test('rejects unknown changes and duplicate IDs', () async {
    await feed.refresh();
    final good = feed.lastComplete;
    for (final change in [
      issue,
      {...issue, 'action': 'amend', 'id': 'other'},
      {...issue, 'action': 'cancel', 'id': 'other'},
      {...issue, 'action': 'replace', 'id': 'other', 'replaces': 'unknown'},
      {...issue, 'action': 'delete'},
    ]) {
      batch = jsonDecode(fixture);
      append(change);
      await feed.refresh();
      expect(feed.status, TfrSync.invalid);
      expect(feed.lastComplete, same(good));
    }
  });

  test('rejects a sequence gap at a current source time', () async {
    issue['sequence'] = 2;
    await feed.refresh();
    expect(feed.status, TfrSync.invalid);
  });

  test('rejects bad calendar dates, ambiguous UTC and invalid schedules',
      () async {
    for (final invalid in [
      '2026-12-31T23:50:00',
      '2026-12-31T23:50:00+00:00',
      '2026-02-30T09:00:00Z',
      '2026-12-30T24:30:00Z',
      '2027-01-01T00:05:00Z',
      '2027-01-01T00:06:00Z',
      null,
    ]) {
      issue['windows'][0]['start'] = invalid;
      await feed.refresh();
      expect(feed.status, TfrSync.invalid);
      expect(feed.lastComplete, isNull);
      expect(feed.reviewText, contains(issue['text']));
    }
    batch = jsonDecode(fixture);
    batch['events'][0]['windows'][1]['start'] = '2027-01-01T00:04:00Z';
    await feed.refresh();
    expect(feed.status, TfrSync.invalid);
  });

  test('simple closed polygon retains coordinate order', () async {
    issue['geometry'] = {
      'type': 'Polygon',
      'coordinates': [[[-83, 35], [-82, 35], [-82, 34], [-83, 35]]],
    };
    await feed.refresh();
    final shape = feed.lastComplete!.notices.values.single.shape as TfrPolygon;
    expect(shape.ring.first.longitude, -83);
    expect(shape.ring.last.latitude, 35);
  });

  test('unplottable or missing shapes retain the text and block promotion',
      () async {
    for (final geometry in [
      null,
      {'type': 'Arc'},
      {'type': 'Circle', 'center': [0, 91], 'radiusNm': 1},
      {'type': 'Circle', 'center': [0, 0], 'radiusNm': 0},
      {'type': 'Polygon', 'coordinates': [[[0, 0], [1, 1], [2, 0]]]},
      {'type': 'Polygon', 'coordinates': [[], []]},
    ]) {
      issue['geometry'] = geometry;
      await feed.refresh();
      expect(feed.status, TfrSync.partial);
      expect(feed.lastComplete, isNull);
      expect(feed.partial!.notices.values.single.shape, isNull);
      expect(feed.reviewText, contains(issue['text']));
    }
  });

  test('unknown schedule or applicability remains incomplete', () async {
    issue['timing'] = 'unsupported';
    await feed.refresh();
    expect(feed.status, TfrSync.partial);
    expect(feed.partial!.phaseAt('SIM-001', now), TfrPhase.uncertain);
    issue['timing'] = 'fixed';
    issue['applicability'] = 'unknown';
    await feed.refresh();
    expect(feed.status, TfrSync.partial);
    expect(feed.lastComplete, isNull);
  });

  test('partial cancellation cannot replace the last complete result', () async {
    await feed.refresh();
    final prior = feed.lastComplete!;
    append({'action': 'cancel', 'id': 'SIM-001', 'text': 'SIM cancel'});
    batch['complete'] = false;
    await feed.refresh();
    expect(feed.status, TfrSync.partial);
    expect(feed.lastComplete, same(prior));
    expect(prior.phaseAt('SIM-001', now), TfrPhase.upcoming);
    batch['complete'] = true;
    batch['count'] = 3;
    await feed.refresh();
    expect(feed.status, TfrSync.partial);
    expect(feed.lastComplete!.asOf, epoch);
    batch['count'] = 2;
    await feed.refresh();
    expect(feed.lastComplete!.phaseAt('SIM-001', now), TfrPhase.cancelled);
    expect(feed.partial, isNull);
  });

  test('a new partial notice survives an older complete response', () async {
    await feed.refresh();
    append({...issue, 'id': 'SIM-NEW', 'text': 'SIM new restriction'});
    batch['complete'] = false;
    await feed.refresh();
    expect(feed.partial!.notices, contains('SIM-NEW'));
    final pending = batch;
    batch = jsonDecode(fixture);
    await feed.refresh();
    expect(feed.status, TfrSync.outOfOrder);
    batch['asOf'] = pending['asOf'];
    await feed.refresh();
    expect(feed.status, TfrSync.outOfOrder);
    expect(feed.reviewText, contains('SIM new restriction'));
    batch = pending..['complete'] = true;
    await feed.refresh();
    expect(feed.status, TfrSync.simulated);
    expect(feed.lastComplete!.notices, contains('SIM-NEW'));
  });

  test('the same event count cannot hide a missing partial notice', () async {
    await feed.refresh();
    append({...issue, 'id': 'SIM-NEW', 'text': 'SIM pending review'});
    batch['complete'] = false;
    await feed.refresh();
    expect(feed.status, TfrSync.partial);
    batch['complete'] = true;
    batch['events'][1]['id'] = 'SIM-OTHER';
    await feed.refresh();
    expect(feed.status, TfrSync.outOfOrder);
    expect(feed.partial!.notices, contains('SIM-NEW'));
    expect(feed.reviewText, contains('SIM pending review'));
    expect(feed.lastComplete!.asOf, epoch);
  });

  test('older, truncated or rewritten snapshots cannot erase a known change',
      () async {
    append({...issue, 'action': 'amend', 'upper': '6500 FT MSL'});
    await feed.refresh();
    final prior = feed.lastComplete!;
    batch = jsonDecode(fixture);
    await feed.refresh();
    expect(feed.status, TfrSync.outOfOrder);
    now = epoch.add(const Duration(minutes: 2));
    batch['asOf'] = '2026-12-31T23:47:00Z';
    await feed.refresh();
    expect(feed.status, TfrSync.outOfOrder);
    append({...issue, 'action': 'amend', 'upper': '1000 FT MSL'});
    await feed.refresh();
    expect(feed.status, TfrSync.outOfOrder);
    expect(feed.lastComplete, same(prior));
  });

  test('scope, format, future source and future publication are checked',
      () async {
    for (final edit in [
      {'scope': 'elsewhere'},
      {'format': 'live'},
      {'asOf': '2026-12-31T23:46:00Z'},
    ]) {
      batch = jsonDecode(fixture);
      batch.addAll(edit);
      await feed.refresh();
      expect(feed.lastComplete, isNull);
    }
    batch = jsonDecode(fixture);
    batch['events'][0]['issued'] = '2026-12-31T23:45:01Z';
    await feed.refresh();
    expect(feed.status, TfrSync.invalid);
  });

  test('source age reaches cutoff even without another request', () async {
    await feed.refresh();
    now = epoch.add(limit - const Duration(microseconds: 1));
    expect(feed.status, TfrSync.simulated);
    now = epoch.add(limit);
    expect(feed.status, TfrSync.stale);
    await feed.refresh();
    expect(feed.status, TfrSync.stale);
    now = epoch.subtract(const Duration(minutes: 1));
    await feed.refresh();
    expect(feed.status, TfrSync.stale);
    expect(feed.lastComplete!.asOf, epoch);
  });

  test('bad payload, transport error and timeout retain the prior journal',
      () async {
    await feed.refresh();
    final prior = feed.lastComplete;
    source = () async => '{';
    await feed.refresh();
    expect(feed.status, TfrSync.invalid);
    source = () async => throw const SocketException('fixture');
    await feed.refresh();
    expect(feed.status, TfrSync.failed);
    source = () => Completer<String>().future;
    await feed.refresh();
    expect(feed.status, TfrSync.timeout);
    expect(feed.lastComplete, same(prior));
  });

  test('late success and late failure cannot overwrite a newer request',
      () async {
    for (final fail in [false, true]) {
      final delayed = Completer<String>();
      source = () => delayed.future;
      final first = feed.refresh();
      expect(feed.status, TfrSync.loading);
      source = () async => fixture;
      await feed.refresh();
      final latest = feed.lastComplete!;
      if (fail) {
        delayed.completeError(const SocketException('fixture'));
      } else {
        delayed.complete('{}');
      }
      await first;
      expect(feed.status, TfrSync.simulated);
      expect(feed.lastComplete, same(latest));
    }
  });
}
