import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'getting_started.dart';

typedef AccountCodeRequest = Future<Map<String, dynamic>> Function({
  required String username,
  required String email,
});
typedef AccountVerificationSubmit = Future<Map<String, dynamic>> Function({
  required String username,
  required String email,
  required String password,
  required String emailVerificationCode,
  String? registrationCode,
});

/// Embed in the parent's SingleChildScrollView. Never signs in or saves secrets.
class AccountVerificationForm extends StatefulWidget {
  const AccountVerificationForm({
    super.key,
    required this.reset,
    required this.requestCode,
    required this.submit,
    required this.onBack,
  });

  final bool reset;
  final AccountCodeRequest requestCode;
  final AccountVerificationSubmit submit;
  final VoidCallback onBack;

  @override
  State<AccountVerificationForm> createState() =>
      _AccountVerificationFormState();
}

class _AccountVerificationFormState extends State<AccountVerificationForm> {
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _invitation = TextEditingController();
  bool _busy = false;
  bool _done = false;
  int _generation = 0;
  String? _message;
  static const _failure = '操作未成功，请核对填写内容或稍后重试';
  static const _resetRequest = '若账号与邮箱匹配，将发送验证码，请检查邮箱后继续';
  static const _reservedNames = {
    'constructor',
    'toString',
    'toLocaleString',
    'valueOf',
    'hasOwnProperty',
    'isPrototypeOf',
    'propertyIsEnumerable',
    '__defineGetter__',
    '__defineSetter__',
    '__lookupGetter__',
    '__lookupSetter__',
    '__proto__',
  };

  Iterable<TextEditingController> get _controllers => [
    _username,
    _email,
    _code,
    _password,
    _invitation,
  ];

  void _clear() {
    for (final controller in _controllers) {
      controller.clear();
    }
  }

  @override
  void didUpdateWidget(covariant AccountVerificationForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reset != widget.reset) {
      _generation++;
      _clear();
      _busy = false;
      _done = false;
      _message = null;
    }
  }

  @override
  void dispose() {
    _generation++;
    for (final controller in _controllers) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  void _back() {
    _generation++;
    setState(() {
      _clear();
      _busy = false;
      _done = false;
      _message = null;
    });
    widget.onBack();
  }

  String? _validate({required bool submitting}) {
    final name = _username.text.trim();
    final email = _email.text.trim();
    if (!RegExp(r'^[A-Za-z0-9_\u4e00-\u9fff]{1,32}$').hasMatch(name) ||
        _reservedNames.contains(name)) {
      return '账号须为 1～32 位中英文、数字或下划线，且不能使用保留名称';
    }
    if (email.length > 254 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return '请填写有效邮箱';
    }
    if (!submitting) return null;
    if (!RegExp(r'^[0-9]{8}$').hasMatch(_code.text.trim())) {
      return '请填写 8 位邮箱验证码';
    }
    if (_password.text.length < 8 || _password.text.length > 256) {
      return '密码长度须为 8～256 字符';
    }
    if (!widget.reset &&
        _invitation.text.trim().isNotEmpty &&
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(_invitation.text.trim())) {
      return '注册码须为 64 位小写十六进制字符，可留空等待审批';
    }
    return null;
  }

  Future<void> _run({required bool submitting}) async {
    if (_busy || _done) return;
    final error = _validate(submitting: submitting);
    if (error != null) {
      setState(() => _message = error);
      return;
    }
    final generation = ++_generation;
    final reset = widget.reset;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      // Invoke before clearing: the callback owns the request from this point.
      final Future<Map<String, dynamic>> pending;
      if (submitting) {
        try {
          pending = widget.submit(
            username: _username.text.trim(),
            email: _email.text.trim().toLowerCase(),
            password: _password.text,
            emailVerificationCode: _code.text.trim(),
            registrationCode: reset || _invitation.text.trim().isEmpty
                ? null
                : _invitation.text.trim(),
          );
        } finally {
          _password.clear();
          _code.clear();
          _invitation.clear();
        }
      } else {
        pending = widget.requestCode(
          username: _username.text.trim(),
          email: _email.text.trim().toLowerCase(),
        );
      }
      final result = await pending;
      if (!mounted || generation != _generation) return;
      setState(() {
        if (!submitting) {
          _message = reset
              ? _resetRequest
              : result['success'] == true
              ? '验证码申请已受理，请检查邮箱'
              : _failure;
        } else if (result['success'] == true &&
            (reset ||
                result['status'] == 'active' ||
                result['status'] == 'pending')) {
          _done = true;
          _clear();
          _message = reset
              ? '密码已重置，请返回登录'
              : result['status'] == 'pending'
              ? '注册申请已提交，等待管理员审批后返回登录'
              : '注册成功，请返回登录';
        } else {
          _message = _failure;
        }
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(
        () => _message = !submitting && reset ? _resetRequest : _failure,
      );
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(widget.reset ? '找回密码' : '注册账号', style: T2.pageTitle),
      const SizedBox(height: 8),
      Text(
        widget.reset ? '通过账号与绑定邮箱验证后设置新密码' : '邮箱验证为必填；注册码可免审批，留空则等待管理员审批',
        style: T2.caption,
      ),
      const SizedBox(height: 20),
      if (!_done)
        AppSquircleCard(
          radius: P.rCardLg,
          elevated: true,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AbsorbPointer(
                absorbing: _busy,
                child: Column(
                  children: [
                    TicketField(
                      controller: _username,
                      label: '账号',
                      hint: '中英文、数字或下划线',
                      icon: Icons.person_outline,
                    ),
                    const SizedBox(height: 14),
                    TicketField(
                      controller: _email,
                      label: '邮箱',
                      hint: '绑定邮箱',
                      keyboard: TextInputType.emailAddress,
                      icon: Icons.mail_outline,
                    ),
                    const SizedBox(height: 14),
                    TicketField(
                      controller: _code,
                      label: '邮箱验证码',
                      hint: '8 位数字',
                      obscure: true,
                      keyboard: TextInputType.number,
                      icon: Icons.verified_user_outlined,
                    ),
                    const SizedBox(height: 14),
                    TicketField(
                      controller: _password,
                      label: widget.reset ? '新密码' : '密码',
                      hint: '8～256 字符',
                      obscure: true,
                      icon: Icons.lock_outline,
                    ),
                    if (!widget.reset) ...[
                      const SizedBox(height: 14),
                      TicketField(
                        controller: _invitation,
                        label: '注册码（可选）',
                        hint: '留空等待审批',
                        obscure: true,
                        icon: Icons.key_outlined,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              PillButton(
                label: '申请邮箱验证码',
                kind: PillKind.outline,
                onTap: _busy ? null : () => _run(submitting: false),
              ),
              const SizedBox(height: 12),
              PillButton(
                label: widget.reset ? '重置密码' : '提交注册',
                loading: _busy,
                onTap: _busy ? null : () => _run(submitting: true),
              ),
            ],
          ),
        ),
      if (_message != null) ...[
        const SizedBox(height: 14),
        Semantics(liveRegion: true, child: Text(_message!, style: T2.footnote)),
      ],
      if (_done && !widget.reset) ...[
        const SizedBox(height: 14),
        PillButton(
          label: '查看新手引导',
          kind: PillKind.outline,
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const GettingStartedPage()),
          ),
        ),
      ],
      const SizedBox(height: 14),
      PillButton(label: '返回登录', kind: PillKind.ghost, onTap: _back),
    ],
  );
}
