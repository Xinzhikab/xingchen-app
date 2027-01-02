import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kazumi/utils/async_serial_queue.dart';
import 'watch_history.dart';

class WatchAlbumPhoto {
  const WatchAlbumPhoto._({
    required this.path,
    required this.width,
    required this.height,
    required this.title,
    this.workTitle,
    this.sourceKind,
    required this.roomId,
    required this.positionMs,
    required this.createdAtMs,
    required this.caption,
  });

  factory WatchAlbumPhoto.capture({
    required String path,
    required int width,
    required int height,
    required Object? title,
    String? workTitle,
    String? sourceKind,
    required String roomId,
    required int positionMs,
    DateTime? createdAt,
  }) {
    if (!_validPath(path) || width <= 0 || height <= 0 || positionMs < 0) {
      throw ArgumentError('无效的观影截图');
    }
    final work = watchDisplayTitle(workTitle, fallback: '');
    return WatchAlbumPhoto._(
      path: path,
      width: width,
      height: height,
      title: watchDisplayTitle(title),
      workTitle: work.isEmpty ? null : work,
      sourceKind: const {'bili', 'live', 'drive', 'web'}.contains(sourceKind)
          ? sourceKind
          : null,
      roomId: watchDisplayTitle(roomId, fallback: ''),
      positionMs: positionMs,
      createdAtMs: (createdAt ?? DateTime.now()).millisecondsSinceEpoch,
      caption: '',
    );
  }

  static final _pathPattern = RegExp(
    r'^/(?:[^/]+/)*watch_album/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$',
  );

  static bool _validPath(String path) =>
      _pathPattern.hasMatch(path) &&
      !path.split('/').any((part) => part == '.' || part == '..');

  final String path, title, roomId, caption;
  final String? workTitle, sourceKind;
  final int width, height, positionMs, createdAtMs;

  String get id => path.substring(path.lastIndexOf('/') + 1, path.length - 4);
  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(createdAtMs);

  WatchAlbumPhoto _withCaption(String caption) => WatchAlbumPhoto._(
    path: path,
    width: width,
    height: height,
    title: title,
    workTitle: workTitle,
    sourceKind: sourceKind,
    roomId: roomId,
    positionMs: positionMs,
    createdAtMs: createdAtMs,
    caption: String.fromCharCodes(caption.trim().runes.take(300)),
  );

  Map<String, Object?> toJson() => {
    'path': path,
    'width': width,
    'height': height,
    'title': title,
    'workTitle': ?workTitle,
    'sourceKind': ?sourceKind,
    'roomId': roomId,
    'positionMs': positionMs,
    'createdAtMs': createdAtMs,
    'caption': caption,
  };

  static WatchAlbumPhoto? decode(Object? value, {String? directory}) {
    if (value is! Map ||
        value['path'] is! String ||
        value['width'] is! int ||
        value['height'] is! int ||
        value['positionMs'] is! int ||
        value['createdAtMs'] is! int ||
        value['roomId'] is! String) {
      return null;
    }
    try {
      final path = value['path'] as String;
      if (!_validPath(path)) return null;
      return WatchAlbumPhoto.capture(
        // An iOS update can move the sandbox to a different container UUID.
        path: directory == null ? path : '$directory/${path.split('/').last}',
        width: value['width'] as int,
        height: value['height'] as int,
        title: value['title'],
        workTitle: value['workTitle'] is String ? value['workTitle'] : null,
        sourceKind: value['sourceKind'] is String ? value['sourceKind'] : null,
        roomId: value['roomId'] as String,
        positionMs: value['positionMs'] as int,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          value['createdAtMs'] as int,
        ),
      )._withCaption(
        value['caption'] is String ? value['caption'] as String : '',
      );
    } on ArgumentError {
      return null;
    }
  }
}

enum WatchAlbumKind { film, bili, live }

// A film named “直播” must remain distinct from the live source.
typedef WatchAlbumGroup = ({WatchAlbumKind kind, String name});

final _biliTitle = RegExp(
  r'^(?:P\d+\s*·\s*|[【\[]?(?:b\s*站|哔哩哔哩|bilibili))|BV[a-zA-Z0-9]{10}',
  caseSensitive: false,
);
final _liveTitle = RegExp(r'直播|\blive\b', caseSensitive: false);
final _videoExtension = RegExp(
  r'\.(?:mkv|mp4|avi|ts|mov|m4v|webm)$',
  caseSensitive: false,
);
final _episodeSuffix = RegExp(
  r'[\s._·—–\-【\[（(]*(?:第\s*[零〇一二三四五六七八九十百两\d]+\s*[季集话話期]'
  r'|S\d{1,3}[ ._-]*EP?\s*\d+|\bS(?:eason)?\s*\d{1,3}|EP\s*\d+|\bE\s*\d+)'
  r'[】\]）)]?$',
  caseSensitive: false,
);

String albumWorkTitle(String title) {
  var work = title.trim().replaceFirst(_videoExtension, '');
  // Composite labels can contain both a season and an episode.
  while (true) {
    final base = work.replaceFirst(_episodeSuffix, '').trimRight();
    if (base.isEmpty || base == work) return work.isEmpty ? title : work;
    work = base;
  }
}

WatchAlbumGroup classifyPhoto(WatchAlbumPhoto photo) {
  final kind = photo.sourceKind;
  if (kind == 'bili' || (kind == null && _biliTitle.hasMatch(photo.title))) {
    return (kind: WatchAlbumKind.bili, name: 'B 站');
  }
  if (kind == 'live' || (kind == null && _liveTitle.hasMatch(photo.title))) {
    return (kind: WatchAlbumKind.live, name: '直播');
  }
  return (
    kind: WatchAlbumKind.film,
    name: photo.workTitle ?? albumWorkTitle(photo.title),
  );
}

/// A single export consent. Once revoked, signing in again cannot revive it.
class WatchAlbumExport {
  WatchAlbumExport(this._isCurrent, this._changes);

  static int _nextId = 0;
  final String id = (++_nextId).toString();
  final bool Function() _isCurrent;
  final Listenable? _changes;
  final _cancelled = Completer<void>();
  bool get active => !_cancelled.isCompleted && _isCurrent();

  void check() {
    if (!active) {
      cancel();
      throw StateError('观影相册会话已失效');
    }
  }

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  void observe() {
    if (!_isCurrent()) cancel();
  }

  Future<T> whileCurrent<T>(Future<T> Function() action) async {
    _changes?.addListener(observe);
    try {
      check();
      return await action();
    } finally {
      _changes?.removeListener(observe);
    }
  }
}

class WatchAlbumPlatform {
  static const channel = MethodChannel('xingchen/watch_album');

  static Future<Map<Object?, Object?>?> storeFrame(
    Uint8List jpeg,
    int positionMs,
  ) => channel.invokeMapMethod<Object?, Object?>('storeFrame', {
    'jpeg': jpeg,
    'positionMs': positionMs,
  });

  static Future<void> deleteFrame(String path) =>
      channel.invokeMethod<void>('deleteFrame', {'path': path});

  static Future<void> shareFrame(String path) =>
      channel.invokeMethod<void>('shareFrame', {'path': path});

  static Future<void> saveToGallery(
    String path,
    String displayName,
    WatchAlbumExport export,
  ) async {
    export.check();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // PhotoKit add-only cannot roll back a published photo. Wait for consent
      // first, then recheck the account before submitting the single change.
      final allowed = await channel.invokeMethod<bool>('authorizeExport');
      export.check();
      if (allowed != true) throw PlatformException(code: 'PHOTO_ACCESS_DENIED');
      await channel.invokeMethod<void>('saveToGallery', {
        'path': path,
        'displayName': displayName,
      });
      return;
    }
    final identity = {'exportId': export.id};
    var finished = false;
    Future<void>? cancellation;
    Future<void> cancel() =>
        cancellation ??= channel.invokeMethod<void>('cancelExport', identity);
    void onRevoked() {
      if (!finished) unawaited(cancel().catchError((Object _) {}));
    }

    unawaited(export._cancelled.future.then((_) => onRevoked()));
    try {
      await channel.invokeMethod<void>('saveToGallery', {
        ...identity,
        'path': path,
        'displayName': displayName,
      });
      export.check();
      await channel.invokeMethod<void>('publishExport', identity);
      export.check();
      await channel.invokeMethod<void>('finishExport', identity);
      export.check();
      // Only release rollback ownership after Dart receives the finish reply
      // and confirms that the initiating account session is still current.
      finished = true;
      await channel.invokeMethod<void>('releaseExport', identity);
    } catch (_) {
      await cancel();
      rethrow;
    } finally {
      finished = true;
    }
  }
}

class WatchAlbumStore extends ChangeNotifier {
  WatchAlbumStore({
    Future<SharedPreferences> Function()? preferences,
    Future<void> Function(String)? deleteFrame,
    Future<void> Function(String, String, WatchAlbumExport)? saveToGallery,
  }) : _loadPreferences = preferences ?? SharedPreferences.getInstance,
       _deleteFrame = deleteFrame ?? WatchAlbumPlatform.deleteFrame,
       _saveToGallery = saveToGallery ?? WatchAlbumPlatform.saveToGallery;

  static final instance = WatchAlbumStore();
  static const _prefix = 'watch.album.v1.';
  final Future<SharedPreferences> Function() _loadPreferences;
  String? _directory;

  Future<SharedPreferences> _preferences() async {
    if (Platform.isIOS) {
      _directory ??=
          '${(await getApplicationSupportDirectory()).path}/watch_album';
    }
    return _loadPreferences();
  }

  final Future<void> Function(String) _deleteFrame;
  final Future<void> Function(String, String, WatchAlbumExport) _saveToGallery;
  final _queue = AsyncSerialQueue();

  String _accountPrefix(String account) =>
      '$_prefix${base64Url.encode(utf8.encode(account))}.';

  WatchAlbumPhoto? _read(SharedPreferences prefs, String key) {
    final value = prefs.get(key);
    if (value is! String) return null;
    try {
      final photo = WatchAlbumPhoto.decode(
        jsonDecode(value),
        directory: _directory,
      );
      return photo != null && key.endsWith('.${photo.id}') ? photo : null;
    } on FormatException {
      return null;
    }
  }

  Future<List<WatchAlbumPhoto>> photos(String account) => _queue.run(() async {
    final prefs = await _preferences();
    final prefix = _accountPrefix(account);
    return [
      for (final key in prefs.getKeys())
        if (key.startsWith(prefix)) ?_read(prefs, key),
    ]..sort((a, b) {
      final order = b.createdAtMs.compareTo(a.createdAtMs);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
  });

  Future<int> count(String account) async => (await photos(account)).length;

  Future<bool> add(
    String account,
    WatchAlbumPhoto photo, {
    bool Function()? isCurrent,
  }) => _queue.run(() async {
    if (account.isEmpty) throw StateError('无有效账号');
    final prefs = await _preferences();
    if (isCurrent?.call() == false) return false;
    final key = '${_accountPrefix(account)}${photo.id}';
    if (prefs.getKeys().any(
      (k) => k.startsWith(_prefix) && k.endsWith('.${photo.id}') && k != key,
    )) {
      throw StateError('截图已属于其他账号');
    }
    await _write(prefs, key, photo);
    return true;
  });

  Future<void> _write(
    SharedPreferences prefs,
    String key,
    WatchAlbumPhoto photo,
  ) async {
    if (!await prefs.setString(key, jsonEncode(photo.toJson()))) {
      throw StateError('无法保存观影相册');
    }
    notifyListeners();
  }

  Future<WatchAlbumPhoto?> photo(String account, String id) => _queue.run(
    () async => _read(await _preferences(), '${_accountPrefix(account)}$id'),
  );

  Future<void> editCaption(String account, String id, String caption) =>
      _queue.run(() async {
        final prefs = await _preferences();
        final key = '${_accountPrefix(account)}$id';
        final photo = _read(prefs, key);
        if (photo != null) {
          await _write(prefs, key, photo._withCaption(caption));
        }
      });

  Future<void> delete(String account, String id) => _queue.run(() async {
    final prefs = await _preferences();
    final key = '${_accountPrefix(account)}$id';
    final photo = _read(prefs, key);
    if (photo == null) return;
    await _remove(prefs, key, photo);
    notifyListeners();
  });

  Future<void> clear(String account, {bool Function()? isCurrent}) =>
      _queue.run(() async {
        final prefs = await _preferences();
        final keys = prefs
            .getKeys()
            .where((key) => key.startsWith(_accountPrefix(account)))
            .toList();
        Object? failure;
        var changed = false;
        try {
          for (final key in keys) {
            if (isCurrent?.call() == false) break;
            try {
              await _remove(prefs, key, _read(prefs, key));
              changed = true;
            } catch (error) {
              failure ??= error;
            }
          }
          if (failure != null) throw failure;
        } finally {
          if (changed) notifyListeners();
        }
      });

  Future<void> _remove(
    SharedPreferences prefs,
    String key,
    WatchAlbumPhoto? photo,
  ) async {
    if (photo != null) await _deleteFrame(photo.path);
    try {
      if (!await prefs.remove(key)) throw StateError('无法删除观影照片');
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
  }

  Future<void> saveToGallery(
    String account,
    String id, {
    required WatchAlbumExport export,
  }) => export.whileCurrent(
    () => _queue.run(() async {
      export.check();
      final photo = _read(
        await _preferences(),
        '${_accountPrefix(account)}$id',
      );
      export.check();
      if (photo == null) throw StateError('照片已删除或不可访问');
      await _saveToGallery(
        photo.path,
        'Xingchen-${photo.createdAtMs}.jpg',
        export,
      );
      export.check();
    }),
  );
}
