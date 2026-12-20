import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'account_verification_form.dart';
import 'password_reset.dart';
import 'quickwin_routes.dart';
import 'site_notice.dart';

typedef LoginAction = Future<Map<String, dynamic>> Function({
  required String username, required String password, String roomId, String roomPassword,
});

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.onLoggedIn, required this.onChangeServer, this.loginFn});
  final VoidCallback onLoggedIn;
  final VoidCallback onChangeServer;
  final LoginAction? loginFn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _user;
  late final TextEditingController _pass;
  final _room = TextEditingController();
  final _roomPassword = TextEditingController();
  bool _busy = false;
  bool _register = false;
  final _noticeKey = GlobalKey<SiteNoticePanelState>();
  bool _requestingClear = false;
  String? _err;
  late String _server;
  int _serverRevision = 0;

  @override
  void initState() {
    super.initState();
    final s = AppSession.I;
    _user = TextEditingController(
        text: s.savedUsername.isNotEmpty ? s.savedUsername : '');
    _pass = TextEditingController(text: s.savedPassword);
    _server = s.baseUrl;
    s.addListener(_sessionChanged);
    // 自动登录统一由 RootGate 在静默启动阶段完成，这里只负责把账号密码填好，
    // 避免两处同时提交、把同一个会话顶掉。
  }

  void _sessionChanged() {
    if (!mounted) return;
    setState(() {
      if (_server != AppSession.I.baseUrl) {
        _server = AppSession.I.baseUrl;
        _serverRevision++;
        _user.clear(); _pass.clear(); _room.clear(); _roomPassword.clear();
        _busy = false; _requestingClear = false; _register = false; _err = null;
      }
    });
  }

  // 连接状态切换统一走连接页（widget.onChangeServer），
  // 这里不再单独重连，避免地址错误时无处可改。

  /// 被登录限流时向内置 admin 提交解除申请
  Future<void> _requestClear() async {
    if (_requestingClear) return;
    final revision = _serverRevision;
    setState(() => _requestingClear = true);
    final r = await AppSession.I.requestLoginLimitClear(
      _user.text.trim(),
      reason: '手机端登录被限流',
    );
    if (!mounted || revision != _serverRevision) return;
    setState(() {
      _requestingClear = false;
      if (r['success'] == true) {
        _err = '申请已提交，等待管理员解除后重新登录';
      } else {
        _err = '申请未成功，请稍后重试';
      }
    });
  }

  @override
  void dispose() {
    AppSession.I.removeListener(_sessionChanged);
    _user.dispose();
    _pass.dispose();
    _room.dispose();
    _roomPassword.clear();
    _roomPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_user.text.trim().isEmpty || _pass.text.isEmpty) {
      setState(() => _err = '账号和密码都要填');
      return;
    }
    final revision = _serverRevision;
    setState(() {
      _busy = true;
      _err = null;
    });
    final roomId = _room.text.trim();
    final roomPassword = roomId.isEmpty ? '' : _roomPassword.text;
    _roomPassword.clear();
    try {
      final login = widget.loginFn ?? AppSession.I.login;
      final resp = await login(
        username: _user.text.trim(), password: _pass.text,
        roomId: roomId, roomPassword: roomPassword,
      );
      if (!mounted || revision != _serverRevision) return;
      setState(() => _err = resp['success'] == true ? null : '登录未成功，请核对账号、房间和访问权限后重试');
      if (resp['success'] == true) widget.onLoggedIn();
    } catch (_) {
      if (mounted && revision == _serverRevision) setState(() => _err = '登录失败，请稍后重试');
    } finally {
      if (mounted && revision == _serverRevision) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    return Scaffold(
      backgroundColor: P.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(P.pageH, 22, P.pageH, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Wordmark(size: 27),
                  const Spacer(),
                  // 已连接 → 换服务器；未连接 / 连不上 → 也进连接页，
                  // 否则地址写错时没有任何入口可改。
                  AppGlassPill(
                    onTap: _busy ? null : widget.onChangeServer,
                    preset: s.connected
                        ? AppGlassPreset.pill
                        : AppGlassPreset.tinted,
                    tintColor: s.connected ? null : P.errorContainer,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s.busy)
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: s.connected ? P.primary : P.onErrorContainer,
                            ),
                          )
                        else
                          Icon(
                            s.connected ? Icons.wifi : Icons.wifi_off,
                            size: 13,
                            color: s.connected ? P.primary : P.onErrorContainer,
                          ),
                        const SizedBox(width: 6),
                        Text(
                          s.busy
                              ? '连接中'
                              : (s.connected ? '已连接' : '未连接 · 点此换地址'),
                          style: t(11.5,
                              w: FontWeight.w600,
                              color: s.connected ? P.ink : P.onErrorContainer),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 36),
              if (s.maintenance) Text('站点维护中，管理员可从下方独立入口解除维护', style: T2.caption),
              if (_register) AccountVerificationForm(key: ValueKey((_server, _serverRevision)), reset: false,
                requestCode: s.requestRegistrationCode, submit: s.registerAccount,
                onBack: () => setState(() => _register = false))
              else ...[
              Text('登录放映厅', style: T2.pageTitle),
              const SizedBox(height: 8),
              Text(s.baseUrl, style: t(12.5, w: FontWeight.w500, color: P.ink3)),
              if (s.singleServerOnly)
                Text('仅连接所选服务器，不自动回落', style: T2.caption),
              const SizedBox(height: 22),
              AppSquircleCard(
                radius: P.rCardLg,
                elevated: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TicketField(
                      controller: _user,
                      hint: '账号或邮箱',
                      label: '账号',
                      icon: Icons.person_outline,
                    ),
                    const SizedBox(height: 14),
                    TicketField(
                      controller: _pass,
                      hint: '密码',
                      label: '密码',
                      obscure: true,
                      icon: Icons.lock_outline,
                    ),
                    const SizedBox(height: 14),
                    TicketField(
                      controller: _room,
                      hint: '留空恢复上次房间；登录后可使用进房码',
                      label: '房间号（可选）',
                      icon: Icons.tag,
                    ),
                    const SizedBox(height: 14),
                    TicketField(
                      controller: _roomPassword,
                      hint: '仅填写指定房间时使用，提交后清空',
                      label: '房间密码（可选）',
                      obscure: true,
                      icon: Icons.meeting_room_outlined,
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: PillButton(
                        label: '进入',
                        height: 54,
                        fontSize: 16.5,
                        loading: _busy,
                        onTap: _busy ? null : _submit,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              AppGroupedSection(
                radius: P.rCard,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('记住账号，下次自动登录',
                              style: t(13.5, w: FontWeight.w600, color: P.ink2)),
                        ),
                        AppSwitch(
                          value: AppSession.I.rememberAccount,
                          onChanged: (v) async {
                            await AppSession.I.setRememberAccount(v);
                            if (!mounted) return;
                            setState(() {});
                            if (v &&
                                _user.text.isNotEmpty &&
                                _pass.text.isNotEmpty) {
                              await AppSession.I.saveCredentials(
                                  _user.text.trim(), _pass.text);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_err != null) ...[
                const SizedBox(height: 12),
                AppSquircleCard(
                  radius: P.rTile,
                  color: P.errorContainer,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline,
                          size: 16, color: P.onErrorContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_err!,
                            style: t(12.5,
                                w: FontWeight.w500,
                                color: P.onErrorContainer,
                                height: 1.4)),
                      ),
                    ],
                  ),
                ),
              ],
              // 被登录限流：显示等待秒数 + 申请管理员解除
              if (AppSession.I.lastLoginCode == 'LOGIN_RATE_LIMITED') ...[
                const SizedBox(height: 10),
                if (AppSession.I.lastRetryAfterSeconds > 0)
                  Text('还需等待约 ${AppSession.I.lastRetryAfterSeconds} 秒',
                      style: t(11.5, w: FontWeight.w600, color: P.ink3)),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton(
                    onPressed: _requestingClear ? null : _requestClear,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: P.primary, width: 1.4),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999)),
                    ),
                    child: Text(
                        _requestingClear ? '正在提交…' : '申请解除登录限制',
                        style: t(13.5, w: FontWeight.w700, color: P.primary)),
                  ),
                ),
              ],
              ],
              Wrap(spacing: 4, children: [
                TextButton(onPressed: _busy ? null : () => setState(() { _register = !_register; _pass.clear(); _roomPassword.clear(); }),
                  child: Text(_register ? '返回登录' : '注册账号')),
                TextButton(onPressed: _busy ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PasswordResetPage())),
                  child: const Text('找回密码')),
                TextButton(onPressed: _busy ? null : () => openSiteAdmin(context), child: const Text('独立管理员入口')),
                TextButton(onPressed: () => _noticeKey.currentState?.refresh(), child: const Text('刷新站点配置')),
              ]),
              SiteNoticePanel(key: _noticeKey, server: s.baseUrl, fetch: s.fetchPublicConfig,
                liveNotice: s.siteNotice, liveMaintenance: s.maintenance),
            ],
          ),
        ),
      ),
    );
  }
}
