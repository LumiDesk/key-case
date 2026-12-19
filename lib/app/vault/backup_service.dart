import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';

import '../crypto/random.dart';
import '../platform/native_bridge.dart';
import 'vault_container.dart';

class BackupRotationException implements Exception {
  const BackupRotationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 备份：手动导出/导入 + 写进用户选定目录的自动快照。
///
/// 快照只写用户明确选过的 SAF 目录（其下的 KeyCase 子目录），保留最近
/// [keepSnapshots] 份；没有选目录时不做任何自动写入。
class BackupService {
  BackupService({NativeBridge? bridge}) : _bridge = bridge ?? NativeBridge();

  static const int keepSnapshots = 10;
  static const String fileExtension = 'kcbak';
  static const int maxImportBytes = VaultContainer.maxContainerBytes;

  final NativeBridge _bridge;

  /// 让用户选备份目录；取消返回 null。
  Future<({String uri, String name})?> pickFolder() =>
      _bridge.pickBackupFolder();

  /// 写入一份加密快照并清理超出的旧份数；返回文件名。
  Future<String> writeSnapshot({
    required String dirUri,
    required Uint8List bytes,
  }) async {
    final now = DateTime.now().toUtc();
    final stamp = DateFormat('yyyyMMdd-HHmmss-SSS').format(now);
    final suffix = randomBytes(4)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final name = 'keycase-$stamp-$suffix.$fileExtension';
    final ok = await _bridge.writeBackupFile(
      dirUri: dirUri,
      name: name,
      bytes: bytes,
    );
    if (!ok) {
      throw const FileSystemException('无法写入备份目录');
    }
    final files = _backupNames(await _bridge.listBackupFiles(dirUri));
    final older = files.where((file) => file != name).toList(growable: false);
    final keepOlder = keepSnapshots - 1;
    if (older.length > keepOlder) {
      final removed = await _bridge.deleteBackupFiles(
        dirUri: dirUri,
        names: older.sublist(keepOlder),
      );
      if (!removed) {
        throw const BackupRotationException('无法清理超过保留数量的旧快照');
      }
    }
    return name;
  }

  Future<List<String>> listSnapshots(String dirUri) =>
      _bridge.listBackupFiles(dirUri);

  /// 只把 `keycase-*.kcbak` 当作快照，避免误删用户放进同目录的其他文件。
  List<String> _backupNames(List<String> names) {
    return names
        .where(
          (name) =>
              name.startsWith('keycase-') && name.endsWith('.$fileExtension'),
        )
        .toList(growable: false);
  }

  /// 让用户选一个位置导出当前库；取消返回 null。
  Future<String?> exportToUser(Uint8List bytes) async {
    final stamp = DateFormat('yyyyMMdd-HHmmss').format(DateTime.now());
    final name = 'keycase-$stamp.$fileExtension';
    final saved = await _bridge.saveBackupFile(name: name, bytes: bytes);
    return saved ? name : null;
  }

  /// 让用户挑一个备份文件并读入内存；取消返回 null。
  Future<Uint8List?> pickImportFile({required String label}) => pickDocument(
    label: label,
    extensions: const <String>[fileExtension, 'kcv', 'bin'],
  );

  /// 通用文档选择：读入内存（上限 64 MB），取消返回 null。
  ///
  /// 只用于几十 MB 以内的配置文件；更大的文件不要走这里。
  Future<Uint8List?> pickDocument({
    required String label,
    required List<String> extensions,
  }) async {
    final bytes = await _bridge.pickImportFile();
    if (bytes == null) return null;
    if (bytes.length > maxImportBytes) {
      throw const FormatException('备份文件过大（超过 64 MB）');
    }
    return bytes;
  }
}
