import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../kazumi/bean/widget/loading_indicator.dart';
import '../theme_pack/theme_pack_scope.dart';
import '../ui/liquid_glass/controls.dart';
import 'douyin_auth.dart';
import 'douyin_models.dart';
import 'douyin_web_login_page.dart';

class DouyinAccount extends StatelessWidget {
  const DouyinAccount(this.auth, {super.key});
  final DouyinAuth auth;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: auth,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final pack = ThemePackScope.resolve(context).data;
      void login() =>
          showGlassDialog<void>(context: context, builder: (_) => _Login(auth));
      return Card(
        elevation: 0,
        color: pack.cardFill(colors.surfaceContainerLow),
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(
          borderRadius: pack.radiusForCard(20),
          side: pack.cardSide(
            BorderSide(
              color: colors.outlineVariant.withValues(alpha: .65),
              width: .5,
            ),
          ),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Icon(Icons.music_note_rounded, color: colors.primary),
          title: Text(
            auth.nickname ?? '抖音账号',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            auth.isLoggedIn ? '本机保存 · 片源与直播可用' : '登录绑定 Cookie（片源与直播通用）',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: auth.available && !auth.isLoggedIn ? login : null,
          trailing: TextButton(
            onPressed: !auth.available
                ? null
                : auth.isLoggedIn
                ? () async {
                    try {
                      await auth.logout();
                    } on DouyinException catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                  }
                : login,
            child: Text(auth.isLoggedIn ? '退出抖音登录' : '绑定'),
          ),
        ),
      );
    },
  );
}

class _Login extends StatefulWidget {
  const _Login(this.auth);
  final DouyinAuth auth;
  @override
  State<_Login> createState() => _LoginState();
}

class _LoginState extends State<_Login> {
  final _cookie = TextEditingController(), _name = TextEditingController();
  late final int _generation;
  bool _manual = false, _obscure = true, _busy = false, _closing = false;
  String? _error;
  bool get _current =>
      mounted &&
      !_closing &&
      _generation == widget.auth.accountGeneration &&
      widget.auth.available;
  @override
  void initState() {
    super.initState();
    _generation = widget.auth.accountGeneration;
    widget.auth.addListener(_changed);
  }

  void _changed() {
    if (!_current && !_closing) {
      _closing = true;
      _cookie.clear();
      _name.clear();
      final route = ModalRoute.of(context);
      final navigator = Navigator.of(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && route?.isActive == true) navigator.removeRoute(route!);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void dispose() {
    widget.auth.removeListener(_changed);
    _cookie.clear();
    _name.clear();
    _cookie.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.auth.saveCookie(_cookie.text, nickname: _name.text);
      if (!mounted || !_current) return;
      _cookie.clear();
      _name.clear();
      Navigator.pop(context);
    } catch (e) {
      if (_current) {
        setState(
          () => _error = e is DouyinException ? e.message : '本机保存失败，请重试',
        );
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _web() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => DouyinWebLoginPage(auth: widget.auth)),
    );
    if (mounted && _current && saved == true) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('绑定本机抖音账号'),
    scrollable: true,
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Cookie 仅加密保存在本机，供片源与直播使用；不会上传或广播给房间成员。'),
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _web,
            icon: const Icon(Icons.public),
            label: const Text('网页登录抖音（推荐）'),
          ),
          TextButton(
            onPressed: _busy ? null : () => setState(() => _manual = !_manual),
            child: const Text('粘贴 Cookie（备用）'),
          ),
          if (_manual) ...[
            const Text(
              '支持直接粘贴浏览器整段 Cookie、带 Cookie: 前缀的文本，'
              '或 {"cookie": "..."} / Cookie-Editor JSON 导出内容；'
              '会自动过滤，仅保留核心白名单字段。',
            ),
            TextField(
              controller: _name,
              maxLength: 80,
              decoration: const InputDecoration(labelText: '昵称（可选）'),
            ),
            TextField(
              controller: _cookie,
              obscureText: _obscure,
              enableSuggestions: false,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
              decoration: InputDecoration(
                labelText: '浏览器 Cookie',
                suffixIcon: IconButton(
                  tooltip: _obscure ? '显示 Cookie' : '遮掩 Cookie',
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure ? Icons.visibility : Icons.visibility_off,
                  ),
                ),
              ),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_busy) const SizedBox(height: 40, child: LoadingIndicator()),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      if (_manual)
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('加密保存'),
        ),
    ],
  );
}
