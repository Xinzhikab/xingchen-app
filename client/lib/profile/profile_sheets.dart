import 'dart:typed_data';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_update.dart';
import '../app_update_dialog.dart';
import '../kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import '../profile_store.dart';
import '../profile_sync_service.dart';
import '../ui/liquid_glass/surfaces.dart';
import '../ui/liquid_glass/controls.dart';
import 'profile_components.dart';

Future<void> showProfileSheet({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  elevation: 0,
  showDragHandle: false,
  clipBehavior: Clip.none,
  shape: const RoundedRectangleBorder(),
  constraints: const BoxConstraints(maxWidth: 560),
  builder: (context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        0,
        12,
        12 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: GlassSurface(
        radius: 24,
        child: GlassPanelTint(
          child: SingleChildScrollView(
            key: const ValueKey('profile.sheet.scroll'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.onSurface
                          .withValues(alpha: .28),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                builder(context),
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<void> showProfileEditorSheet({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showAdaptiveBottomSheet<void>(
  context: context,
  maxHeightFactor: .92,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      key: const ValueKey('profile.sheet.scroll'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: builder(context),
    ),
  ),
);

class ProfileSheetContent extends StatelessWidget {
  const ProfileSheetContent({
    super.key,
    required this.title,
    required this.children,
    this.closeEnabled = true,
  });

  final String title;
  final List<Widget> children;
  final bool closeEnabled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          IconButton(
            tooltip: '关闭',
            onPressed: closeEnabled ? () => Navigator.pop(context) : null,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
      const SizedBox(height: 8),
      ...children,
    ],
  );
}

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({
    super.key,
    required this.profile,
    required this.username,
    required this.onSave,
    required this.serverOrigin,
    required this.onAvatar,
  });

  final UserProfile profile;
  final String? username;
  final Uri? serverOrigin;
  final Future<String?> Function(Uint8List?) onAvatar;
  final Future<void> Function(UserProfile) onSave;

  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  late final _name = TextEditingController(text: widget.profile.displayName);
  late final _bio = TextEditingController(text: widget.profile.bio);
  late var _status = widget.profile.statusTag;
  late var _palette = widget.profile.avatarPalette;
  late var _glyph = widget.profile.avatarGlyph;
  late String? _avatarUrl = widget.profile.avatarUrl;
  bool _saving = false;
  bool _uploading = false;
  bool _clearing = false;
  bool _showPresets = false;
  bool get _busy => _saving || _uploading;
  String? _avatarError;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _changeAvatar({bool clear = false}) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _uploading = true;
      _clearing = clear;
      _avatarError = null;
    });
    try {
      final bytes = clear ? null : await pickAvatar();
      if (!mounted || (!clear && bytes == null)) return;
      final url = await widget.onAvatar(bytes);
      if (mounted) {
        setState(() {
          _avatarUrl = url;
          _showPresets = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _avatarError = clear ? '未能恢复预设图标，请重试' : '上传失败，请检查图片和网络后重试',
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final profile = UserProfile(
      displayName: _name.text.trim(),
      bio: _bio.text.trim(),
      statusTag: _status,
      avatarPalette: _palette,
      avatarGlyph: _glyph,
      avatarUrl: _avatarUrl,
      updatedAt: DateTime.now().toUtc(),
    );
    try {
      await widget.onSave(profile);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '资料未保存，请确认账号仍有效后重试';
        });
      }
      return;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Widget _avatarPicker(ColorScheme colors) {
    final choose = _busy ? null : _changeAvatar;
    return Column(
      children: [
        IconButton(
          tooltip: '选择头像',
          onPressed: choose,
          padding: EdgeInsets.zero,
          icon: Stack(
            alignment: Alignment.bottomRight,
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.primary.withValues(alpha: .14),
                ),
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _name,
                  builder: (_, value, _) => UserAvatar(
                    serverOrigin: widget.serverOrigin,
                    avatarUrl: _avatarUrl,
                    displayName: value.text.trim().isEmpty
                        ? (widget.username ?? '星辰用户')
                        : value.text,
                    palette: _palette,
                    glyph: _glyph,
                    size: 88,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.primary,
                  border: Border.all(color: colors.surface, width: 2),
                ),
                child: Icon(
                  Icons.camera_alt_rounded,
                  color: colors.onPrimary,
                  size: 16,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              flex: 2,
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: choose,
                icon: _uploading
                    ? LoadingIndicator(size: 18, color: colors.onSurface)
                    : const Icon(Icons.photo_library_outlined, size: 18),
                label: Text(
                  _uploading ? (_clearing ? '正在恢复…' : '正在上传头像…') : '从相册选择头像',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            if (_avatarUrl != null) ...[
              const SizedBox(width: 4),
              Flexible(
                child: TextButton(
                  onPressed: _busy ? null : () => _changeAvatar(clear: true),
                  child: const Text('恢复预设', textAlign: TextAlign.center),
                ),
              ),
            ],
          ],
        ),
        if (_avatarError != null)
          Text(
            _avatarError!,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.error),
          ),
      ],
    );
  }

  Widget _field(
    String label,
    TextEditingController controller,
    int limit, {
    String? hint,
    int lines = 1,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.titleSmall)),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (_, value, _) => Text(
                '${value.text.characters.length}/$limit',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            enabled: !_busy,
            maxLength: limit,
            maxLines: lines,
            textInputAction: lines == 1
                ? TextInputAction.next
                : TextInputAction.newline,
            decoration: InputDecoration(
              hintText: hint,
              counterText: '',
              filled: true,
              fillColor: colors.surfaceContainerHigh,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: border,
              enabledBorder: border,
              focusedBorder: border.copyWith(
                borderSide: BorderSide(color: colors.primary, width: 2),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusButton(ProfileStatus status) {
    final colors = Theme.of(context).colorScheme;
    final selected = _status == status;
    final icon = switch (status) {
      ProfileStatus.watching => Icons.movie_outlined,
      ProfileStatus.browsing => Icons.search_rounded,
      ProfileStatus.ready => Icons.play_circle_outline_rounded,
      ProfileStatus.away => Icons.bedtime_outlined,
    };
    return Expanded(
      child: Semantics(
        selected: selected,
        child: FilledButton.icon(
          onPressed: _busy ? null : () => setState(() => _status = status),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            backgroundColor: selected
                ? colors.primary
                : colors.surfaceContainerHigh,
            foregroundColor: selected
                ? colors.onPrimary
                : colors.onSurfaceVariant,
          ),
          icon: Icon(icon, size: 18),
          label: Text(status.label, textAlign: TextAlign.center),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: !_busy,
      child: ProfileSheetContent(
        title: '编辑资料',
        closeEnabled: !_busy,
        children: [
          _avatarPicker(colors),
          const SizedBox(height: 16),
          _field(
            '昵称',
            _name,
            UserProfile.maxNameLength,
            hint: widget.username ?? '星辰用户',
          ),
          const SizedBox(height: 16),
          _field('个人签名', _bio, UserProfile.maxBioLength, lines: 2),
          const SizedBox(height: 20),
          Text('观影状态', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Row(
            children: [
              _statusButton(ProfileStatus.watching),
              const SizedBox(width: 8),
              _statusButton(ProfileStatus.browsing),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _statusButton(ProfileStatus.ready),
              const SizedBox(width: 8),
              _statusButton(ProfileStatus.away),
            ],
          ),
          const SizedBox(height: 20),
          if (_avatarUrl != null)
            Material(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: Text('预设头像样式', style: theme.textTheme.titleSmall),
                trailing: Icon(
                  _showPresets
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
                enabled: !_busy,
                onTap: () => setState(() => _showPresets = !_showPresets),
              ),
            ),
          if (_avatarUrl == null || _showPresets) ...[
            if (_avatarUrl != null) const SizedBox(height: 12),
            Text('头像配色', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            _AvatarGrid(
              children: [
                for (final (index, option) in profilePalettes.indexed)
                  _AvatarOption(
                    label: option.name,
                    selected: index == _palette,
                    onPressed: _busy
                        ? null
                        : () => setState(() => _palette = index),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [option.light, option.dark],
                        ),
                      ),
                      child: SizedBox.square(
                        dimension: 26,
                        child: index == _palette
                            ? const Icon(
                                Icons.check_rounded,
                                size: 17,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('预设图标', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            _AvatarGrid(
              children: [
                for (final (index, option) in profileGlyphs.indexed)
                  _AvatarOption(
                    label: option.name,
                    selected: index == _glyph,
                    onPressed: _busy
                        ? null
                        : () => setState(() => _glyph = index),
                    child: Icon(
                      option.icon ?? Icons.text_fields_rounded,
                      size: 22,
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (_error != null) ...[
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            const SizedBox(height: 8),
          ],
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: _busy ? null : _save,
            child: Text(_saving ? '正在保存…' : '保存资料'),
          ),
        ],
      ),
    );
  }
}

class _AvatarGrid extends StatelessWidget {
  const _AvatarGrid({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      final columns = constraints.maxWidth >= 8 * 52 ? 8 : 4;
      return Wrap(
        runSpacing: 8,
        children: [
          for (final child in children)
            SizedBox(
              width: constraints.maxWidth / columns,
              child: Center(child: child),
            ),
        ],
      );
    },
  );
}

class _AvatarOption extends StatelessWidget {
  const _AvatarOption({
    required this.label,
    required this.selected,
    required this.onPressed,
    required this.child,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(48),
          foregroundColor: selected ? colors.primary : colors.onSurfaceVariant,
          side: selected ? BorderSide(color: colors.primary) : null,
          backgroundColor: selected
              ? colors.primary.withValues(alpha: .10)
              : null,
        ),
        icon: child,
      ),
    );
  }
}

class ProfileHelp extends StatelessWidget {
  const ProfileHelp({super.key});

  static const _faq = [
    (
      '如何加入或自建放映室？',
      '选择「加入或创建房间」或「切换房间」，填写房号和房间密码，也可用邀请口令加入。自建需要管理员发放的建房码，每个账号限建一间。',
    ),
    (
      '如何添加网盘或网络片源？',
      '在「片源」页点右上角的加号，选择网盘或网络。网盘按提示绑定并选片，网络片源填入可直接播放的链接。可用入口取决于房间权限。',
    ),
    (
      '同步播放和弹幕怎么用？',
      '进入同一放映室后，播放进度跟随房间状态，房主可选片、暂停和调整进度。'
          '点「我的」页右上角的设置可调整默认弹幕，播放时也可在播放页调整。',
    ),
    (
      '远程诊断码有什么用？',
      '遇到连接或播放问题，点「一键远程诊断」上传最近的脱敏日志。诊断码会自动复制，可在 30 分钟内发给维护人员协助排查。',
    ),
  ];

  @override
  Widget build(BuildContext context) => ProfileSheetContent(
    title: '使用帮助',
    children: [
      ProfileCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, (title, answer)) in _faq.indexed) ...[
              if (index > 0) const ProfileDivider(indent: 16),
              _InfoParagraph(title: title, body: answer),
            ],
          ],
        ),
      ),
    ],
  );
}

class ProfileAbout extends StatefulWidget {
  const ProfileAbout({super.key});

  @override
  State<ProfileAbout> createState() => _ProfileAboutState();
}

class _ProfileAboutState extends State<ProfileAbout> {
  final _package = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) => ProfileSheetContent(
    title: '关于星辰',
    children: [
      ProfileCard(
        child: FutureBuilder<PackageInfo>(
          future: _package,
          builder: (context, snapshot) {
            final info = snapshot.data;
            return _InfoParagraph(
              title: '星辰客户端',
              body: info != null
                  ? '版本 ${info.version}  ·  构建号 ${info.buildNumber}'
                  : snapshot.hasError
                  ? '无法读取版本信息'
                  : '正在读取版本信息…',
              tabular: true,
            );
          },
        ),
      ),
      if (AppUpdate.supported) ...[
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => showAppUpdateDialog(context),
          icon: const Icon(Icons.system_update_alt_rounded),
          label: const Text('检查更新'),
        ),
      ],
      const SizedBox(height: 12),
      const ProfileCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _InfoParagraph(
              title: 'Android 原生 Media3 播放引擎',
              body: 'Android 放映室使用原生 Media3 ExoPlayer 播放，并跟随房间播放状态。',
            ),
            ProfileDivider(indent: 16),
            _InfoParagraph(
              title: '账号与隐私',
              body: '个人资料按服务器和账号隔离保存在本机，并与当前服务器同步。房间成员可看到你的昵称和头像。收藏也在本机按账号和房间隔离。远程诊断只在你主动使用时上传脱敏日志。',
            ),
          ],
        ),
      ),
    ],
  );
}

class _InfoParagraph extends StatelessWidget {
  const _InfoParagraph({
    required this.title,
    required this.body,
    this.tabular = false,
  });

  final String title;
  final String body;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 5),
          Text(
            body,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
              fontFeatures: tabular
                  ? [const FontFeature.tabularFigures()]
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
