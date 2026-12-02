import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'log.dart';

/// 字幕来源类型
enum SubtitleKind {
  /// 视频内嵌字幕轨（mpv 自带）
  embedded,

  /// 同目录的 .srt/.ass/.vtt 外挂文件
  external,

  /// 在线下载的字幕（预留）
  downloaded,
}

/// 一条可选字幕
class SubtitleOption {
  SubtitleOption({
    required this.label,
    required this.kind,
    this.trackId = '',
    this.path = '',
    this.remotePath = '',
    this.language = '',
    this.score = 0,
  });

  /// 显示名，如「简体中文」「english.srt」
  final String label;
  final SubtitleKind kind;

  /// 内嵌轨的 id（mpv 的 track id）
  final String trackId;

  /// 外挂字幕的本地路径或 URL
  final String path;

  /// 云盘里的原始路径（延迟换取直链时用）
  final String remotePath;

  final String language;
  final int score;

  bool get isEmbedded => kind == SubtitleKind.embedded;
  bool get isExternal => kind == SubtitleKind.external;
  bool get isDownloaded => kind == SubtitleKind.downloaded;
  bool get isRemote => remotePath.isNotEmpty;

  SubtitleOption withPath(String resolvedPath) => SubtitleOption(
        label: label,
        kind: kind,
        trackId: trackId,
        path: resolvedPath,
        remotePath: remotePath,
        language: language,
        score: score,
      );

  @override
  String toString() => '$label ($path$remotePath$trackId)';
}

/// 在线搜索到的字幕候选项
class OnlineSubtitleCandidate {
  const OnlineSubtitleCandidate({
    required this.id,
    required this.title,
    required this.fileName,
    required this.ext,
    required this.language,
    required this.source,
    required this.downloadUrl,
    this.gzipped = false,
    this.downloadsCount = 0,
    this.durationMs = 0,
  });

  final String id;
  final String title;
  final String fileName;
  final String ext;
  final String language;
  final String source;
  final String downloadUrl;
  final bool gzipped;
  final int downloadsCount;
  final int durationMs;

  bool get isChinese =>
      language.contains('中') ||
      language.contains('简') ||
      language.contains('繁') ||
      language.contains('双语') ||
      language.toLowerCase().contains('chinese');
}

/// 字幕管理：加载、切换、关闭、在线搜索与本地缓存。
///
/// 设计参考 Kazumi：**优先用视频内嵌字幕，其次自动匹配同目录的外挂字幕**。
/// 用户不需要手动找文件——打开视频时就把同目录里同名的 .srt/.ass/.vtt 找出来，
/// 点字幕按钮直接列出可选轨。
///
/// 为什么用 libmpv 的 setSubtitleTrack 而不是自己渲染：
///   · 内嵌字幕（MKV 里的 PGS/ASS）自己解析不了，必须交给 mpv
///   · mpv 自带 ASS 特效渲染（\pos \move \fad 这些），自己实现要几千行
///   · 外挂字幕通过 SubtitleTrack.uri() 加载，mpv 会自己解析格式
class SubtitleService {
  SubtitleService._();
  static final SubtitleService I = SubtitleService._();

  /// 常见字幕扩展名，按优先级排序（ass 特效最好，vtt 最通用）
  static const List<String> _exts = ['.ass', '.ssa', '.srt', '.vtt', '.sub'];

  /// 给指定播放器探测并挂载字幕。
  ///
  /// [videoPath] 视频的本地路径或 OpenList 路径（用来推导字幕文件名）
  /// [siblingFiles] 同目录下的文件名列表（由调用方提供，避免这里再发请求）
  /// [autoApply] 是否自动选中第一条外挂字幕（默认 true，对应 Kazumi 行为）
  ///
  /// 返回探测到的字幕列表（含内嵌轨）。
  Future<List<SubtitleOption>> attachFor(
    Player player, {
    required String videoPath,
    required List<String> siblingFiles,
    bool autoApply = true,
  }) async {
    final options = <SubtitleOption>[];

    // 1) 先收集内嵌字幕轨（需要播放器已加载媒体）
    final embedded = embeddedTracks(player);
    options.addAll(embedded);

    // 2) 再找同目录的外挂字幕
    final externals = matchExternalSubtitles(
      videoPath: videoPath,
      siblingFiles: siblingFiles,
    );
    options.addAll(externals);

    Log.i('subtitle',
        'attach video=$videoPath 内嵌=${embedded.length} 外挂=${externals.length}');

    // 3) 自动应用第一条外挂（Kazumi 行为：优先外挂，因为它通常是用户自己配的）
    if (autoApply && externals.isNotEmpty) {
      await apply(player, externals.first);
    }

    return options;
  }

  /// 从当前播放器读取内嵌字幕轨
  List<SubtitleOption> embeddedTracks(Player player) {
    final out = <SubtitleOption>[];
    try {
      final tracks = player.state.tracks.subtitle;
      for (final t in tracks) {
        // id 为 'no'/'auto' 的是特殊轨道，不是真实字幕
        if (t.id == 'no' || t.id == 'auto') continue;
        final title = (t.title ?? '').trim();
        final lang = (t.language ?? '').trim();
        final label = title.isNotEmpty
            ? title
            : (lang.isNotEmpty ? lang : '内嵌字幕 ${t.id}');
        out.add(SubtitleOption(
          label: label,
          kind: SubtitleKind.embedded,
          trackId: t.id,
          language: lang,
        ));
      }
    } catch (e) {
      Log.i('subtitle', '读取内嵌轨失败: $e');
    }
    return out;
  }

  /// 清洗 quarkPath：从各种脏格式里提取真正的 OpenList 路径。
  ///
  /// 历史原因，片库里存的路径可能是：
  ///   ① `/夸克/动漫/某番/01.mp4`                     ← 正确
  ///   ② `/https:/pan.quark.cn/list#/list/all/xxx/video/动漫/某番/01.mp4`
  ///      ← 旧版本导入时把夸克网页 URL 当路径存了
  ///   ③ `https://pan.quark.cn/list#/list/all/...`
  ///
  /// ②③ 这种必须清洗，否则拼出来的字幕路径全是垃圾，
  /// 同目录匹配永远 0 条（日志里 `外挂=0` 就是这个原因）。
  static String cleanQuarkPath(String raw) {
    var p = raw.trim();
    if (p.isEmpty) return '';

    // 已经是干净的 OpenList 路径（不含 http、不含 #）→ 原样返回。
    //
    // 这一步很关键：之前无条件走「取 /video/ 之后」的逻辑，
    // 把 /动漫 这种正常路径清成了空串或错误路径，
    // 导致点进子目录就列不出来、被踢回挂载点。
    if (!p.contains('http') && !p.contains('#')) {
      p = p.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/');
      if (!p.startsWith('/')) p = '/$p';
      return p;
    }

    // 情况 ②：/https:/... 或 /http:/...（前面多一个斜杠）
    final protoIdx = p.indexOf('http');
    if (protoIdx >= 0) {
      // 从 http 开始截断，把前面的垃圾去掉
      var url = p.substring(protoIdx);
      // 修复 /https:/ 里的单斜杠（Dart 的 replaceFirst 第二个参数只收字符串）
      if (url.startsWith('https:/') && !url.startsWith('https://')) {
        url = 'https://${url.substring('https:/'.length)}';
      } else if (url.startsWith('http:/') && !url.startsWith('http://')) {
        url = 'http://${url.substring('http:/'.length)}';
      }
      // 夸克网页 URL 里真正的目录信息在 #/list/all/<id>-<name>/... 之后
      // 但那个 <id> 是夸克的内部 id，不是 OpenList 路径，没法直接用。
      // 这里只取 URL 里 /video/ 之后的部分（有些导入会带这个分隔）
      final videoIdx = url.indexOf('/video/');
      if (videoIdx >= 0) {
        p = url.substring(videoIdx + '/video'.length);
      } else {
        // 提取不到就返回空，让调用方跳过
        return '';
      }
    }

    // 统一分隔符、去掉重复斜杠
    p = p.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/');
    if (!p.startsWith('/')) p = '/$p';
    return p;
  }

  static String? _episodeToken(String stem) {
    final se = RegExp(r's(\d{1,2})e(\d{1,3})', caseSensitive: false)
        .firstMatch(stem);
    if (se != null) {
      return 's${int.parse(se.group(1)!)}e${int.parse(se.group(2)!)}';
    }
    final ep = RegExp(r'(?:e|ep|第)\s*(\d{1,3})\s*(?:集|话)?',
            caseSensitive: false)
        .firstMatch(stem);
    if (ep != null) return 'e${int.parse(ep.group(1)!)}';
    final numOnly = RegExp(r'(?:^|[\s.\-_\[第])(\d{2,3})(?:$|[\s.\-_\]集])')
        .firstMatch(stem);
    if (numOnly != null) return 'e${int.parse(numOnly.group(1)!)}';
    return null;
  }

  /// 把视频路径和同目录文件列表做匹配，找出可能的字幕文件。
  ///
  /// 匹配规则（从强到弱）：
  ///   1. 完全同名不同扩展名：`01.mp4` → `01.ass` (100)
  ///   2. 带语言后缀：`01.zh-CN.ass`、`01.chs.srt` (80)
  ///   3. 集号匹配：`S01E03` / `E03` / `第3集` / `03` (70)
  ///   4. 包含视频文件名主干 (50)
  ///   5. 同目录任意字幕文件 (10)
  static List<SubtitleOption> matchExternalSubtitles({
    required String videoPath,
    required List<String> siblingFiles,
    Map<String, String> remotePathByName = const {},
  }) {
    // 先清洗路径，否则脏路径会让匹配全部失效
    final cleanedVideo = cleanQuarkPath(videoPath);
    final videoName = (cleanedVideo.isNotEmpty
            ? cleanedVideo
            : videoPath)
        .split('/')
        .last;
    if (videoName.isEmpty) return const [];

    final dot = videoName.lastIndexOf('.');
    final stem = dot > 0 ? videoName.substring(0, dot) : videoName;
    final lowerStem = stem.toLowerCase();
    final epTok = _episodeToken(stem);

    // 目录前缀（用于拼完整路径）
    final base = cleanedVideo.isNotEmpty ? cleanedVideo : videoPath;
    final dirPrefix = base.endsWith(videoName)
        ? base.substring(0, base.length - videoName.length)
        : '';

    final subs = siblingFiles.where((f) {
      final lower = f.toLowerCase();
      return _exts.any(lower.endsWith);
    }).toList();
    if (subs.isEmpty) return const [];

    // 打分：完全同名 100，带语言后缀 80，集号匹配 70，包含 stem 50，其他 10
    final scored = <({String file, int score})>[];
    for (final f in subs) {
      final lower = f.toLowerCase();
      final fDot = lower.lastIndexOf('.');
      final fStem = fDot > 0 ? lower.substring(0, fDot) : lower;
      final fEpTok = _episodeToken(fDot > 0 ? f.substring(0, fDot) : f);
      int score;
      if (fStem == lowerStem) {
        score = 100;
      } else if (fStem.startsWith('$lowerStem.') ||
          fStem.startsWith('$lowerStem-') ||
          fStem.startsWith('${lowerStem}_')) {
        // 01.zh-CN / 01.chs
        score = 80;
      } else if (epTok != null && fEpTok == epTok) {
        score = 70;
      } else if (fStem.contains(lowerStem)) {
        score = 50;
      } else {
        score = 10;
      }
      scored.add((file: f, score: score));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    return [
      for (final s in scored)
        SubtitleOption(
          label: _labelFor(s.file),
          kind: SubtitleKind.external,
          path: remotePathByName.containsKey(s.file)
              ? ''
              : '$dirPrefix${s.file}',
          remotePath: remotePathByName[s.file] ?? '',
          score: s.score,
        ),
    ];
  }

  /// 把文件名转成好读的标签：`01.zh-CN.ass` → `简体中文`
  static String _labelFor(String fileName) {
    final lower = fileName.toLowerCase();
    // 常见语言标记
    const langMap = {
      'zh-cn': '简体中文',
      'zh_cn': '简体中文',
      'chs': '简体中文',
      'sc': '简体中文',
      'zh': '中文',
      'zh-tw': '繁体中文',
      'zh_tw': '繁体中文',
      'cht': '繁体中文',
      'tc': '繁体中文',
      'en': 'English',
      'eng': 'English',
      'ja': '日本語',
      'jp': '日本語',
      'jpn': '日本語',
    };
    for (final entry in langMap.entries) {
      // 用 . - _ 分隔符匹配，避免误伤（如 "chinese" 里含 "en"）
      if (lower.contains('.${entry.key}.') ||
          lower.contains('-${entry.key}.') ||
          lower.contains('_${entry.key}.') ||
          lower.endsWith('.${entry.key}')) {
        return entry.value;
      }
    }
    // 没有语言标记就显示原文件名（去掉扩展名）
    final dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }

  /// 应用某条字幕。传 null 或 id='no' 表示关闭字幕。
  Future<bool> apply(Player player, SubtitleOption? option) async {
    try {
      if (option == null) {
        await player.setSubtitleTrack(SubtitleTrack.no());
        Log.i('subtitle', '已关闭字幕');
        return true;
      }

      if (option.isEmbedded) {
        // 内嵌轨：用 track id 选中
        final tracks = player.state.tracks.subtitle;
        for (final t in tracks) {
          if (t.id == option.trackId) {
            await player.setSubtitleTrack(t);
            Log.i('subtitle', '已切换内嵌轨 id=${option.trackId}');
            return true;
          }
        }
        Log.i('subtitle', '内嵌轨不存在 id=${option.trackId}');
        return false;
      }

      // 外挂字幕：SubtitleTrack.uri() 让 mpv 自己下载/读取并解析
      final path = option.path.trim();
      if (path.isEmpty) return false;
      // 本地文件要用 file:// URI，mpv 才认
      final uri = path.startsWith('http')
          ? path
          : (path.startsWith('file://') ? path : 'file://$path');
      await player.setSubtitleTrack(SubtitleTrack.uri(
        uri,
        title: option.label,
        language: option.language.isEmpty ? null : option.language,
      ));
      Log.i('subtitle', '已加载外挂字幕 $uri');
      return true;
    } catch (e) {
      Log.i('subtitle', 'apply 失败: $e');
      return false;
    }
  }

  /// 读取字幕文本内容（用于预览/调试，不影响播放）
  Future<String?> readText(String path) async {
    try {
      if (path.startsWith('http')) return null;
      final f = File(path);
      if (!await f.exists()) return null;
      return await f.readAsString(encoding: utf8);
    } catch (e) {
      Log.i('subtitle', '读取失败 $path: $e');
      return null;
    }
  }

  // ------------------------------------------------------------
  //  在线搜字幕与本地缓存
  // ------------------------------------------------------------

  static final Dio _net = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 13; V2527A) AppleWebKit/537.36 Chrome/122.0.0.0 Mobile Safari/537.36',
      },
    ),
  );

  /// 本地缓存目录：`<AppSupport>/subtitles_cache`
  Future<Directory> cacheDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/subtitles_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> cacheFileFor(OnlineSubtitleCandidate item) async {
    final dir = await cacheDir();
    final safeId = item.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final ext = item.ext.toLowerCase().replaceAll('.', '');
    final finalExt =
        ['ass', 'ssa', 'srt', 'vtt', 'sub'].contains(ext) ? ext : 'srt';
    return File('${dir.path}/sub_$safeId.$finalExt');
  }

  Future<bool> isCached(OnlineSubtitleCandidate item) async {
    final f = await cacheFileFor(item);
    return await f.exists() && await f.length() > 0;
  }

  Future<int> cachedCount() async {
    try {
      final dir = await cacheDir();
      if (!await dir.exists()) return 0;
      var count = 0;
      await for (final entity in dir.list()) {
        if (entity is File) count++;
      }
      return count;
    } catch (_) {
      return 0;
    }
  }

  Future<int> clearCache() async {
    var removed = 0;
    try {
      final dir = await cacheDir();
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list()) {
        if (entity is File) {
          await entity.delete();
          removed++;
        }
      }
    } catch (e) {
      Log.i('subtitle', '清空字幕缓存失败: $e');
    }
    return removed;
  }

  /// 解析查询词与文件路径里的标题/集数信息，避免丢掉集数或向 OpenSubtitles 传纯中文。
  static ({
    String cleanQuery,
    String baseTitle,
    int? season,
    int? episode,
    String latinQuery,
  }) parseSearchContext(String query, {String fileHint = ''}) {
    final cleanQuery = query
        .replaceAll(RegExp(r'[·•・]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final hintName = cleanQuarkPath(fileHint).split('/').last;

    int? season;
    int? episode;
    void extractEp(String text) {
      if (text.isEmpty) return;
      final se = RegExp(r'[Ss](\d{1,2})[Ee](\d{1,3})').firstMatch(text);
      if (se != null) {
        season ??= int.tryParse(se.group(1)!);
        episode ??= int.tryParse(se.group(2)!);
        return;
      }
      final ch = RegExp(r'第\s*(\d{1,3})\s*[集话期]').firstMatch(text);
      if (ch != null) {
        episode ??= int.tryParse(ch.group(1)!);
      } else {
        final ep = RegExp(r'(?:^|\s)[Ee][Pp]?\.?\s*(\d{1,3})(?:\s|$)')
            .firstMatch(text);
        if (ep != null) episode ??= int.tryParse(ep.group(1)!);
      }
      final sCh = RegExp(r'第\s*([0-9一二三四五六七八九十]+)\s*季').firstMatch(text);
      if (sCh != null && season == null) {
        final raw = sCh.group(1)!;
        season = int.tryParse(raw) ??
            const {
              '一': 1,
              '二': 2,
              '三': 3,
              '四': 4,
              '五': 5,
              '六': 6,
              '七': 7,
              '八': 8,
              '九': 9,
              '十': 10,
            }[raw];
      }
    }

    extractEp(cleanQuery);
    extractEp(hintName);
    extractEp(fileHint);
    if (episode != null) season ??= 1;

    var baseTitle = cleanQuery
        .replaceAll(RegExp(r'[Ss]\d{1,2}[Ee]\d{1,3}'), ' ')
        .replaceAll(RegExp(r'第\s*\d+\s*[集话期]'), ' ')
        .replaceAll(RegExp(r'(?:^|\s)[Ee][Pp]?\.?\s*\d{1,3}(?:\s|$)'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (baseTitle.isEmpty) baseTitle = cleanQuery;

    // OpenSubtitles 的 REST 接口会忽略 CJK，仅在存在实质英文单词时查询，否则会返回无关电影。
    final latinWords = RegExp(r'[A-Za-z]{2,}')
        .allMatches(baseTitle)
        .map((m) => m.group(0)!)
        .where((w) => !RegExp(r'^[Ss]\d+[Ee]\d+$').hasMatch(w))
        .toList();
    var latinQuery = '';
    if (latinWords.isNotEmpty) {
      latinQuery = latinWords.join(' ');
      if (season != null && episode != null) {
        latinQuery =
            '$latinQuery S${season!.toString().padLeft(2, '0')}E${episode!.toString().padLeft(2, '0')}';
      }
    }

    return (
      cleanQuery: cleanQuery,
      baseTitle: baseTitle,
      season: season,
      episode: episode,
      latinQuery: latinQuery,
    );
  }

  /// 计算候选字幕与搜索词、集数的相关性，剔除 OpenSubtitles/接口返回的无关垃圾结果。
  static int relevanceScore(
    OnlineSubtitleCandidate item, {
    required String baseTitle,
    int? season,
    int? episode,
  }) {
    final hay = '${item.title} ${item.fileName}'.toLowerCase();
    var score = 0;

    final cjkChars = RegExp(r'[\u4e00-\u9fff]')
        .allMatches(baseTitle)
        .map((m) => m.group(0)!)
        .toList();
    final latinWords = RegExp(r'[a-z0-9]{2,}')
        .allMatches(baseTitle.toLowerCase())
        .map((m) => m.group(0)!)
        .toList();

    var titleMatched = false;
    if (cjkChars.isNotEmpty) {
      final cleanBase = cjkChars.join();
      if (hay.contains(cleanBase)) {
        score += 120;
        titleMatched = true;
      } else {
        var charHits = 0;
        for (final ch in cjkChars.toSet()) {
          if (hay.contains(ch)) charHits++;
        }
        final ratio = charHits / cjkChars.toSet().length;
        if (ratio >= 0.6) {
          score += (ratio * 70).round();
          titleMatched = true;
        }
      }
    }
    if (latinWords.isNotEmpty) {
      var wordHits = 0;
      for (final w in latinWords) {
        if (hay.contains(w)) wordHits++;
      }
      if (wordHits == latinWords.length) {
        score += 100;
        titleMatched = true;
      } else if (wordHits > 0) {
        score += wordHits * 30;
        titleMatched = true;
      }
    }

    // 标题完全没命中，且是 OpenSubtitles（纯英文源）→ 直接判定无关
    if (!titleMatched && item.source == 'OpenSub') return -1000;
    // 迅雷对纯数字/外文番剧有时用英文文件返回，若标题完全不沾边则降权或保留到后排
    if (!titleMatched) score -= 40;

    if (episode != null) {
      final sePat =
          's${(season ?? 1).toString().padLeft(2, '0')}e${episode.toString().padLeft(2, '0')}';
      final seShort = 's${season ?? 1}e$episode';
      final ePat = 'e${episode.toString().padLeft(2, '0')}';
      final chPat = '第$episode集';
      if (hay.contains(sePat) ||
          hay.contains(seShort) ||
          hay.contains(chPat)) {
        score += 100;
      } else if (RegExp(r'(?:^|[^a-z0-9])' + ePat + r'(?:[^0-9]|$)')
          .hasMatch(hay)) {
        score += 65;
      } else {
        // 如果文件名显式写了别的一集（如 S01E05），而我们在找第1集，明显减分
        final other = RegExp(r'[Ss](\d{1,2})[Ee](\d{1,3})').firstMatch(hay);
        if (other != null) {
          final os = int.tryParse(other.group(1)!);
          final oe = int.tryParse(other.group(2)!);
          if (oe != episode || (season != null && os != season)) {
            score -= 90;
          }
        }
      }
    }
    return score;
  }

  /// 将下载或缓存的非 UTF-8 字幕（GBK/GB18030/UTF-16）统一转码为带 BOM 的 UTF-8，
  /// 彻底解决 Android libmpv 报 `Charset auto-detection failed. Using charset 'UTF-8-BROKEN'` 的乱码问题。
  static List<int> normalizeSubtitleBytesToUtf8(List<int> raw) {
    if (raw.isEmpty) return raw;

    // 拒绝误抓到的 HTML 错误页
    final headLen = raw.length < 128 ? raw.length : 128;
    final asciiHead =
        String.fromCharCodes(raw.sublist(0, headLen)).trimLeft().toLowerCase();
    if (asciiHead.startsWith('<!doctype html') ||
        asciiHead.startsWith('<html')) {
      throw StateError('字幕链接返回网页而非字幕文件，请换选其他条目');
    }

    String text;
    if (raw.length >= 3 &&
        raw[0] == 0xEF &&
        raw[1] == 0xBB &&
        raw[2] == 0xBF) {
      try {
        text = utf8.decode(raw.sublist(3));
      } catch (_) {
        text = gbk.decode(raw, allowMalformed: true);
      }
    } else if (raw.length >= 2 && raw[0] == 0xFF && raw[1] == 0xFE) {
      text = utf16.decode(raw);
    } else if (raw.length >= 2 && raw[0] == 0xFE && raw[1] == 0xFF) {
      text = utf16.decode(raw);
    } else {
      try {
        text = utf8.decode(raw, allowMalformed: false);
      } on FormatException {
        text = gbk.decode(raw, allowMalformed: true);
        Log.i('subtitle', '检测到非 UTF-8 字幕编码，已自动转为 UTF-8');
      }
    }

    // Strip leading BOM if present, then prepend UTF-8 BOM so libmpv prints "Data has a BOM, assuming utf-8".
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    final encoded = utf8.encode(text);
    return <int>[0xEF, 0xBB, 0xBF, ...encoded];
  }

  /// 并发搜索多个公开免登录字幕源（迅雷字幕 + OpenSubtitles 英文匹配）
  Future<List<OnlineSubtitleCandidate>> searchOnline(
    String query, {
    String fileHint = '',
  }) async {
    final ctx = parseSearchContext(query, fileHint: fileHint);
    final q = ctx.cleanQuery;
    if (q.isEmpty) return const [];

    final xlQueries = <String>[q];
    if (ctx.episode != null) {
      final seToken =
          'S${(ctx.season ?? 1).toString().padLeft(2, '0')}E${ctx.episode!.toString().padLeft(2, '0')}';
      final seQuery = '${ctx.baseTitle} $seToken'.trim();
      if (seQuery.isNotEmpty && !xlQueries.contains(seQuery)) {
        xlQueries.add(seQuery);
      }
    }

    final futures = <Future<List<OnlineSubtitleCandidate>>>[
      for (final xq in xlQueries) _searchXunlei(xq),
      if (ctx.latinQuery.isNotEmpty) ...[
        _searchOpenSubtitles(ctx.latinQuery, 'chi'),
        _searchOpenSubtitles(ctx.latinQuery, 'eng'),
      ],
    ];
    final batches = await Future.wait(futures);
    final merged = <OnlineSubtitleCandidate>[];
    final seenUrls = <String>{};
    for (final list in batches) {
      for (final item in list) {
        if (item.downloadUrl.isEmpty) continue;
        if (!seenUrls.add(item.downloadUrl)) continue;
        merged.add(item);
      }
    }

    // 若带集数搜不到（部分长篇动漫迅雷只按剧名建索引），自动兜底一次仅剧名
    if (merged.length < 3 &&
        ctx.baseTitle.isNotEmpty &&
        ctx.baseTitle != q) {
      final fallback = await _searchXunlei(ctx.baseTitle);
      for (final item in fallback) {
        if (item.downloadUrl.isEmpty || !seenUrls.add(item.downloadUrl)) {
          continue;
        }
        merged.add(item);
      }
    }

    final scored = <({OnlineSubtitleCandidate item, int score})>[];
    for (final item in merged) {
      final sc = relevanceScore(
        item,
        baseTitle: ctx.baseTitle,
        season: ctx.season,
        episode: ctx.episode,
      );
      if (sc <= -500) continue;
      scored.add((item: item, score: sc));
    }

    scored.sort((a, b) {
      final relA = a.score >= 80 ? 2 : (a.score > 0 ? 1 : 0);
      final relB = b.score >= 80 ? 2 : (b.score > 0 ? 1 : 0);
      if (relA != relB) return relB.compareTo(relA);
      final ac = a.item.isChinese ? 1 : 0;
      final bc = b.item.isChinese ? 1 : 0;
      if (ac != bc) return bc.compareTo(ac);
      final aa = (a.item.ext == 'ass' || a.item.ext == 'ssa') ? 1 : 0;
      final ba = (b.item.ext == 'ass' || b.item.ext == 'ssa') ? 1 : 0;
      if (aa != ba) return ba.compareTo(aa);
      if (a.score != b.score) return b.score.compareTo(a.score);
      return b.item.downloadsCount.compareTo(a.item.downloadsCount);
    });

    final out = scored.map((e) => e.item).take(60).toList();
    Log.i('subtitle',
        '在线搜字幕 q="$q" base="${ctx.baseTitle}" ep=${ctx.season ?? "-"}:${ctx.episode ?? "-"} latin="${ctx.latinQuery}" → ${out.length} 条');
    return out;
  }

  Future<List<OnlineSubtitleCandidate>> _searchXunlei(String query) async {
    try {
      final resp = await _net.get<dynamic>(
        'https://api-shoulei-ssl.xunlei.com/oracle/subtitle',
        queryParameters: {'name': query},
      );
      final data = resp.data is Map ? resp.data['data'] : null;
      if (data is! List) return const [];
      final out = <OnlineSubtitleCandidate>[];
      for (final raw in data) {
        if (raw is! Map) continue;
        final url = (raw['url'] ?? '').toString().trim();
        var ext = (raw['ext'] ?? '').toString().trim().toLowerCase();
        if (ext.isEmpty && url.contains('.')) {
          ext = url.split('.').last.toLowerCase();
        }
        if (url.isEmpty || !['ass', 'ssa', 'srt', 'vtt', 'sub'].contains(ext)) {
          continue;
        }
        final langs = raw['languages'] is List
            ? (raw['languages'] as List).map((e) => e.toString()).join('/')
            : '';
        final simple = (raw['simple_name'] ?? '').toString().trim();
        final fileName = (raw['name'] ?? '').toString().trim();
        final cid = (raw['cid'] ?? raw['gcid'] ?? url.hashCode).toString();
        out.add(OnlineSubtitleCandidate(
          id: 'xl_$cid',
          title: simple.isNotEmpty
              ? simple
              : (fileName.isNotEmpty ? fileName : query),
          fileName: fileName.isNotEmpty ? fileName : '$query.$ext',
          ext: ext,
          language: langs.isNotEmpty ? langs : '中文',
          source: '迅雷字幕',
          downloadUrl: url,
          durationMs: (num.tryParse('${raw['duration'] ?? 0}') ?? 0).round(),
        ));
      }
      return out;
    } catch (e) {
      Log.i('subtitle', '迅雷字幕搜索失败: $e');
      return const [];
    }
  }

  Future<List<OnlineSubtitleCandidate>> _searchOpenSubtitles(
      String query, String langId) async {
    try {
      final encoded = Uri.encodeComponent(query);
      final resp = await _net.get<dynamic>(
        'https://rest.opensubtitles.org/search/query-$encoded/sublanguageid-$langId',
        options: Options(headers: const {'User-Agent': 'TemporaryUserAgent'}),
      );
      final data = resp.data;
      if (data is! List) return const [];
      final out = <OnlineSubtitleCandidate>[];
      for (final raw in data) {
        if (raw is! Map) continue;
        final url = (raw['SubDownloadLink'] ?? '').toString().trim();
        final ext = (raw['SubFormat'] ?? 'srt').toString().trim().toLowerCase();
        if (url.isEmpty || !['ass', 'ssa', 'srt', 'vtt', 'sub'].contains(ext)) {
          continue;
        }
        final id = (raw['IDSubtitleFile'] ?? url.hashCode).toString();
        final fileName = (raw['SubFileName'] ?? '').toString().trim();
        final movieName = (raw['MovieName'] ?? '').toString().trim();
        final rawLang = (raw['LanguageName'] ?? langId).toString();
        final lang = rawLang.contains('simplified')
            ? '简体中文'
            : (rawLang.contains('traditional')
                ? '繁体中文'
                : (rawLang == 'English' ? 'English' : rawLang));
        out.add(OnlineSubtitleCandidate(
          id: 'os_$id',
          title: movieName.isNotEmpty
              ? movieName
              : (fileName.isNotEmpty ? fileName : query),
          fileName: fileName.isNotEmpty ? fileName : '$query.$ext',
          ext: ext,
          language: lang,
          source: 'OpenSub',
          downloadUrl: url,
          gzipped: url.endsWith('.gz'),
          downloadsCount:
              (num.tryParse('${raw['SubDownloadsCnt'] ?? 0}') ?? 0).round(),
        ));
      }
      return out;
    } catch (e) {
      Log.i('subtitle', 'OpenSubtitles 搜索失败($langId): $e');
      return const [];
    }
  }

  /// 下载并缓存字幕到本地私有目录，返回可直接 apply() 的 SubtitleOption
  Future<SubtitleOption> downloadAndCache(OnlineSubtitleCandidate item) async {
    final target = await cacheFileFor(item);
    if (await target.exists() && await target.length() > 0) {
      // 修复旧版本直接落盘的 GBK / UTF-16 缓存文件，避免 libmpv 报 UTF-8-BROKEN
      try {
        final existing = await target.readAsBytes();
        final hasBom = existing.length >= 3 &&
            existing[0] == 0xEF &&
            existing[1] == 0xBB &&
            existing[2] == 0xBF;
        if (!hasBom) {
          final normalized = normalizeSubtitleBytesToUtf8(existing);
          await target.writeAsBytes(normalized, flush: true);
        }
      } catch (e) {
        Log.i('subtitle', '旧缓存校验异常，重新下载: $e');
        await target.delete();
      }
    }
    if (!await target.exists() || await target.length() == 0) {
      final resp = await _net.get<List<int>>(
        item.downloadUrl,
        options: Options(
          responseType: ResponseType.bytes,
          headers: item.source == 'OpenSub'
              ? const {'User-Agent': 'TemporaryUserAgent'}
              : null,
        ),
      );
      var bytes = resp.data ?? const <int>[];
      if (bytes.isEmpty) {
        throw StateError('字幕文件内容为空');
      }
      // GZip 魔数 0x1F 0x8B 或 .gz 下载链 → 原生解压
      final looksGzip =
          item.gzipped || (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b);
      if (looksGzip) {
        bytes = gzip.decode(bytes);
      } else if (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4b) {
        throw StateError('该条为 ZIP 压缩包，请换选其他 .ass / .srt 条目');
      }
      bytes = normalizeSubtitleBytesToUtf8(bytes);
      await target.writeAsBytes(bytes, flush: true);
    }
    return SubtitleOption(
      label: item.language.isNotEmpty
          ? '${item.language} · ${item.ext.toUpperCase()}'
          : item.title,
      kind: SubtitleKind.downloaded,
      path: target.path,
      language: item.language,
    );
  }
}
