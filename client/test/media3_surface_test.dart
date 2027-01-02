import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/media3_video_surface.dart';

void main() {
  testWidgets('显式 HC，无敏感创建参数，Flutter 手势在视频上方，旋转不重开', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final platformCalls = <MethodCall>[];
    final commands = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      platformCalls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
      commands.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      (call) async => null,
    );
    final bridge = Media3Bridge(
      ownerId: 3,
      generation: 9,
      speed: 1,
      params: const PlaybackInitParams(
        videoUrl: 'https://room.invalid/movie',
        offset: 0,
        isLocalPlayback: false,
        bangumiId: 1,
        pluginName: '星辰',
        episode: 1,
        danmakuEpisodeNumber: 1,
        httpHeaders: {},
        adBlockerEnabled: false,
        episodeTitle: '',
        referer: '',
        currentRoad: 0,
        useMedia3: true,
      ),
      onFailure: fail,
      onEvent: (_) {},
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
      messenger.setMockMethodCallHandler(
        MethodChannel(Media3Bridge.events.name),
        null,
      );
    });
    var taps = 0;
    Widget scene(BoxFit fit) => Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Media3VideoSurface(bridge: bridge, fit: fit),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              taps++;
            },
            child: const Center(child: Text('弹幕 HUD')),
          ),
        ],
      ),
    );
    await t.pumpWidget(scene(BoxFit.contain));
    await t.pump();
    final create =
        platformCalls.singleWhere((c) => c.method == 'create').arguments as Map;
    expect(create['hybrid'], true);
    final native = find.byType(AndroidViewSurface);
    expect(
      t.widget<AndroidViewSurface>(native).hitTestBehavior,
      PlatformViewHitTestBehavior.transparent,
    );
    expect(
      find.ancestor(of: native, matching: find.byType(IgnorePointer)),
      findsWidgets,
    );
    expect(create['viewType'], 'xingchen/media3/view');
    expect(
      const StandardMessageCodec().decodeMessage(
        ByteData.sublistView(create['params'] as Uint8List),
      ),
      bridge.identity,
    );
    await t.tap(find.text('弹幕 HUD'));
    expect(taps, 1);
    t.view.physicalSize = const Size(720, 1280);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(scene(BoxFit.cover));
    await t.pump();
    expect(commands, ['open', 'fit']);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    expect(commands, isNot(contains('dispose')));
    await t.runAsync(bridge.dispose);
    expect(commands.last, 'dispose');
    await t.pump();
  });
}
