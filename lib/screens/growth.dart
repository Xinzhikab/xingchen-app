import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

enum _RankingState { loading, ready, unavailable, failed }

class GrowthPage extends StatefulWidget {
  const GrowthPage({
    super.key,
    required this.scope,
    required this.enabled,
    required this.action,
  });
  final Object scope;
  final bool enabled;
  final Future<Map<String, dynamic>> Function(String action) action;
  @override
  State<GrowthPage> createState() => _GrowthPageState();
}

class _GrowthPageState extends State<GrowthPage> {
  Map<String, dynamic>? _profile;
  List<Map> _ranking = [];
  _RankingState _rankingState = _RankingState.loading;
  bool _busy = false;
  int _request = 0;
  String? _message;
  bool _levelUp = false;

  // 与服务端 publicXp 保持一致。资料不完整时仍展示原值，不推算进度。
  int? get _validXp {
    final xp = _profile?['xp'];
    final level = _profile?['level'];
    if (xp is! int || xp < 0 || level is! int || level != xp ~/ 100 + 1) {
      return null;
    }
    return xp;
  }

  void _applyProfile(Map<String, dynamic> response) {
    if (response['profile'] is! Map) return;
    final previous = _validXp;
    _profile = Map<String, dynamic>.from(response['profile'] as Map);
    final current = _validXp;
    if (current == null || previous == null || current < previous) {
      _levelUp = false;
    } else if (current ~/ 100 > previous ~/ 100) {
      _levelUp = true;
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _load('ranking');
  }

  @override
  void didUpdateWidget(covariant GrowthPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope ||
        oldWidget.enabled != widget.enabled) {
      _request++;
      _busy = false;
      _profile = null;
      _levelUp = false;
      _ranking = [];
      _rankingState = _RankingState.loading;
      _message = null;
      if (widget.enabled) _load('ranking');
    }
  }

  Future<void> _load(String action) async {
    if (_busy ||
        !widget.enabled ||
        (action == 'check-in' && _profile?['checkedIn'] == true)) {
      return;
    }
    final request = ++_request;
    final scope = widget.scope;
    final send = widget.action;
    bool current() => mounted && scope == widget.scope && request == _request;
    setState(() {
      _busy = true;
      _levelUp = false;
      _message = null;
      if (action == 'ranking') _rankingState = _RankingState.loading;
    });
    try {
      final response = await send(action);
      if (!current()) return;
      setState(() {
        if (response['success'] == true) {
          _applyProfile(response);
          if (action == 'ranking') _applyRanking(response);
          if (action == 'check-in') _message = '签到已确认';
        } else {
          _message = '请求未成功，请重试';
          if (action == 'ranking') _rankingState = _RankingState.failed;
        }
      });
      if (action == 'check-in' && response['success'] == true) {
        // 签到确认后仍保持忙碌，避免重复提交；用服务端新榜刷新在线成员。
        setState(() => _rankingState = _RankingState.loading);
        try {
          final refreshed = await send('ranking');
          if (!current()) return;
          setState(() {
            if (refreshed['success'] == true) {
              _applyProfile(refreshed);
              _applyRanking(refreshed);
            } else {
              _rankingState = _RankingState.failed;
            }
          });
        } catch (_) {
          if (current()) setState(() => _rankingState = _RankingState.failed);
        }
      }
    } catch (_) {
      if (current()) {
        setState(() {
          _message = '请求失败，请重试';
          if (action == 'ranking') _rankingState = _RankingState.failed;
        });
      }
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  void _applyRanking(Map<String, dynamic> response) {
    if (response['ranking'] is List) {
      _ranking = (response['ranking'] as List).whereType<Map>().toList();
      _rankingState = _RankingState.ready;
    } else {
      _ranking = [];
      _rankingState = _RankingState.unavailable;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: P.bg,
    appBar: AppBar(title: const Text('成长与本房榜')),
    body: ListView(
      padding: const EdgeInsets.all(17),
      children: [
        if (!widget.enabled)
          const Text('当前房间尚未支持成长')
        else ...[
          AppSquircleCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text('等级 ${_profile?['level'] ?? '—'}', style: T2.title2),
                Text('经验 ${_profile?['xp'] ?? '—'} XP'),
                if (_validXp case final int xp) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: (xp % 100) / 100,
                    semanticsLabel: '本级经验进度',
                    borderRadius: BorderRadius.circular(4),
                    minHeight: 6,
                  ),
                  const SizedBox(height: 6),
                  Text('距下一级还差 ${100 - xp % 100} XP'),
                  if (_levelUp)
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          children: [
                            const Icon(Icons.emoji_events_rounded,
                                color: Colors.amber),
                            Text('恭喜升至 ${_profile!['level']} 级！',
                                style: T2.titleSmall),
                          ],
                        ),
                      ),
                    ),
                ],
                FilledButton(
                  onPressed:
                      _busy ||
                          _profile == null ||
                          _profile?['checkedIn'] == true
                      ? null
                      : () => _load('check-in'),
                  child: Text(
                    _profile?['checkedIn'] == true ? '今日已签到' : '每日签到',
                  ),
                ),
              ],
            ),
          ),
          if (_message != null) Text(_message!),
          TextButton(
            onPressed: _busy ? null : () => _load('ranking'),
            child: const Text('刷新成长状态'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text('本房在线成员榜', style: T2.titleSmall)),
              TextButton(
                onPressed: _busy ? null : () => _load('ranking'),
                child: const Text('刷新榜单'),
              ),
            ],
          ),
          Text(switch (_rankingState) {
            _RankingState.loading => '正在加载本房榜单…',
            _RankingState.failed => '榜单加载失败，请刷新重试',
            _RankingState.unavailable => '服务端暂未返回本房榜单',
            _RankingState.ready => _ranking.isEmpty ? '暂无可显示的本房榜单' : '',
          }),
          for (final row in _rankingState == _RankingState.ready ? _ranking : <Map>[])
            ListTile(
              title: Text((row['username'] ?? '').toString()),
              trailing: Text('Lv.${row['level']} · ${row['xp']} XP'),
            ),
        ],
      ],
    ),
  );
}
