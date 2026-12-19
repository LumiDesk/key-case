import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../logging/app_logger.dart';

/// 原生能力桥。整个应用只用一个 MethodChannel，按方法名分发。
///
/// 走原生的能力：
/// - `FLAG_SECURE`（防止截屏/录屏）；
/// - Android Keystore 包裹的 vault key（生物识别解锁）；
/// - SAF 备份目录的选择、写入、枚举与清理。
///
/// 其余能力由官方插件提供。非 Android 环境（单元测试）全部降级为无操作，
/// 调用方不需要判平台。
class NativeBridge {
  NativeBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'top.talyra42.keycase/native';

  final MethodChannel _channel;

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  Future<void> setSecureScreen(bool enabled) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setSecureScreen', enabled);
    } on PlatformException catch (error) {
      // 截屏保护失败不阻断使用，但必须留下线索。
      AppLogger.warn('setSecureScreen failed: ${error.message}');
    } on MissingPluginException {
      AppLogger.warn('setSecureScreen: native channel missing');
    }
  }

  Future<void> openAppSettings() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('openAppSettings');
    } on PlatformException catch (error) {
      AppLogger.warn('openAppSettings failed: ${error.code}');
    } on MissingPluginException {
      AppLogger.warn('openAppSettings: native channel missing');
    }
  }

  /// 用 Keystore 密钥加密 vault key 并落盘。失败返回 false。
  Future<bool> storeVaultKey({
    required Uint8List key,
    required String vaultId,
  }) async {
    if (!_supported) return false;
    try {
      final result = await _channel.invokeMethod<bool>('storeVaultKey', {
        'key': key,
        'vaultId': vaultId,
      });
      return result ?? false;
    } on PlatformException catch (error) {
      AppLogger.warn('storeVaultKey failed: ${error.message}');
      return false;
    } on MissingPluginException {
      AppLogger.warn('storeVaultKey: native channel missing');
      return false;
    }
  }

  /// 读回并解密 vault key；没有登记或解密失败返回 null。
  Future<Uint8List?> readVaultKey(String vaultId) async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('readVaultKey', {
        'vaultId': vaultId,
      });
    } on PlatformException catch (error) {
      AppLogger.warn('readVaultKey failed: ${error.message}');
      return null;
    } on MissingPluginException {
      AppLogger.warn('readVaultKey: native channel missing');
      return null;
    }
  }

  Future<void> clearVaultKey() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('clearVaultKey');
    } on PlatformException catch (error) {
      AppLogger.warn('clearVaultKey failed: ${error.message}');
    } on MissingPluginException {
      AppLogger.warn('clearVaultKey: native channel missing');
    }
  }

  /// 让用户选一个备份目录（SAF）；取消返回 null。
  Future<({String uri, String name})?> pickBackupFolder() async {
    if (!_supported) return null;
    try {
      final result = await _channel.invokeMapMethod<String, String>(
        'pickBackupFolder',
      );
      if (result == null) return null;
      final uri = result['uri'];
      final name = result['name'];
      if (uri == null || uri.isEmpty) return null;
      return (uri: uri, name: name ?? '');
    } on PlatformException catch (error) {
      AppLogger.warn('pickBackupFolder failed: ${error.code}');
      rethrow;
    } on MissingPluginException {
      AppLogger.warn('pickBackupFolder: native channel missing');
      rethrow;
    }
  }

  /// 选一份备份/Aegis 导出文件，由原生流式读取并执行大小上限。
  /// 不把所选文件复制到应用缓存。
  Future<Uint8List?> pickImportFile() async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('pickImportFile');
    } on PlatformException catch (error) {
      AppLogger.warn('pickImportFile failed: ${error.code}');
      rethrow;
    } on MissingPluginException {
      AppLogger.warn('pickImportFile: native channel missing');
      rethrow;
    }
  }

  /// 切换备份目录后释放旧目录的持久 SAF 授权。
  Future<void> releaseBackupFolder(String dirUri) async {
    if (!_supported || dirUri.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('releaseBackupFolder', {
        'dirUri': dirUri,
      });
    } on PlatformException catch (error) {
      AppLogger.warn('releaseBackupFolder failed: ${error.code}');
    } on MissingPluginException {
      AppLogger.warn('releaseBackupFolder: native channel missing');
    }
  }

  /// 把当前库导出到用户选择的位置（系统「新建文档」选择器）。
  ///
  /// 返回 true 表示写入成功，false 表示用户取消。写入失败抛
  /// [PlatformException]，由 Controller 转成备份失败提示。
  Future<bool> saveBackupFile({
    required String name,
    required Uint8List bytes,
  }) async {
    if (!_supported) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('saveBackupFile', {
        'name': name,
        'bytes': bytes,
      });
      return ok ?? false;
    } on PlatformException catch (error) {
      AppLogger.warn('saveBackupFile failed: ${error.message}');
      rethrow;
    } on MissingPluginException {
      AppLogger.warn('saveBackupFile: native channel missing');
      rethrow;
    }
  }

  /// 把加密快照写进所选的 SAF 目录（应用会在其中创建 KeyCase 子目录）。
  Future<bool> writeBackupFile({
    required String dirUri,
    required String name,
    required Uint8List bytes,
  }) async {
    if (!_supported) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('writeBackupFile', {
        'dirUri': dirUri,
        'name': name,
        'bytes': bytes,
      });
      return ok ?? false;
    } on PlatformException catch (error) {
      AppLogger.warn('writeBackupFile failed: ${error.message}');
      return false;
    } on MissingPluginException {
      AppLogger.warn('writeBackupFile: native channel missing');
      return false;
    }
  }

  /// 列出目录里的快照文件名（按名字降序，即时间从新到旧）。
  Future<List<String>> listBackupFiles(String dirUri) async {
    if (!_supported) return const <String>[];
    try {
      final files = await _channel.invokeListMethod<String>('listBackupFiles', {
        'dirUri': dirUri,
      });
      return files ?? const <String>[];
    } on PlatformException catch (error) {
      AppLogger.warn('listBackupFiles failed: ${error.code}');
      rethrow;
    } on MissingPluginException {
      AppLogger.warn('listBackupFiles: native channel missing');
      rethrow;
    }
  }

  Future<bool> deleteBackupFiles({
    required String dirUri,
    required List<String> names,
  }) async {
    if (!_supported || names.isEmpty) return true;
    try {
      final ok = await _channel.invokeMethod<bool>('deleteBackupFiles', {
        'dirUri': dirUri,
        'names': names,
      });
      return ok ?? false;
    } on PlatformException catch (error) {
      AppLogger.warn('deleteBackupFiles failed: ${error.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 用独立 Keystore 别名加密 WebDAV 连接 JSON；失败返回 false，不降级存明文。
  Future<bool> storeWebDavCredentials(String payload) async {
    if (!_supported) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'storeWebDavCredentials',
        <String, Object?>{'payload': payload},
      );
      return result ?? false;
    } on PlatformException catch (error) {
      AppLogger.warn('storeWebDavCredentials failed: ${error.code}');
      return false;
    } on MissingPluginException {
      AppLogger.warn('storeWebDavCredentials: native channel missing');
      return false;
    }
  }

  /// 读取并解密 WebDAV 连接 JSON；不存在、损坏或密钥失效返回 null。
  Future<String?> readWebDavCredentials() async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<String>('readWebDavCredentials');
    } on PlatformException catch (error) {
      AppLogger.warn('readWebDavCredentials failed: ${error.code}');
      return null;
    } on MissingPluginException {
      AppLogger.warn('readWebDavCredentials: native channel missing');
      return null;
    }
  }

  Future<bool> clearWebDavCredentials() async {
    if (!_supported) return true;
    try {
      final result = await _channel.invokeMethod<bool>(
        'clearWebDavCredentials',
      );
      return result ?? false;
    } on PlatformException catch (error) {
      AppLogger.warn('clearWebDavCredentials failed: ${error.code}');
      return false;
    } on MissingPluginException {
      AppLogger.warn('clearWebDavCredentials: native channel missing');
      return false;
    }
  }
}
