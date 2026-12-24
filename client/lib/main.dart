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
      backgroundColor: const Color(0xFFEBF2FC),
      body: index == 0
          ? RoomHomePage(onEnterRoom: () => _openLogin(targetIndex: 0))
          : _PlaceholderPage(page: page),
      bottomNavigationBar: _FloatingNavigationBar(
        selectedIndex: index,
        onDestinationSelected: _selectTab,
        pages: pages,
      ),
    );
  }
}

class RoomHomePage extends StatelessWidget {
  const RoomHomePage({super.key, required this.onEnterRoom});

  final VoidCallback onEnterRoom;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            _RoomToolbar(onRoomTap: () => _showRoomPicker(context)),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _NowPlayingCard(onEnterRoom: onEnterRoom),
                      const SizedBox(height: 16),
                      const _QuickActionGrid(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showRoomPicker(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('切换房间', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              _RoomChoice(title: '房间 203', subtitle: '客厅 · 正在播放', selected: true),
              _RoomChoice(title: '房间 108', subtitle: '卧室 · 暂停中'),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoomToolbar extends StatelessWidget {
  const _RoomToolbar({required this.onRoomTap});

  final VoidCallback onRoomTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: onRoomTap,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF101835),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              textStyle: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
            ),
            icon: const Icon(Icons.keyboard_arrow_down, size: 22),
            label: const Text('房间 203'),
          ),
          const Spacer(),
          IconButton(
            tooltip: '通知',
            onPressed: () => _showNotifications(context),
            icon: const Badge(
              smallSize: 8,
              backgroundColor: Color(0xFFFF4245),
              child: Icon(Icons.notifications_none_rounded, size: 26),
            ),
          ),
        ],
      ),
    );
  }

  void _showNotifications(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 28),
          child: ListTile(
            leading: Icon(Icons.notifications_outlined),
            title: Text('房间 203'),
            subtitle: Text('小满已加入房间'),
          ),
        ),
      ),
    );
  }
}

class _RoomChoice extends StatelessWidget {
  const _RoomChoice({required this.title, required this.subtitle, this.selected = false});

  final String title;
  final String subtitle;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      tileColor: selected ? const Color(0xFFD7E5FF) : null,
      leading: Icon(selected ? Icons.check_circle : Icons.circle_outlined),
      title: Text(title),
      subtitle: Text(subtitle),
    );
  }
}

class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({required this.onEnterRoom});

  final VoidCallback onEnterRoom;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 332,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF172D68), Color(0xFF0B1029)],
        ),
        boxShadow: const [BoxShadow(color: Color(0x1A041133), blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: Stack(
        children: [
          Positioned(
            top: -50,
            right: -20,
            child: Container(
              width: 240,
              height: 240,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [Color(0xFF6B8BDB), Color(0x006B8BDB)]),
              ),
            ),
          ),
          Positioned(
            left: -30,
            bottom: 65,
            child: Container(
              width: 220,
              height: 130,
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.all(Radius.circular(120)),
                gradient: LinearGradient(colors: [Color(0xFF314E96), Color(0x00172D68)]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(color: Color(0xFF70F6CA), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    const Text('房间正在播放', style: TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
                const Spacer(),
                const Text('星际穿越', style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('1:10:59', style: TextStyle(color: Color(0xFFE2E6FF), fontSize: 12)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.all(Radius.circular(8)),
                        child: LinearProgressIndicator(value: .42, minHeight: 5, backgroundColor: Color(0x45FFFFFF), color: Color(0xFFC2D4FF)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('2:49:00', style: TextStyle(color: Color(0xFFE2E6FF), fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: onEnterRoom,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFE5F0FF),
                      foregroundColor: const Color(0xFF101835),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    ),
                    icon: const Icon(Icons.arrow_forward, size: 19),
                    label: const Text('进入房间'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActionGrid extends StatelessWidget {
  const _QuickActionGrid();

  @override
  Widget build(BuildContext context) {
    const items = [
      (icon: Icons.group_outlined, title: '房间成员', subtitle: '2 人在线', color: Color(0xFFD7E5FF), iconColor: Color(0xFF103D82)),
      (icon: Icons.photo_library_outlined, title: '观影相册', subtitle: '2 张照片', color: Color(0xFFCFEFE8), iconColor: Color(0xFF075E55)),
      (icon: Icons.play_circle_outline, title: '一起刷抖音', subtitle: '共享屏幕', color: Color(0xFFE6E2FF), iconColor: Color(0xFF49399C)),
      (icon: Icons.event_available_outlined, title: '观影日历', subtitle: '12 月 23 日', color: Color(0xFFFFE8EF), iconColor: Color(0xFFA52D56)),
    ];
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 1.22,
      ),
      itemBuilder: (context, index) {
        final item = items[index];
        return Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: () {},
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: item.color, shape: BoxShape.circle),
                    child: Icon(item.icon, color: item.iconColor),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(item.subtitle, style: const TextStyle(fontSize: 13, color: Color(0xFF48546B))),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FloatingNavigationBar extends StatelessWidget {
  const _FloatingNavigationBar({required this.selectedIndex, required this.onDestinationSelected, required this.pages});

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<({String title, IconData icon})> pages;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Material(
          color: Colors.white,
          elevation: 5,
          shadowColor: const Color(0x22041133),
          borderRadius: BorderRadius.circular(34),
          child: SizedBox(
            height: 76,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (var i = 0; i < pages.length; i++)
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap: () => onDestinationSelected(i),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            width: 56,
                            height: 32,
                            decoration: BoxDecoration(
                              color: selectedIndex == i ? const Color(0xFFD7E5FF) : Colors.transparent,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Icon(pages[i].icon, color: selectedIndex == i ? const Color(0xFF103D82) : const Color(0xFF48546B)),
                          ),
                          const SizedBox(height: 2),
                          Text(pages[i].title, style: TextStyle(fontSize: 12, color: selectedIndex == i ? const Color(0xFF101835) : const Color(0xFF48546B), fontWeight: selectedIndex == i ? FontWeight.w600 : FontWeight.w500)),
                        ],
                      ),
                    ),
                  ),
              ],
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
