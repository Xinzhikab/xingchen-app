import 'package:flutter/material.dart';

import '../log.dart';
import '../library_meta.dart';
import 'scan_preview.dart';
import '../scraper.dart';
import '../session.dart';
import '../subtitle_service.dart';
import '../theme.dart';
import '../widgets.dart';

/// 夸克片库页：连你自己的 OpenList，浏览夸克网盘目录树，点视频直接播。
/// 播放走「先取 OpenList raw_url 直链 → addRemoteVideo 进 SyncWatch 片库 →
/// selectFile 走房间同步播放」。
class QuarkScreen extends StatefulWidget {
  const QuarkScreen({super.key});

  @override
  State<QuarkScreen> createState() => _QuarkScreenState();
}

class _QuarkScreenState extends State<QuarkScreen> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;

  /// 当前浏览的目录栈（每层一个 OpenList 路径）
  List<String> _stack = ['/quark'];
  List<Map<String, dynamic>> _entries = [];
  bool _loadingDir = false;
  String _dirError = '';

  /// 多选导入模式：为 true 时列表项变成勾选，底部出现批量操作条。
  bool _selectMode = false;

  /// 已勾选的文件名集合（只对当前目录内的文件生效）
  final Set<String> _picked = {};

  /// 批量导入进度：已完成 / 总数，null 表示没在导入
  int? _importDone;
  int? _importTotal;

  /// 连接成功后先停在启动页，让用户选「继续上次」或「浏览网盘」。
  bool _showLanding = true;

  @override
  void initState() {
    super.initState();
    final s = AppSession.I;
    _url.text = s.quarkBase;
    _user.text = s.quarkUser;
    _pass.text = s.quarkPass;
    // 之前连过 OpenList（有记住的地址+账号+密码）就自动重登，
    // 而不是只信 quarkToken——token 可能已过期，quarkDio 重启后也是空的。
    if (s.quarkBase.isNotEmpty &&
        (s.quarkUser.isNotEmpty && s.quarkPass.isNotEmpty)) {
      _autoConnect();
    }
  }

  Future<void> _autoConnect() async {
    setState(() => _busy = true);
    final s = AppSession.I;
    final ok = await s.quarkReconnect();
    if (!mounted) return;
    final home = ok ? await _homePath() : '';
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _stack = [home];
    });
    if (ok) {
      // 连上后停在启动页，由用户选「继续上次」还是「从启动目录开始」。
      // 不自动拉目录，避免一进来就砸一堆请求。
      if (mounted) setState(() => _showLanding = true);
      if (!context.mounted) return;
      showToast(context, '已自动连接 OpenList');
    } else if (!mounted) {
      return;
    } else {
      // 自动重连失败（密码改过/服务重启）：留在登录表单，标签都填好了
      Log.i('quark', 'auto-connect failed: ${s.quarkError}');
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  String get _curPath => _stack.last;

  Future<void> _login() async {
    if (_url.text.trim().isEmpty) {
      showToast(context, '先填 OpenList 地址');
      return;
    }
    setState(() => _busy = true);
    final s = AppSession.I;
    // 先落盘凭据（即使这次登录失败也记住，避免限流/离线时丢密码）
    s.prestoreQuarkLogin(_url.text, _user.text, _pass.text);
    var ok = await s.quarkLogin(
      username: _user.text,
      password: _pass.text,
    );

    // 地址失效自动容错：IPv6 前缀会变（e3c:fe21 → e30:1651），
    // 一变旧地址就连不上。如果填的是裸 IPv6 且失败了，用同主机的域名重试。
    if (!ok && _isRawIpv6Url(_url.text)) {
      final host = _domainForIpv6(_url.text);
      if (host != null) {
        if (mounted) {
          setState(() => _busy = true);
        }
        s.prestoreQuarkLogin(host, _user.text, _pass.text);
        ok = await s.quarkLogin(
          username: _user.text,
          password: _pass.text,
        );
        if (ok && mounted) {
          // 换成域名并保存，下次就不用再试旧地址了
          _url.text = host;
          showToast(context, '旧 IPv6 已失效，已自动切到域名');
        }
      }
    }

    if (!mounted) return;
    final home = ok ? await _homePath() : '';
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _stack = [home];
      else _pass.text = s.quarkPass; // 回填记住的密码（如换地址后仍保留）
    });
    if (ok) {
      // 登录成功后同样停在启动页，由用户选入口
      if (mounted) setState(() => _showLanding = true);
      if (!context.mounted) return;
      showToast(context, '已连接 OpenList');
    } else {
      showToast(context, '连接失败：${s.quarkError}');
    }
  }

  /// 判断地址是不是裸 IPv6（形如 http://[240e:...]:8877）
  bool _isRawIpv6Url(String url) {
    final m = RegExp(r'^https?://\[([0-9a-fA-F:]+)\]').firstMatch(url.trim());
    return m != null;
  }

  /// 给裸 IPv6 地址找一个等价的域名（同端口）。
  ///
  /// 用户的 NAS 同时有域名和 IPv6，域名跟着 DDNS 自动更新，
  /// 所以 IPv6 失效时用域名是最省事的兜底。
  /// 这里用 AppSession 里已配置的服务端域名推导：如果服务端用的是域名，
  /// OpenList 大概率也在同一台机器上，换个端口即可。
  String? _domainForIpv6(String url) {
    final portMatch = RegExp(r'\]:(\d+)').firstMatch(url);
    final port = portMatch?.group(1) ?? '8877';
    // 服务端 baseUrl 里如果是域名，就借它的主机名
    final base = AppSession.I.baseUrl.trim();
    if (base.isEmpty) return null;
    final hostMatch =
        RegExp(r'^https?://([^/:\[\]]+\.[^/:\[\]]+)').firstMatch(base);
    if (hostMatch == null) return null;
    return 'http://${hostMatch.group(1)}:$port';
  }

  /// OpenList 的挂载点根路径。
  ///
  /// **不能硬编码 `/quark`**：挂载点名字是用户在 OpenList 里自己起的，
  /// 可能是 `/quark`、`/夸克`、`/https:/pan.quark.cn/...` 甚至别的。
  /// 之前写死 `/quark`，用户的挂载点不叫这个，于是：
  ///   · 列目录永远 0 项
  ///   · 启动目录配了也没用（回退到 / 或干脆空白）
  ///
  /// 探测方式：列根目录 `/`，取第一个 is_dir 的项当根。
  /// 结果缓存在这里，避免每次重算。
  String _mountRoot = '';
  bool _mountProbed = false;

  Future<String> _detectMountRoot(AppSession s) async {
    if (_mountProbed && _mountRoot.isNotEmpty) return _mountRoot;
    _mountProbed = true;
    // 先试常见名字
    for (final guess in ['/quark', '/夸克', '/Quark']) {
      final list = await s.quarkListAll(guess);
      if (list.isNotEmpty) {
        _mountRoot = guess;
        Log.i('quark', '挂载点探测：$guess（${list.length} 项）');
        return guess;
      }
    }
    // 兜底：问 OpenList 的真实存储列表。
    //
    // 不能靠「列根目录取第一个文件夹」——根目录里那些名字可能是被
    // 路径分隔符截断的（比如 `/https:/pan.quark.cn/...` 在根目录里
    // 显示成 `https:`），拼出来是 `/https:` 这种残缺路径。
    final storages = await s.quarkStorages();
    for (final st in storages) {
      final mp = (st['mount_path'] ?? '').toString().trim();
      if (mp.isEmpty) continue;
      final status = (st['status'] ?? '').toString();
      // 只认正常工作的存储
      if (status.isNotEmpty && status != 'work') continue;
      _mountRoot = mp.startsWith('/') ? mp : '/$mp';
      // 同步给 session：播放时用它纠正片库里的旧路径前缀
      s.quarkMountRoot = _mountRoot;
      Log.i('quark', '挂载点探测（存储列表）：$_mountRoot 驱动=${st['driver']}');
      return _mountRoot;
    }
    Log.i('quark', '挂载点探测失败：存储列表 ${storages.length} 项');
    _mountRoot = '';
    return '';
  }
  ///
  /// 三个必须处理的历史问题：
  ///   ① 启动目录可能是**脏的夸克网页 URL**
  ///      （`/https:/pan.quark.cn/list#/list/all/xxx/video/...`），
  ///      这是旧版本把网页地址当路径存下来的，直接拿去列目录会失败。
  ///   ② 目录选择器给出来的路径**已经带 /quark 前缀**，
  ///      无条件再拼一次会变成 /quark/quark/... 这种不存在的路径。
  ///   ③ 尾部斜杠要去掉。
  /// 同步版起始路径（用已探测到的挂载点，没探测过就退回根目录）。
  ///
  /// _landing 是同步 widget，不能 await，所以用这个版本。
  /// 挂载点由 _detectMountRoot 在登录/重连时探测好并缓存。
  String _homePathSync() {
    final root = _mountRoot.isNotEmpty ? _mountRoot : '/';
    var p = AppSession.I.quarkStartPath.trim();
    if (p.isEmpty) return root;
    if (!p.startsWith('/')) p = '/$p';
    p = p.replaceAll(RegExp(r'/+$'), '');
    if (p.isEmpty || p == '/') return root;
    if (p == root || p.startsWith('$root/')) return p;
    return '$root$p';
  }

  /// 登录后进入的起始目录。
  ///
  /// 用**探测到的挂载点**而不是写死的 `/quark`。
  /// 启动目录如果本身就是合法路径（在挂载点下面），直接用它。
  Future<String> _homePath() async {
    final root = await _detectMountRoot(AppSession.I);
    if (root.isEmpty) return '/';

    var p = AppSession.I.quarkStartPath.trim();
    if (p.isEmpty) return root;

    if (!p.startsWith('/')) p = '/$p';
    p = p.replaceAll(RegExp(r'/+$'), '');
    if (p.isEmpty || p == '/') return root;

    // 已经是挂载点下面的合法路径 → 直接用
    if (p == root || p.startsWith('$root/')) return p;

    // 不在挂载点下面，拼上去
    return '$root$p';
  }

  Future<void> _logout() async {
    AppSession.I.quarkLogout();
    if (mounted) setState(() {});
  }

  Future<void> _reload() async {
    final s = AppSession.I;
    setState(() {
      _loadingDir = true;
      _dirError = '';
    });

    // 先确保挂载点已知（不硬编码 /quark，用户可能叫别的名字）。
    // 必须在清洗路径**之前**探测：清洗逻辑要判断「这条路径是不是
    // 已经在挂载点下面」，不知道挂载点就会把合法路径当脏路径清掉
    // （日志里的 `/https:/pan.quark.cn/.../video/动漫 → /动漫` 就是这个 bug）。
    await _detectMountRoot(s);
    if (!mounted) return;

    // 清洗当前路径：只在它**不在挂载点下面**时才清洗。
    // 挂载点本身可能长得像脏路径（`/https:/pan.quark.cn/...`），
    // 但它确实是合法的 OpenList 路径，不能动。
    final cur = _curPath;
    final underMount =
        _mountRoot.isNotEmpty && (cur == _mountRoot || cur.startsWith('$_mountRoot/'));
    if (!underMount) {
      final cleanedCur = SubtitleService.cleanQuarkPath(cur);
      if (cleanedCur.isNotEmpty && cleanedCur != cur) {
        Log.i('quark', '路径清洗：$cur → $cleanedCur');
        _stack = [..._stack.take(_stack.length - 1), cleanedCur];
      }
    }

    var path = _curPath;
    var list = await s.quarkListAll(path);
    // 目标目录列不出来时，退回挂载点（而不是退回 / 根，根下面通常只有
    // 挂载点目录本身，看起来就像「一直回到最开始的目录」）
    if (list.isEmpty && path != _mountRoot && _mountRoot.isNotEmpty) {
      Log.i('quark', '目录 $path 为空，退回挂载点 $_mountRoot');
      path = _mountRoot;
      list = await s.quarkListAll(path);
      if (mounted) {
        setState(() => _stack = [path]);
      }
    }
    if (!mounted) return;
    setState(() {
      _entries = list;
      _loadingDir = false;
      if (list.isEmpty && _dirError.isEmpty) _dirError = s.quarkError;
    });
    // 记住最后停留的目录，启动页「继续上次目录」要用
    s.rememberQuarkPath(_curPath);
  }

  bool _isVideo(Map<String, dynamic> e) {
    // 目录一律不是视频；文件放宽判断——常见的非媒体扩展才排除，
    // 其余文件都尝试当视频播放（media_kit 按内容解码，不看扩展名）。
    if (e['is_dir'] == true) return false;
    final name = (e['name'] ?? '').toString().toLowerCase();
    if (name.isEmpty) return false;
    const nonMedia = {
      '.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp',
      '.txt', '.md', '.log', '.pdf', '.zip', '.rar', '.7z',
      '.torrent', '.srt', '.ass', '.vtt', '.lrc', '.nfo', '.json', '.xml',
      '.exe', '.apk', '.mp3', '.flac', '.wav', '.aac', '.ogg', '.m4a',
      '.db', '.sqlite',
    };
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return false; // 无扩展名，跳过
    final ext = name.substring(dot);
    return !nonMedia.contains(ext);
  }

  /// 服务端只接受常见视频扩展名；把冷门格式映射成 .mp4 传给服务端做 originalName，
  /// 以便通过校验（实际播放按内容解码，扩展名不影响）。
  /// 旧版服务端只认这 6 个扩展名；作为被拒后的降级名（加 .mp4）。
  String _playableName(String original) {
    const legacyAccepted = {
      '.mp4', '.webm', '.m3u8', '.mov', '.mkv', '.avi',
    };
    final lower = original.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot > 0 && legacyAccepted.contains(lower.substring(dot))) return original;
    return '$original.mp4';
  }

  /// 把一个视频导入 SyncWatch 片库。
  /// 返回 (成功?, 错误原因)；成功时 fileId 由调用方决定要不要立刻播。
  Future<(bool, String, String)> _importOne(String name) async {
    final s = AppSession.I;
    final fullPath = '${_curPath == '/' ? '' : _curPath}/$name';
    final raw = await s.quarkRawUrl(fullPath);
    if (raw.isEmpty) {
      final why = s.quarkLastError ?? '';
      return (false, why.isEmpty ? '取不到直链' : why, '');
    }
    // addRemoteVideo 要求 https；raw_url 可能是 http（局域网）。
    final url = raw.startsWith('http')
        ? raw
        : 'https://${Uri.parse(s.quarkBase).host}$raw';
    var resp = await s.addRemoteVideo(url: url, name: name, quarkPath: fullPath);
    // 服务端白名单可能还是旧版（不认 flv 等）。用原名被拒时，降级成 .mp4 后缀再试一次：
    // 只影响片库里的显示名，实际播放走直链按内容解码，不受扩展名影响。
    if (resp['success'] != true) {
      final alt = _playableName(name);
      if (alt != name) {
        Log.i('quark', '原名被拒，降级重试：$name → $alt');
        resp =
            await s.addRemoteVideo(url: url, name: alt, quarkPath: fullPath);
      }
    }
    if (resp['success'] == true) {
      final id = resp['file']?['id'] ?? '';
      return (true, '', id is String ? id : '');
    }
    return (false, s.lastError ?? '添加失败', '');
  }

  /// 批量导入当前目录里已勾选的视频。
  Future<void> _importPicked() async {
    final s = AppSession.I;
    if (!s.hasServer) {
      showToast(context, '还没连 SyncWatch 服务器');
      return;
    }
    final targets = _entries
        .where((e) => e['is_dir'] != true && _isVideo(e))
        .where((e) => _picked.contains((e['name'] ?? '').toString()))
        .map((e) => (e['name'] ?? '').toString())
        .toList();
    if (targets.isEmpty) {
      showToast(context, '没有勾选视频');
      return;
    }
    setState(() {
      _busy = true;
      _importDone = 0;
      _importTotal = targets.length;
    });
    var ok = 0;
    final failed = <String>[];
    String firstId = '';
    for (final name in targets) {
      final (done, why, id) = await _importOne(name);
      if (done) {
        ok++;
        if (firstId.isEmpty) firstId = id;
      } else {
        failed.add('$name：$why');
      }
      if (mounted) setState(() => _importDone = ok + failed.length);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _importDone = null;
      _importTotal = null;
      _selectMode = false;
      _picked.clear();
    });
    if (failed.isEmpty) {
      showToast(context, '已导入 $ok 个，点列表即可播放');
    } else {
      Log.i('quark', '批量导入失败 ${failed.length}：${failed.join(" | ")}');
      showToast(context, '导入 $ok 个，失败 ${failed.length} 个（详见日志）');
    }
  }

  Future<void> _openEntry(Map<String, dynamic> e) async {
    final name = (e['name'] ?? '').toString();
    final isDir = e['is_dir'] == true;
    if (isDir) {
      setState(() {
        _stack = [..._stack, '${_curPath == '/' ? '' : _curPath}/$name'];
        _picked.clear();
      });
      await _reload();
      return;
    }
    // 视频：取直链 → 进 SyncWatch 片库 → 走房间同步播放
    if (!_isVideo(e)) {
      showToast(context, '不是可播放视频');
      return;
    }
    final s = AppSession.I;
    if (!s.hasServer) {
      showToast(context, '还没连 SyncWatch 服务器');
      return;
    }
    setState(() => _busy = true);
    final (done, why, fileId) = await _importOne(name);
    if (!mounted) return;
    setState(() => _busy = false);
    if (done) {
      if (fileId.isNotEmpty) await s.selectFile(fileId);
      if (!context.mounted) return;
      showToast(context, '已加入片库并播放：$name');
    } else {
      if (!context.mounted) return;
      showToast(context, '添加失败：$why');
    }
  }

  Future<void> _goBack() async {
    if (_stack.length > 1) {
      setState(() => _stack = _stack.sublist(0, _stack.length - 1));
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final connected = s.quarkConnected;

    return Scaffold(
      backgroundColor: P.bg,
      body: SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(P.pageH, 10, P.pageH, 10),
            child: Row(
              children: [
                const Wordmark(size: 23),
                const SizedBox(width: 10),
                Text('夸克片库', style: T2.pageTitle),
                const Spacer(),
                if (connected)
                  IconButton(
                    onPressed: _logout,
                    icon: Icon(Icons.logout_rounded, size: 20, color: P.ink2),
                    tooltip: '退出 OpenList',
                  ),
              ],
            ),
          ),
          Expanded(
            child: connected
                ? (_showLanding ? _landing(s) : _browser(s))
                : _loginForm(),
          ),
        ],
        ),
      ),
    );
  }

  Widget _loginForm() {
    return ListView(
      padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 0),
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(P.rCardLg),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('连接你的 OpenList', style: T2.cardTitle),
              const SizedBox(height: 4),
              Text(
                '填 OpenList 的 https 公网地址和账号密码。\n'
                '它会列出已挂载的夸克网盘目录，点视频即可进片库播放。',
                style: T2.caption,
              ),
              const SizedBox(height: 14),
              _historyChips(),
              const SizedBox(height: 10),
              TicketField(
                controller: _url,
                hint: 'https://dav.xxx.fnos.net',
                icon: Icons.public,
                keyboard: TextInputType.url,
              ),
              const SizedBox(height: 10),
              TicketField(
                controller: _user,
                hint: 'OpenList 账号',
                icon: Icons.person,
              ),
              const SizedBox(height: 10),
              TicketField(
                controller: _pass,
                hint: 'OpenList 密码',
                icon: Icons.lock,
                obscure: true,
              ),
              const SizedBox(height: 10),
              _startPathField(),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: PillButton(
                  label: '连接',
                  height: 50,
                  fontSize: 15.5,
                  loading: _busy,
                  onTap: _busy ? null : _login,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _historyChips() {
    final hist = AppSession.I.quarkHistory;
    if (hist.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.history, size: 13, color: P.ink3),
            const SizedBox(width: 5),
            Text('最近连接', style: t(11.5, w: FontWeight.w600, color: P.ink3)),
          ],
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final h in hist)
              GestureDetector(
                onTap: () {
                  setState(() => _url.text = h);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: P.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    h.replaceFirst(RegExp(r'^https?://'), ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(12, w: FontWeight.w600, color: P.primaryDeep),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _startPathField() {
    final cur = AppSession.I.quarkStartPath.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.folder_open, size: 13, color: P.ink3),
            const SizedBox(width: 5),
            Text('启动目录（可选）',
                style: t(11.5, w: FontWeight.w600, color: P.ink3)),
          ],
        ),
        const SizedBox(height: 7),
        // 改成点击选择：路径通常很长（如 /动画/2024/某番/第一季），
        // 手动输入框根本显示不下也打不对。点一下弹出目录浏览器。
        Pressable(
          onTap: _pickStartPath,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              color: P.surfaceAlt,
              borderRadius: BorderRadius.circular(P.rField),
            ),
            child: Row(
              children: [
                Icon(Icons.subdirectory_arrow_right,
                    size: 16, color: P.ink3),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    cur.isEmpty ? '点这里选一个目录（留空则从根目录进）' : cur,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(13,
                        w: cur.isEmpty ? FontWeight.w400 : FontWeight.w600,
                        color: cur.isEmpty ? P.ink3 : P.ink),
                  ),
                ),
                if (cur.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      AppSession.I.setQuarkStartPath('');
                      setState(() {});
                    },
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(Icons.close, size: 16, color: P.ink3),
                    ),
                  )
                else
                  Icon(Icons.chevron_right, size: 18, color: P.ink3),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 弹出目录选择器：从根目录逐层点进去，选中当前目录作为启动目录。
  ///
  /// 为什么要做这个：路径太长（/动画/2024/某番/第一季），输入框显示不下，
  /// 手打也容易错。点选更直观。
  Future<void> _pickStartPath() async {
    final s = AppSession.I;
    // 先确保挂载点已知，从它开始逐层点（不硬编码 /quark）
    final root = await _detectMountRoot(s);
    if (!mounted) return;
    var path = s.quarkStartPath.trim();
    if (path.isEmpty) path = root.isEmpty ? '/' : root;
    if (!path.startsWith('/')) path = '/$path';

    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setSheet) {
          var curPath = path;
          var entries = <Map<String, dynamic>>[];
          var loading = false;
          String? err;

          Future<void> load(String p) async {
            setSheet(() {
              loading = true;
              err = null;
            });
            final list = await s.quarkListAll(p);
            if (!mounted) return;
            setSheet(() {
              curPath = p;
              entries = list.where((e) => e['is_dir'] == true).toList();
              loading = false;
              // 空结果要区分原因：没登录 vs 真的没子文件夹
              if (list.isEmpty) {
                if (s.quarkToken == null) {
                  err = '还没连接 OpenList。请先在地址栏填地址、账号、密码，点「连接」。';
                } else {
                  final e2 = s.quarkError.trim();
                  err = e2.isNotEmpty ? e2 : '这个目录里没有子文件夹';
                }
              }
            });
          }

          // 首次加载
          if (entries.isEmpty && !loading && err == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => load(curPath));
          }

          return Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.8,
            ),
            decoration: BoxDecoration(
              color: P.bg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: P.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text('选择启动目录', style: T2.cardTitle),
                const SizedBox(height: 6),
                Text(curPath,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t(11.5, color: P.ink3)),
                const SizedBox(height: 10),
                // 上一级 + 用当前目录
                Row(
                  children: [
                    if (curPath != '/' && curPath != _mountRoot)
                      GestureDetector(
                        onTap: () {
                          final idx = curPath.lastIndexOf('/');
                          final parent =
                              idx > 0 ? curPath.substring(0, idx) : '/';
                          load(parent);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: P.surfaceAlt,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.arrow_upward,
                                  size: 14, color: P.ink2),
                              const SizedBox(width: 5),
                              Text('上一级',
                                  style: t(12,
                                      w: FontWeight.w600, color: P.ink2)),
                            ],
                          ),
                        ),
                      ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx, curPath),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: P.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text('用这个目录',
                            style: t(12,
                                w: FontWeight.w700, color: Colors.white)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Divider(height: 1, color: P.line),
                Flexible(
                  child: loading
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(30),
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : entries.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(30),
                              child: Center(
                                child: Text(
                                  err ?? '这个目录里没有子文件夹',
                                  style: T2.caption,
                                ),
                              ),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              itemCount: entries.length,
                              itemBuilder: (_, i) {
                                final e = entries[i];
                                final nm = (e['name'] ?? '').toString();
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => load(
                                        '$curPath/$nm'.replaceAll('//', '/')),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 12),
                                      decoration: BoxDecoration(
                                        color: P.surface,
                                        borderRadius:
                                            BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(Icons.folder,
                                              size: 18, color: P.primary),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(nm,
                                                maxLines: 1,
                                                overflow:
                                                    TextOverflow.ellipsis,
                                                style: t(13.5,
                                                    w: FontWeight.w500,
                                                    color: P.ink)),
                                          ),
                                          Icon(Icons.chevron_right,
                                              size: 16, color: P.ink3),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (picked != null && mounted) {
      AppSession.I.setQuarkStartPath(picked);
      setState(() {});
      showToast(context, '启动目录已设为 $picked');
    }
  }

  /// 夸克片库启动页：连上 OpenList 后的首屏。
  /// 不直接砸一个根目录列表给用户，而是先给三条入口：
  /// 继续上次目录 / 从启动目录开始 / 看片库现状。
  Widget _landing(AppSession s) {
    // 用缓存里的挂载点算起始路径（_landing 是同步 widget，不能 await）
    final startPath = _homePathSync();
    final lastPath = s.quarkPath;
    // 只展示合法的 OpenList 路径，避免把网页地址当目录显示
    final showLast = lastPath.isNotEmpty &&
        lastPath.startsWith('/') &&
        !lastPath.contains('://') &&
        lastPath != startPath;
    final lib = s.remoteVideos;
    return ListView(
      padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 24),
      children: [
        // 顶部状态卡
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(P.rCardLg),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.cloud_done_outlined, size: 18, color: P.primary),
                  const SizedBox(width: 8),
                  Text('OpenList 已连接', style: T2.cardTitle),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                Uri.parse(s.quarkBase).host,
                style: T2.caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _statChip('片库 ${lib.length}', Icons.video_library_outlined),
                  const SizedBox(width: 8),
                  // 启动目录：已登录后也能改（之前只有登录表单里有这个入口，
                  // 登录成功就看不到了，用户没法再设置）
                  GestureDetector(
                    onTap: _pickStartPath,
                    child: _statChip('启动目录 · 点此修改', Icons.folder_open),
                  ),
                ],
              ),
              if (startPath.isNotEmpty && startPath != '/') ...[
                const SizedBox(height: 8),
                Text(
                  startPath,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t(11.5, color: P.ink3),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 继续上次目录
        if (showLast)
          _landingRow(
            icon: Icons.history,
            title: '继续上次目录',
            subtitle: lastPath,
            onTap: () {
              setState(() {
                _stack = [lastPath];
                _showLanding = false;
              });
              _reload();
            },
          ),
        // 从启动目录开始
        _landingRow(
          icon: Icons.folder_special_outlined,
          title: startPath == '/' ? '从根目录开始浏览' : '从启动目录开始',
          subtitle: startPath,
          onTap: () {
            setState(() {
              _stack = [startPath];
              _showLanding = false;
            });
            _reload();
          },
        ),
        // 直接进片库播放
        _landingRow(
          icon: Icons.play_circle_outline,
          title: '看片库里的片子',
          subtitle: lib.isEmpty ? '片库还是空的' : '已导入 ${lib.length} 个',
          onTap: lib.isEmpty
              ? null
              : () {
                  // 片库列表在「一起看」页，这里只做提示，避免重复造列表
                  showToast(context, '去「一起看」页选片播放');
                },
        ),
        const SizedBox(height: 16),
        // 说明
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: P.surfaceAlt,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('怎么用', style: t(12.5, w: FontWeight.w700, color: P.ink2)),
              const SizedBox(height: 6),
              Text(
                '进入目录后点视频＝立即导入并播放；\n'
                '点「多选导入」可勾选多个，或一键全选整个目录。\n'
                '导入的片子会自动续链，过期不用重新导入。',
                style: t(12, w: FontWeight.w500, color: P.ink2, height: 1.5),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _statChip(String label, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: P.secondaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: P.onSecondaryContainer),
          const SizedBox(width: 5),
          Text(label,
              style: t(11.5, w: FontWeight.w600, color: P.onSecondaryContainer)),
        ],
      ),
    );
  }

  Widget _landingRow({
    required IconData icon,
    required String title,
    required String subtitle,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.rCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: enabled ? P.primaryContainer : P.surfaceHigh,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon,
                      size: 20,
                      color: enabled ? P.onPrimaryContainer : P.ink3),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: t(14,
                              w: FontWeight.w600,
                              color: enabled ? P.ink : P.ink3)),
                      const SizedBox(height: 2),
                      Text(subtitle,
                          style: t(11.5, w: FontWeight.w500, color: P.ink3),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                if (enabled)
                  Icon(Icons.chevron_right_rounded, size: 20, color: P.ink3),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _browser(AppSession s) {
    final vids = _entries
        .where((e) => e['is_dir'] != true && _isVideo(e))
        .map((e) => (e['name'] ?? '').toString())
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 面包屑导航
        Padding(
          padding: EdgeInsets.symmetric(horizontal: P.pageH),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _crumb('↩', _goBack),
                // 回到启动页（不是上一级目录）
                _crumb('⌂', () => setState(() {
                      _showLanding = true;
                      _selectMode = false;
                      _picked.clear();
                    })),
                for (final seg in _breadcrumb())
                  _crumb(seg, null),
                const SizedBox(width: 8),
                InkWell(
                  onTap: _busy ? null : _reload,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: _loadingDir
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(Icons.refresh, size: 18, color: P.primary),
                  ),
                ),
                // 把当前目录设为启动目录：浏览到想设的目录时点一下即可，
                // 不用退出去重新登录。
                InkWell(
                  onTap: () {
                    // 存之前先清洗：_curPath 可能是脏的夸克网页 URL
                    // （旧版本把网页地址当路径存下来），直接存会让
                    // 下次启动列目录失败、回退到根目录。
                    final clean =
                        SubtitleService.cleanQuarkPath(_curPath);
                    final save = clean.isNotEmpty ? clean : _curPath;
                    AppSession.I.setQuarkStartPath(save);
                    setState(() {});
                    showToast(context, '启动目录已设为 $save');
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(Icons.folder_special_outlined,
                        size: 18, color: P.primary),
                  ),
                ),
              ],
            ),
          ),
        ),
        // 扫描导入：**始终显示**，不受「当前目录有没有视频」限制。
        //
        // 为什么单独一行：用户导入电影时，目标是「进到某个大目录，
        // 一次性把里面所有剧/电影都收进来」。这时当前目录往往只有子文件夹、
        // 自己没视频，旧的多选工具条根本不出现，用户只能一个个文件夹点进去，
        // 非常麻烦（用户原话「我导入电影时很麻烦」）。
        Padding(
          padding: EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 0),
          child: Row(
            children: [
              _miniAction(
                icon: Icons.travel_explore,
                label: '扫描整个目录',
                onTap: _busy || _loadingDir ? null : _scanAndImport,
              ),
              const SizedBox(width: 8),
              if (_curPath != '/')
                _miniAction(
                  icon: Icons.subdirectory_arrow_right,
                  label: '导入本目录',
                  onTap: _busy || vids.isEmpty
                      ? null
                      : () => _importDirDialog({
                            'name': _curPath.split('/')
                                .where((e) => e.trim().isNotEmpty)
                                .last,
                          }),
                ),
              const Spacer(),
            ],
          ),
        ),
        // 多选工具条：只有当前目录里有视频才显示
        if (vids.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 0),
            child: Row(
              children: [
                _miniAction(
                  icon: _selectMode
                      ? Icons.close
                      : Icons.checklist_rtl_outlined,
                  label: _selectMode ? '退出多选' : '多选导入',
                  onTap: _busy
                      ? null
                      : () => setState(() {
                            _selectMode = !_selectMode;
                            if (!_selectMode) _picked.clear();
                          }),
                ),
                if (_selectMode) ...[
                  const SizedBox(width: 8),
                  _miniAction(
                    icon: Icons.select_all,
                    label: '全选',
                    onTap: _busy
                        ? null
                        : () => setState(() {
                              if (_picked.length == vids.length) {
                                _picked.clear();
                              } else {
                                _picked
                                  ..clear()
                                  ..addAll(vids);
                              }
                            }),
                  ),
                ],
                const Spacer(),
                if (_selectMode)
                  Text('已选 ${_picked.length}/${vids.length}',
                      style: T2.caption),
              ],
            ),
          ),
        Expanded(
          child: _entries.isEmpty
              ? (_loadingDir
                  ? const LoadingBlock()
                  : Center(
                      child: Text(
                        _dirError.isNotEmpty ? _dirError : '空目录',
                        style: T2.caption,
                      ),
                    ))
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(P.pageH, 10, P.pageH, 20),
                    children: [
                      for (final e in _entries) _entryTile(e),
                    ],
                  ),
                ),
        ),
        // 底部批量操作条
        if (_selectMode)
          Padding(
            padding: EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: (_busy || _picked.isEmpty) ? null : _importPicked,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  _importTotal != null
                      ? '正在导入 ${_importDone ?? 0}/$_importTotal'
                      : '导入 ${_picked.length} 个到片库',
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 小号文字按钮（多选工具条用）
  Widget _miniAction({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return Material(
      color: enabled ? P.secondaryContainer : P.surfaceAlt,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 14,
                  color: enabled ? P.onSecondaryContainer : P.ink3),
              const SizedBox(width: 5),
              Text(label,
                  style: t(12,
                      w: FontWeight.w600,
                      color: enabled ? P.onSecondaryContainer : P.ink3)),
            ],
          ),
        ),
      ),
    );
  }

  List<String> _breadcrumb() {
    final out = <String>[];
    var acc = '';
    for (final seg in _curPath.split('/')) {
      if (seg.isEmpty) continue;
      acc = '$acc/$seg';
      out.add(acc);
    }
    return out;
  }

  Widget _crumb(String seg, VoidCallback? onTap) {
    final isBack = seg == '↩';
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: isBack ? P.primaryContainer : P.surfaceHigh,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            child: Text(
              seg,
              style: t(12,
                  w: FontWeight.w600,
                  color: isBack ? P.onPrimaryContainer : P.ink2),
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  //  绑定为剧集（片库元数据）
  // ============================================================
  /// 把当前目录里的一个视频文件绑成「某剧 第 N 季 第 M 集」。
  /// 绑好之后它才会出现在片库海报墙（只显示识别出来的）。
  Future<void> _bindDialog(Map<String, dynamic> entry) async {
    final fileName = (entry['name'] ?? '').toString();
    if (fileName.isEmpty) return;
    final fullPath = '${_curPath.endsWith('/') ? _curPath : '$_curPath/'}$fileName'
        .replaceAll('//', '/');

    await LibraryStore.I.load();
    if (!mounted) return;

    // 文件名里能猜出季集就先填上，省得手打。
    // 季号也可能写在当前目录名里（「第十季」），一起传进去。
    final guess = LibraryStore.guessEpisode(
      fileName,
      parentDir: LibraryStore.guessSeriesTitle(fullPath),
    );
    final titleCtrl = TextEditingController(
        text: LibraryStore.guessSeriesTitle(fullPath));
    final yearCtrl = TextEditingController();
    final posterCtrl = TextEditingController();
    final seasonCtrl = TextEditingController(text: '${guess?.season ?? 1}');
    final episodeCtrl =
        TextEditingController(text: '${guess?.episode ?? 0}');
    String seriesId = '';

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          decoration: BoxDecoration(
            color: P.bg,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: StatefulBuilder(
            builder: (ctx2, setSheet) {
              final existing = LibraryStore.I.allSeries;
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: P.line,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text('绑定为剧集', style: T2.cardTitle),
                    const SizedBox(height: 4),
                    Text(fileName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: T2.caption),
                    const SizedBox(height: 14),

                    // 已有剧集：直接选
                    if (existing.isNotEmpty) ...[
                      Text('选已有剧集', style: T2.caption),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in existing)
                            GestureDetector(
                              onTap: () => setSheet(() {
                                seriesId = m.id;
                                titleCtrl.text = m.title;
                                yearCtrl.text = m.year;
                                posterCtrl.text = m.posterUrl;
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 11, vertical: 7),
                                decoration: BoxDecoration(
                                  color: seriesId == m.id
                                      ? P.accentSoft
                                      : P.surfaceAlt,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  m.title,
                                  style: t(12,
                                      w: FontWeight.w600,
                                      color: seriesId == m.id
                                          ? P.primary
                                          : P.ink2),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ],

                    _bindField(titleCtrl, '剧名'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: _bindField(yearCtrl, '年份（可空）')),
                        const SizedBox(width: 10),
                        Expanded(child: _bindField(posterCtrl, '海报 URL（可空）')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                            child: _bindField(seasonCtrl, '季',
                                keyboard: TextInputType.number)),
                        const SizedBox(width: 10),
                        Expanded(
                            child: _bindField(episodeCtrl, '集',
                                keyboard: TextInputType.number)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: Pressable(
                        onTap: () async {
                          final title = titleCtrl.text.trim();
                          if (title.isEmpty) {
                            showToast(context, '剧名不能为空');
                            return;
                          }
                          final meta = await LibraryStore.I.upsertSeries(
                            title: title,
                            year: yearCtrl.text.trim(),
                            posterUrl: posterCtrl.text.trim(),
                          );
                          await LibraryStore.I.bindEpisode(
                            quarkPath: fullPath,
                            seriesId: meta.id,
                            season:
                                int.tryParse(seasonCtrl.text.trim()) ?? 1,
                            episode:
                                int.tryParse(episodeCtrl.text.trim()) ?? 0,
                          );
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            color: P.primary,
                            borderRadius: BorderRadius.circular(P.rCard),
                          ),
                          child: Center(
                            child: Text('保存绑定',
                                style: t(14,
                                    w: FontWeight.w700,
                                    color: Colors.white)),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );

    titleCtrl.dispose();
    yearCtrl.dispose();
    posterCtrl.dispose();
    seasonCtrl.dispose();
    episodeCtrl.dispose();

    if (saved == true && mounted) {
      showToast(context, '已绑定，可在「片库」里看到');
    }
  }

  // ============================================================
  //  整个目录一键导入片库
  // ============================================================
  /// 把一个目录里的所有视频绑成同一部剧的集。
  ///
  /// 用户已经按目录分好类（一个文件夹 = 一部剧），所以这里不需要再让
  /// 用户逐个勾选文件：进目录 → 点图标 → 填剧名（默认目录名）→ 导入。
  /// 扫描当前目录（递归）→ 预览 → 批量导入。
  ///
  /// 这是「导入电影很麻烦」的主解法：不用一个个文件夹点进去，
  /// 在上一级目录点一下，扫到底下的所有剧和电影，一次导入。
  Future<void> _scanAndImport() async {
    if (!AppSession.I.hasServer) {
      showToast(context, '还没连 SyncWatch 服务器');
      return;
    }
    final root = _curPath.isEmpty ? '/' : _curPath;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ScanPreviewScreen(
        rootPath: root,
        onDone: (n) {
          if (n > 0) {
            showToast(context, '已导入 $n 部到片库');
          }
        },
      ),
    ));
    if (!mounted) return;
    await LibraryStore.I.load();
    if (mounted) setState(() {});
  }

  Future<void> _importDirDialog(Map<String, dynamic> dirEntry) async {
    final dirName = (dirEntry['name'] ?? '').toString();
    if (dirName.isEmpty) return;
    final dirPath = '${_curPath.endsWith('/') ? _curPath : '$_curPath/'}$dirName'
        .replaceAll('//', '/');

    await LibraryStore.I.load();
    if (!mounted) return;

    // 拉目录内容，先确认里面有多少视频，别让用户点了才发现是空的。
    // 必须用 quarkListAll 自动翻页：OpenList 单页最多 200 条，
    // 一季常有 500+ 集，只拉一页会漏掉后面的（用户反馈过只导入前 200 个）。
    final files = await AppSession.I.quarkListAll(dirPath);
    if (!mounted) return;
    final vids = files
        .where((f) => f['is_dir'] != true && LibraryStore.isVideoFile(
            (f['name'] ?? '').toString()))
        .map((f) => (f['name'] ?? '').toString())
        .where((n) => n.isNotEmpty)
        .toList();

    // 剧名默认值：用**当前文件夹名**（去掉季号噪音），不是父目录。
    //
    // guessSeriesTitle 是「取倒数第二个路径段」，那是给「单文件绑定」用的
    // （文件路径 /动画/某番/01.mp4 → 某番）。但导入整个目录时，dirPath 本身
    // 就是目标文件夹，用父目录会取错——比如 /夸克/S02 会变成「夸克」。
    //
    // 而且 S02 / 第二季 这种纯季号文件夹，清洗后返回空串，
    // 输入框留空提示用户填真实剧名（否则搜出来全是无关的「某某 S02」）。
    final segs =
        dirPath.split('/').where((e) => e.trim().isNotEmpty).toList();
    final folderName = segs.isEmpty ? '' : segs.last;
    final titleCtrl = TextEditingController(
        text: LibraryStore.cleanFolderName(folderName));
    final yearCtrl = TextEditingController();
    final posterCtrl = TextEditingController();
    final overviewCtrl = TextEditingController();

    var scraping = false;
    String scrapeMsg = '';

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          decoration: BoxDecoration(
            color: P.bg,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: StatefulBuilder(
            builder: (ctx2, setSheet) {
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: P.line,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text('导入整个目录', style: T2.cardTitle),
                    const SizedBox(height: 4),
                    Text(
                      vids.isEmpty
                          ? '$dirName · 目录里没有视频文件'
                          : '$dirName · 发现 ${vids.length} 个视频',
                      style: T2.caption,
                    ),
                    const SizedBox(height: 14),
                    _bindField(titleCtrl, '剧名'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: _bindField(yearCtrl, '年份（可空）')),
                        const SizedBox(width: 10),
                        Expanded(
                            child: _bindField(posterCtrl, '海报 URL（可空）')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _bindField(overviewCtrl, '简介（可空）'),
                    const SizedBox(height: 12),

                    // 一键刮削：搜豆瓣 + TMDB，**列出所有结果让你挑**
                    // 不自动取第一条——同一部片常有多个条目（台配版/原版/剧场版），
                    // 自动选经常选错，让用户点一下最省事。
                    Pressable(
                      onTap: scraping || vids.isEmpty
                          ? null
                          : () async {
                              final kw = titleCtrl.text.trim();
                              if (kw.isEmpty) {
                                showToast(context, '先填剧名再刮削');
                                return;
                              }
                              setSheet(() {
                                scraping = true;
                                scrapeMsg = '正在搜索…';
                              });
                              List<ScrapeResult> list = const [];
                              try {
                                list = await Scraper.searchAll(kw);
                              } catch (e) {
                                if (mounted) {
                                  setSheet(() => scrapeMsg = '搜索出错：$e');
                                }
                              } finally {
                                // finally 保证 scraping 一定归位，
                                // 之前异常路径漏掉复位，界面就卡在「正在搜索…」
                                if (mounted) {
                                  setSheet(() => scraping = false);
                                }
                              }
                              if (!mounted) return;
                              if (list.isEmpty) {
                                setSheet(() => scrapeMsg = '没搜到，可手动填海报');
                                return;
                              }
                              setSheet(() =>
                                  scrapeMsg = '搜到 ${list.length} 条，点选替换');
                              // 弹列表让用户挑
                              final picked = await _pickScrapeResult(list, kw);
                              if (picked == null || !mounted) return;
                              setSheet(() {
                                if (picked.posterUrl.isNotEmpty) {
                                  posterCtrl.text = picked.posterUrl;
                                }
                                if (picked.overview.isNotEmpty) {
                                  overviewCtrl.text = picked.overview;
                                }
                                if (picked.year.isNotEmpty) {
                                  yearCtrl.text = picked.year;
                                }
                                scrapeMsg =
                                    '已选《${picked.title}》(${picked.source == 'tmdb' ? 'TMDB' : '豆瓣'})';
                              });
                            },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: P.surfaceAlt,
                          borderRadius: BorderRadius.circular(P.rCard),
                        ),
                        child: Row(
                          children: [
                            if (scraping)
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: P.primary),
                              )
                            else
                              Icon(Icons.auto_awesome,
                                  size: 15, color: P.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                scrapeMsg.isEmpty ? '自动刮削海报和简介' : scrapeMsg,
                                style: t(12.5,
                                    w: FontWeight.w600,
                                    color: scrapeMsg.isEmpty
                                        ? P.ink2
                                        : P.primary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: Pressable(
                        onTap: vids.isEmpty
                            ? null
                            : () async {
                                final title = titleCtrl.text.trim();
                                if (title.isEmpty) {
                                  showToast(context, '剧名不能为空');
                                  return;
                                }
                                final r =
                                    await LibraryStore.I.importDirectory(
                                  dirPath: dirPath,
                                  fileNames: vids,
                                  seriesTitle: title,
                                  year: yearCtrl.text.trim(),
                                  posterUrl: posterCtrl.text.trim(),
                                  overview: overviewCtrl.text.trim(),
                                );
                                if (ctx.mounted) {
                                  Navigator.pop(ctx, r.count > 0);
                                }
                              },
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            color: vids.isEmpty ? P.line : P.primary,
                            borderRadius: BorderRadius.circular(P.rCard),
                          ),
                          child: Center(
                            child: Text(
                                vids.isEmpty
                                    ? '没有可导入的视频'
                                    : '导入 ${vids.length} 集',
                                style: t(14,
                                    w: FontWeight.w700,
                                    color: Colors.white)),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );

    titleCtrl.dispose();
    yearCtrl.dispose();
    posterCtrl.dispose();
    overviewCtrl.dispose();

    if (saved == true && mounted) {
      showToast(context, '已导入片库，可在「片库」里看到');
    }
  }

  /// 刮削结果选择列表（带搜索框，可改关键词重搜）。
  ///
  /// 为什么要有输入框：目录名常常是 `S02`、`第十季` 这种纯季号，
  /// 拿它去搜当然搜不到「蜡笔小新」。让用户在这里直接改成正确剧名重搜，
  /// 比退出去改目录名方便得多。
  Future<ScrapeResult?> _pickScrapeResult(
    List<ScrapeResult> initial,
    String initialQuery,
  ) async {
    final kwCtrl = TextEditingController(text: initialQuery);
    var list = initial;
    var busy = false;
    var msg = '';
    // 由 builder 内部赋值，外部通过它触发重搜
    Future<void> Function()? doRescrape;

    final result = await showModalBottomSheet<ScrapeResult>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.85,
          ),
          decoration: BoxDecoration(
            color: P.bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: StatefulBuilder(
            builder: (ctx2, setSheet) {
              // 在 builder 内部定义，才能用 setSheet 刷新这一层
              doRescrape = () async {
                final kw = kwCtrl.text.trim();
                if (kw.isEmpty) return;
                setSheet(() {
                  busy = true;
                  msg = '';
                });
                List<ScrapeResult> next = const [];
                try {
                  next = await Scraper.searchAll(kw);
                } catch (e) {
                  if (mounted) setSheet(() => msg = '搜索出错：$e');
                } finally {
                  if (mounted) setSheet(() => busy = false);
                }
                if (!mounted) return;
                setSheet(() {
                  list = next;
                  msg = next.isEmpty ? '没搜到「$kw」' : '搜到 ${next.length} 条';
                });
              };

              return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: P.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text('选择匹配的条目', style: T2.cardTitle),
                    const Spacer(),
                    Text('${list.length} 条', style: T2.caption),
                  ],
                ),
                const SizedBox(height: 10),

                // ---- 搜索框：改关键词重搜 ----
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: P.surfaceAlt,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.search, size: 18, color: P.ink3),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: kwCtrl,
                                style: t(14, color: P.ink),
                                cursorColor: P.primary,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) => doRescrape?.call(),
                                decoration: InputDecoration(
                                  isDense: true,
                                  filled: false,
                                  border: InputBorder.none,
                                  hintText: '改剧名重搜，如「蜡笔小新」',
                                  hintStyle: t(13.5, color: P.ink3),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PillButton(
                      label: '搜索',
                      kind: PillKind.soft,
                      height: 44,
                      fontSize: 13,
                      loading: busy,
                      onTap: busy ? null : () => doRescrape?.call(),
                    ),
                  ],
                ),
                if (msg.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(msg,
                      style: t(12, w: FontWeight.w600, color: P.primary)),
                ],
                const SizedBox(height: 10),

                Flexible(
                  child: list.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 30),
                          child: Center(
                            child: Text(
                              busy ? '正在搜索…' : '没有结果，换个关键词试试',
                              style: T2.caption,
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: list.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, i) => _scrapeRow(ctx2, list[i]),
                        ),
                ),
              ],
              );
            },
          ),
        ),
      ),
    );

    kwCtrl.dispose();
    return result;
  }

  /// 单条刮削结果（选择列表里的一行）
  Widget _scrapeRow(BuildContext ctx, ScrapeResult r) {
    final hasPoster = r.posterUrl.trim().isNotEmpty;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.pop(ctx, r),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 52,
                height: 74,
                child: hasPoster
                    ? Image.network(
                        r.posterUrl,
                        fit: BoxFit.cover,
                        headers: posterHeadersFor(r.posterUrl),
                        errorBuilder: (_, __, ___) => _posterFallback(r.title),
                      )
                    : _posterFallback(r.title),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(14, w: FontWeight.w700, color: P.ink),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: r.source == 'tmdb'
                              ? P.primaryContainer
                              : P.surfaceAlt,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          r.source == 'tmdb' ? 'TMDB' : '豆瓣',
                          style: t(9,
                              w: FontWeight.w700,
                              color: r.source == 'tmdb'
                                  ? P.onPrimaryContainer
                                  : P.ink3),
                        ),
                      ),
                      if (r.year.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(r.year, style: t(11, color: P.ink3)),
                      ],
                      if (r.tags.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(r.tags.first, style: t(11, color: P.ink3)),
                      ],
                    ],
                  ),
                  if (r.overview.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      r.overview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t(11.5, color: P.ink2, height: 1.35),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 无海报时的占位（剧名首字）
  Widget _posterFallback(String title) {
    return Container(
      color: P.surfaceAlt,
      alignment: Alignment.center,
      child: Text(
        title.isEmpty ? '?' : title.characters.first,
        style: t(20, w: FontWeight.w800, color: P.ink3),
      ),
    );
  }

  Widget _bindField(TextEditingController c, String hint,
      {TextInputType? keyboard}) {
    return TextField(
      // 必须传 controller：之前漏了这行，输入框显示的是 hint，
      // 用户输入的内容根本没进 c，导致「填了剧名但搜索还是用文件夹名」。
      controller: c,
      keyboardType: keyboard,
      style: t(13, color: P.ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: t(13, color: P.ink3),
        isDense: true,
        filled: true,
        fillColor: P.surfaceAlt,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _entryTile(Map<String, dynamic> e) {
    final name = (e['name'] ?? '').toString();
    final isDir = e['is_dir'] == true;
    final isVid = _isVideo(e);
    final picked = _picked.contains(name);
    // 多选模式下只有视频可勾；目录仍可点进去（方便换目录再选）
    final canPick = _selectMode && !isDir && isVid;
    final IconData icon;
    if (isDir) {
      icon = Icons.folder;
    } else if (isVid) {
      icon = Icons.play_circle_outline;
    } else {
      icon = Icons.insert_drive_file_outlined;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: picked ? P.primaryContainer : P.surface,
        borderRadius: BorderRadius.circular(P.rCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (canPick) {
              setState(() {
                if (!_picked.remove(name)) _picked.add(name);
              });
              return;
            }
            _openEntry(e);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                if (canPick) ...[
                  Icon(
                    picked ? Icons.check_circle : Icons.circle_outlined,
                    size: 20,
                    color: picked ? P.onPrimaryContainer : P.ink3,
                  ),
                  const SizedBox(width: 12),
                ],
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: isDir ? P.secondaryContainer : P.surfaceHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon,
                      size: 19,
                      color: isDir ? P.onSecondaryContainer : P.ink2),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    name,
                    style: t(14,
                        w: FontWeight.w600,
                        color: picked ? P.onPrimaryContainer : P.ink),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isDir && !_selectMode) ...[
                  // 整个目录一键导入片库：把目录里所有视频绑成同一部剧的集
                  GestureDetector(
                    onTap: () => _importDirDialog(e),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(Icons.library_add_outlined,
                          size: 20, color: P.ink2),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: P.ink3),
                ],
                if (isVid && !_selectMode) ...[
                  // 绑定为剧集：把当前文件挂到某剧的某集上，
                  // 之后它才会出现在片库海报墙里。
                  GestureDetector(
                    onTap: () => _bindDialog(e),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(Icons.more_horiz, size: 20, color: P.ink2),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: P.ink3),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}