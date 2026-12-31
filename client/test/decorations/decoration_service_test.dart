import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xingchen/decorations/decoration_models.dart';
import 'package:xingchen/decorations/decoration_service.dart';

import 'decoration_fixtures.dart';

void main() {
  test('读取状态：携带鉴权头并拼接到基础地址之后', () async {
    final server = FakeDecorationServer()..owned.add('frame:sakura_petal');
    final state = await server.service().fetchState();
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://nas.example.org/xc/api/decorations/state',
    );
    expect(request.headers['Authorization'], 'Bearer test-token');
    expect(state.stardust, 100);
    expect(state.owns('frame:sakura_petal'), isTrue);
  });

  test('签到返回奖励与最新状态，重复签到不重复发奖', () async {
    final server = FakeDecorationServer(stardust: 0);
    final service = server.service();
    final result = await service.checkIn();
    expect(result.reward, 10);
    expect(result.state.stardust, 10);
    expect(result.state.checkedInToday, isTrue);
    expect(server.requests.single.url.path, '/xc/api/decorations/checkin');
    final duplicate = await service.checkIn();
    expect(duplicate.alreadyCheckedIn, isTrue);
    expect(duplicate.reward, 0);
    expect(duplicate.state, result.state);
  });

  test('以服务端 awarded 为准，支持无路径前缀的基础地址', () async {
    final service = DecorationService(
      baseUrlProvider: () => 'https://nas.example.org',
      authHeadersProvider: () => {},
      client: MockClient((request) async {
        expect(request.url.path, '/api/decorations/checkin');
        return http.Response(
          '{"success":true,"awarded":42,"stardust":55,"checkInStreak":1}',
          200,
        );
      }),
    );
    final result = await service.checkIn();
    expect(result.reward, 42);
    expect(result.state.stardust, 55);
  });

  test('HTTP 200 也必须验证 success，并保留业务错误', () async {
    for (final (body, code) in [
      (
        '{"success":false,"error":"already_checked_in"}',
        DecorationException.alreadyCheckedIn,
      ),
      ('{"ok":true}', DecorationException.invalidResponse),
      ('{"success":"true"}', DecorationException.invalidResponse),
    ]) {
      final service = DecorationService(
        baseUrlProvider: () => 'https://nas.example.org',
        authHeadersProvider: () => {},
        client: MockClient((_) async => http.Response(body, 200)),
      );
      await expectLater(
        service.checkIn(),
        throwsA(isA<DecorationException>().having((e) => e.code, 'code', code)),
      );
    }
  });

  test('购买请求体为 itemId / price / category，扣减星尘', () async {
    final server = FakeDecorationServer(stardust: 50);
    final state = await server.service().purchase(
      itemId: 'frame:sakura_petal',
      price: 30,
      category: DecorationCategory.avatarFrame,
    );
    final request = server.requests.single;
    expect(request.method, 'POST');
    expect(request.headers['Content-Type'], contains('application/json'));
    expect(jsonDecode(request.body), {
      'itemId': 'frame:sakura_petal',
      'price': 30,
      'category': 'avatarFrame',
    });
    expect(state.stardust, 20);
    expect(state.owns('frame:sakura_petal'), isTrue);
  });

  test('星尘不足被识别为 insufficient_stardust', () async {
    final server = FakeDecorationServer(stardust: 5);
    await expectLater(
      server.service().purchase(
        itemId: 'frame:golden_film',
        price: 120,
        category: DecorationCategory.avatarFrame,
      ),
      throwsA(
        isA<DecorationException>()
            .having(
              (e) => e.code,
              'code',
              DecorationException.insufficientStardust,
            )
            .having((e) => e.isInsufficientStardust, 'flag', true)
            .having((e) => e.userMessage, 'message', '星尘不足'),
      ),
    );
  });

  test('佩戴与卸下：请求体 category + itemId（卸下为 null）', () async {
    final server = FakeDecorationServer();
    final service = server.service();
    var state = await service.equip(
      DecorationCategory.chatBubble,
      'bubble:cloud_soft',
    );
    expect(jsonDecode(server.requests.last.body), {
      'category': 'chatBubble',
      'itemId': 'bubble:cloud_soft',
    });
    expect(state.equipped.chatBubble, 'bubble:cloud_soft');
    state = await service.equip(DecorationCategory.chatBubble, null);
    expect(jsonDecode(server.requests.last.body)['itemId'], isNull);
    expect(state.equipped.chatBubble, isNull);
  });

  test('网络异常、未配置服务器、401 与非 JSON 响应分别归类', () async {
    final server = FakeDecorationServer()..offline = true;
    await expectLater(
      server.service().fetchState(),
      throwsA(
        isA<DecorationException>().having((e) => e.isNetwork, 'network', true),
      ),
    );
    await expectLater(
      DecorationService(
        baseUrlProvider: () => null,
        authHeadersProvider: () => {},
        client: server.client,
      ).fetchState(),
      throwsA(
        isA<DecorationException>().having(
          (e) => e.code,
          'code',
          DecorationException.notConfigured,
        ),
      ),
    );
    server
      ..offline = false
      ..failStatus = 401
      ..failCode = 'unauthorized';
    await expectLater(
      server.service().fetchState(),
      throwsA(
        isA<DecorationException>().having((e) => e.isUnauthorized, '401', true),
      ),
    );
    final html = DecorationService(
      baseUrlProvider: () => 'https://nas.example.org',
      authHeadersProvider: () => {},
      client: MockClient((_) async => http.Response('<html>', 200)),
    );
    await expectLater(
      html.fetchState(),
      throwsA(
        isA<DecorationException>().having(
          (e) => e.code,
          'code',
          DecorationException.invalidResponse,
        ),
      ),
    );
    final bareStatus = DecorationService(
      baseUrlProvider: () => 'https://nas.example.org',
      authHeadersProvider: () => {},
      client: MockClient((_) async => http.Response('', 403)),
    );
    await expectLater(
      bareStatus.fetchState(),
      throwsA(
        isA<DecorationException>().having((e) => e.isUnauthorized, '403', true),
      ),
    );
    await expectLater(
      DecorationService(
        baseUrlProvider: () => 'https://nas.example.org',
        authHeadersProvider: () => {},
        client: MockClient((_) async => throw const SocketException('x')),
      ).fetchState(),
      throwsA(isA<DecorationException>()),
    );
  });
}
