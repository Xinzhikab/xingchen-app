import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';

void main() => runApp(const SwApp());

typedef LoginAction = Future<LoginResult> Function({
  required String serverUrl,
  required String username,
  required String password,
  required String roomId,
  required String roomPassword,
  required bool rememberAccount,
});

class SwApp extends StatelessWidget {
  const SwApp({super.key, this.loginAction});

  final LoginAction? loginAction;

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF356AE6);
    return MaterialApp(
      title: '星辰',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: primary),
        scaffoldBackgroundColor: const Color(0xFFF7F8FC),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE6E8EF)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: primary, width: 1.5),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFBA1A1A)),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFBA1A1A), width: 1.5),
          ),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          height: 68,
          labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
        ),
      ),
      home: MainPage(loginAction: loginAction),
    );
  }
}

class MainPage extends StatefulWidget {
  const MainPage({super.key, this.loginAction});

  final LoginAction? loginAction;

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  int index = 0;
  bool _authenticated = false;

  static const pages = <({String title, IconData icon})>[
    (title: '房间', icon: Icons.meeting_room_outlined),
    (title: '片库', icon: Icons.video_library_outlined),
    (title: '片源', icon: Icons.link_outlined),
    (title: '我的', icon: Icons.person_outline),
  ];

  Future<void> _selectTab(int value) async {
    if (value == 3 && !_authenticated) {
      await _openLogin(targetIndex: value);
      return;
    }
    setState(() => index = value);
  }

  Future<void> _openLogin({required int targetIndex}) async {
    final result = await showDialog<LoginResult>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black54,
      builder: (_) => LoginDialog(loginAction: widget.loginAction),
    );
    if (!mounted || result?.success != true) return;
    setState(() {
      _authenticated = true;
      index = targetIndex;
    });
  }

  @override
  Widget build(BuildContext context) {
    final page = pages[index];
    return Scaffold(
      appBar: AppBar(title: Text(page.title)),
      body: index == 0 && !_authenticated
          ? RoomLandingPage(onEnterRoom: () => _openLogin(targetIndex: 0))
          : _PlaceholderPage(page: page),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: _selectTab,
        destinations: [
          for (final page in pages)
            NavigationDestination(icon: Icon(page.icon), label: page.title),
        ],
      ),
    );
  }
}

class RoomLandingPage extends StatelessWidget {
  const RoomLandingPage({super.key, required this.onEnterRoom});

  final VoidCallback onEnterRoom;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Card(
              elevation: 0,
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(
                        Icons.meeting_room_outlined,
                        size: 32,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      '进入观影房间',
                      style: textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '登录后加入房间，和朋友一起看内容',
                      textAlign: TextAlign.center,
                      style: textTheme.bodyLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: onEnterRoom,
                        icon: const Icon(Icons.login_outlined),
                        label: const Text('进入房间'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaceholderPage extends StatelessWidget {
  const _PlaceholderPage({required this.page});

  final ({String title, IconData icon}) page;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            page.icon,
            size: 48,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            '${page.title}页面占位',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ],
      ),
    );
  }
}

class LoginDialog extends StatefulWidget {
  const LoginDialog({super.key, this.loginAction});

  final LoginAction? loginAction;

  @override
  State<LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<LoginDialog> {
  final _formKey = GlobalKey<FormState>();
  final _serverController = TextEditingController(
    text: const String.fromEnvironment('SYNCWATCH_SERVER_URL'),
  );
  final _accountController = TextEditingController();
  final _passwordController = TextEditingController();
  final _roomController = TextEditingController();
  final _roomPasswordController = TextEditingController();
  bool _obscurePassword = true;
  bool _rememberAccount = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSavedLogin();
  }

  Future<void> _loadSavedLogin() async {
    final saved = await AuthService.instance.loadSavedLogin();
    if (!mounted) return;
    setState(() {
      if (_serverController.text.isEmpty) {
        _serverController.text = saved['syncwatch_server_url'] ?? '';
      }
      _accountController.text = saved['syncwatch_username'] ?? '';
      _roomController.text = saved['syncwatch_room_id'] ?? '';
    });
  }

  @override
  void dispose() {
    _serverController.dispose();
    _accountController.dispose();
    _passwordController.dispose();
    _roomController.dispose();
    _roomPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final action = widget.loginAction ?? AuthService.instance.login;
    final result = await action(
      serverUrl: _serverController.text,
      username: _accountController.text,
      password: _passwordController.text,
      roomId: _roomController.text,
      roomPassword: _roomPasswordController.text,
      rememberAccount: _rememberAccount,
    );
    if (!mounted) return;
    if (!result.success) {
      setState(() {
        _busy = false;
        _error = result.message ?? '登录失败，请稍后重试';
      });
      return;
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 720),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '登录星辰',
                              style: textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '登录后进入观影房间',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: _busy ? null : () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    key: const ValueKey('server-field'),
                    controller: _serverController,
                    textInputAction: TextInputAction.next,
                    keyboardType: TextInputType.url,
                    autofillHints: const [AutofillHints.url],
                    decoration: const InputDecoration(
                      labelText: '服务器地址',
                      hintText: '例如 https://watch.example.com',
                      prefixIcon: Icon(Icons.dns_outlined),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? '请输入服务器地址'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const ValueKey('account-field'),
                    controller: _accountController,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.username],
                    decoration: const InputDecoration(
                      labelText: '账号或邮箱',
                      hintText: '输入账号或邮箱',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? '请输入账号或邮箱'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const ValueKey('password-field'),
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: '密码',
                      hintText: '输入密码',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                    validator: (value) =>
                        value == null || value.isEmpty ? '请输入密码' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const ValueKey('room-field'),
                    controller: _roomController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '房间号（可选）',
                      hintText: '登录后进入指定房间',
                      prefixIcon: Icon(Icons.meeting_room_outlined),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const ValueKey('room-password-field'),
                    controller: _roomPasswordController,
                    obscureText: true,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      labelText: '房间密码（可选）',
                      hintText: '私密房间需要填写',
                      prefixIcon: Icon(Icons.key_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: _rememberAccount,
                    onChanged: (value) =>
                        setState(() => _rememberAccount = value ?? false),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('记住账号'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(color: colors.error, fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('登录'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton(
                        onPressed: _busy ? null : () {},
                        child: const Text('找回密码'),
                      ),
                      Text(' · ', style: TextStyle(color: colors.outline)),
                      TextButton(
                        onPressed: _busy ? null : () {},
                        child: const Text('注册账号'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
