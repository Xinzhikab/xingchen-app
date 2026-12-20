import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'library_naming.dart';
import '../library_upload.dart';
import '../drive_scan.dart';

typedef DriveCall = Future<Map<String, dynamic>> Function(Map<String, dynamic>);

class RoomDrivePage extends StatefulWidget {
  const RoomDrivePage({
    super.key,
    required this.call,
    required this.session,
    required this.valid,
    this.owner = false,
    this.tmdbCall,
    this.drive,
    this.initialAction,
  });
  final bool owner;
  final String? drive, initialAction;
  final LibraryCall? tmdbCall;
  final DriveCall call;
  final Listenable session;
  final bool Function() valid;
  @override
  State<RoomDrivePage> createState() => _RoomDrivePageState();
}

class _RoomDrivePageState extends State<RoomDrivePage> {
  final name = TextEditingController(text: '我的夸克');
  String? progress;
  String? folder;
  List<Map> drives = [];
  Map? report;
  String? flow, error;
  Uint8List? image;
  bool busy = false, invalid = false, loaded = false;
  bool deviceLimit = false;
  Timer? expiry;
  @override
  void initState() {
    super.initState();
    widget.session.addListener(check);
    DriveScan.of(widget.session).addListener(scanChanged);
    run('list').then((_) async {
      if (!active || !loaded) return;
      final action = widget.initialAction;
      if (action == 'start' && drives.isEmpty) {
        await run('start');
        return;
      }
      final row = drives.where((v) => v['drive'] == widget.drive).firstOrNull;
      if (row != null && action != null) await manage(row, action);
    });
  }

  void scanChanged() {
    if (mounted) setState(() {});
  }

  void check() {
    if (!widget.valid() && !invalid) {
      invalid = true;
      image = null;
      folder = null;
      drives = [];
      expiry?.cancel();
      if (mounted) setState(() {});
    }
  }

  void reset() {
    expiry?.cancel();
    deviceLimit = false;
    flow = null;
    image = null;
    folder = null;
    report = null;
  }

  @override
  void dispose() {
    DriveScan.of(widget.session).removeListener(scanChanged);
    widget.session.removeListener(check);
    expiry?.cancel();
    if (flow != null && !invalid && widget.valid() && !busy) {
      unawaited(widget.call({'action': 'cancel', 'flow': flow}));
    }
    name.dispose();
    super.dispose();
  }

  Future<void> manage(Map item, String action) async {
    if (action != 'report' && DriveScan.of(widget.session).running) {
      setState(() => error = '扫描进行中，请完成后再操作');
      return;
    }
    if (action == 'scan' || action == 'full' || action == 'report') {
      await run(action, drive: item['drive'] as String);
      return;
    }
    final unbind = action == 'unbind';
    final label = item['name'];
    final decision = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(unbind ? '解除房间绑定？' : '重新扫码换绑？'),
        content: Text(
          unbind
              ? '本房将无法继续访问「$label」。已签发的播放链接到期后失效。网盘原文件保留。'
              : '新目录保存成功后才替换「$label」。中途取消将保留原绑定。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(unbind ? '确认解绑' : '继续扫码'),
          ),
        ],
      ),
    );
    if (!mounted || decision != true || invalid) return;
    if (!unbind) name.text = label as String;
    await run(unbind ? 'unbind' : 'start', drive: item['drive'] as String);
  }

  bool get active => mounted && !invalid && widget.valid();

  Future<void> showReport(String drive, Map data) async {
    if (!active) return;
    report = {...data, 'drive': drive};
    if (data['state'] != 'complete' || (data['waiting'] ?? 0) == 0) return;
    try {
      final result = await widget.call({'action': 'missing', 'drive': drive});
      if (!active) return;
      if (result['success'] != true) throw StateError('missing');
      report!['pending'] = (result['items'] as List)
          .whereType<Map>()
          .map((m) => m['external'])
          .whereType<String>()
          .toList();
    } catch (_) {
      if (active) error = '待补列表读取失败，请刷新报告';
    }
  }

  Future<void> retry(String drive, String external) async {
    if (busy || !active || !widget.owner) return;
    setState(() {
      busy = true;
      error = null;
      progress = '正在补充 $external';
    });
    var saved = false;
    try {
      saved = await supplementWork(
        drive,
        external,
        widget.call,
        widget.tmdbCall,
        () => active,
      );
      if (!active) return;
      if (!saved) return;
      final latest = await widget.call({'action': 'report', 'drive': drive});
      if (!active) return;
      if (latest['success'] != true) throw StateError('report');
      await showReport(drive, latest['report'] as Map);
    } on TmdbFailure catch (failure) {
      if (active) error = failure.message;
    } catch (_) {
      if (active) error = saved ? '资料已上传，请刷新报告' : '补充失败，请检查编号、凭据和网络后重试';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
      }
    }
  }

  Future<Entry> performScan(String drive, bool full) async {
    final task = DriveScan.of(widget.session);
    if (task.running) return {'success': false, 'code': 'BUSY'};
    final row = drives.where((e) => e['drive'] == drive).firstOrNull;
    final outcome = await task.start(
      drive: drive,
      call: widget.call,
      valid: widget.valid,
      tmdb: widget.owner ? widget.tmdbCall : null,
      serverMode: row?['scanEveryHours'] is int
          ? (full ? 'full' : 'incremental')
          : null,
    );
    if (active) error = outcome.error;
    return outcome.result;
  }

  Future<void> run(String action, {String? drive, bool? enabled}) async {
    check();
    if (busy || invalid) return;
    setState(() {
      busy = true;
      error = null;
    });

    try {
      final request = widget;
      final result = action == 'scan' || action == 'full'
          ? await performScan(drive!, action == 'full')
          : await widget.call({
              'action': action,
              'drive': ?drive,
              'enabled': ?enabled,
              if (flow != null) 'flow': flow,
              if (action == 'save') 'folder': folder,
              if (action == 'save') 'name': name.text.trim(),
            });
      if (!mounted) {
        final pending = action == 'start' ? result['flow'] : flow;
        if (pending is String &&
            request.valid() &&
            !invalid &&
            action != 'save' &&
            action != 'cancel') {
          unawaited(request.call({'action': 'cancel', 'flow': pending}));
        }
        return;
      }
      check();
      if (invalid) return;
      if (result['success'] != true) {
        final code = result['code'];
        if (action == 'confirm' && code == 'QUARK_DEVICE_LIMIT') {
          deviceLimit = true;
        }
        if (code == 'STALE_REQUEST' || code == 'NOT_FOUND') reset();
        error = switch (code) {
          'QUARK_DEVICE_LIMIT' => '夸克 TV 返回“设备数超限”。请在夸克网盘的「登录设备管理」中查看旧设备是否仍有网盘使用权限。保留本次登录设备，处理后可重新检查，无需再扫码。',
          'SOURCE_UPSTREAM_FAILED' when action == 'confirm' =>
            '无法访问影库，请检查夸克授权及根目录下的「星辰影库」后重试',
          'BUSY' => '本房已有绑定操作，请稍后重试',
          'STALE_SOURCE' => '绑定已变化，请返回片源页重新打开',
          'STALE_REQUEST' => '授权已失效，请重新扫码',
          'DUPLICATE_NAME' => '本房已有同名网盘，请换个名称',
          'INVALID_INPUT' => '名称限 1～32 个文字、数字、空格、下划线或短横线',
          'FORBIDDEN' => '仅房主或房间管理员可以绑定',
          'LIMIT_REACHED' => '已达到绑定或目录数量上限',
          _ =>
            action == 'confirm'
                ? '尚未确认授权，请在夸克中确认后重试，或取消后重新扫码'
                : '网盘暂时不可用，请稍后重试',
        };
        return;
      }
      switch (action) {
        case 'scanSchedule':
          drives = [
            for (final item in drives)
              if (item['drive'] == drive)
                {...item, 'scanEveryHours': result['scanEveryHours']}
              else
                item,
          ];
        case 'full':
        case 'scan':
        case 'report':
          await showReport(drive!, result['report'] as Map);
        case 'list':
          drives = (result['drives'] as List).cast<Map>();
          loaded = true;
        case 'start':
          flow = result['flow'] as String;
          image = base64Decode(result['image'] as String);
          final remaining = result['remainingMs'];
          expiry = Timer(
            Duration(
              milliseconds: remaining is int
                  ? remaining.clamp(1, 300000)
                  : 300000,
            ),
            () {
              if (mounted && !busy) {
                setState(() {
                  reset();
                  error = '绑定超时，请重新扫码';
                });
              }
            },
          );
        case 'confirm':
          final choices = (result['folders'] as List).cast<Map>();
          if (choices.length != 1 ||
              choices.single['name'] != '星辰影库' ||
              choices.single['id'] is! String ||
              result['more'] == true) {
            error = '未确认固定影库，请检查服务版本和网盘根目录下的「星辰影库」';
            return;
          }
          folder = choices.single['id'] as String;
          image = null;
        case 'cancel':
          reset();
        case 'unbind':
          reset();
          Navigator.pop(context, 'unbound');
        case 'save':
          reset();
          if (result['drive'] is String) {
            final id = result['drive'] as String;
            final listed = await widget.call({'action': 'list'});
            if (!mounted || !widget.valid()) return;
            drives = (listed['drives'] as List).cast<Map>();
            await showReport(id, {'state': 'idle'});
          } else {
            Navigator.pop(context, 'saved');
          }
      }
    } catch (_) {
      if (mounted) {
        error = action == 'scanSchedule'
            ? '自动扫描设置未保存，请重试'
            : action == 'scan' || action == 'full' || action == 'save'
            ? '操作中断，请刷新绑定状态并重新扫描'
            : '无法读取授权信息，请稍后重试';
      }
    } finally {
      if (mounted) {
        setState(() {
          progress = null;
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('房间网盘')),
    body: SafeArea(
      child: invalid
          ? const Center(child: Text('房间或权限已变化，请返回片源页'))
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (busy) const LinearProgressIndicator(),
                if (progress != null) Text(progress!),
                if (DriveScan.of(widget.session).running)
                  Text('${DriveScan.of(widget.session).message}，返回片源页后会继续扫描'),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (flow == null) ...[
                  const Text('仅扫描网盘根目录下的「星辰影库」。请先在夸克创建该文件夹。'),
                  if (widget.owner) const Text('刮削凭据在「我的 → 设置 → 元数据服务」管理。'),
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => LibraryNamingPage(
                                tmdbCall: widget.owner ? widget.tmdbCall : null,
                                valid: () => active,
                              ),
                            ),
                          ),
                    icon: const Icon(Icons.drive_file_rename_outline),
                    label: const Text('命名助手'),
                  ),
                  for (final item in drives.where(
                    (v) => widget.drive == null || v["drive"] == widget.drive,
                  )) ...[
                    ListTile(
                      leading: const Icon(Icons.cloud_done_outlined),
                      title: Text(item['name'] as String),
                      subtitle: const Text('夸克网盘'),
                      trailing: PopupMenuButton<String>(
                        enabled:
                            !busy &&
                            !DriveScan.of(widget.session).running &&
                            item['drive'] is String,
                        tooltip: '管理网盘',
                        onSelected: (value) => manage(item, value),
                        itemBuilder: (_) => [
                          if (item['scanEveryHours'] is int) ...[
                            const PopupMenuItem(
                              value: 'scan',
                              child: Text('增量扫描'),
                            ),
                            const PopupMenuItem(
                              value: 'full',
                              child: Text('全量扫描'),
                            ),
                          ] else
                            const PopupMenuItem(
                              value: 'scan',
                              child: Text('重新扫描'),
                            ),
                          const PopupMenuItem(
                            value: 'report',
                            child: Text('扫描报告'),
                          ),
                          const PopupMenuItem(
                            value: 'replace',
                            child: Text('重新扫码换绑'),
                          ),
                          const PopupMenuItem(
                            value: 'unbind',
                            child: Text('解除绑定'),
                          ),
                        ],
                      ),
                    ),
                    if (item['scanEveryHours'] is int)
                      SwitchListTile(
                        title: const Text('每 6 小时自动扫描'),
                        subtitle: const Text('优先检查收藏，关闭 App 后仍会运行'),
                        value: item['scanEveryHours'] == 6,
                        onChanged: busy
                            ? null
                            : (value) => run(
                                'scanSchedule',
                                drive: item['drive'],
                                enabled: value,
                              ),
                      ),
                  ],
                  if (report case final Map r) ...[
                    if (r['state'] == 'idle')
                      FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () => run('scan', drive: r['drive']),
                        icon: const Icon(Icons.search),
                        label: const Text('扫描星辰影库'),
                      ),
                    if (r['library'] case final Map counts)
                      Text(
                        '已入库 ${counts['works'] ?? 0} 部 · 已隐藏 ${counts['hidden'] ?? 0} 部',
                      ),
                    Text(switch (r['state']) {
                      'running' => '正在扫描星辰影库',
                      'complete' => '扫描已上传，待补资料 ${r["waiting"] ?? 0} 部',
                      'incomplete' => '扫描中断，请重试',
                      _ => '暂无扫描记录',
                    }),
                    Text(
                      '目录 ${r["directories"] ?? 0} · 候选文件 ${r["files"] ?? 0} · 跳过 ${r["skipped"] ?? 0}',
                    ),
                    if (r['delta'] case final Map delta) ...[
                      Text(
                        '${r['scheduled'] == true
                            ? '自动扫描'
                            : r['mode'] == 'full'
                            ? '全量扫描'
                            : '增量扫描'} · 复用 ${r['reusedDirectories'] ?? 0} 个目录',
                      ),
                      Text(
                        '新增 ${delta['added']} · 变更 ${delta['changed']} · 移除 ${delta['removed']} · 未变 ${delta['unchanged']}',
                      ),
                    ],
                    if ((r['waiting'] ?? 0) > 0) ...[
                      Text(
                        widget.owner
                            ? '点作品右侧的「重试」补资料，无需重新扫描。最多显示 100 部。'
                            : '请房主补充以下作品资料',
                      ),
                      for (final String id in r['pending'] ?? [])
                        ListTile(
                          title: Text(id),
                          trailing: widget.owner
                              ? TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => retry(r['drive'], id),
                                  child: const Text('重试'),
                                )
                              : null,
                        ),
                    ],
                    for (final entry in r['examples'] ?? [])
                      Text('跳过「$entry」 · 请检查类型、编号或季集格式'),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => run('report', drive: r['drive']),
                      child: const Text('刷新报告'),
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (drives.isEmpty)
                    FilledButton.icon(
                      onPressed: busy
                          ? null
                          : () => run(loaded ? 'start' : 'list'),
                      icon: const Icon(Icons.qr_code),
                      label: Text(loaded ? '扫码绑定夸克网盘' : '刷新网盘'),
                    ),
                ] else if (deviceLimit && image != null) ...[
                  FilledButton(
                    onPressed: busy ? null : () => run('confirm'),
                    child: const Text('重新检查本次授权'),
                  ),
                ] else if (image != null) ...[
                  const Text('请用另一台设备上的夸克 App 扫码并确认授权。二维码仅供本人使用。'),
                  Center(
                    child: Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.symmetric(vertical: 20),
                      child: Image.memory(
                        image!,
                        width: 216,
                        height: 216,
                        fit: BoxFit.contain,
                        errorBuilder: (_, e, s) => const Text(
                          '二维码无法显示，请取消后重试',
                          style: TextStyle(color: Colors.black),
                        ),
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: busy ? null : () => run('confirm'),
                    child: const Text('已扫码，检查星辰影库'),
                  ),
                ] else ...[
                  const Text('已找到「星辰影库」，保存后可手动扫描。'),
                  TextField(
                    controller: name,
                    maxLength: 32,
                    decoration: const InputDecoration(labelText: '网盘显示名称'),
                  ),
                  FilledButton(
                    onPressed: busy ? null : () => run('save'),
                    child: const Text('绑定星辰影库'),
                  ),
                ],
                if (flow != null)
                  TextButton(
                    onPressed: busy ? null : () => run('cancel'),
                    child: const Text('取消绑定'),
                  ),
              ],
            ),
    ),
  );
}
