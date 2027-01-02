import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle, AssetManifest, ByteData;
import 'package:xingchen/kazumi/services/logging/logger.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

class ShaderAssetService {
  ShaderAssetService({
    @visibleForTesting Future<Directory> Function()? getSupportDirectory,
    @visibleForTesting Future<List<String>> Function()? listShaderAssets,
    @visibleForTesting Future<ByteData> Function(String)? loadShaderAsset,
  }) : _getSupportDirectory =
           getSupportDirectory ?? getApplicationSupportDirectory,
       _listShaderAssets = listShaderAssets ?? _defaultListShaderAssets,
       _loadShaderAsset = loadShaderAsset ?? rootBundle.load;

  final Future<Directory> Function() _getSupportDirectory;
  final Future<List<String>> Function() _listShaderAssets;
  final Future<ByteData> Function(String) _loadShaderAsset;

  Directory? _shadersDirectory;
  Future<bool>? _readyFuture;
  bool _ready = false;

  static Future<List<String>> _defaultListShaderAssets() async {
    final assetManifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    return assetManifest
        .listAssets()
        .where(
          (String asset) =>
              asset.startsWith('assets/shaders/') && asset.endsWith('.glsl'),
        )
        .toList(growable: false);
  }

  /// The directory is populated lazily because copying every Anime4K shader
  /// during room startup makes the first screen slower. Call
  /// [ensureShadersReady] before mounting a shader in mpv.
  Directory get shadersDirectory => _shadersDirectory ?? Directory('');

  bool get isReady => _ready && _shadersDirectory != null;

  Future<bool> ensureShadersReady({String? requiredShader}) async {
    if (_ready && _shadersDirectory != null) {
      if (requiredShader == null) return true;
      final existing = File(path.join(_shadersDirectory!.path, requiredShader));
      if (await existing.exists()) return true;
      _ready = false;
    }

    final copiedAll = await (_readyFuture ??= _copyShaders());
    final dir = _shadersDirectory;
    if (dir == null) return false;
    if (requiredShader == null) return copiedAll;
    final file = File(path.join(dir.path, requiredShader));
    final exists = await file.exists();
    if (!exists) {
      KazumiLogger().w(
        'ShaderManager: required shader is unavailable ($requiredShader)',
      );
    }
    return exists;
  }

  Future<void> copyShadersToExternalDirectory() async {
    await ensureShadersReady();
  }

  Future<bool> _copyShaders() async {
    try {
      final shaderFiles = await _listShaderAssets();
      final directory = await _getSupportDirectory();
      final shadersDirectory = Directory(
        path.join(directory.path, 'anime_shaders'),
      );
      _shadersDirectory = shadersDirectory;

      if (!await shadersDirectory.exists()) {
        await shadersDirectory.create(recursive: true);
        KazumiLogger().i(
          'ShaderManager: Create GLSL Shader: ${shadersDirectory.path}',
        );
      }

      int copiedFilesCount = 0;
      bool allSucceeded = true;

      for (var filePath in shaderFiles) {
        final fileName = filePath.split('/').last;
        final targetFile = File(path.join(shadersDirectory.path, fileName));

        try {
          final data = await _loadShaderAsset(filePath);
          final bytes = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
          if (await targetFile.exists()) {
            final existingBytes = await targetFile.readAsBytes();
            if (listEquals(existingBytes, bytes)) {
              KazumiLogger().i(
                'ShaderManager: GLSL Shader up-to-date, skip: ${targetFile.path}',
              );
              continue;
            }
          }
          await targetFile.writeAsBytes(bytes, flush: true);
          copiedFilesCount++;
          KazumiLogger().i('ShaderManager: Copy: ${targetFile.path}');
        } catch (e) {
          allSucceeded = false;
          KazumiLogger().e('ShaderManager: Copy: ($filePath)', error: e);
        }
      }

      KazumiLogger().i(
        'ShaderManager: $copiedFilesCount GLSL files copied to ${shadersDirectory.path}',
      );
      _ready = allSucceeded && await shadersDirectory.exists();
      return _ready;
    } catch (error) {
      _ready = false;
      KazumiLogger().w(
        'ShaderManager: shader asset initialization failed',
        error: error,
      );
      return false;
    } finally {
      // Allow subsequent calls to retry after transient failures while
      // concurrent callers during an in-flight copy still share one Future.
      _readyFuture = null;
    }
  }
}
