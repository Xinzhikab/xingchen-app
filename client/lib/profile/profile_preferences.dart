import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth_service.dart';
import '../kazumi/services/storage/storage.dart';
import '../settings_page.dart';
import '../ui/liquid_glass/controls.dart';
import 'profile_components.dart';

class ProfilePreferences extends StatefulWidget {
  const ProfilePreferences({
    super.key,
    required this.auth,
    required this.scope,
    required this.settingsVisits,
    required this.notice,
  });

  final AuthService auth;
  final String? scope;
  final int settingsVisits;
  final ValueChanged<String> notice;

  @override
  State<ProfilePreferences> createState() => _ProfilePreferencesState();
}

class _ProfilePreferencesState extends State<ProfilePreferences> {
  bool? _resume;
  bool _savingTheme = false;
  bool _savingDanmaku = false;
  bool _savingResume = false;
  int _resumeRead = 0;

  @override
  void initState() {
    super.initState();
    _loadResume();
  }

  @override
  void didUpdateWidget(covariant ProfilePreferences oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.settingsVisits != oldWidget.settingsVisits) _loadResume();
  }

  Future<void> _loadResume() async {
    final scope = widget.scope;
    if (scope == null) return;
    final request = ++_resumeRead;
    try {
      final value = await PlaybackPreferences(scope).read();
      if (mounted &&
          request == _resumeRead &&
          !_savingResume &&
          scope == widget.auth.accountScope) {
        setState(() => _resume = value);
      }
    } catch (_) {
      // No control value is shown as enabled until the account pref is read.
    }
  }

  Future<void> _setTheme(ThemeMode mode) async {
    final auth = widget.auth;
    final previous = auth.themeMode.value;
    if (_savingTheme || previous == mode) return;
    setState(() => _savingTheme = true);
    try {
      await auth.setThemeMode(mode);
      // The shared setter throws on platform errors but does not check a false
      // persistence result. Verify the stored value without changing that API.
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (prefs.getString('themeMode') != mode.name) {
        throw StateError('Theme was not persisted');
      }
    } catch (_) {
      if (auth.themeMode.value == mode) auth.themeMode.value = previous;
      if (mounted) widget.notice('设置未保存');
    } finally {
      if (mounted) setState(() => _savingTheme = false);
    }
  }

  Future<void> _setDanmaku(bool enabled) async {
    if (_savingDanmaku) return;
    final auth = widget.auth;
    setState(() => _savingDanmaku = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      const key = 'danmakuEnabled';
      final previous = prefs.getBool(key);
      final previousValue = auth.danmakuEnabled.value;
      try {
        if (!await prefs.setBool(key, enabled)) {
          throw StateError('Danmaku preference was not persisted');
        }
        // Playback bootstrap seeds Hive from AuthService on first use.
        auth.danmakuEnabled.value = enabled;
        await GStorage.putSettingIfReady(
          SettingsKeys.danmakuEnabledByDefault,
          enabled,
        );
      } catch (_) {
        if (auth.danmakuEnabled.value == enabled) {
          auth.danmakuEnabled.value = previousValue;
        }
        if (previous == null) {
          await prefs.remove(key);
        } else {
          await prefs.setBool(key, previous);
        }
        await prefs.reload();
        rethrow;
      }
    } catch (_) {
      if (mounted) widget.notice('设置未保存');
    } finally {
      if (mounted) setState(() => _savingDanmaku = false);
    }
  }

  Future<void> _setResume(bool enabled) async {
    final scope = widget.scope;
    if (scope == null || _savingResume || scope != widget.auth.accountScope) {
      return;
    }
    setState(() => _savingResume = true);
    _resumeRead++;
    try {
      if (!await PlaybackPreferences(scope).save(enabled)) {
        throw StateError('Resume preference was not persisted');
      }
      if (mounted && scope == widget.auth.accountScope) {
        setState(() => _resume = enabled);
      }
    } catch (_) {
      try {
        await (await SharedPreferences.getInstance()).reload();
      } catch (_) {
        // Keep the last confirmed value in the control.
      }
      if (mounted) widget.notice('设置未保存');
    } finally {
      if (mounted) setState(() => _savingResume = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ProfileSection(
      title: '快捷偏好',
      rows: [
        ValueListenableBuilder<ThemeMode>(
          valueListenable: widget.auth.themeMode,
          builder: (_, mode, _) => _ThemeControl(
            mode: mode,
            onChanged: _savingTheme ? null : _setTheme,
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: widget.auth.danmakuEnabled,
          builder: (_, value, _) => LiquidSwitchTile(
            leading: const Icon(Icons.subtitles_outlined),
            title: const Text('视频弹幕'),
            subtitle: const Text('设置播放时的默认显示状态'),
            value: value,
            onChanged: _savingDanmaku ? null : _setDanmaku,
          ),
        ),
        LiquidSwitchTile(
          leading: const Icon(Icons.play_circle_outline_rounded),
          title: const Text('自动续播'),
          subtitle: Text(widget.scope == null ? '账号偏好暂不可用' : '重新选片时延续上次观看进度'),
          value: _resume ?? false,
          onChanged: _resume == null || _savingResume ? null : _setResume,
        ),
      ],
    );
  }
}

class _ThemeControl extends StatelessWidget {
  const _ThemeControl({required this.mode, required this.onChanged});
  final ThemeMode mode;
  final ValueChanged<ThemeMode>? onChanged;

  static const _options = [
    (ThemeMode.system, '跟随系统'),
    (ThemeMode.light, '浅色'),
    (ThemeMode.dark, '深色'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.contrast_rounded, color: colors.onSurfaceVariant),
              const SizedBox(width: 16),
              Expanded(child: Text('外观主题', style: theme.textTheme.bodyLarge)),
            ],
          ),
          const SizedBox(height: 8),
          Material(
            borderRadius: BorderRadius.circular(14),
            color: colors.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (option, label) in _options)
                      Expanded(
                        child: Semantics(
                          selected: mode == option,
                          child: Material(
                            borderRadius: BorderRadius.circular(11),
                            color: mode == option
                                ? (colors.brightness == Brightness.dark
                                      ? colors.surfaceBright
                                      : colors.surface)
                                : Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(11),
                              onTap: onChanged == null
                                  ? null
                                  : () => onChanged!(option),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 44,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 6,
                                  ),
                                  child: Center(
                                    child: Text(
                                      label,
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            color: mode == option
                                                ? colors.onSurface
                                                : colors.onSurfaceVariant,
                                            fontWeight: mode == option
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
