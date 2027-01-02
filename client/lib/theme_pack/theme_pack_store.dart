import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:synchronized/synchronized.dart';

import 'theme_pack_manifest.dart';

const _mib = 1024 * 1024, _maxZip = 64 * _mib;
const _github = 'https://raw.githubusercontent.com/Xinzhikab/xingchen-app';

class ThemeStoreItem {
  ThemeStoreItem.fromJson(Map<String, dynamic> json, Uri index)
    : id = themePackId(json['id']),
      name = themePackText(json, 'name'),
      author = themePackText(json, 'author'),
      version = themePackText(json, 'version'),
      description = json['description'] as String? ?? '',
      mode = ThemePackMode.parse(json['mode']),
      url = _resolve(index, themePackText(json, 'url')),
      preview = json['preview'] == null
          ? null
          : _resolve(index, themePackText(json, 'preview')),
      sha256 = themePackText(json, 'sha256').toLowerCase(),
      size = json['size'] as int {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256) ||
        size < 1 ||
        size > _maxZip) {
      throw const FormatException('无效的主题摘要或大小');
    }
  }
  static Uri _resolve(Uri index, String path) {
    final uri = index.resolve(path);
    if (uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !(uri.scheme == 'https' ||
            (index.scheme == 'http' && uri.scheme == 'http'))) {
      throw const FormatException('无效的商店链接');
    }
    return uri;
  }

  final String id, name, author, version, description, sha256;
  final int size;
  final ThemePackMode mode;
  final Uri url;
  final Uri? preview;
}

class InstalledThemePack {
  InstalledThemePack(
    this.manifest,
    Directory dir,
    Iterable<String> paths,
    this.fingerprint,
  ) : files = Map.unmodifiable({
        for (final path in paths) path: File(p.join(dir.path, path)),
      });
  final ThemePackManifest manifest;
  final Map<String, File> files;
  final String fingerprint;
  String get id => manifest.id;
  File? get preview => files[manifest.preview];
}

class ThemeDownload {
  final _abort = Completer<void>();
  bool get cancelled => _abort.isCompleted;
  void cancel() {
    if (!cancelled) _abort.complete();
  }

  void _check() {
    if (cancelled) throw http.RequestAbortedException();
  }
}

class ThemePackStore {
  ThemePackStore({
    this._root,
    this._preferences,
    this._client,
    Uri? indexUrl,
    Uri? fallbackUrl,
  }) : indexUrl =
           indexUrl ??
           Uri.parse('$_github/feature/source-picker/themes/index.json'),
       fallbackUrl =
           fallbackUrl ??
           (indexUrl == null
               ? Uri.parse('$_github/main/themes/index.json')
               : null);
  final Uri indexUrl;
  final Uri? fallbackUrl;
  final http.Client? _client;
  Directory? _root;
  SharedPreferences? _preferences;
  static const activeKey = 'theme_packs.active',
      indexKey = 'theme_packs.installed';
  static final _lock = Lock();
  Future<SharedPreferences> get _prefs async =>
      _preferences ??= await SharedPreferences.getInstance();
  Future<Directory> get _directory async {
    final dir = _root ??= Directory(
      p.join((await getApplicationSupportDirectory()).path, 'theme_packs'),
    );
    if (await FileSystemEntity.isLink(dir.path)) {
      throw const FormatException('主题目录异常');
    }
    return dir.create(recursive: true);
  }

  Future<Map<String, String>> _index() async {
    final value = (await _prefs).getString(indexKey);
    if (value == null) return {};
    try {
      final raw = jsonDecode(value) as Map<String, dynamic>;
      return {
        for (final e in raw.entries) themePackId(e.key): e.value as String,
      };
    } catch (_) {
      debugPrint('主题索引损坏，已跳过');
      return {};
    }
  }

  Future<void> _saveIndex(Map<String, String> index) async {
    if (!await (await _prefs).setString(indexKey, jsonEncode(index))) {
      throw const FileSystemException('无法保存主题列表');
    }
  }

  Future<String?> get activeId async => (await _prefs).getString(activeKey);
  Future<void> setActive(String? id) async {
    final prefs = await _prefs;
    final ok = id == null
        ? await prefs.remove(activeKey)
        : await prefs.setString(activeKey, themePackId(id));
    if (!ok) throw const FileSystemException('无法保存主题选择');
  }

  Future<List<InstalledThemePack>> installed() => _lock.synchronized(() async {
    final index = await _index();
    if (index.isEmpty) return <InstalledThemePack>[];
    final root = await _directory;
    final result = <InstalledThemePack>[];
    for (final e in index.entries) {
      try {
        final dir = Directory(p.join(root.path, e.key));
        final backup = Directory(p.join(root.path, '.old-${e.key}'));

        Future<InstalledThemePack> verified(Directory source) async {
          final pack = await compute(_inspect, source.path);
          if (pack.id != e.key || pack.fingerprint != e.value) {
            throw const FormatException('主题文件损坏');
          }
          return pack;
        }

        try {
          result.add(await verified(dir));
          await _cleanup(backup);
        } catch (_) {
          // Process exit between the two renames and the index commit.
          if (!await backup.exists()) rethrow;
          final old = await verified(backup);
          if (await dir.exists()) await dir.delete(recursive: true);
          await backup.rename(dir.path);
          result.add(
            InstalledThemePack(
              old.manifest,
              dir,
              old.files.keys,
              old.fingerprint,
            ),
          );
        }
      } catch (_) {
        debugPrint('主题 ${e.key} 缺失或损坏，已跳过');
      }
    }
    return result;
  });
  Future<InstalledThemePack> importFromZipFile(File file) async {
    if (await file.length() > _maxZip) {
      throw const FormatException('压缩包超过 64 MiB');
    }
    return importFromZipBytes(await file.readAsBytes());
  }

  Future<InstalledThemePack> importFromZipBytes(List<int> bytes) =>
      _install(bytes);
  Future<InstalledThemePack> _install(
    List<int> bytes, {
    ThemeStoreItem? expected,
    ThemeDownload? download,
  }) => _lock.synchronized(() async {
    download?._check();
    if (bytes.isEmpty || bytes.length > _maxZip) {
      throw const FormatException('无效的压缩包大小');
    }
    final root = await _directory;
    final stage = await root.createTemp('.install-');
    try {
      final pack = await compute(_extract, (
        stage.path,
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      ));
      final id = pack.id;
      if (expected != null &&
          (id != expected.id || pack.manifest.version != expected.version)) {
        throw const FormatException('主题与商店条目不一致');
      }
      final index = await _index();
      final target = Directory(p.join(root.path, id));
      final backup = Directory(p.join(root.path, '.old-$id'));
      if (await FileSystemEntity.isLink(target.path) ||
          await FileSystemEntity.isLink(backup.path)) {
        throw const FormatException('主题目录异常');
      }
      if (await backup.exists()) await backup.delete(recursive: true);
      final hadOld = await target.exists();
      download?._check();
      if (hadOld) await target.rename(backup.path);
      var moved = false;
      try {
        await stage.rename(target.path);
        moved = true;
        await _saveIndex({...index, id: pack.fingerprint});
      } catch (_) {
        if (moved) await target.delete(recursive: true);
        if (hadOld) await backup.rename(target.path);
        rethrow;
      }
      if (hadOld) await _cleanup(backup);
      return InstalledThemePack(
        pack.manifest,
        target,
        pack.files.keys,
        pack.fingerprint,
      );
    } finally {
      await _cleanup(stage);
    }
  });
  Future<void> deletePack(String id) => _lock.synchronized(() async {
    final dir = Directory(p.join((await _directory).path, themePackId(id)));
    final index = await _index();
    if (await activeId == id) await setActive(null);
    if (await dir.exists()) await dir.delete(recursive: true);
    await _saveIndex(index..remove(id));
  });
  Future<List<ThemeStoreItem>> fetchIndex() async {
    for (final url in [indexUrl, ?fallbackUrl]) {
      try {
        // GitHub's raw CDN may keep the catalogue for several minutes. Keep
        // the URL used for resolving relative package links clean while the
        // actual request carries a short-lived cache buster.
        final requestUrl = url.replace(
          queryParameters: {
            ...url.queryParameters,
            '_ts': DateTime.now().millisecondsSinceEpoch.toString(),
          },
        );
        final bytes = await _read(requestUrl, _mib, noCache: true);
        final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        if (json['schemaVersion'] != 1) throw const FormatException('不支持的商店版本');
        final items = [
          for (final row in json['themes'] as List)
            ThemeStoreItem.fromJson(row as Map<String, dynamic>, url),
        ];
        if (items.map((e) => e.id).toSet().length != items.length) {
          throw const FormatException('商店主题 ID 重复');
        }
        return items;
      } catch (_) {
        if (fallbackUrl == null || url == fallbackUrl) rethrow;
      }
    }
    throw const FormatException('商店加载失败');
  }

  Future<InstalledThemePack> downloadAndInstall(
    ThemeStoreItem item, {
    ValueChanged<double>? onProgress,
    ThemeDownload? download,
  }) async {
    final bytes = await _read(
      item.url,
      item.size,
      onProgress: onProgress,
      download: download,
    );
    if (bytes.length != item.size ||
        await compute(_digest, bytes) != item.sha256) {
      throw const FormatException('主题包大小或 SHA-256 校验失败');
    }
    return _install(bytes, expected: item, download: download);
  }

  Future<Uint8List> _read(
    Uri uri,
    int limit, {
    ValueChanged<double>? onProgress,
    ThemeDownload? download,
    bool noCache = false,
  }) async {
    const timeout = Duration(seconds: 25);
    final token = download ?? ThemeDownload();
    token._check();
    final client = _client ?? http.Client();
    try {
      final request = http.AbortableRequest(
        'GET',
        uri,
        abortTrigger: token._abort.future,
      );
      if (noCache) {
        request.headers
          ..['Cache-Control'] = 'no-cache'
          ..['Pragma'] = 'no-cache';
      }
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200 || (response.contentLength ?? 0) > limit) {
        await response.stream.listen(null).cancel();
        throw const HttpException('商店请求失败或文件过大');
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(timeout)) {
        token._check();
        if (data.length + chunk.length > limit) {
          throw const FormatException('文件超过大小限制');
        }
        data.add(chunk);
        onProgress?.call(data.length / limit);
        token._check();
      }
      return data.takeBytes();
    } on TimeoutException {
      token.cancel();
      rethrow;
    } finally {
      if (_client == null) client.close();
    }
  }
}

Future<void> _cleanup(Directory dir) async {
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } on FileSystemException {
    debugPrint('主题临时目录清理失败');
  }
}

String _digest(Uint8List bytes) => sha256.convert(bytes).toString();
void _checkLimits(String name, int size, int total, int count) {
  if (count > 200 ||
      size < 0 ||
      size > (name.toLowerCase().endsWith('.json') ? _mib : 12 * _mib) ||
      total > 60 * _mib) {
    throw const FormatException('主题文件数量或大小超限');
  }
}

// Walk central records before decoding. This preserves duplicate names and
// link attributes. The pinned ZIP decoder bounds actual output by the declared
// size and checks the CRC and size with verify enabled.
InstalledThemePack _extract((String, Uint8List) args) {
  final (path, bytes) = args;
  final entries = <String, ZipFile>{};
  final names = <String>{};
  var total = 0;
  for (final h in ZipDirectory().headers(
    InputMemoryStream(bytes),
    verify: true,
  )) {
    final dir = h.filename.endsWith('/');
    final name = checkThemePath(
      dir ? h.filename.substring(0, h.filename.length - 1) : h.filename,
      directory: dir,
      json: true,
      allowAnimated: true,
    );
    final type = (h.externalFileAttributes >> 16) & 0xf000;
    if (!names.add(name.toLowerCase()) ||
        names.length > 400 ||
        (type != 0 && type != (dir ? 0x4000 : 0x8000))) {
      throw const FormatException('主题包含重复路径、链接或特殊文件');
    }
    if (dir) {
      if (h.uncompressedSize != 0) throw const FormatException('无效目录');
      continue;
    }
    final zip = h.file!;
    if (zip.uncompressedSize != h.uncompressedSize ||
        zip.flags & 1 != 0 ||
        zip.unsupportedMethod != null ||
        !{
          CompressionType.none,
          CompressionType.deflate,
        }.contains(zip.compressionMethod)) {
      throw const FormatException('不支持的压缩方式');
    }
    total += zip.uncompressedSize;
    _checkLimits(name, zip.uncompressedSize, total, entries.length + 1);
    entries[name] = zip
      ..verify = true
      ..throwOnError = true;
  }
  if (!entries.containsKey('theme.json')) {
    throw const FormatException('主题包根目录缺少 theme.json');
  }
  for (final e in entries.entries) {
    final output = OutputMemoryStream(size: e.value.uncompressedSize + 1);
    e.value.decompress(output);
    final file = File(p.join(path, e.key));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(output.getBytes());
  }
  return _inspect(path);
}

InstalledThemePack _inspect(String path) {
  final dir = Directory(path);
  if (FileSystemEntity.isLinkSync(path)) throw const FormatException('主题目录异常');
  final manifestFile = File(p.join(path, 'theme.json'));
  if (FileSystemEntity.isLinkSync(manifestFile.path) ||
      manifestFile.lengthSync() > _mib) {
    throw const FormatException('无效的 theme.json');
  }
  final json = jsonDecode(manifestFile.readAsStringSync());
  if (json is! Map<String, dynamic>) {
    throw const FormatException('无效的 theme.json');
  }
  final manifest = ThemePackManifest.fromJson(json);
  final hashes = <String, String>{};
  var total = 0;
  final files = dir.listSync(recursive: true, followLinks: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    if (file is Directory) continue;
    if (file is! File) throw const FormatException('主题包含特殊文件');
    final name = checkThemePath(
      p.relative(file.path, from: path).replaceAll(Platform.pathSeparator, '/'),
      json: true,
      allowAnimated: true,
    );
    final size = file.lengthSync();
    total += size;
    _checkLimits(name, size, total, hashes.length + 1);
    final bytes = file.readAsBytesSync();
    // Both staging and cold-start recovery pass here before any image decode.
    final ext = p.extension(name).toLowerCase();
    if (ext != '.svg' && ext != '.json') {
      _checkBitmap(
        ext,
        bytes,
        allowAnimated: manifest.animationOnlyPaths.contains(name),
      );
    }
    hashes[name] = _digest(bytes);
  }
  return InstalledThemePack(
    manifest,
    dir,
    hashes.keys,
    _digest(utf8.encode(jsonEncode(hashes))),
  );
}

void _checkBitmap(String ext, Uint8List bytes, {bool allowAnimated = false}) {
  final data = ByteData.sublistView(bytes);
  final end = bytes.length;
  const invalid = FormatException('主题位图格式无效');
  const animated = FormatException('主题只支持静态位图');
  void dimensions(int width, int height) {
    if (width < 1 ||
        height < 1 ||
        width > 4096 ||
        height > 4096 ||
        width * height > 16777216) {
      throw const FormatException('主题位图尺寸超限');
    }
  }

  if (ext == '.gif') {
    if (!allowAnimated) throw animated;
    if (end < 13 ||
        !const [
          'GIF87a',
          'GIF89a',
        ].contains(ascii.decode(bytes.sublist(0, 6), allowInvalid: true))) {
      throw invalid;
    }
    final canvasW = data.getUint16(6, Endian.little);
    final canvasH = data.getUint16(8, Endian.little);
    dimensions(canvasW, canvasH);
    var pos = 13, frames = 0;
    void skip(int length) {
      if (length > end - pos) throw invalid;
      pos += length;
    }

    int readByte() {
      if (pos >= end) throw invalid;
      return bytes[pos++];
    }

    void colorTable(int packed) {
      if (packed & 0x80 != 0) skip(3 * (1 << ((packed & 7) + 1)));
    }

    void subBlocks() {
      for (var length = readByte(); length != 0; length = readByte()) {
        skip(length);
      }
    }

    colorTable(bytes[10]);
    while (pos < end) {
      switch (readByte()) {
        case 0x21: // Extension (including unknown labels).
          readByte();
          subBlocks();
        case 0x2c: // Image Descriptor.
          final start = pos;
          skip(9);
          final left = data.getUint16(start, Endian.little);
          final top = data.getUint16(start + 2, Endian.little);
          final frameW = data.getUint16(start + 4, Endian.little);
          final frameH = data.getUint16(start + 6, Endian.little);
          if (frameW < 1 ||
              frameH < 1 ||
              left + frameW > canvasW ||
              top + frameH > canvasH) {
            throw invalid;
          }
          colorTable(bytes[start + 8]);
          final codeSize = readByte();
          if (codeSize < 2 || codeSize > 12) throw invalid;
          subBlocks();
          if (++frames > 300) throw invalid;
        case 0x3b: // Trailer; tolerate only zero padding.
          if (frames == 0) throw invalid;
          while (pos < end) {
            if (readByte() != 0) throw invalid;
          }
          return;
        default:
          throw invalid;
      }
    }
    throw invalid;
  }
  if (ext == '.png') {
    if (end < 33 ||
        data.getUint32(0) != 0x89504e47 ||
        data.getUint32(4) != 0x0d0a1a0a ||
        data.getUint32(8) != 13 ||
        data.getUint32(12) != 0x49484452) {
      throw invalid; // IHDR
    }
    dimensions(data.getUint32(16), data.getUint32(20));
    var image = false;
    for (var pos = 33; pos + 12 <= end;) {
      final length = data.getUint32(pos);
      final tag = data.getUint32(pos + 4);
      pos += length + 12;
      if (pos > end || tag == 0x49484452) throw invalid;
      if (tag == 0x6163544c) {
        // acTL
        if (!allowAnimated) throw animated;
        if (length != 8 ||
            data.getUint32(pos - length - 4) < 1 ||
            data.getUint32(pos - length - 4) > 300) {
          throw invalid;
        }
      }
      if (tag == 0x49444154) image = true; // IDAT
      if (tag == 0x49454e44 && length == 0 && image && pos == end) {
        return; // IEND
      }
    }
    throw invalid;
  }
  if (ext == '.jpg' || ext == '.jpeg') {
    if (end < 4 || data.getUint16(0) != 0xffd8) throw invalid;
    var pos = 2;
    while (pos < end && bytes[pos] == 0xff) {
      while (pos < end && bytes[pos] == 0xff) {
        pos++;
      }
      if (pos + 3 > end) throw invalid;
      final marker = bytes[pos++];
      if (marker == 0xda || marker == 0xd9) throw invalid;
      final length = data.getUint16(pos);
      if (length < 2 || pos + length > end) throw invalid;
      // SOF markers exclude DHT, JPG and DAC.
      if (marker >= 0xc0 &&
          marker <= 0xcf &&
          !const {0xc4, 0xc8, 0xcc}.contains(marker)) {
        if (length < 8) throw invalid;
        dimensions(data.getUint16(pos + 5), data.getUint16(pos + 3));
        return;
      }
      pos += length;
    }
    throw invalid;
  }
  if (ext != '.webp' ||
      end < 20 ||
      data.getUint32(0) != 0x52494646 ||
      data.getUint32(4, Endian.little) + 8 != end ||
      data.getUint32(8) != 0x57454250) {
    throw invalid;
  }
  int le24(int pos) =>
      data.getUint16(pos, Endian.little) | (bytes[pos + 2] << 16);
  var pos = 12;
  (int, int)? canvas, image;
  var animation = false, animationHeader = false, frames = 0;
  while (pos + 8 <= end) {
    final tag = data.getUint32(pos);
    final length = data.getUint32(pos + 4, Endian.little);
    final start = pos + 8;
    pos = start + length + (length & 1);
    if (pos > end) throw invalid;
    switch (tag) {
      case 0x414e494d: // ANIM
        if (!allowAnimated) throw animated;
        if (length != 6) throw invalid;
        animationHeader = true;
      case 0x414e4d46: // ANMF
        if (!allowAnimated) throw animated;
        if (length < 16 || ++frames > 300) throw invalid;
        dimensions(le24(start + 6) + 1, le24(start + 9) + 1);
      case 0x56503858: // VP8X
        if (length != 10 || start != 20) throw invalid;
        animation = bytes[start] & 2 != 0;
        if (animation && !allowAnimated) throw animated;
        canvas = (le24(start + 4) + 1, le24(start + 7) + 1);
        dimensions(canvas.$1, canvas.$2);
      case 0x56503820: // VP8
        if (image != null || length < 10 || le24(start + 3) != 0x2a019d) {
          throw invalid;
        }
        image = (
          data.getUint16(start + 6, Endian.little) & 0x3fff,
          data.getUint16(start + 8, Endian.little) & 0x3fff,
        );
      case 0x5650384c: // VP8L
        if (image != null || length < 5 || bytes[start] != 0x2f) throw invalid;
        final bits = data.getUint32(start + 1, Endian.little);
        image = ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
    }
  }
  if (animation) {
    if (pos != end ||
        canvas == null ||
        !animationHeader ||
        frames == 0 ||
        image != null) {
      throw invalid;
    }
    return;
  }
  if (frames != 0 || animationHeader) throw invalid;
  if (pos != end || image == null || (canvas != null && image != canvas)) {
    throw invalid;
  }
  dimensions(image.$1, image.$2);
}
