import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../models/chart_pack.dart';

const eastBounds = [-81.2, 35.0, -76.55, 36.2];

class EastPack {
  final Directory root;
  final Map<String, dynamic> index;
  final int bytes, count;
  bool installed = false;
  bool damaged = false;
  EastPack(this.root, this.index, this.bytes, this.count);

  Directory get live => Directory('${root.path}/east');
  Directory get staging => Directory('${root.path}/staging');
  Directory get previous => Directory('${root.path}/previous');

  static Future<EastPack?> open() async {
    try {
      final doc = jsonDecode(await rootBundle.loadString('assets/charts/nc-east.json'));
      if (doc['sourceSha256'] != ChartPack.digest ||
          doc['effective'] != ChartPack.effectiveStamp || doc['expires'] != ChartPack.expiresStamp ||
          jsonEncode(doc['bounds']) != jsonEncode(eastBounds)) return null;
      final dir = await getApplicationSupportDirectory();
      final pack = EastPack(Directory('${dir.path}/regional'), doc['tiles'], doc['bytes'], doc['count']);
      await pack.restore();
      return pack;
    } catch (_) {
      return null;
    }
  }

  Future<void> restore() async {
    if (await staging.exists()) await staging.delete(recursive: true);
    if (await previous.exists()) {
      if (!await live.exists()) {
        await previous.rename(live.path);
      } else {
        await previous.delete(recursive: true);
      }
    }
    installed = false;
    damaged = false;
    if (!await live.exists()) return;
    try {
      await compute(_verify, (live.path, index, bytes, false));
      installed = true;
    } catch (_) {
      damaged = true;
    }
  }

  Future<void> install(Stream<List<int>> input) async {
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    try {
      var received = 0;
      final sink = await File('${staging.path}/source').open(mode: FileMode.write);
      try {
        await for (final chunk in input) {
          received += chunk.length;
          if (received > bytes) throw const FormatException('Too large');
          await sink.writeFrom(chunk);
        }
      } finally {
        await sink.close();
      }
      if (received != bytes) throw const FormatException('Wrong pack length');
      await compute(_verify, (staging.path, index, bytes, true));
      if (await previous.exists()) await previous.delete(recursive: true);
      if (await live.exists()) await live.rename(previous.path);
      try {
        await staging.rename(live.path);
      } catch (_) {
        if (await previous.exists()) await previous.rename(live.path);
        rethrow;
      }
      installed = true;
      damaged = false;
      if (await previous.exists()) await previous.delete(recursive: true);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<void> remove() async {
    if (await previous.exists()) await previous.delete(recursive: true);
    if (await live.exists()) await live.rename(staging.path);
    installed = false;
    damaged = false;
    if (await staging.exists()) await staging.delete(recursive: true);
  }
}

// Only the APK's trusted index supplies filenames, lengths and expected hashes.
void _verify((String, Map<String, dynamic>, int, bool) args) {
  final (folder, index, size, extract) = args;
  final source = File('$folder/source');
  final input = extract ? source.openSync() : null;
  var total = 0;
  try {
    for (final entry in index.entries) {
      if (!RegExp(r'^(7|8|9|10|11|12)/[0-9]+/[0-9]+\.png$').hasMatch(entry.key)) {
        throw const FormatException('Invalid tile key');
      }
      final file = File('$folder/${entry.key}');
      final length = entry.value[0] as int;
      final data = input?.readSync(length) ?? file.readAsBytesSync();
      if (data.length != length || sha256.convert(data).toString() != entry.value[1]) {
        throw const FormatException('Tile mismatch');
      }
      if (extract) {
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(data);
      }
      total += length;
    }
    if (total != size || total == 0) throw const FormatException('Incomplete pack');
  } finally {
    input?.closeSync();
  }
  if (extract) source.deleteSync();
}
