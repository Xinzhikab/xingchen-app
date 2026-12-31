import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';

import 'fixtures.dart';

void main() {
  late Directory temp, root;
  late ThemePackStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('packs-test-');
    root = Directory('${temp.path}/theme_packs');
    store = ThemePackStore(root: root);
  });
  tearDown(() async => temp.delete(recursive: true));
  test('制作模板可直接导入，明暗各覆盖全部槽位', () async {
    // CI can also feed this test the ZIP produced by scripts/pack_theme.py.
    final fixture = Platform.environment['XINGCHEN_THEME_TEMPLATE_ZIP'];
    final template = Directory('../themes/TEMPLATE');
    final archive = Archive();
    if (fixture == null) {
      for (final file in template.listSync(recursive: true).whereType<File>()) {
        if (file.path.endsWith('README.md')) continue;
        final name = file.path
            .substring(template.path.length + 1)
            .replaceAll(Platform.pathSeparator, '/');
        archive.add(ArchiveFile.bytes(name, file.readAsBytesSync()));
      }
    }
    final pack = fixture == null
        ? await store.importFromZipBytes(ZipEncoder().encodeBytes(archive))
        : await store.importFromZipFile(File(fixture));
    expect(pack.preview!.existsSync(), isTrue);
    for (final b in Brightness.values) {
      final resolved = pack.manifest.resolve(b, files: pack.files);
      expect(resolved.assets.keys, unorderedEquals(themePackSlots));
      expect(resolved.asset('home_bg')!.parent.path, endsWith(b.name));
      expect(resolved.applyToThemeData(ThemeData(brightness: b)).brightness, b);
    }
  });
  test('静态 PNG、JPEG、VP8、VP8L、VP8X 可用，超限及动画包不覆盖生效主题', () async {
    final png = File('../themes/TEMPLATE/preview.png').readAsBytesSync();
    final jpeg = base64Decode(
      '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AJ/AB//Z',
    );
    final vp8 = base64Decode(
      'UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoBAAEAAUAmJaQAA3AA/v02aAA=',
    );
    final vp8l = base64Decode(
      'UklGRhoAAABXRUJQVlA4TA4AAAAvAAAAAAcQEf0PRET/Aw==',
    );
    final vp8x = base64Decode(
      'UklGRkIAAABXRUJQVlA4WAoAAAAgAAAAAAAAAAAASUNDUAQAAAB0ZXN0VlA4IBgAAAAwAQCdASoBAAEAAUAmJaQAA3AA/v02aAA=',
    );
    final apng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAACGFjVEwAAAACAAAAAPONk3AAAAAaZmNUTAAAAAAAAAABAAAAAQAAAAAAAAAAAAAD6AAA38yyQAAAAAxJREFUeJxjYGBgAAAABAAB9hc4VQAAABpmY1RMAAAAAQAAAAEAAAABAAAAAAAAAAAAAAPoAABEv1iUAAAAEGZkQVQAAAACeJxj+P//PwAF/gL+bdlpoAAAAABJRU5ErkJggg==',
    );
    final anim = base64Decode(
      'UklGRpQAAABXRUJQVlA4WAoAAAACAAAAAAAAAAAAQU5JTQYAAAAAAAAAAABBTk1GMAAAAAAAAAAAAAAAAAAAAAAAAAJWUDggGAAAADABAJ0BKgEAAQABQCYlpAADcAD+/TZoAEFOTUYwAAAAAAAAAAAAAAAAAAAAAAAAAFZQOCAYAAAANAEAnQEqAQABAAAAJiWkAANwAP789AAA',
    );
    final pack = await store.importFromZipBytes(
      makeZip(
        extra: [
          ArchiveFile.bytes('preview.png', png),
          ArchiveFile.bytes('a.jpeg', jpeg),
          ArchiveFile.bytes('b.webp', vp8),
          ArchiveFile.bytes('c.webp', vp8l),
          ArchiveFile.bytes('d.webp', vp8x),
        ],
      ),
    );
    await store.setActive(pack.id);
    final c = ThemePackController(store: store);
    addTearDown(c.dispose);
    await c.initialize();
    final path = File('${temp.path}/bad.zip');
    for (final entry in {
      'wide.png': png..[18] = 0x11,
      'wide.jpg': jpeg..[165] = 0x11,
      'wide.webp': vp8..[27] = 0x11,
      'lossless.webp': vp8l..[22] = 0x10,
      'canvas.webp': vp8x..[25] = 0x10,
      'animation.png': apng,
      'animation.webp': anim,
      'chunk.webp': Uint8List.fromList(anim)..[20] = 0,
      'short.jpg': Uint8List(1),
    }.entries) {
      path.writeAsBytesSync(
        makeZip(extra: [ArchiveFile.bytes(entry.key, entry.value)]),
      );
      await expectLater(
        c.importLocalZip(path.path),
        throwsFormatException,
        reason: entry.key,
      );
      expect(c.activePack!.fingerprint, pack.fingerprint);
      expect(await store.activeId, pack.id);
      expect((await store.installed()).single.fingerprint, pack.fingerprint);
    }
  });

  test('旧版本保存的大图即使摘要匹配，重启也会清除激活记录', () async {
    final pack = await store.importFromZipBytes(makeZip());
    await store.setActive(pack.id);
    final large = File('../themes/TEMPLATE/preview.png').readAsBytesSync()
      ..[18] = 0x11;
    File('${root.path}/tide/bg.png').writeAsBytesSync(large);
    final hashes = {
      'bg.png': sha256.convert(large).toString(),
      'theme.json': sha256
          .convert(pack.files['theme.json']!.readAsBytesSync())
          .toString(),
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      ThemePackStore.indexKey,
      jsonEncode({
        'tide': sha256.convert(utf8.encode(jsonEncode(hashes))).toString(),
      }),
    );
    final restored = ThemePackController(store: store);
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.activePack, isNull);
    expect(restored.installed, isEmpty);
    expect(await store.activeId, isNull);
  });
  test('非法路径、链接、非白名单、重复大小写全部拦截并清理', () async {
    for (final file in [
      for (final n in [
        '../bad.png',
        '/root.png',
        r'C:\bad.png',
        'x/../y.png',
        'a//b.jpg',
        'evil.js',
        'a:b.svg',
        'xpng',
        'THEME.json',
      ])
        ArchiveFile.string(n, 'bad'),
      ArchiveFile.symlink('link.png', '../target'),
    ]) {
      await expectLater(
        store.importFromZipBytes(makeZip(extra: [file])),
        throwsA(isA<Exception>()),
        reason: file.name,
      );
      expect(root.listSync(), isEmpty);
    }
    expect(File('${temp.path}/bad.png').existsSync(), isFalse);
    await expectLater(store.deletePack('..'), throwsFormatException);
    expect(temp.existsSync(), isTrue);
  });
  test('数量、单图、总大小限制在解码图片前生效', () async {
    await expectLater(
      store.importFromZipBytes(
        makeZip(
          extra: [
            for (var i = 0; i < 200; i++) ArchiveFile.string('$i.png', 'x'),
          ],
        ),
      ),
      throwsFormatException,
    );
    for (final count in [1, 5]) {
      final data = makeZip(
        extra: [
          for (var i = 0; i < count; i++) ArchiveFile.string('$i.png', 'x'),
        ],
      );
      final view = ByteData.sublistView(data);
      final headers = ZipDirectory().headers(InputMemoryStream(data)).toList();
      var pos = view.getUint32(data.length - 6, Endian.little);
      for (final header in headers) {
        if (header.filename.endsWith('png')) {
          view.setUint32(
            pos + 24,
            12 * 1024 * 1024 + (count == 1 ? 1 : 0),
            Endian.little,
          );
        }
        pos +=
            46 +
            view.getUint16(pos + 28, Endian.little) +
            view.getUint16(pos + 30, Endian.little) +
            view.getUint16(pos + 32, Endian.little);
      }
      await expectLater(store.importFromZipBytes(data), throwsFormatException);
    }
    expect(root.listSync(), isEmpty);
  });
  test('CRC 不匹配与虚报解压大小均会中止安装', () async {
    for (final offset in [16, 24]) {
      final data = makeZip();
      final view = ByteData.sublistView(data);
      final central = view.getUint32(data.length - 6, Endian.little);
      view.setUint32(central + offset, 1, Endian.little);
      await expectLater(
        store.importFromZipBytes(data),
        throwsA(isA<Exception>()),
      );
      expect(root.listSync(), isEmpty);
    }
  });
  test('中途退出后按上次提交的摘要恢复备份', () async {
    final first = await store.importFromZipBytes(makeZip());
    final dir = first.files['theme.json']!.parent;
    await dir.rename('${root.path}/.old-tide');
    await dir.create();
    await File('${dir.path}/theme.json')
        .writeAsString(jsonEncode({...fields, 'version': '2.0'}));
    expect((await store.installed()).single.manifest.version, '1.0');
    expect(root.listSync().length, 1);
    expect(first.files['theme.json']!.existsSync(), isTrue);
  });
  test('损坏清单和异常压缩数据不能覆盖旧包', () async {
    final previous = await store.importFromZipBytes(makeZip());
    final bad = ZipEncoder().encodeBytes(
      Archive()..add(ArchiveFile.string('theme.json', '{')),
    );
    for (final bytes in [
      bad,
      makeZip(values: {'mode': 'bad'}),
      Uint8List(10),
    ]) {
      await expectLater(
        store.importFromZipBytes(bytes),
        throwsA(isA<Exception>()),
      );
      expect(
        (await store.installed()).single.fingerprint,
        previous.fingerprint,
      );
      expect(root.listSync().length, 1);
    }
    final replacement = await store.importFromZipBytes(
      makeZip(values: {'version': '2.0'}),
    );
    expect(replacement.manifest.version, '2.0');
    expect(root.listSync().length, 1);
  });
  test('商店备用清单、相对 URL 与流式进度', () async {
    final zip = makeZip();
    final requests = <http.BaseRequest>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == indexUrl.path &&
          request.url.queryParameters.containsKey('_ts')) {
        return http.Response('', 503);
      }
      if (request.url.path.endsWith('zip')) {
        return http.Response.bytes(zip, 200);
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'schemaVersion': 1,
            'themes': [row(zip)],
          }),
        ),
        200,
      );
    });
    final s = ThemePackStore(
      root: root,
      indexUrl: indexUrl,
      fallbackUrl: indexUrl.resolve('/main/index.json'),
      client: client,
    );
    final theme = (await s.fetchIndex()).single;
    expect(theme.url.path, '/main/tide.zip');
    final progress = <double>[];
    await s.downloadAndInstall(theme, onProgress: progress.add);
    expect(progress.last, 1);
    expect(requests.length, 3);
    final indexRequests = requests
        .where((request) => request.url.path.endsWith('index.json'))
        .toList();
    expect(indexRequests, hasLength(2));
    for (final request in indexRequests) {
      expect(request.url.queryParameters['_ts'], isNotNull);
      expect(request.headers['cache-control'], 'no-cache');
      expect(request.headers['pragma'], 'no-cache');
    }
    expect((await s.installed()).single.id, 'tide');
  });
  test('SHA 不符、条目冒用和取消均不改动旧包', () async {
    final old = await store.importFromZipBytes(makeZip());
    final zip = makeZip(values: {'name': '新版'});
    final s = ThemePackStore(
      root: root,
      client: MockClient((_) async => http.Response.bytes(zip, 200)),
    );
    for (final override in [
      {'sha256': '0' * 64},
      {'id': 'different'},
      {'version': '2'},
    ]) {
      await expectLater(
        s.downloadAndInstall(
          ThemeStoreItem.fromJson({...row(zip), ...override}, indexUrl),
        ),
        throwsFormatException,
      );
    }
    final cancel = ThemeDownload();
    await expectLater(
      s.downloadAndInstall(
        item(zip),
        download: cancel,
        onProgress: (_) => cancel.cancel(),
      ),
      throwsA(isA<http.RequestAbortedException>()),
    );
    expect((await s.installed()).single.fingerprint, old.fingerprint);
    expect(root.listSync().length, 1);
  });
  test('本地 xctheme 导入、激活、重启、热切换、删除', () async {
    final path = File('${temp.path}/tide.xctheme')
      ..writeAsBytesSync(
        makeZip(
          values: {
            'mode': 'light',
            'colors': {'primary': '#0088cc'},
          },
        ),
      );
    final c = ThemePackController(store: store);
    var changes = 0;
    c.addListener(() => changes++);
    await c.importLocalZip(path.path);
    expect(c.activeId, 'tide');
    expect(c.themeModeOverride, ThemeMode.light);
    expect(
      c.resolve(Brightness.light).colors['primary'],
      const Color(0xff0088cc),
    );
    final restored = ThemePackController(store: store);
    await restored.initialize();
    expect(restored.activeId, 'tide');
    await c.resetToDefault();
    expect(c.resolve(Brightness.light).manifest, isNull);
    await c.applyPack('tide');
    await c.deletePack('tide');
    expect(c.activeId, isNull);
    expect(await store.activeId, isNull);
    expect(c.installed, isEmpty);
    expect(root.listSync(), isEmpty);
    expect(changes, greaterThanOrEqualTo(4));
    c.dispose();
    restored.dispose();
  });
  for (final missing in [true, false]) {
    test('激活包${missing ? '缺失' : '损坏'}时启动安全回落', () async {
      final pack = await store.importFromZipBytes(makeZip());
      await store.setActive(pack.id);
      final manifest = pack.files['theme.json']!;
      if (missing) {
        manifest.deleteSync();
      } else {
        manifest.writeAsStringSync(jsonEncode({...fields, 'name': '已损坏'}));
      }
      final c = ThemePackController(store: store);
      await c.initialize();
      expect(c.activePack, isNull);
      expect(await store.activeId, isNull);
      expect(c.resolve(Brightness.dark).assets, isEmpty);
      c.dispose();
    });
  }
  test('商店覆盖正在使用的主题时自动热切换，后续失败保持原版', () async {
    final old = await store.importFromZipBytes(makeZip());
    await store.setActive(old.id);
    final next = makeZip(
      values: {
        'version': '2.0',
        'mode': 'dark',
        'colors': {'primary': '#996633'},
      },
    );
    var fail = false;
    final c = ThemePackController(
      store: ThemePackStore(
        root: root,
        client: MockClient(
          (_) async =>
              fail ? http.Response('', 500) : http.Response.bytes(next, 200),
        ),
      ),
    );
    await c.initialize();
    expect(c.resolve(Brightness.dark).colors, isEmpty);
    final update = ThemeStoreItem.fromJson({
      ...row(next),
      'version': '2.0',
      'mode': 'dark',
    }, indexUrl);
    await c.downloadAndInstall(update);
    expect(c.themeModeOverride, ThemeMode.dark);
    expect(
      c.resolve(Brightness.dark).colors['primary'],
      const Color(0xff996633),
    );
    fail = true;
    await expectLater(
      c.downloadAndInstall(update),
      throwsA(isA<HttpException>()),
    );
    expect(c.activeId, old.id);
    expect(c.activePack!.manifest.version, '2.0');
    expect(c.busy, isFalse);
    expect(c.downloadingId, isNull);
    c.dispose();
  });
}
