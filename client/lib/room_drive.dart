import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'source_list.dart';
import 'drive_cache.dart';
import 'folder_import.dart';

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
    this.openLive,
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
  final VoidCallback? openLive;
  final VoidCallback openLibrary;
  @override
  State<RoomDrive> createState() => _RoomDriveState();
}

class _RoomDriveState extends State<RoomDrive> {
  _Step step = _Step.list;
  final name = TextEditingController(text: '夸克网盘');
  final keyInput = TextEditingController();
  bool busy = false, more = false, configured = false;
  String? error, flow, folder;
  Uint8List? image;
  Timer? expiry;
  List<DriveData> drives = [], entries = [];
  final path = <DriveData>[];
  DriveData? drive, selected;
  int page = 1, versions = 0;
  final parents = <(List<DriveData>, int, bool)>[];
  DriveCache? cache;
  bool hasSnapshot = false;
  @override
  void initState() {
    super.initState();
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
    image = null;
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
    name.dispose();
    keyInput.dispose();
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
        if (fields['action'] == 'start' && response['flow'] is String) {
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
      showModalBottomSheet<T>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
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

  Future<void> addSource() async {
    final choice = await menu<String>(
      '添加片源',
      (c) => [
        ListTile(
          leading: cloud,
          title: const Text('网盘'),
          subtitle: const Text('OpenList · 夸克网盘'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(c, 'drive'),
        ),
        ListTile(
          leading: sourceIcon('Kazumi'),
          title: const Text('网络'),
          subtitle: Text(widget.network ? '前往片库搜索' : '当前房间未开放网络片源'),
          enabled: widget.network,
          trailing: widget.network ? const Icon(Icons.chevron_right) : null,
          onTap: () => Navigator.pop(c, 'network'),
        ),
        ListTile(
          leading: sourceIcon('直播'),
          title: const Text('直播'),
          subtitle: Text(widget.openLive != null ? '查看房间频道' : '当前房间暂无直播频道'),
          enabled: widget.openLive != null,
          trailing: widget.openLive != null
              ? const Icon(Icons.chevron_right)
              : null,
          onTap: () => Navigator.pop(c, 'live'),
        ),
      ],
    );
    if (!mounted || busy) return;
    if (choice == 'network' && widget.network) widget.openLibrary();
    if (choice == 'live') widget.openLive?.call();
    if (choice != 'drive') return;
    final bind = await menu<bool>(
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
          leading: cloud,
          title: const Text('夸克网盘'),
          subtitle: Text('添加到房间 ${widget.roomId}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.pop(c, true),
        ),
      ],
    );
    if (mounted && !busy && bind == false) widget.mounts?.call();
    if (mounted && !busy && bind == true) {
      setState(() {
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
    if (action == 'refresh') refresh();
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
                  cloud,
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
        return [
          const Text(
            '网盘 · OpenList',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text('请先在夸克网盘根目录创建「星辰影库」。绑定后，房间服务器可读取此目录，入库影片对房间成员可见。'),
          button('获取夸克授权码', start),
        ];
      case _Step.qr:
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
              leading: cloud,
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
                  _ => '绑定夸克',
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
              addSourceButton(() {
                if (!busy) addSource();
              }),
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
              padding: const EdgeInsets.only(bottom: 48),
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
