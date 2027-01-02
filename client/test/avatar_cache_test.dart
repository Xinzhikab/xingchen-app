import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/profile/avatar_cache.dart';
import 'package:xingchen/profile_sync_service.dart';

const path = '/api/avatars/01234567-1234-abcd-1234-0123456789ab.png';
final first = Uri.parse('https://example.test:8443/admin');
final other = Uri.parse('https://example.test/admin');
final next = path.replaceFirst('01234567', '11234567');
final bytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late List<Uri> calls;
  late Future<Uint8List> Function(Uri) response;
  AvatarCache open({int limit = 100}) => AvatarCache(
    directory: () async => dir,
    maxEntries: limit,
    download: (uri, origin) async {
      expect(uri.origin, origin.origin);
      calls.add(uri);
      return response(uri);
    },
  );
  File file(Uri uri) => File(
    '${dir.path}/xingchen_avatars/${sha256.convert(utf8.encode(uri.toString()))}',
  );
  Map member(String? url, [String username = 'alice']) => {
    'username': username,
    'avatarUrl': url,
  };
  Future<void> sync(AvatarCache cache, List<Map> members, [Uri? origin]) =>
      cache.syncMembers(origin ?? first, members, current: () => true);
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('avatar-test-');
    calls = [];
    response = (_) async => bytes;
  });
  tearDown(() => dir.delete(recursive: true));

  test('相对和绝对地址归一化，跨进程命中，换图和清空仅淘汰对应服务器文件', () async {
    final url = first.resolve(path);
    final second = first.resolve(next);
    final remote = other.resolve(path);
    final cache = open();
    await sync(cache, [member(path)]);
    expect(await file(url).readAsBytes(), bytes);
    await sync(cache, [member(path)], other);
    final cold = open();
    await sync(cold, [member(url.toString())]);
    expect(await cold.load(url, first), bytes);
    expect(calls, [url, remote]);
    await sync(cold, [member(next)]);
    expect(await file(url).exists(), isFalse);
    expect(await file(second).exists(), isTrue);
    await sync(open(), [member(null)]);
    expect(await file(second).exists(), isFalse);
    expect(await file(remote).exists(), isTrue);
    expect(calls, [url, remote, second]);
  });

  test('共享地址只请求一次，最后一人换图后才删除，离线用户不预拉', () async {
    final cache = open();
    await sync(cache, [
      member(path),
      member(path, 'bob'),
      {...member(next, 'away'), 'online': false},
    ]);
    await sync(cache, [member(null)]);
    expect(await file(first.resolve(path)).exists(), isTrue);
    await sync(cache, [member(null, 'bob')]);
    expect(await file(first.resolve(path)).exists(), isFalse);
    expect(calls, [first.resolve(path)]);
  });

  test('明确下发的离线名单也预热，重复头像只读取一次', () async {
    final cache = open();
    final offline = [
      {...member(path), 'online': false, 'isOnline': false},
    ];
    await cache.syncMembers(
      first,
      [],
      offlineMembers: offline,
      current: () => true,
    );
    expect(await open().load(first.resolve(path), first), bytes);
    expect(calls, [first.resolve(path)]);
  });

  test('拒绝异源、非 HTTPS、查询参数及越界路径，失败、超限和损坏图片不落盘', () async {
    final cache = open();
    final uri = first.resolve(path);
    for (final invalid in [
      other.resolve(path),
      uri.replace(scheme: 'http'),
      uri.replace(query: 'v=1'),
      first.resolve('/api/profile'),
    ]) {
      expect(() => cache.load(invalid, first), throwsFormatException);
    }
    expect(calls, isEmpty);
    for (final failure in [
      const HttpException('401'),
      Uint8List(avatarByteLimit + 1),
      Uint8List(10),
    ]) {
      response = (_) async => failure is Uint8List ? failure : throw failure;
      await sync(cache, [member(path)]);
      expect(await file(uri).exists(), isFalse);
      expect(
        await File('${dir.path}/xingchen_avatars/members.json').readAsString(),
        '{}',
      );
    }
    response = (_) async => bytes;
    await sync(cache, [member(path)]);
    expect(calls, hasLength(4));
    expect(await file(uri).readAsBytes(), bytes);
  });

  test('磁盘图片截断时并发读取只重试一次，修复后保持成员关联', () async {
    final uri = first.resolve(path);
    await sync(open(), [member(path)]);
    await file(uri).writeAsBytes(bytes.sublist(0, 40));
    final cache = open();
    calls.clear();
    await Future.wait([cache.load(uri, first), cache.load(uri, first)]);
    expect(await open().load(uri, first), bytes);
    expect(calls, [uri]);
    await sync(open(), [member(null)]);
    expect(await file(uri).exists(), isFalse);
  });

  test('磁盘和网络图片都损坏时删除坏文件且不循环请求', () async {
    final uri = first.resolve(path);
    final cache = open();
    await cache.load(uri, first);
    await file(uri).writeAsBytes(Uint8List(20));
    calls.clear();
    response = (_) async => Uint8List(10);
    await expectLater(cache.load(uri, first), throwsA(anything));
    expect(calls, [uri]);
    expect(await file(uri).exists(), isFalse);
  });

  test('并发加载合并，旧图迟到不会重新落盘，文件数有上限', () async {
    final cache = open(limit: 1);
    final started = Completer<void>();
    final delayed = Completer<Uint8List>();
    response = (uri) async {
      if (uri.path != path) return bytes;
      started.complete();
      return delayed.future;
    };
    final warming = sync(cache, [member(path)]);
    await started.future;
    final visible = cache.load(first.resolve(path), first);
    await sync(cache, [member(next)]);
    delayed.complete(bytes);
    await warming;
    await visible;
    expect(calls, hasLength(2));
    expect(await file(first.resolve(path)).exists(), isFalse);
    expect(await file(first.resolve(next)).exists(), isTrue);
    await cache.load(other.resolve(next), other);
    expect(await file(first.resolve(next)).exists(), isFalse);
    expect(await file(other.resolve(next)).exists(), isTrue);
  });
}
