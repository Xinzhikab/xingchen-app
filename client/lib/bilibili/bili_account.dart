import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme_pack/theme_pack_scope.dart';
import '../ui/liquid_glass/controls.dart';
import 'bili_auth.dart';
import 'bili_qr.dart';

class BiliAccount extends StatelessWidget {
  const BiliAccount(this.auth, {super.key});
  final BiliAuth auth;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: auth,
    builder: (context, _) {
      final name = auth.nickname;
      final colors = Theme.of(context).colorScheme;
      final pack = ThemePackScope.resolve(context).data;
      final dark = colors.brightness == Brightness.dark;
      const pink = Color(0xfff286ad);
      final login = auth.available && name == null
          ? () => showGlassDialog<void>(
              context: context,
              builder: (_) => _Login(auth),
            )
          : null;
      return Card(
        elevation: 0,
        color: pack.cardFill(colors.surfaceContainerLow),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: pack.radiusForCard(20),
          side: pack.cardSide(
            BorderSide(
              color: colors.outlineVariant.withValues(alpha: .65),
              width: .5,
            ),
          ),
        ),
        margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          onTap: login,
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: pink.withValues(alpha: dark ? .18 : .24),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.live_tv_rounded,
              color: dark ? const Color(0xffffa8c9) : const Color(0xffa52b60),
              size: 20,
            ),
          ),
          title: Text(
            name ?? 'B站账号',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            name == null ? '扫码登录解锁原画' : '本机保存 · 原画已解锁',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: name == null
              ? TextButton(onPressed: login, child: const Text('登录'))
              : TextButton(
                  onPressed: () => auth.logout(),
                  child: const Text('退出 B站登录'),
                ),
        ),
      );
    },
  );
}

class _Login extends StatefulWidget {
  const _Login(this.auth);
  final BiliAuth auth;
  @override
  State<_Login> createState() => _LoginState();
}

class _LoginState extends State<_Login> {
  final _input = TextEditingController();
  late final int _generation;
  Timer? _timer;
  BiliQr? _qr;
  List<List<bool>>? _matrix;
  String _status = '';
  int _epoch = 0;
  bool _manual = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _generation = widget.auth.accountGeneration;
    widget.auth.addListener(_checkAccount);
    _start();
  }

  void _checkAccount() {
    if (widget.auth.accountGeneration != _generation) {
      _timer?.cancel();
      _epoch++;
      _input.clear();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    }
  }

  @override
  void dispose() {
    widget.auth.removeListener(_checkAccount);
    _timer?.cancel();
    if (_generation == widget.auth.accountGeneration) widget.auth.cancelLogin();
    _input.dispose();
    super.dispose();
  }

  bool _current(int epoch) => mounted && epoch == _epoch;
  Future<void> _start() async {
    final epoch = ++_epoch;
    _timer?.cancel();
    setState(() {
      _manual = false;
      _status = '正在获取二维码…';
      _qr = null;
      _matrix = null;
    });
    try {
      final qr = await widget.auth.generate();
      if (!_current(epoch)) return;
      _qr = qr;
      if (qr.url.length <= 192) _matrix = biliQrMatrix(qr.url);
      setState(() => _status = _matrix == null ? '请复制扫码链接' : '用哔哩哔哩 App 扫码');
      _schedule(qr, epoch);
    } catch (_) {
      if (_current(epoch)) setState(() => _status = '获取失败，请刷新二维码');
    }
  }

  void _schedule(BiliQr qr, int epoch) {
    _timer = Timer(const Duration(seconds: 2), () async {
      try {
        final result = await widget.auth.poll(qr);
        if (!mounted || !_current(epoch)) return;
        if (result == BiliPoll.confirmed) {
          Navigator.pop(context);
          return;
        }
        if (result == BiliPoll.expired) {
          setState(() {
            _status = '二维码已过期，请刷新';
            _qr = null;
            _matrix = null;
          });
          return;
        }
        if (result == BiliPoll.scanned) setState(() => _status = '已扫码，请在手机上确认');
        _schedule(qr, epoch);
      } catch (_) {
        if (_current(epoch)) setState(() => _status = '登录中断，请刷新二维码');
      }
    });
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      await widget.auth.manual(_input.text);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '验证失败，请检查输入或重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('B站账号'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_manual)
          TextField(
            controller: _input,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'SESSDATA'),
          )
        else if (_matrix case final matrix?)
          SizedBox.square(
            dimension: 228,
            child: CustomPaint(painter: BiliQrPainter(matrix)),
          ),
        const SizedBox(height: 12),
        Text(_status),
        const SizedBox(height: 8),
        const Text('登录信息仅保存在本机，退出星辰或切换账号后清除。'),
        if (!_manual)
          Wrap(
            children: [
              if (_qr != null)
                TextButton(
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: _qr!.url)),
                  child: const Text('复制扫码链接'),
                ),
              TextButton(
                onPressed: () {
                  _timer?.cancel();
                  widget.auth.cancelLogin();
                  _epoch++;
                  setState(() {
                    _manual = true;
                    _status = '仅输入本人账号的值';
                  });
                },
                child: const Text('手动登录'),
              ),
            ],
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      if (!_manual)
        TextButton(onPressed: _start, child: const Text('刷新二维码'))
      else
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: const Text('登录'),
        ),
    ],
  );
}
