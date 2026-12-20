import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:media_kit/media_kit.dart';
import 'package:prism_ui/banner.dart' as prism;
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/measure.dart' as prism;
import 'package:prism_ui/theme_cross_fade.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;

import 'library_meta.dart';
import 'log.dart';
import 'update_service.dart';
import 'smoke_config.dart';
import 'pip_service.dart';
import 'quark_cache.dart';
import 'session.dart';
import 'live_service.dart';
import 'ui_tuning.dart';
import 'app_theme_color.dart';
import 'player/player_tuning.dart';
import 'screens/connect.dart';
import 'screens/home.dart';
import 'screens/login.dart';
import 'theme.dart';
import 'voice.dart';
import 'widgets.dart';
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kSmokeBuild) {
    await Log.init();
    FlutterError.onError = (details) {
      Log.event(Diag.flutterError, error: details.exception, stack: details.stack);
    };
    final previous = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      Log.event(Diag.uncaughtError, error: error, stack: stack);
      return previous?.call(error, stack) ?? false;
    };
    unawaited(UpdateService.I.loadCurrentVersion().then((info) {
      Log.event(Diag.version, version: info.version, build: info.build);
    }));
  }
  // media_kit（libmpv）必须先初始化，否则播放器创建即崩
  MediaKit.ensureInitialized();
  // 非独占混音配置（VoiceService.mixedAudioConfiguration）：
  // 不抢占系统音频焦点，WebRTC 与同进程 mpv（OpenSL ES）共享媒体流混音，避免通话与观影互相打断。
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await WebRTC.initialize(options: {
        'androidAudioConfiguration': VoiceService.mixedAudioConfiguration.toMap(),
      });
      await Helper.setAndroidAudioConfiguration(
        VoiceService.mixedAudioConfiguration,
      );
    } catch (_) {}
  }
  if (!kSmokeBuild) {
    await Log.init();
    FlutterError.onError = (details) {
      Log.e('flutter', details.exception, details.stack);
    };
  }

  // 必须等 prefs 读完再起 UI，否则 RootGate 会看到空的 baseUrl 而误跳连接页
  LiveService.profileScope=(){
    final s=AppSession.I;
    final name=s.me['username'];
    return name is String&&name.isNotEmpty&&s.me['guest']!=true?'${s.baseUrl}\n$name':'';
  };
  await AppSession.I.loadPrefs();
  try {
    await AppVisualPreferences.I.load();
  } catch (_) {
    // 偏好不可读时使用默认外观，继续正常启动。
  }
  await UiTuning.I.load();
  await PlayerTuning.I.load();

  // 强制初始化 LibraryStore：它的构造函数会把两个回调挂到 AppSession 上
  // （libraryReloader / libraryLookup）。不主动访问的话它是懒加载单例，
  // 构造函数永不执行 → 播放页标题拿不到片库剧名（一直显示原始文件名）。
  unawaited(LibraryStore.I.load());
  unawaited(QuarkCacheService.I.init());

  // 给 AppSession 注入「取片库第一条夸克路径首段」的回调。
  //
  // 用途：探测 OpenList 的媒体前缀。实测片库路径
  //   /https:/.../c031d...-video/动漫/龙与虎/Season 1/xx.mkv
  // 实际在
  //   /https:/.../c031d...-video/夸克自动转存测试/video/动漫/龙与虎/Season 1/xx.mkv
  // 缺了中间两级，不补的话换直链一律 object not found。
  //
  // 注意：必须剥掉挂载点前缀再取首段，否则拿到的是 `https:`（挂载点自己
  // 的一部分），去网盘里找名叫 `https:` 的目录必然失败。
  AppSession.I.quarkFirstPathSegment = () {
    for (final g in LibraryStore.I.groups()) {
      if (g.meta.isHongguo) continue;
      if (g.episodes.isEmpty) continue;
      final qp = g.episodes.first.quarkPath;
      if (qp.startsWith('hongguo:')) continue;
      final seg = AppSession.I.firstSegmentUnderMount(qp);
      if (seg.isNotEmpty && !seg.startsWith('http')) return seg;
    }
    return '';
  };

  if (!kSmokeBuild) {
    Log.i('app', 'prefs loaded baseUrl=${AppSession.I.baseUrl} user=${AppSession.I.savedUsername} lastRoom=${AppSession.I.lastRoomId}');
  }

  // OpenList 自检：token 是持久化的、Dio 是内存对象。
  // 重启后 token 在但连接不在，会导致「取不到播放直链」。
  // 这里在后台补一次重连（失败不阻塞启动，用户进片源页还能手动连）。
  if (!kSmokeBuild && AppSession.I.quarkBase.isNotEmpty && AppSession.I.quarkToken != null) {
    unawaited(() async {
      final ok = await AppSession.I.quarkReconnect();
      Log.i('app', 'OpenList 启动重连 ${ok ? "成功" : "失败：${AppSession.I.quarkError}"}');
    }());
  }

  // 状态栏与系统导航栏采用透明边缘到边缘底色（适配悬浮玻璃 Dock），
  // 图标明暗交给 SyncWatchApp 里的 AnnotatedRegion 随夜间模式动态切换。
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
    systemNavigationBarIconBrightness: Brightness.dark,
  ));
  runApp(const SyncWatchApp());
}

class SyncWatchApp extends StatelessWidget {
  const SyncWatchApp({super.key});

  @override
  Widget build(BuildContext context) {
    // 主题色一变，整棵 UI 跟着重建（浅色页 P.* 与深色页 D.* 都同步）。
    // 内层再包一层 ValueListenableBuilder 包住 home，让页面 State 也重建
    // （HomeScreen 等不依赖 Theme.of(context)，只重建 MaterialApp 传不下去）。
    return ValueListenableBuilder<int>(
      valueListenable: AppThemeColor.revision,
      builder: (_, _, _) => ValueListenableBuilder<int>(
        valueListenable: AppThemeColor.nightRevision,
        builder: (_, _, _) {
          final night = AppSession.I.nightMode;
          final glassMode = AppThemeColor.liquidGlassMode;
          final glassEnabled = glassMode.enabled;
          final glassQuality =
              glassMode.quality ?? prism.LiquidGlassQuality.standard;
          return MaterialApp(
            title: '星辰',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(),
            darkTheme: buildTheme(),
            themeMode: night ? ThemeMode.dark : ThemeMode.light,
            // 用同一 key/type 重建，State（导航、房间等）保留，build 会重新执行
            home: ValueListenableBuilder<int>(
              valueListenable: AppThemeColor.revision,
              builder: (_, _, _) => ValueListenableBuilder<int>(
                valueListenable: AppThemeColor.nightRevision,
                builder: (_, _, _) => const RootGate(),
              ),
            ),
            builder: (ctx, child) {
              // 边缘到边缘透明状态栏与系统导航栏（图标明暗随夜间模式同步）
              final overlay = night
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark;
              final prismTheme = buildPrismTheme(dark: night);
              final content = AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: overlay.statusBarIconBrightness,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarContrastEnforced: false,
                  systemNavigationBarIconBrightness:
                      overlay.systemNavigationBarIconBrightness,
                ),
                child: child ?? const SizedBox.shrink(),
              );
              // 严格按 prism_ui/lib/app.dart 嵌套顺序挂载：
              // Theme -> ThemeCrossFade -> MeasureScope -> LiquidGlassScope -> LiquidGlassHost -> BannerHost -> child
              return prism.Theme(
                data: prismTheme,
                child: prism.ThemeCrossFade(
                  child: Builder(
                    builder: (prismCtx) {
                      final textScale =
                          MediaQuery.textScalerOf(prismCtx).scale(1.0);
                      return prism.MeasureScope(
                        measure: prism.Measure.of(prismCtx, textScale),
                        child: prism.LiquidGlassScope(
                          enabled: glassEnabled,
                          quality: glassQuality,
                          child: prism.LiquidGlassHost(
                            enabled: glassEnabled,
                            child: prism.BannerHost(
                              stacked: false,
                              topInset: 0,
                              child: content,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

enum Stage { splash, connect, login, home }

class RootGate extends StatefulWidget {
  const RootGate({super.key});

  @override
  State<RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<RootGate> with WidgetsBindingObserver {
  Stage _stage = Stage.splash;
  String _bootHint = '正在启动…';
  String? _bootError;

  /// 进入后台的时刻，用来判断「离开过久」
  DateTime? _backgroundedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    Log.event(Diag.lifecycle, op: state.name);
    // 仅在真正切到后台（paused）且未处于画中画观看时才报离线倒计时：
    // hidden 常由系统权限弹窗/分享面板/悬浮提示短暂触发，不应该误判离线。
    if (state == AppLifecycleState.paused) {
      if (PipService.I.inPip.value) {
        Log.i('resume', 'app → paused (in PiP, keep foreground=true)');
        return;
      }
      _backgroundedAt = DateTime.now();
      Log.i('resume', 'app → background');
      AppSession.I.reportForeground(false);
      return;
    }
    if (state != AppLifecycleState.resumed) return;

    // 回到前台：socket 大概率已经是僵尸连接（后台被系统冻结，
    // 自动重连定时器跑不起来，TCP 被静默掐断）。这里主动探活 + 补登录，
    // 否则所有操作都会报「请先登录」——就是「退出软件过久掉登录」。
    final away = _backgroundedAt == null
        ? null
        : DateTime.now().difference(_backgroundedAt!);
    _backgroundedAt = null;
    if (_stage != Stage.home) return;
    Log.i('resume', 'app → foreground, away=${away?.inSeconds ?? 0}s');
    AppSession.I.reportForeground(true);
    // 即使只切出去几秒，移动网络或系统也可能已断开连接。
    if (away != null || !AppSession.I.connected) {
      unawaited(AppSession.I.ensureConnected());
    }
  }

  /// 静默启动：有服务器地址 + 保存的账号时，后台完成「连接 → 登录」，
  /// 成功直接进首页。启动阶段**绝不显示登录表单**——失败就停在启动页
  /// 给一个重试按钮，登录页只能由「退出登录 / 更换服务器」主动进入。
  Future<void> _boot() async {
    final s = AppSession.I;
    if (!s.hasServer) {
      setState(() => _stage = Stage.connect);
      return;
    }

    final hasSaved = s.rememberAccount &&
        s.savedUsername.isNotEmpty &&
        s.savedPassword.isNotEmpty;

    setState(() {
      _bootError = null;
      _bootHint = '正在连接放映厅…';
    });

    final ok = await s.connectServer(s.baseUrl);
    if (!mounted) return;
    if (!ok) {
      // 连不上：停在启动页报错 + 重试，不弹登录页
      setState(() {
        _bootHint = '连接失败';
        _bootError = s.lastError ?? '连不上服务器，检查网络或隧道地址';
      });
      return;
    }

    if (s.hasRememberedSession) {
      setState(() => _bootHint = '正在恢复登录…');
      final restored = await s.resumeRememberedSession();
      if (!mounted) return;
      setState(() {
        if (restored) {
          _stage = Stage.home;
        } else if (!s.hasRememberedSession) {
          _stage = Stage.login;
        } else {
          _bootHint = '暂时无法恢复登录';
          _bootError = s.lastError ?? '请检查网络后重试';
        }
      });
      return;
    }

    if (!hasSaved) {
      // 没保存过账号：这时才需要登录表单
      setState(() => _stage = Stage.login);
      return;
    }

    setState(() => _bootHint = '正在验证身份…');
    Log.i('boot', 'login user=${s.savedUsername} room=${s.lastRoomId.isEmpty ? "(空)" : s.lastRoomId}');
    final wantedRoom = s.lastRoomId;
    var resp = await s.login(
      username: s.savedUsername,
      password: s.savedPassword,
      roomId: wantedRoom,
      roomPassword: '',
    );
    // 上次的房间可能已被删除：退回不带房间号再登一次
    if (resp['success'] != true && s.lastRoomId.isNotEmpty) {
      Log.i('boot', 'login with lastRoom failed: ${resp['error'] ?? resp['message']}');
      await s.clearLastRoom();
      resp = await s.login(
        username: s.savedUsername,
        password: s.savedPassword,
        roomId: '',
        roomPassword: '',
      );
      // 关键：上一次的房间没了，不代表就不用进房间。
      // 以前这里清完 lastRoom 就直接登录进首页，resumeLastRoom() 拿到空串
      // 立刻 return，结果进了首页但没有任何房间——片库 0 项、显示「未选片」，
      // 看起来就像「掉登录了」。这里改成自动进一个有人的房间。
      if (resp['success'] == true) {
        await s.loadOnlineRooms();
        if (!mounted) return;
        final fallback = s.pickFallbackRoom(preferUsername: s.savedUsername);
        if (fallback.isNotEmpty) {
          Log.i('boot', 'last room gone, auto-join fallback room=$fallback');
          final joinResp = await s.switchRoom(fallback);
          Log.i('boot', 'fallback join success=${joinResp['success']} '
              'err=${joinResp['error'] ?? ''}');
        }
      }
    }
    if (!mounted) return;
    if (resp['success'] == true) {
      await s.resumeLastRoom();
      if (!mounted) return;
      // 兜底：没有 lastRoom（首次登录 / 上次被清空）时，只要服务器上有房间
      // 就自动进一个，否则首页会停在「未选片 + 片库 0 项」，
      // 看起来就像掉登录了。
      if (s.roomState.isEmpty) {
        if (s.onlineRooms.isEmpty) await s.loadOnlineRooms();
        if (!mounted) return;
        final fallback = s.pickFallbackRoom(preferUsername: s.savedUsername);
        if (fallback.isNotEmpty) {
          Log.i('boot', 'no current room, auto-join room=$fallback');
          final joinResp = await s.switchRoom(fallback);
          Log.i('boot', 'auto-join success=${joinResp['success']} '
              'err=${joinResp['error'] ?? ''}');
          // 兜底房间也进不去（比如刚好又被删）：再试一次别的
          if (joinResp['success'] != true) {
            await s.loadOnlineRooms();
            if (!mounted) return;
            final retry = s.pickFallbackRoom(preferUsername: s.savedUsername);
            if (retry.isNotEmpty && retry != fallback) {
              Log.i('boot', 'fallback failed, retry with $retry');
              await s.switchRoom(retry);
            }
          }
        }
      }
      if (!mounted) return;
      setState(() => _stage = Stage.home);
    } else {
      // 账号密码失效（改过密码/被禁）：留在启动页，让用户手动处理
      setState(() {
        _bootHint = '自动登录没成功';
        _bootError = s.lastError ?? '账号或密码已失效，点下面手动登录';
      });
    }
  }

  void _go(Stage s) => setState(() => _stage = s);

  /// 被登录限流时把申请发给内置 admin
  Future<void> _requestClear() async {
    final s = AppSession.I;
    final username = s.savedUsername.isNotEmpty
        ? s.savedUsername
        : (s.me['username'] ?? '').toString();
    setState(() => _bootHint = '正在提交申请…');
    final r = await s.requestLoginLimitClear(username);
    if (!mounted) return;
    setState(() {
      if (r['success'] == true) {
        _bootHint = '申请已提交';
        _bootError = '已通知管理员，等待解除后点重试';
      } else {
        _bootError = (r['error'] ?? r['message'] ?? '申请提交失败').toString();
      }
    });
    if (mounted) {
      showToast(context, (r['message'] ?? r['error'] ?? '申请已提交').toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: switch (_stage) {
        Stage.splash => _SplashScreen(
            key: const ValueKey('splash'),
            hint: _bootHint,
            error: _bootError,
            onRetry: () {
              setState(() {
                _bootError = null;
                _bootHint = '正在启动…';
              });
              _boot();
            },
            onManualLogin: () => setState(() => _stage = Stage.login),
            onChangeServer: () => setState(() => _stage = Stage.connect),
            onRequestClear: _requestClear,
          ),
        Stage.connect => ConnectScreen(
            key: const ValueKey('connect'),
            onConnected: () {
              // 换了服务器，重新走一次静默启动
              _boot();
            },
          ),
        Stage.login => LoginScreen(
            key: const ValueKey('login'),
            onLoggedIn: () => _go(Stage.home),
            onChangeServer: () => _go(Stage.connect),
          ),
        Stage.home => HomeScreen(
            key: const ValueKey('home'),
            onLogout: () async {
              await AppSession.I.logout();
              if (!mounted) return;
              if (kRemoteSmoke) {
                _go(Stage.splash);
                await _boot();
                return;
              }
              _go(Stage.login);
            },
            onChangeServer: () => _go(Stage.connect),
          ),
      },
    );
  }
}

/// 静默启动用的过渡页：只有字标和一行状态，不闪登录表单
class _SplashScreen extends StatelessWidget {
  const _SplashScreen({
    super.key,
    required this.hint,
    this.error,
    required this.onRetry,
    required this.onManualLogin,
    required this.onChangeServer,
    required this.onRequestClear,
  });

  final String hint;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback onManualLogin;
  final VoidCallback onChangeServer;
  final VoidCallback onRequestClear;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: P.bg,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 品牌图标：同步弧 + 播放键（与应用图标同一视觉）
                _splashMark(),
                const SizedBox(height: 26),
                // 「星辰」—— 阿玫和我一起看
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                          text: '星辰',
                          style: T2.wordmark.copyWith(
                              fontSize: 33, color: P.primary)),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),
                if (error == null) ...[
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: P.primary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(hint,
                      style: t(12.5,
                          w: FontWeight.w500,
                          color: P.ink2,
                          height: 1.35)),
                ] else ...[
                  Text(hint,
                      style: t(15, w: FontWeight.w700, color: P.ink)),
                  const SizedBox(height: 8),
                  Text(error!,
                      textAlign: TextAlign.center,
                      style: t(12.5,
                          w: FontWeight.w500,
                          color: P.ink2,
                          height: 1.5)),
                  if (AppSession.I.baseUrl.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: P.surface,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        AppSession.I.baseUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t(11.5,
                            w: FontWeight.w600, color: P.ink3),
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    width: 200,
                    height: 48,
                    child: FilledButton(
                      onPressed: onRetry,
                      style: FilledButton.styleFrom(
                        backgroundColor: P.primary,
                        foregroundColor: P.onPrimary,
                        shape: const StadiumBorder(),
                      ),
                      child: const Text('重试'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: 200,
                    height: 44,
                    child: FilledButton.tonal(
                      onPressed: onChangeServer,
                      style: FilledButton.styleFrom(
                        shape: const StadiumBorder(),
                        padding: EdgeInsets.zero,
                      ),
                      child: const Text('更换服务器地址'),
                    ),
                  ),
                  // 被登录限流时：给出等待秒数 + 申请管理员解除
                  if (AppSession.I.lastLoginCode == 'LOGIN_RATE_LIMITED') ...[
                    const SizedBox(height: 10),
                    if (AppSession.I.lastRetryAfterSeconds > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                            '还需等待约 ${AppSession.I.lastRetryAfterSeconds} 秒',
                            style: t(12,
                                w: FontWeight.w600,
                                color: P.ink3)),
                      ),
                    SizedBox(
                      width: 200,
                      height: 44,
                      child: FilledButton.tonal(
                        onPressed: onRequestClear,
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          padding: EdgeInsets.zero,
                        ),
                        child: const Text('申请解除限制'),
                      ),
                    ),
                  ],
                  TextButton(
                    onPressed: onManualLogin,
                    child: Text('手动登录',
                        style: t(13.5,
                            w: FontWeight.w600,
                            color: P.primary)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 启动页品牌标：外圈主题色同步弧 + 中间白色播放键
  Widget _splashMark() {
    return SizedBox(
      width: 76,
      height: 76,
      child: CustomPaint(
        painter: _SplashMarkPainter(AppThemeColor.primary),
        child: const Center(
          child: Icon(Icons.play_arrow_rounded,
              size: 34, color: Colors.white),
        ),
      ),
    );
  }
}

/// 画两段对称的同步弧（与 launcher 图标同一造型）
class _SplashMarkPainter extends CustomPainter {
  _SplashMarkPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.075
      ..strokeCap = StrokeCap.round;
    final r = Rect.fromCircle(
        center: size.center(Offset.zero),
        radius: size.width / 2 - size.width * 0.075);
    // 205°→335° 与 25°→155°（角度用弧度）
    double rad(double deg) => deg * 3.1415926535 / 180.0;
    canvas.drawArc(r, rad(205), rad(130), false, p);
    canvas.drawArc(r, rad(25), rad(130), false, p);
  }

  @override
  bool shouldRepaint(covariant _SplashMarkPainter old) => old.color != color;
}


