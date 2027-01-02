import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'drive_cache.dart';
import 'folder_import.dart';
import 'remote_diagnostics.dart';
import 'source_list.dart';
import 'ui/liquid_glass/controls.dart';
import 'pan115_qr.dart';
import 'bilibili/bili_qr.dart';

typedef DriveData = Map<String, dynamic>;
typedef DriveRequest = Future<DriveData> Function(DriveData fields);

enum _Step { list, add, qr, save, browse, review, done, metadata }

class RoomDrive extends StatefulWidget {
  const RoomDrive({
    super.key,
    required this.request,
    required this.owner,
    required this.roomId,
    this.cacheScope,
    this.enrich,
    this.isCurrent,
    this.otherSources = const [],
    this.mounts,
    this.network = false,
    this.openNetworkGroupCreate,
    this.refreshNetworkGroups,
    this.openLive,
    this.openBili,
    this.pan115Qr,
    required this.openLibrary,
  });
  final DriveRequest request;
  final bool Function()? isCurrent;
  final Future<void> Function(String work)? enrich;
  final bool owner;
  final String roomId;
  final String? cacheScope;
  final List<Widget> otherSources;
  final VoidCallback? mounts;
  final bool network;
  final VoidCallback? openNetworkGroupCreate;
  final VoidCallback? refreshNetworkGroups;
  final VoidCallback? openLive, openBili;
  final Pan115QrClient? pan115Qr;
  final VoidCallback openLibrary;
  @override
  State<RoomDrive> createState() => _RoomDriveState();
}

class _RoomDriveState extends State<RoomDrive> {
  _Step step = _Step.list;
  final name = TextEditingController(text: '夸克网盘');
  final keyInput = TextEditingController();
  final cookieInput = TextEditingController();
  bool busy = false, more = false, configured = false;
  bool is115 = false, cookieObscure = true, cookieMode = false;
  String selectedLoginApp = 'tv';
  String? error, flow, folder;
  Uint8List? image;
  Pan115QrSession? qrSession;
  Pan115QrStatus? qrStatus;
  List<List<bool>>? qrMatrix;
  bool _polling115 = false;
  CancelToken? _qrPollCancel;
  Timer? expiry, qrPoll;
  late final bool _ownsPan115Qr;
  late final Pan115QrClient pan115Qr;
  List<DriveData> drives = [], entries = [];
  final path = <DriveData>[];
  DriveData? drive, selected;
  int page = 1, versions = 0;
  final parents = <(List<DriveData>, int, bool)>[];
  DriveCache? cache;
  bool hasSnapshot = false;
  static final _cookieKeyPattern = RegExp(
    r"^[A-Za-z0-9!#$%&'*+\-.^_`|~]+$",
  );
  static final _cookieValuePattern = RegExp(
    r'^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]+$',
  );
  @override
  void initState() {
    super.initState();
    _ownsPan115Qr = widget.pan115Qr == null;
    pan115Qr = widget.pan115Qr ?? Pan115QrClient();
    final scope = widget.cacheScope;
    if (scope != null) {
      cache = DriveCache(scope, widget.roomId, widget.owner);
      final previous = cache!.read();
      if (previous != null) {
        drives = previous;
        hasSnapshot = true;
      }
    }
  }

  void remember() {
    hasSnapshot = true;
    if (cache != null) unawaited(cache!.write(drives));
  }

  void releasePairing() {
    expiry?.cancel();
    expiry = null;
    qrPoll?.cancel();
    qrPoll = null;
    _qrPollCancel?.cancel('pairing released');
    _qrPollCancel = null;
    _polling115 = false;
    image = null;
    qrSession = null;
    qrStatus = null;
    qrMatrix = null;
    cookieInput.clear();
    folder = null;
    final pending = flow;
    flow = null;
    if (pending != null) {
      unawaited(
        widget
            .request({'action': 'cancel', 'flow': pending})
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  @override
  void dispose() {
    releasePairing();
    if (_ownsPan115Qr) pan115Qr.close(force: true);
    name.dispose();
    keyInput.dispose();
    cookieInput.dispose();
    super.dispose();
  }

  Future<void> run(
    DriveData fields,
    FutureOr<void> Function(DriveData) apply,
  ) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final request = widget.request;
    try {
      final response = await request(fields);
      if (!mounted) {
        if ({'start', 'start115'}.contains(fields['action']) &&
            response['flow'] is String) {
          await request({'action': 'cancel', 'flow': response['flow']});
        }
        return;
      }
      await apply(response);
    } catch (e) {
      if (!mounted) return;
      error = switch (e is SourceFailure ? e.code : null) {
        'SOURCE_CREDENTIALS_REQUIRED' => '首次导入新作品需房主配置 TMDB 并亲自导入。',
        'QUARK_DEVICE_LIMIT' => '夸克登录设备已达上限，请移除闲置设备后重试。',
        'QR_UNAVAILABLE' => '暂未确认授权，请检查扫码结果或重新绑定。',
        'QR_EXPIRED' => '二维码已过期，请重新获取。',
        'COOKIE_INVALID' => '115 Cookie 无效或已过期，请核对 UID/CID/SEID 后重试。',
        'FOLDER_NOT_FOUND' => '未在网盘根目录找到「星辰影库」，请先创建后重试。',
        'DUPLICATE_NAME' => '本房间已有同名网盘，请更换名称。',
        'LIMIT_REACHED' => '已达到服务端数量上限。',
        'FORBIDDEN' => '当前账号没有操作权限。',
        'STALE_SOURCE' || 'STALE_REQUEST' => '房间、授权或文件已变化，请返回片源重新打开。',
        'BUSY' => '网盘正在处理其他任务，请稍后重试。',
        'INVALID_INPUT' => '请检查输入内容和服务端支持的操作。',
        'NOT_FOUND' => '没有匹配的作品，请核对 TMDB 编号。',
        _ =>
          fields['action'] == 'confirm'
              ? '授权未完成，请检查扫码结果和网盘根目录中的「星辰影库」。'
              : '未能确认操作结果，请检查连接并刷新后核对。',
      };
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  void showList() {
    if (busy) return;
    releasePairing();
    keyInput.clear();
    cookieInput.clear();
    setState(() {
      parents.clear();
      path.clear();
      entries = [];
      drive = null;
      selected = null;
      error = null;
      step = _Step.list;
    });
  }

  void refresh() => run({'action': 'list'}, (r) {
    drives = DriveCache.parse(r['drives']);
    remember();
  });

  void start() => run({'action': 'start'}, (r) {
    flow = r['flow'] as String;
    final bytes = base64Decode(r['image'] as String);
    final ms = r['remainingMs'] as int;
    if (bytes.isEmpty || ms <= 0) throw const FormatException();
    image = bytes;
    step = _Step.qr;
    expiry = Timer(Duration(milliseconds: ms), () {
      if (!mounted) return;
      setState(() {
        image = null;
        if (!busy) {
          flow = null;
          step = _Step.add;
          error = '二维码已过期，请重新获取。';
        }
      });
    });
  });

  void _startExpiry(int milliseconds) {
    expiry?.cancel();
    expiry = Timer(Duration(milliseconds: milliseconds), () {
      if (!mounted) return;
      if (busy) {
        _startExpiry(const Duration(milliseconds: 500).inMilliseconds);
        return;
      }
      if (step != _Step.qr && step != _Step.save) return;
      releasePairing();
      setState(() {
        step = _Step.add;
        error = '二维码已过期，请重新获取。';
      });
    });
  }

  void _scheduleNext115Poll(Pan115QrSession session) {
    qrPoll?.cancel();
    qrPoll = Timer(const Duration(milliseconds: 2500), () {
      if (mounted && qrSession == session && step == _Step.qr) {
        unawaited(poll115());
      }
    });
  }

  Future<void> start115Qr() async {
    if (busy) return;
    releasePairing();
    setState(() {
      busy = true;
      error = null;
    });
    final revision = RemoteDiagnostics.sessionRevision;
    try {
      final session = await pan115Qr.start();
      if (!mounted) return;
      final matrix = biliQrMatrix(session.qrcode);
      qrSession = session;
      qrMatrix = matrix;
      qrStatus = Pan115QrStatus.waiting;
      step = _Step.qr;
      _startExpiry(const Duration(minutes: 5).inMilliseconds);
      _scheduleNext115Poll(session);
    } catch (e) {
      if (revision == RemoteDiagnostics.sessionRevision) {
        NetworkLogController.instance.addFailure('115 扫码 · 获取二维码', e);
      }
      if (mounted) error = '115 暂时无法获取二维码，请稍后重试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> poll115() async {
    final session = qrSession;
    if (busy || _polling115 || session == null || !mounted) return;
    qrPoll?.cancel();
    qrPoll = null;
    _polling115 = true;
    final token = CancelToken();
    _qrPollCancel = token;
    final revision = RemoteDiagnostics.sessionRevision;
    var scheduleNext = false;
    try {
      final status = await pan115Qr.poll(session, cancelToken: token);
      if (!mounted || qrSession != session || token.isCancelled) return;
      if (status == Pan115QrStatus.expired ||
          status == Pan115QrStatus.canceled) {
        releasePairing();
        setState(() {
          step = _Step.add;
          error = status == Pan115QrStatus.canceled
              ? '已取消扫码授权，请重新获取。'
              : '二维码已过期，请重新获取。';
        });
        return;
      }
      setState(() {
        qrStatus = status;
        error = null;
      });
      if (status == Pan115QrStatus.confirmed) {
        await start115Server(session);
        return;
      }
      scheduleNext = true;
    } catch (e) {
      if ((e is DioException && CancelToken.isCancel(e)) || token.isCancelled) {
        return;
      }
      if (!mounted || qrSession != session) return;
      if (revision == RemoteDiagnostics.sessionRevision) {
        NetworkLogController.instance.addFailure('115 扫码 · 状态轮询', e);
      }
      setState(() => error = '115 二维码状态暂时无法查询，请稍后重试。');
      scheduleNext = true;
    } finally {
      if (identical(_qrPollCancel, token)) _qrPollCancel = null;
      _polling115 = false;
      if (scheduleNext && mounted && qrSession == session && step == _Step.qr) {
        _scheduleNext115Poll(session);
      }
    }
  }

  Future<void> start115Server(Pan115QrSession session) async {
    qrPoll?.cancel();
    qrPoll = null;
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final revision = RemoteDiagnostics.sessionRevision;
    try {
      final response = await widget.request({
        'action': 'start115',
        'qrcodeToken': session.uid,
        'loginApp': selectedLoginApp,
      });
      if (!mounted) {
        if (response['flow'] is String) {
          await widget.request({'action': 'cancel', 'flow': response['flow']});
        }
        return;
      }
      if (qrSession != session) {
        if (response['flow'] is String) {
          unawaited(
            widget
                .request({'action': 'cancel', 'flow': response['flow']})
                .then<void>((_) {}, onError: (Object _) {}),
          );
        }
        return;
      }
      _apply115Binding(response);
    } catch (e) {
      if (revision == RemoteDiagnostics.sessionRevision) {
        NetworkLogController.instance.addFailure('115 扫码 · 服务端绑定', e);
      }
      if (mounted && qrSession == session) {
        final code = e is SourceFailure ? e.code : null;
        if (code == 'QR_EXPIRED') {
          releasePairing();
          setState(() {
            step = _Step.add;
            error = '二维码已过期，请重新获取。';
          });
        } else {
          setState(
            () => error = switch (code) {
              'QR_UNAVAILABLE' => '暂未确认授权，请检查扫码结果或重新绑定。',
              'FOLDER_NOT_FOUND' => '未在网盘根目录找到「星辰影库」，请先创建后重试。',
              _ => '115 授权未完成，请重新扫码后重试。',
            },
          );
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String? _sanitizeCookie(String raw) {
    if (utf8.encode(raw).length > 4096 ||
        raw.codeUnits.any((u) => u < 0x20 || u > 0x7e)) {
      return null;
    }
    const allowedKeys = {'UID', 'CID', 'SEID', 'KID'};
    final pairs = <String>[];
    final keys = <String>{};
    for (final segment in raw.split(';')) {
      final item = segment.trim();
      if (item.isEmpty) continue;
      final eq = item.indexOf('=');
      if (eq <= 0) return null;
      final key = item.substring(0, eq).trim();
      final value = item.substring(eq + 1).trim();
      if (!_cookieKeyPattern.hasMatch(key)) return null;
      if (value.isNotEmpty && !_cookieValuePattern.hasMatch(value)) return null;
      if (allowedKeys.contains(key)) {
        if (value.isEmpty) return null;
        if (keys.add(key)) pairs.add('$key=$value');
      }
    }
    if (!keys.containsAll({'UID', 'CID', 'SEID'})) return null;
    return pairs.join('; ');
  }

  void start115Cookie() {
    final sanitized = _sanitizeCookie(cookieInput.text);
    cookieInput.clear();
    if (sanitized == null) {
      setState(() => error = '请输入包含 UID、CID、SEID 的有效 115 Cookie。');
      return;
    }
    run({'action': 'start115', 'cookie': sanitized}, _apply115Binding);
  }

  void _apply115Binding(DriveData r) {
    final nextFlow = r['flow'];
    final folders = r['folders'];
    final remainingMs = r['remainingMs'];
    final root = folders is List
        ? folders
              .whereType<DriveData>()
              .where((v) => v['name'] == '星辰影库')
              .firstOrNull
        : null;
    if (nextFlow is! String ||
        root?['id'] is! String ||
        r['provider'] != '115' ||
        remainingMs is! int ||
        remainingMs <= 0) {
      throw const FormatException();
    }
    qrPoll?.cancel();
    qrPoll = null;
    _qrPollCancel?.cancel('bound');
    _qrPollCancel = null;
    flow = nextFlow;
    folder = root!['id'] as String;
    qrSession = null;
    qrStatus = null;
    qrMatrix = null;
    image = null;
    error = null;
    _startExpiry(remainingMs);
    name.text = '115 网盘';
    step = _Step.save;
  }

  void confirm() => run({'action': 'confirm', 'flow': flow}, (r) {
    final root = (r['folders'] as List).whereType<DriveData>().firstWhere(
      (v) => v['name'] == '星辰影库',
    );
    folder = root['id'] as String;
    image = null;
    step = _Step.save;
  });
  void save() {
    final label = name.text.trim();
    if (!RegExp(r'^[\p{L}\p{N} _-]{1,32}$', unicode: true).hasMatch(label)) {
      setState(() => error = '名称限 1–32 个字母、数字、汉字、空格、下划线或短横线。');
      return;
    }
    run({'action': 'save', 'flow': flow, 'folder': folder, 'name': label}, (r) {
      if (r['saved'] != true || r['drive'] is! String) {
        throw const FormatException();
      }
      drives.removeWhere((d) => d['drive'] == r['drive']);
      drives.add({
        'name': label,
        'drive': r['drive'],
        'canBrowse': true,
        if (is115) 'provider': '115',
        'scanEveryHours': 6,
      });
      remember();
      flow = null;
      releasePairing();
      step = _Step.list;
    });
  }

  void browse(DriveData target, List<DriveData> next, {int number = 1}) {
    run(
      {
        'action': 'driveBrowse',
        'drive': target['drive'],
        'page': number,
        if (next.isNotEmpty) 'folder': next.last['ref'],
      },
      (r) {
        final batch = (r['items'] as List).whereType<DriveData>().where(
          (v) =>
              v['ref'] is String &&
              v['name'] is String &&
              v['directory'] is bool,
        );
        if (next.length > path.length) parents.add((entries, page, more));
        entries = [if (number > 1) ...entries, ...batch];
        page = number;
        more = r['more'] == true;
        path
          ..clear()
          ..addAll(next);
        drive = target;
        step = _Step.browse;
      },
    );
  }

  int checkImport(DriveData r) {
    if (r['changed'] != true ||
        r['work'] is! String ||
        r['resourceId'] is! String ||
        r['versions'] is! int ||
        r['versions'] < 1) {
      throw const FormatException();
    }
    return r['versions'];
  }

  Future<void> enrich(String work) async {
    try {
      await widget.enrich?.call(work);
    } catch (_) {
      /* Import already succeeded. */
    }
  }

  void importFile() => run(
    {
      'action': 'driveAdd',
      'drive': drive!['drive'],
      'resourceId': selected!['ref'],
    },
    (r) async {
      versions = checkImport(r);
      await enrich(r['work']);
      if (mounted) step = _Step.done;
    },
  );

  Future<void> importFolder(DriveData? target) async {
    if (busy || drive?['canBrowse'] != true) return;
    final id = drive!['drive'];
    final scope = widget.cacheScope, roomId = widget.roomId;
    final request = widget.request;
    final enriched = <String>{};
    bool imported = false;
    bool valid() =>
        mounted &&
        (widget.isCurrent?.call() ?? true) &&
        scope == widget.cacheScope &&
        roomId == widget.roomId &&
        drive?['drive'] == id;
    final open = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => FolderImportPage(
          title: target?['name'] ?? '星辰影库',
          root: target?['ref'],
          managed: true,
          valid: valid,
          read: (folder, page) async {
            final response = await request({
              'action': 'driveBrowse',
              'drive': id,
              'folder': ?folder,
              'page': page,
            });
            return (
              items: (response['items'] as List).cast<DriveData>(),
              more: response['more'] == true,
            );
          },
          lookup: (group) async {
            final parts = group.split(':');
            if (parts.length != 2 || !['movie', 'tv'].contains(parts.first)) {
              return null;
            }
            final result = await request({
              'action': 'workSearch',
              'name': parts.first,
              'query': parts.last,
            });
            String? find(DriveData r) =>
                (r['items'] as List)
                        .whereType<Map>()
                        .where((m) => m['external'] == group)
                        .firstOrNull?['title']
                    as String?;
            final known = find(result);
            if (known != null || !valid() || !widget.owner) return known;
            return find(
              await request({
                'op': 'lookup',
                'type': parts.first,
                'id': parts.last,
              }),
            );
          },
          add: (file) async {
            final r = await request({
              'action': 'driveAdd',
              'drive': id,
              'resourceId': file['ref'],
            });
            final count = checkImport(r);
            imported = true;
            if (valid() && enriched.add(r['work'])) await enrich(r['work']);
            return count;
          },
        ),
      ),
    );
    if (!valid()) return;
    if (open == true) {
      widget.openLibrary();
    } else if (imported) {
      browse(drive!, [...path]);
    }
  }

  void back() {
    if (busy) return;
    if (step == _Step.review) {
      setState(() {
        step = _Step.browse;
        error = null;
      });
      return;
    }
    if (step == _Step.browse && path.isNotEmpty) {
      setState(() {
        path.removeLast();
        final parent = parents.removeLast();
        entries = parent.$1;
        page = parent.$2;
        more = parent.$3;
        error = null;
      });
      return;
    }
    showList();
  }

  Widget button(String label, VoidCallback action) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: FilledButton(onPressed: busy ? null : action, child: Text(label)),
  );
  Widget tile(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback? onTap,
  ) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    enabled: onTap != null,
    onTap: onTap,
    trailing: onTap == null ? null : const Icon(Icons.chevron_right),
  );

  Future<T?> menu<T>(String title, List<Widget> Function(BuildContext) rows) =>
      showGlassSheet<T>(
        context: context,
        builder: (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
            children: [
              Text(title, style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 14),
              ...rows(c),
            ],
          ),
        ),
      );

  Future<void> addSource(BuildContext anchor) async {
    final choice = await showSourceMenu(
      anchor,
      network: widget.openNetworkGroupCreate != null || widget.network,
      networkGroups: widget.openNetworkGroupCreate != null,
      live: widget.openLive != null,
      party: widget.openBili != null,
    );
    if (!mounted || busy || widget.isCurrent?.call() == false) return;
    if (choice == 'network') {
      if (widget.openNetworkGroupCreate != null) {
        widget.openNetworkGroupCreate!();
      } else if (widget.network) {
        widget.openLibrary();
      }
    }
    if (choice == 'bili') widget.openBili?.call();
    if (choice == 'live') widget.openLive?.call();
    if (choice != 'drive') return;
    final bind = await menu<Object>(
      '选择网盘',
      (c) => [
        if (widget.mounts != null)
          ListTile(
            leading: cloud,
            title: const Text('已授权挂载'),
            subtitle: const Text('通过 OpenList 查看迅雷、UC 等目录'),
            onTap: () => Navigator.pop(c, false),
          ),
        ListTile(
          leading: sourceIcon('夸克网盘'),
          title: const Text('夸克网盘'),
          subtitle: Text('添加到房间 ${widget.roomId}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(c, 'quark'),
        ),
        ListTile(
          leading: sourceIcon('115 网盘'),
          title: const Text('115 网盘'),
          subtitle: Text('添加到房间 ${widget.roomId}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(c, '115'),
        ),
      ],
    );
    if (mounted && !busy && bind == false) widget.mounts?.call();
    if (mounted && !busy && bind is String) {
      cookieInput.clear();
      setState(() {
        is115 = bind == '115';
        name.text = is115 ? '115 网盘' : '夸克网盘';
        selectedLoginApp = 'tv';
        cookieObscure = true;
        cookieMode = false;
        step = _Step.add;
        error = null;
      });
    }
  }

  Future<void> settings([DriveData? target]) async {
    final action = await menu<Object>(
      target?['name']?.toString() ?? '房间 ${widget.roomId}',
      (c) => [
        if (target == null)
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('刷新片源'),
            onTap: () => Navigator.pop(c, 'refresh'),
          ),
        if (widget.owner && target == null)
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('TMDB 作品匹配'),
            onTap: () => Navigator.pop(c, 'metadata'),
          ),
        for (final d in target == null ? drives : [target])
          if (d['scanEveryHours'] is int)
            SwitchListTile(
              title: const Text('每 6 小时自动扫描'),
              subtitle: target == null ? Text(d['name'].toString()) : null,
              value: d['scanEveryHours'] == 6,
              onChanged: (enabled) => Navigator.pop(c, (d, enabled)),
            ),
      ],
    );
    if (!mounted || busy) return;
    if (action == 'refresh') {
      refresh();
      widget.refreshNetworkGroups?.call();
    }
    if (action == 'metadata' && widget.owner) {
      run({'op': 'status'}, (r) {
        configured = r['configured'] == true;
        step = _Step.metadata;
      });
    }
    if (action case (DriveData d, bool enabled)) {
      run({'action': 'scanSchedule', 'drive': d['drive'], 'enabled': enabled}, (
        r,
      ) {
        if (r['scanEveryHours'] != (enabled ? 6 : 0)) {
          throw const FormatException();
        }
        d['scanEveryHours'] = r['scanEveryHours'];
        remember();
      });
    }
  }

  List<Widget> contents() {
    switch (step) {
      case _Step.list:
        return [
          sourceList(
            [
              for (final d in drives)
                sourceRow(
                  d['provider'] == '115' ? sourceIcon('115 网盘') : cloud,
                  d['name'].toString(),
                  d['canBrowse'] != true
                      ? '网盘 · 暂不支持选片'
                      : d['scanEveryHours'] == 6
                      ? '网盘 · 自动扫描'
                      : '网盘 · 手动导入',
                  '已绑定',
                  () => d['canBrowse'] == true ? browse(d, []) : settings(),
                ),
              ...widget.otherSources,
            ],
            widget.owner ? '房主管理' : '管理员',
            emptyHint: error == null && hasSnapshot ? '点击右上角 ＋ 添加' : null,
          ),
          if (error != null || !hasSnapshot && widget.otherSources.isEmpty)
            TextButton(onPressed: refresh, child: const Text('刷新片源')),
        ];
      case _Step.metadata:
        return [
          Text(configured ? '已配置。保存新密钥将替换当前配置。' : '未配置。首次匹配新作品需要 TMDB API 密钥。'),
          const Text('仅用于房间入库识别，密钥保存在房间服务器。影视资料由本机补充。'),
          TextField(
            controller: keyInput,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'TMDB API 密钥'),
          ),
          button('保存配置', () {
            final value = keyInput.text.trim();
            if (value.isEmpty) return;
            keyInput.clear();
            run({'op': 'save', 'key': value}, (r) {
              if (r['configured'] != true) throw const FormatException();
              configured = true;
            });
          }),
        ];
      case _Step.add:
        if (!is115) {
          return [
            const Text(
              '网盘 · OpenList',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Text('请先在夸克网盘根目录创建「星辰影库」。绑定后，房间服务器可读取此目录，入库影片对房间成员可见。'),
            button('获取夸克授权码', start),
          ];
        }
        return [
          const Text(
            '115 网盘 · OpenList',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text('请先在 115 网盘根目录创建「星辰影库」。推荐扫码授权，备用 Cookie 仅在本次绑定中使用。'),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'qr', label: Text('扫码授权')),
              ButtonSegment(value: 'cookie', label: Text('备用 Cookie')),
            ],
            selected: {cookieMode ? 'cookie' : 'qr'},
            onSelectionChanged: busy
                ? null
                : (value) {
                    final nextCookieMode = value.first == 'cookie';
                    if (nextCookieMode == cookieMode) return;
                    cookieInput.clear();
                    setState(() {
                      cookieMode = nextCookieMode;
                      error = null;
                    });
                  },
          ),
          if (!cookieMode) ...[
            DropdownButtonFormField<String>(
              initialValue: selectedLoginApp,
              decoration: const InputDecoration(labelText: '登录终端'),
              items: const [
                DropdownMenuItem(value: 'tv', child: Text('电视端')),
                DropdownMenuItem(value: 'web', child: Text('网页登录')),
                DropdownMenuItem(value: 'alipaymini', child: Text('支付宝小程序')),
                DropdownMenuItem(value: 'wechatmini', child: Text('微信小程序')),
              ],
              onChanged: busy
                  ? null
                  : (value) => setState(() => selectedLoginApp = value ?? 'tv'),
            ),
            const Text('登录终端仅用于本次授权，不会挤下手机或网页登录。'),
            button('获取 115 授权码', start115Qr),
          ] else ...[
            TextField(
              controller: cookieInput,
              obscureText: cookieObscure,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: '备用 Cookie',
                hintText: '仅需包含 UID、CID、SEID 等核心字段',
                suffixIcon: IconButton(
                  tooltip: cookieObscure ? '显示 Cookie' : '隐藏 Cookie',
                  onPressed: () =>
                      setState(() => cookieObscure = !cookieObscure),
                  icon: Icon(
                    cookieObscure ? Icons.visibility : Icons.visibility_off,
                  ),
                ),
              ),
            ),
            button('使用 Cookie 绑定', start115Cookie),
          ],
        ];
      case _Step.qr:
        if (is115) {
          return [
            const Text('用 115 App 扫码并确认授权。请勿分享二维码。'),
            if (qrMatrix case final matrix?)
              Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      width: 0.5,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: SizedBox.square(
                      dimension: 220,
                      child: CustomPaint(painter: BiliQrPainter(matrix)),
                    ),
                  ),
                ),
              ),
            Text(switch (qrStatus) {
              Pan115QrStatus.scanned => '已扫码，请在 115 App 确认',
              Pan115QrStatus.confirmed => '已确认，正在验证目录',
              _ => '等待扫码',
            }),
            button('已扫码，确认授权', poll115),
          ];
        }
        return [
          const Text('用夸克扫码并确认授权。请勿分享二维码。'),
          if (image != null)
            Image.memory(
              image!,
              height: 220,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Text('二维码无法显示，请返回重试。'),
            ),
          button('已扫码，确认授权', confirm),
        ];
      case _Step.save:
        return [
          const Text('已验证目录 · 星辰影库'),
          TextField(
            controller: name,
            maxLength: 32,
            decoration: const InputDecoration(labelText: '网盘名称'),
          ),
          const Text('保存后可手动选片。服务端默认每 6 小时扫描合规内容。'),
          button('保存绑定', save),
        ];
      case _Step.browse:
        return [
          box([
            ListTile(
              leading: drive?['provider'] == '115'
                  ? sourceIcon('115 网盘')
                  : sourceIcon('夸克网盘'),
              title: Text(
                drive!['name'],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text('星辰影库'),
              trailing: drive!['scanEveryHours'] is int
                  ? IconButton(
                      tooltip: '网盘管理',
                      onPressed: busy ? null : () => settings(drive),
                      icon: const Icon(Icons.more_horiz),
                    )
                  : null,
            ),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              path.isEmpty ? '全部文件' : path.map((f) => f['name']).join(' / '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          OutlinedButton.icon(
            onPressed: busy ? null : () => importFolder(path.lastOrNull),
            icon: const Icon(Icons.drive_folder_upload_outlined),
            label: const Text('导入当前文件夹'),
          ),
          box([
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  '本页没有合规文件。电影示例 [M][123] 片名.mp4，剧集示例 [TV][123] 剧名/S01E01.mkv。编号使用 TMDB ID。',
                ),
              ),
            for (final f in entries)
              if (f['directory'] == true)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(f['name']),
                  subtitle: const Text('打开目录'),
                  trailing: TextButton(
                    onPressed: busy ? null : () => importFolder(f),
                    child: const Text('导入'),
                  ),
                  onTap: () => browse(drive!, [...path, f]),
                )
              else
                tile(
                  Icons.movie_outlined,
                  f['name'],
                  f['preferred'] == true
                      ? '已入库 · 首选版本'
                      : f['added'] == true
                      ? '已入库 · 可设为首选'
                      : '核对并导入',
                  () => setState(() {
                    selected = f;
                    step = _Step.review;
                    error = null;
                  }),
                ),
          ]),
          if (more)
            button('加载更多', () => browse(drive!, [...path], number: page + 1)),
        ];
      case _Step.review:
        return [
          Text(
            selected!['name'],
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Text('当前房间 ${widget.roomId} · ${drive!['name']}'),
          Text('作品编号 ${selected!['group']}'),
          if (selected!['episode'] != null)
            Text('第 ${selected!['season']} 季 · 第 ${selected!['episode']} 集'),
          const Text('同目录下同一电影或同一集的其他版本会一并入库，所选文件将设为房间首选版本。'),
          button('确认导入', importFile),
        ];
      case _Step.done:
        return [
          Text('已导入 $versions 个版本，所选文件已设为首选。'),
          button('查看房间片库', widget.openLibrary),
          button('继续选片', () => browse(drive!, [...path])),
        ];
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: step == _Step.list,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) back();
    },
    child: Column(
      children: [
        Row(
          children: [
            if (step != _Step.list)
              IconButton(
                tooltip: '返回',
                onPressed: busy ? null : back,
                icon: const Icon(Icons.arrow_back),
              ),
            Expanded(
              child: Text(
                switch (step) {
                  _Step.list => '片源',
                  _Step.browse => '选择文件',
                  _Step.review => '核对影片',
                  _Step.done => '导入完成',
                  _Step.metadata => '作品匹配',
                  _ => is115 ? '绑定 115' : '绑定夸克',
                },
                style: const TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (step == _Step.list) ...[
              IconButton(
                tooltip: '片源管理',
                onPressed: busy ? null : () => settings(),
                icon: const Icon(Icons.more_horiz_rounded),
              ),
              const SizedBox(width: 6),
              addSourceButton(busy ? null : addSource),
            ] else if (step == _Step.review ||
                step == _Step.browse && path.isNotEmpty)
              IconButton(
                tooltip: '返回片源列表',
                onPressed: busy ? null : showList,
                icon: const Icon(Icons.close),
              ),
          ],
        ),
        const SizedBox(height: 12),

        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Expanded(
          child: IgnorePointer(
            ignoring: busy,
            child: ListView(
              key: ValueKey((step, path.lastOrNull?['ref'])),
              padding: EdgeInsets.only(
                bottom:
                    48 +
                    MediaQuery.paddingOf(context).bottom +
                    MediaQuery.viewInsetsOf(context).bottom,
              ),
              children: step == _Step.list || step == _Step.browse
                  ? contents()
                  : [
                      box([
                        Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final child in contents())
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: child,
                                ),
                            ],
                          ),
                        ),
                      ]),
                    ],
            ),
          ),
        ),
      ],
    ),
  );
}
