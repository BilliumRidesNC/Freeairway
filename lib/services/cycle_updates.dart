import 'chart_storage.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/chart_pack.dart';
import 'east_pack.dart';
import 'region_chart.dart';

const interval = Duration(days: 56);
final anchor = DateTime.parse(ChartPack.effectiveStamp);
DateTime cycleStart(DateTime now) => anchor.add(interval * (now.toUtc().difference(anchor).inSeconds / interval.inSeconds).floor());
String tagFor(DateTime date) => 'vfr-${date.toUtc().toIso8601String().substring(0,10).replaceAll("-","")}';

String expandedTag(String tag) => tag.replaceFirst('vfr-', 'se218-');

class Edition {
  final DateTime start;
  final RegionChart core;
  final List<RegionChart> regions;
  Edition(this.start, this.core, this.regions);

  ChartPack get chart => ChartPack.edition(start, start.add(interval), core.store.live.path,
    core.store.index.keys.map((s) => 'assets/charts/tiles/$s').toSet());

  static Edition parse(Directory dir, String tag, String raw) {
    final doc = jsonDecode(raw);
    final start = DateTime.parse(doc['effective']).toUtc();
    if (doc['tag'] != tag || tagFor(start) != tag || start != cycleStart(start) ||
        !start.isAfter(anchor) || DateTime.parse(doc['expires']) != start.add(interval) ||
        (doc['sources'] as Map).length != 6) throw const FormatException('Invalid chart cycle');
    final ids = {'core','NC-East','mountains','piedmont','coast','carolina','georgia','south','valley','capital'};
    final expanded = doc['southeast'] != null;
    if (expanded) {
      if (doc['southeast'] != expandedTag(tag)) throw const FormatException('Mismatched release');
      ids.addAll(southeastBounds.keys);
    }
    RegionChart read(dynamic item) {
      final id = item['id'] as String;
      final size = item['bytes'] as int;
      final tiles = item['tiles'] as Map<String,dynamic>;
      final b = (item['bounds'] as List).map((v) => (v as num).toDouble()).toList();
      if (!ids.remove(id) || size <= 0 || size > 350*1024*1024 || b.length != 4 ||
          b[0] < -90 || b[2] > -70 || b[1] < 25 || b[3] > 45 ||
          b[0]>=b[2] || b[1]>=b[3] || (id=='core' && !listEquals(b,ChartPack.bounds))) {
        throw const FormatException('Unexpected region');
      }
      final extra = southeastBounds[id];
      if ((extra != null && (!listEquals(b, extra) || item['release'] != expandedTag(tag))) ||
          (extra == null && item['release'] != null)) {
        throw const FormatException('Pack and release do not match');
      }
      final zooms = <int>{};
      var total = 0;
      final key = RegExp(r'^(7|8|9|10|11|12)/[0-9]+/[0-9]+\.png$');
      final hash = RegExp(r'^[a-f0-9]{64}$');
      for (final e in tiles.entries) {
        final m = key.firstMatch(e.key);
        final n = e.value[0] as int;
        if (m==null || n<1 || n>1048576 || !hash.hasMatch(e.value[1])) throw const FormatException('Invalid tile');
        total += n;
        zooms.add(int.parse(m[1]!));
      }
      if (total!=size || zooms.length!=6) throw const FormatException('Incomplete region');
      return RegionChart(item['name'] ?? 'Charlotte',id,extra == null ? tag : expandedTag(tag),b,
          EastPack(Directory('${dir.path}/$id'),tiles,size,item['count'] ?? 0));
    }
    final core=read(doc['core']);
    final regions=(doc['regions'] as List).map(read).toList();
    if (ids.isNotEmpty || core.id!='core') throw const FormatException('Missing regions');
    return Edition(start,core,regions);
  }
}

class CycleUpdates extends ChangeNotifier {
  final DateTime Function() clock;
  final http.Client Function() clientFactory;
  http.Client? _active;
  void cancelPending() => _active?.close();
  final Directory? testRoot;
  final Stream<List<ConnectivityResult>>? testNetwork;
  final Future<int?> Function() readSpace;
  CycleUpdates({this.readSpace = availableBytes, DateTime Function()? clock, http.Client Function()? clientFactory, this.testRoot, this.testNetwork}) : clock=clock ?? DateTime.now, clientFactory=clientFactory ?? http.Client.new;
  bool enabled=true, busy=false, managing=false;
  String status='Automatic checks while open • Wi-Fi only';
  DateTime? retry;
  Edition? current;
  late final prefs=SharedPreferencesAsync();
  Future<Directory> get root async => testRoot ?? Directory('${(await getApplicationSupportDirectory()).path}/vfr');
  void report(String value) { status=value; notifyListeners(); }

  Future<void> toggle(bool value) async {
    await prefs.setBool('vfr.auto',value);
    enabled=value;
    retry=null;
    report(value ? 'Automatic updates enabled' : 'Automatic updates paused');
  }

  Future<void> restore() async {
    if (testRoot==null) enabled=await prefs.getBool('vfr.auto') ?? true;
    if (!enabled) status = 'Automatic updates paused';
    final folder=await root;
    final pointer=File('${folder.path}/active');
    if (!await pointer.exists()) return;
    final tag=await pointer.readAsString();
    if (!RegExp(r'^vfr-[0-9]{8}$').hasMatch(tag)) throw const FormatException();
    final dir=Directory('${folder.path}/$tag');
    final raw=await File('${dir.path}/catalog.json').readAsString();
    final expected=await File('${dir.path}/catalog.sha256').readAsString();
    if (sha256.convert(utf8.encode(raw)).toString()!=expected) throw const FormatException();
    final edition=Edition.parse(dir,tag,raw);
    await edition.core.store.restore();
    if (!edition.core.store.installed) throw const FormatException('Core unavailable');
    for (final p in edition.regions) {
      await p.store.restore();
    }
    current=edition;
    // Reclaim superseded downloads only after a successful cold start.
    if (testRoot==null && !edition.regions.any((p)=>p.store.damaged)) {
      try {
        await for (final entry in folder.list(followLinks:false)) {
          if (entry is Directory && RegExp(r'^vfr-[0-9]{8}$').hasMatch(entry.path.split('/').last)
              && entry.path.compareTo(dir.path)<0) await entry.delete(recursive:true);
        }
        final old=Directory('${folder.parent.path}/regional');
        if (await old.exists()) await old.delete(recursive:true);
      } on FileSystemException { /* Retry cleanup on next launch. */ }
    }
  }

  Future<void> check(ChartPack base,List<RegionChart> packs,{bool manual=false}) async {
    final now=clock().toUtc();
    if (busy || managing || (!manual && (!enabled || (retry?.isAfter(now) ?? false)))) return;
    if (now.isBefore(base.expires)) {
      if (manual) report(now.isBefore(base.effective) ? 'Check device date • edition not yet effective' :
          'Current on the 56-day schedule • next ${base.endLabel}');
      return;
    }
    final managed = packs.where((p) => !p.importOnly).toList();
    final requiredIds = {'NC-East','mountains','piedmont','coast','carolina','georgia','south','valley','capital'};
    final installedIds = managed.map((p) => p.id).toSet();
    if (installedIds.length != managed.length ||
        !(setEquals(installedIds, requiredIds) ||
          setEquals(installedIds, {...requiredIds, ...southeastBounds.keys}))) {
      report('Chart catalog unavailable • retry after restart');
      return;
    }
    busy=true;
    retry=now.add(const Duration(hours: 2));
    final client=clientFactory();
    _active=client;
    StreamSubscription<List<ConnectivityResult>>? subscription;
    try {
      report('Checking Wi-Fi…');
      final network=Connectivity();
      final initial = testNetwork == null ? await network.checkConnectivity() : await testNetwork!.first;
      if (!initial.contains(ConnectivityResult.wifi)) {
        retry=now.add(const Duration(minutes: 5));
        report('Waiting for Wi-Fi • previous edition retained');
        return;
      }
      subscription=(testNetwork ?? network.onConnectivityChanged).listen((types) {
        if (!types.contains(ConnectivityResult.wifi)) client.close();
      });
      final start=cycleStart(now);
      final tag=tagFor(start);
      final folder=await root;
      final dir=Directory('${folder.path}/$tag');
      if (await File('${folder.path}/active').exists()) {
        final saved=await File('${folder.path}/active').readAsString();
        if (saved.compareTo(tag)>0) throw const FormatException();
      }
      report('Checking for a verified edition…');
      Future<String> fetch(String file,int limit) async {
        final url=Uri.https('github.com','/BilliumRidesNC/Freeairway/releases/download/${expandedTag(tag)}/$file');
        final response=await client.send(http.Request('GET',url)).timeout(const Duration(seconds:30));
        if (response.statusCode==404) throw const HttpException('Pending');
        if (response.statusCode!=200) throw const FormatException();
        final data=BytesBuilder(copy:false);
        await for (final part in response.stream.timeout(const Duration(seconds:30))) {
          if (data.length+part.length>limit) throw const FormatException();
          data.add(part);
        }
        return utf8.decode(data.takeBytes());
      }
      final digest=(await fetch('catalog.sha256',128)).trim();
      final raw=await fetch('catalog.json',8388608);
      if (sha256.convert(utf8.encode(raw)).toString()!=digest) throw const FormatException();
      final edition=Edition.parse(dir,tag,raw);
      if (!edition.regions.map((p) => p.id).toSet().containsAll(southeastBounds.keys)) {
        throw const FormatException('Incomplete Southeast edition');
      }
      await dir.create(recursive:true);
      final selected=managed.where((p)=>p.store.installed || p.store.damaged).map((p)=>p.id).toSet();
      for (final p in [edition.core,...edition.regions]) {
        if (p!=edition.core && !selected.contains(p.id)) {
          if (await p.store.root.exists()) await p.store.root.delete(recursive:true);
          continue;
        }
        report('Updating ${p.name}…');
        await p.store.restore();
        if (!p.store.installed) {
          final free = await readSpace();
          final need = installBudget(p.store.bytes, p.store.index.length);
          if (free != null && free < need) {
            report('Free another ${size(need - free)} for ${p.name} • previous edition retained');
            return;
          }
          await p.download(client, (_) {});
        }
      }
      if (cycleStart(clock())!=start) throw const FormatException();
      await activate(dir,raw,digest);
      current=edition;
      report('Updated • ${edition.chart.dateLabel}');
    } on HttpException {
      report('New edition pending • previous edition retained');
    } catch (_) {
      report('Update incomplete • check Wi-Fi and storage. Previous edition retained.');
    } finally {
      await subscription?.cancel();
      _active=null;
      client.close();
      busy=false;
      notifyListeners();
    }
  }
}

Future<void> activate(Directory dir,String raw,String digest) async {
  await File('${dir.path}/catalog.json').writeAsString(raw,flush:true);
  await File('${dir.path}/catalog.sha256').writeAsString(digest,flush:true);
  final next=File('${dir.parent.path}/next');
  await next.writeAsString(dir.path.split('/').last,flush:true);
  await next.rename('${dir.parent.path}/active');
}
