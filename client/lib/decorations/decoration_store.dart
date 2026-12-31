import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'decoration_models.dart';

/// 装扮静态商店清单：素材全部托管在 GitHub，零占用 NAS 带宽。
const kDecorationIndexUrl =
    'https://raw.githubusercontent.com/Xinzhikab/xingchen-app/feature/source-picker/decorations/index.json';

const _maxIndexBytes = 1024 * 1024;
const _maxAssetBytes = 512 * 1024;
const _maxDimension = 2048;
const _maxPixels = _maxDimension * _maxDimension;
const _imageExtensions = {'png', 'webp', 'jpg', 'jpeg'};
final _segmentPattern = RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$');

/// 只读 PNG 头部与块表，返回宽高；拒绝动图（APNG）、超大尺寸与损坏文件。
///
/// 解码前校验尺寸，避免恶意或损坏素材撑爆内存。
({int width, int height}) inspectDecorationPng(Uint8List bytes) {
  const magic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (bytes.length < 33 || bytes.length > _maxAssetBytes) {
    throw const FormatException('素材大小无效');
  }
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic[i]) throw const FormatException('素材不是 PNG 图片');
  }
  final data = ByteData.sublistView(bytes);
  var pos = 8;
  int? width, height;
  while (pos + 12 <= bytes.length) {
    final length = data.getUint32(pos);
    final type = String.fromCharCodes(bytes, pos + 4, pos + 8);
    if (length > bytes.length || pos + 12 + length > bytes.length) {
      throw const FormatException('PNG 块长度错误');
    }
    if (type == 'IHDR') {
      if (length != 13) throw const FormatException('PNG 头错误');
      width = data.getUint32(pos + 8);
      height = data.getUint32(pos + 12);
    } else if (type == 'acTL') {
      throw const FormatException('不支持动态 PNG');
    } else if (type == 'IDAT' || type == 'IEND') {
      break;
    }
    pos += 12 + length;
  }
  if (width == null ||
      height == null ||
      width < 1 ||
      height < 1 ||
      width > _maxDimension ||
      height > _maxDimension ||
      width * height > _maxPixels) {
    throw const FormatException('素材尺寸无效或过大');
  }
  return (width: width, height: height);
}

String _sha256Hex(List<int> bytes) => crypto.sha256.convert(bytes).toString();

/// 装扮商店清单与素材的网络、缓存和本地导入。
class DecorationStore {
  DecorationStore({
    this._root,
    this._client,
    Uri? indexUrl,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 20),
  }) : indexUrl = indexUrl ?? Uri.parse(kDecorationIndexUrl),
       _now = now ?? DateTime.now;

  final Uri indexUrl;
  final Duration timeout;
  final http.Client? _client;
  final DateTime Function() _now;
  Directory? _root;

  Future<Directory> get _directory async {
    final dir = _root ??= Directory(
      p.join(
        (await getApplicationSupportDirectory()).path,
        'decorations_cache',
      ),
    );
    if (await FileSystemEntity.isLink(dir.path)) {
      throw const FileSystemException('装扮缓存目录异常');
    }
    return dir.create(recursive: true);
  }

  Future<Directory> _sub(String name) async {
    final dir = Directory(p.join((await _directory).path, name));
    if (await FileSystemEntity.isLink(dir.path)) {
      throw const FileSystemException('装扮缓存目录异常');
    }
    return dir.create(recursive: true);
  }

  // ------------------------------------------------------------------ 清单
  /// 解析清单中的相对路径。
  ///
  /// 查询参数与片段会被剔除（防止 CDN 防缓存参数污染素材地址），
  /// 相对路径禁止 `..`、反斜杠、绝对路径和百分号编码绕过。
  static String resolveUrl(Uri index, String path) {
    final clean = path.split(RegExp(r'[?#]')).first.trim();
    if (clean.isEmpty || clean.startsWith(kLocalDecorationScheme)) {
      throw const FormatException('装扮素材路径不安全');
    }
    final extension = clean.contains('.')
        ? clean.substring(clean.lastIndexOf('.') + 1).toLowerCase()
        : '';
    if (!_imageExtensions.contains(extension)) {
      throw const FormatException('不支持的素材类型');
    }
    final base = Uri(
      scheme: index.scheme,
      host: index.host,
      port: index.hasPort ? index.port : null,
      path: index.path,
    );
    final absolute = Uri.tryParse(clean);
    if (absolute == null) throw const FormatException('装扮素材路径无效');
    final Uri resolved;
    if (absolute.hasScheme) {
      resolved = absolute;
    } else {
      final String decoded;
      try {
        decoded = Uri.decodeComponent(clean);
      } on ArgumentError {
        throw const FormatException('装扮素材路径无效');
      }
      for (final candidate in {clean, decoded}) {
        if (candidate.startsWith('/') ||
            candidate.contains('\\') ||
            candidate.length > 200 ||
            candidate
                .split('/')
                .any(
                  (s) =>
                      s == '..' ||
                      !_segmentPattern.hasMatch(s) ||
                      s.endsWith('.'),
                )) {
          throw const FormatException('装扮素材路径不安全');
        }
      }
      resolved = base.resolve(clean);
    }
    final secure =
        resolved.scheme == 'https' ||
        (index.scheme == 'http' && resolved.scheme == 'http');
    if (!secure ||
        resolved.host.isEmpty ||
        resolved.userInfo.isNotEmpty ||
        resolved.pathSegments.contains('..')) {
      throw const FormatException('无效的装扮素材链接');
    }
    return Uri(
      scheme: resolved.scheme,
      host: resolved.host,
      port: resolved.hasPort ? resolved.port : null,
      path: resolved.path,
    ).toString();
  }

  /// 解析清单文本。单个条目损坏时跳过，避免一条坏数据让整个商店不可用。
  static List<DecorationItem> parseIndex(String text, Uri index) {
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic> || json['schemaVersion'] != 1) {
      throw const FormatException('不支持的装扮商店版本');
    }
    final rows = json['items'];
    if (rows is! List) throw const FormatException('装扮清单缺少 items');
    final seen = <String>{};
    final items = <DecorationItem>[];
    for (final row in rows) {
      try {
        final item = DecorationItem.fromJson(
          row as Map<String, dynamic>,
          resolveUrl: (path) => resolveUrl(index, path),
        );
        if (seen.add(item.id)) items.add(item);
      } catch (error) {
        debugPrint('跳过无效装扮条目：$error');
      }
    }
    return items;
  }

  /// 拉取最新清单并写入本地缓存。请求带 no-cache 与时间戳，绕开 CDN 约 5 分钟缓存。
  Future<List<DecorationItem>> fetchIndex() async {
    final requestUrl = indexUrl.replace(
      queryParameters: {
        ...indexUrl.queryParameters,
        '_ts': _now().millisecondsSinceEpoch.toString(),
      },
    );
    final bytes = await _read(requestUrl, _maxIndexBytes, noCache: true);
    final text = utf8.decode(bytes);
    // 相对路径永远相对于不含 _ts 的原始清单地址。
    final items = parseIndex(text, indexUrl);
    final file = File(p.join((await _directory).path, 'index.json'));
    await _atomicWrite(file, bytes);
    return items;
  }

  Future<List<DecorationItem>?> readCachedIndex() async {
    try {
      final file = File(p.join((await _directory).path, 'index.json'));
      if (!await file.exists() || await file.length() > _maxIndexBytes) {
        return null;
      }
      return parseIndex(await file.readAsString(), indexUrl);
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------------ 素材
  String _fileName(DecorationItem item) {
    final key = (item.sha256 ?? _sha256Hex(utf8.encode(item.assetUrl ?? '')))
        .substring(0, 16);
    return '${item.id.replaceAll(':', '_')}-$key.png';
  }

  /// 已缓存且校验通过的素材文件；损坏或不匹配时删除并返回 null。
  Future<File?> cachedAsset(DecorationItem item) async {
    final url = item.assetUrl;
    if (url == null) return null;
    if (url.startsWith(kLocalDecorationScheme)) return localFile(url);
    try {
      final file = File(p.join((await _sub('assets')).path, _fileName(item)));
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      inspectDecorationPng(bytes);
      final sha = item.sha256;
      if (sha != null && _sha256Hex(bytes) != sha) {
        throw const FormatException();
      }
      return file;
    } catch (_) {
      await _delete(File(p.join((await _sub('assets')).path, _fileName(item))));
      return null;
    }
  }

  /// 下载并严格校验（大小、SHA-256、PNG 头与尺寸）后原子写入缓存。
  Future<File> downloadAsset(DecorationItem item) async {
    final url = item.assetUrl;
    if (url == null) throw const FormatException('该装扮没有素材');
    if (url.startsWith(kLocalDecorationScheme)) {
      final file = await localFile(url);
      if (file == null) throw const FileSystemException('本地素材不存在');
      return file;
    }
    final limit = item.size == null || item.size! > _maxAssetBytes
        ? _maxAssetBytes
        : item.size!;
    final bytes = await _read(Uri.parse(url), limit);
    if (item.size != null && bytes.length != item.size) {
      throw const FormatException('素材大小校验失败');
    }
    if (item.sha256 != null && _sha256Hex(bytes) != item.sha256) {
      throw const FormatException('素材 SHA-256 校验失败');
    }
    inspectDecorationPng(bytes);
    final file = File(p.join((await _sub('assets')).path, _fileName(item)));
    await _atomicWrite(file, bytes);
    return file;
  }

  // ------------------------------------------------------------------ 本地自定义（预留）
  static final _localName = RegExp(
    r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,100}\.png$',
  );

  /// `local:<文件名>` 映射到缓存目录下的 `local/<文件名>`，不接受任何路径分隔符。
  Future<File?> localFile(String url) async {
    if (!url.startsWith(kLocalDecorationScheme)) return null;
    final name = url.substring(kLocalDecorationScheme.length);
    if (!_localName.hasMatch(name) || name.contains('..')) return null;
    final file = File(p.join((await _sub('local')).path, name));
    if (await FileSystemEntity.isLink(file.path) || !await file.exists()) {
      return null;
    }
    return file;
  }

  /// 把用户本地 PNG 导入缓存并返回 `local:` 地址，可作为 [DecorationItem.assetUrl]。
  Future<String> importLocalAsset(File source, {required String name}) async {
    final safe = name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (safe.isEmpty) throw const FormatException('素材名称无效');
    if (await FileSystemEntity.isLink(source.path) ||
        await source.length() > _maxAssetBytes) {
      throw const FormatException('素材无效或超过 512 KiB');
    }
    final bytes = await source.readAsBytes();
    inspectDecorationPng(bytes);
    final fileName =
        '${safe.length > 48 ? safe.substring(0, 48) : safe}-${_sha256Hex(bytes).substring(0, 8)}.png';
    await _atomicWrite(
      File(p.join((await _sub('local')).path, fileName)),
      bytes,
    );
    return '$kLocalDecorationScheme$fileName';
  }

  Future<void> deleteLocalAsset(String url) async {
    final file = await localFile(url);
    if (file != null) await _delete(file);
  }

  // ------------------------------------------------------------------ 内部
  Future<Uint8List> _read(Uri uri, int limit, {bool noCache = false}) async {
    final client = _client ?? http.Client();
    try {
      final request = http.Request('GET', uri)
        ..headers.addAll({
          'Accept': '*/*',
          if (noCache) 'Cache-Control': 'no-cache',
          if (noCache) 'Pragma': 'no-cache',
        });
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      final declared = response.contentLength;
      if (declared != null && declared > limit) {
        throw const FormatException('文件超过大小限制');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(timeout)) {
        builder.add(chunk);
        if (builder.length > limit) throw const FormatException('文件超过大小限制');
      }
      return builder.takeBytes();
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<void> _atomicWrite(File file, List<int> bytes) async {
    final tmp = File('${file.path}.tmp-${_now().microsecondsSinceEpoch}');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
    } finally {
      await _delete(tmp);
    }
  }

  Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 忽略清理失败。
    }
  }
}
