import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'log.dart';
import 'session.dart';

/// 聊天语音条录音与播放服务（通过 Android 原生 MediaRecorder / MediaPlayer）
class VoiceNoteService {
  VoiceNoteService._() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'playDone') {
        playingUrl.value = null;
      }
      return null;
    });
  }

  static final VoiceNoteService I = VoiceNoteService._();
  static const _ch = MethodChannel('top.syncwe.sw_app/voice_note');

  /// 当前正在播放的语音消息 voiceUrl（null 表示未在播放）
  final ValueNotifier<String?> playingUrl = ValueNotifier<String?>(null);

  Future<({bool ok, bool needPermission, String path, String error})>
      startRecord() async {
    try {
      final res = await _ch.invokeMethod<dynamic>('startRecord');
      final m = res is Map ? Map<String, dynamic>.from(res) : const {};
      return (
        ok: m['ok'] == true,
        needPermission: m['needPermission'] == true,
        path: (m['path'] ?? '').toString(),
        error: (m['error'] ?? '').toString(),
      );
    } catch (e) {
      return (ok: false, needPermission: false, path: '', error: '$e');
    }
  }

  Future<({bool ok, String path, int durationMs})> stopRecord() async {
    try {
      final res = await _ch.invokeMethod<dynamic>('stopRecord');
      final m = res is Map ? Map<String, dynamic>.from(res) : const {};
      return (
        ok: m['ok'] == true,
        path: (m['path'] ?? '').toString(),
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return (ok: false, path: '', durationMs: 0);
    }
  }

  Future<void> cancelRecord() async {
    try {
      await _ch.invokeMethod<bool>('cancelRecord');
    } catch (_) {}
  }

  Future<void> stopPlay() async {
    playingUrl.value = null;
    try {
      await _ch.invokeMethod<bool>('stopPlay');
    } catch (_) {}
  }

  Future<bool> togglePlay(String voiceUrl) async {
    final u = voiceUrl.trim();
    if (u.isEmpty) return false;
    if (playingUrl.value == u) {
      await stopPlay();
      return true;
    }

    final d = AppSession.I.dio;
    if (d == null) return false;

    try {
      final tmp = await getTemporaryDirectory();
      final cacheDir = Directory('${tmp.path}/voice_cache');
      await cacheDir.create(recursive: true);
      final rawName = u.split('/').last.split('?').first;
      final safeName = rawName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final localFile = File(
          '${cacheDir.path}/${safeName.isEmpty ? "voice_${u.hashCode}.m4a" : safeName}');
      if (!await localFile.exists() || await localFile.length() == 0) {
        final reqUrl = u.startsWith('http') ? u : AppSession.I.mediaUrlWithToken(u);
        await d.download(
          reqUrl,
          localFile.path,
          options: Options(headers: AppSession.I.mediaHeaders),
        );
      }
      if (!await localFile.exists() || await localFile.length() == 0) {
        return false;
      }
      playingUrl.value = u;
      final ok =
          await _ch.invokeMethod<bool>('play', {'path': localFile.path}) ??
              false;
      if (!ok) playingUrl.value = null;
      return ok;
    } catch (e) {
      Log.i('voice-note', 'play failed: $e');
      playingUrl.value = null;
      return false;
    }
  }
}
