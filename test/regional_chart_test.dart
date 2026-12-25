import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freeairway/models/chart_pack.dart';
import 'package:freeairway/services/east_pack.dart';

void main() {
  test('eastward coverage changes only when enabled', () {
    expect(ChartPack.viewNotice(35.4,-77.5,35.7,-77.2), startsWith('OUTSIDE'));
    expect(ChartPack.viewNotice(35.4,-77.5,35.7,-77.2,bounds: eastBounds), startsWith('Inside'));
    expect(ChartPack.viewNotice(35.4,-78.6,35.7,-78.4,bounds: eastBounds), startsWith('Inside'));
    expect(ChartPack.viewNotice(35.4,-77.5,35.7,-76.4,bounds: eastBounds), startsWith('PARTIAL'));
  });

  test('install, reject incomplete or wrong files, recover, detect damage and remove', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    const key = '8/14/20.png';
    final bytes = [7, 8, 9];
    final index = <String,dynamic>{key: [3,sha256.convert(bytes).toString()]};
    final pack = EastPack(root,index,3,1);
    await pack.install(Stream.value(bytes));
    expect(pack.installed,isTrue);
    for (final bad in [[1,2], [7,8,0], [7,8,9,0]]) {
      await expectLater(pack.install(Stream.value(bad)), throwsFormatException);
      expect(await File('${pack.live.path}/$key').readAsBytes(),bytes);
    }
    await expectLater(pack.install(Stream<List<int>>.error(const FileSystemException('interrupted'))),
        throwsA(isA<FileSystemException>()));
    expect(await pack.staging.exists(), isFalse);
    expect(await File('${pack.live.path}/$key').readAsBytes(), bytes);
    await pack.live.rename(pack.previous.path);
    await pack.staging.create();
    await pack.restore();
    expect(pack.installed,isTrue);
    await File('${pack.live.path}/$key').writeAsBytes([2]);
    await pack.restore();
    expect(pack.installed,isFalse);
    expect(pack.damaged,isTrue);
    await pack.remove();
    expect(await pack.live.exists(),isFalse);
  });

  final source = File('NC-East.fapack');
  test('real FAA extension installs, verifies after restart and removes', () async {
    final doc = jsonDecode(await File('assets/charts/nc-east.json').readAsString());
    expect(doc['bounds'], eastBounds);
    expect(doc['sourceSha256'],ChartPack.digest);
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    EastPack create() => EastPack(root, doc['tiles'], doc['bytes'], doc['count']);
    await create().install(source.openRead());
    final reopened = create();
    await reopened.restore();
    expect(reopened.installed,isTrue);
    await reopened.remove();
    expect(reopened.installed,isFalse);
  }, skip: !source.existsSync());
}
