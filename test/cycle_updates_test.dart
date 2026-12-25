import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:freeairway/models/chart_pack.dart';
import 'package:freeairway/services/cycle_updates.dart';

import 'package:freeairway/services/region_chart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final start=anchor.add(interval);
  final tag=tagFor(start);
  final tile=sha256.convert([42]).toString();
  final ids=['NC-East','mountains','piedmont','coast','carolina','georgia','south','valley','capital'];
  Map<String,dynamic> pack(String id) => {
    'id': id, 'name':id, 'bounds':ChartPack.bounds, 'bytes':6,
    'tiles':{for (var i=7;i<=12;i++) '$i/1/1.png':[1,tile]},
  };
  final doc={
    'effective':start.toIso8601String(), 'expires':start.add(interval).toIso8601String(),
    'sources':{for (var i=0;i<6;i++) '$i':tile},
    'tag':tag,'core':pack('core'),'southeast':expandedTag(tag),
    'regions':[
      ...ids.map(pack),
      for (final e in southeastBounds.entries)
        {...pack(e.key),'bounds':e.value,'release':expandedTag(tag)},
    ],
  };
  test('cycle flips exactly at 0901Z and skips missed cycles', () {
    expect(tag,'vfr-20270218');
    expect(cycleStart(start.subtract(const Duration(seconds:1))),anchor);
    expect(cycleStart(start),start);
    expect(cycleStart(start.add(const Duration(days:115))),start.add(interval*2));
    for(final bad in [
      {...doc,'tag':'other'},
      {...doc,'southeast':'se218-20000101'},
      {...doc,'regions':ids.map(pack).toList()},
      {...doc,'regions':[]},
      {...doc,'expires':start.toIso8601String()},
      {...doc,'core':{...pack('core'),'tiles':{'../bad':[6,tile]}}},
    ]) {
      expect(()=>Edition.parse(Directory.systemTemp,tag,jsonEncode(bad)),throwsFormatException);
    }
  });

  test('legacy editions still restore with original pack URLs', () {
    final legacy = {...doc,'regions':ids.map(pack).toList()}..remove('southeast');
    final old = Edition.parse(Directory.systemTemp,tag,jsonEncode(legacy));
    expect(old.regions, hasLength(9));
    expect(old.regions.every((r) => r.tag == tag), isTrue);
  });

  test('Wi-Fi only, interrupted transfer, retry, atomic switch and offline restore', () async {
    final dir=await Directory.systemTemp.createTemp();
    addTearDown(()=>dir.delete(recursive:true));
    final raw=jsonEncode(doc);
    var fail=true;
    final requests=<String>[];
    final previous=Edition.parse(dir,tag,raw).regions;
    previous.first.store.installed=true;
    previous.firstWhere((p) => p.id == 'tennessee').store.installed = true;
    final base=ChartPack.edition(anchor,start,null,{});
    CycleUpdates make(ConnectivityResult type, {int? free}) => CycleUpdates(
      readSpace: () async => free,
      clock:()=>start,testRoot:dir,
      testNetwork:Stream.value([type]).asBroadcastStream(),
      clientFactory:()=>MockClient((req) async {
        final name=req.url.pathSegments.last;
        requests.add(name);
        if (name.startsWith('catalog.') || name == 'tennessee.fapack') {
          expect(req.url.pathSegments, contains(expandedTag(tag)));
        } else {
          expect(req.url.pathSegments, contains(tag));
        }
        if (name=='catalog.json') return http.Response(raw,200);
        if (name=='catalog.sha256') return http.Response(sha256.convert(utf8.encode(raw)).toString(),200);
        if (fail && name=='tennessee.fapack') return http.Response('partial',503);
        return http.Response.bytes(List.filled(6,42),200);
      }),
    );
    await make(ConnectivityResult.mobile).check(base,previous);
    expect(requests,isEmpty);
    final full=make(ConnectivityResult.wifi, free: 0);
    await full.check(base,previous);
    expect(full.status, contains("previous edition retained"));
    expect(requests.where((s) => s.endsWith(".fapack")), isEmpty);
    expect(previous.first.store.installed, isTrue);
    expect(full.current, isNull);
    final update=make(ConnectivityResult.wifi);
    await update.check(base,previous);
    expect(update.current,isNull);
    expect(await File('${dir.path}/active').exists(),isFalse);
    expect(previous.first.store.installed,isTrue);
    fail=false;
    await make(ConnectivityResult.wifi).check(base,previous);
    final offline=make(ConnectivityResult.none);
    await offline.restore();
    expect(offline.current!.chart.effective,start);
    expect(offline.current!.regions.where((p)=>p.store.installed).map((p) => p.id), unorderedEquals(['NC-East','tennessee']));
    expect(requests.where((s)=>s=='core.fapack'),hasLength(1));
    expect(requests, isNot(contains('coast.fapack')));
    expect(requests.where((s) => s == 'tennessee.fapack'),hasLength(2));
    expect(offline.current!.regions.any((p) => p.importOnly), isFalse);
    final n=requests.length;
    await offline.check(offline.current!.chart,offline.current!.regions,manual:true);
    expect(requests.length,n);
  });
}
