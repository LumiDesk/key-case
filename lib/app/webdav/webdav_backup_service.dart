import 'dart:typed_data';

import '../logging/app_logger.dart';
import '../vault/vault_container.dart';
import 'webdav_client.dart';
import 'webdav_models.dart';

/// WebDAV 备份的协议无关编排：连接测试、列备份、上传核验与轮转、下载校验。
class WebDavBackupService {
  WebDavBackupService({
    WebDavClient? client,
    DateTime Function()? now,
    String Function()? suffix,
  }) : _client = client ?? WebDavClient(),
       _now = now ?? DateTime.now,
       _suffix = suffix ?? generateWebDavFileSuffix;

  static const int keepAutomaticBackups = 10;
  static const String _probePrefix = '.keycase-write-test-';

  final WebDavClient _client;
  final DateTime Function() _now;
  final String Function() _suffix;

  WebDavClient get client => _client;

  Future<void> testConnection(
    WebDavConnection connection, {
    WebDavCancelToken? token,
  }) async {
    await _client.ensureFolder(connection, token);
    final folder = await _client.propfind(
      connection,
      connection.folderUri,
      depth: 0,
      token: token,
    );
    if (folder.isEmpty) {
      throw const WebDavException(WebDavErrorCode.invalidResponse);
    }
    final probeUri = WebDavEndpoint.childUri(
      connection.folderUri,
      '$_probePrefix${_suffix()}.tmp',
    );
    var wroteProbe = false;
    try {
      await _client.putBytes(
        connection,
        probeUri,
        Uint8List.fromList(<int>[0x6b, 0x63]),
        ifNoneMatch: true,
        token: token,
      );
      wroteProbe = true;
    } finally {
      if (wroteProbe && !(token?.isCancelled ?? false)) {
        try {
          await _client.deleteResource(connection, probeUri, token: token);
        } on WebDavException catch (error) {
          AppLogger.warn('webdav probe cleanup failed: ${error.code.name}');
        }
      }
    }
  }

  Future<List<WebDavRemoteBackup>> listBackups(
    WebDavConnection connection, {
    WebDavCancelToken? token,
  }) async {
    final resources = await _listResources(connection, token: token);
    final byName = <String, WebDavRemoteBackup>{};
    for (final resource in resources) {
      if (resource.isCollection) continue;
      final name = _nameFromHref(resource.href);
      if (name == null) continue;
      final backup = parseWebDavRemoteBackupName(
        name,
        sizeBytes: resource.sizeBytes ?? 0,
      );
      if (backup != null) byName[name] = backup;
    }
    return sortWebDavBackups(byName.values);
  }

  Future<WebDavUploadResult> upload(
    WebDavConnection connection,
    Uint8List bytes, {
    required WebDavUploadKind kind,
    required String scope,
    WebDavCancelToken? token,
  }) async {
    if (bytes.isEmpty || bytes.length > VaultContainer.maxContainerBytes) {
      throw const WebDavException(WebDavErrorCode.notABackup);
    }
    try {
      VaultContainer.inspect(bytes);
    } on VaultFormatException {
      throw const WebDavException(WebDavErrorCode.notABackup);
    }
    final now = _now().toUtc();
    final suffix = _suffix();
    final fileName = switch (kind) {
      WebDavUploadKind.automatic => buildAutomaticWebDavBackupName(
        scope,
        now,
        suffix,
      ),
      WebDavUploadKind.manual => buildManualWebDavBackupName(now, suffix),
    };
    await _client.ensureFolder(connection, token);
    final uri = WebDavEndpoint.childUri(connection.folderUri, fileName);
    await _client.putBytes(
      connection,
      uri,
      bytes,
      ifNoneMatch: true,
      token: token,
    );
    final verified = await _client.propfind(
      connection,
      uri,
      depth: 0,
      token: token,
    );
    WebDavResource? target;
    for (final resource in verified) {
      if (_nameFromHref(resource.href) == fileName) {
        target = resource;
        break;
      }
    }
    if (target == null ||
        (target.sizeBytes != null && target.sizeBytes != bytes.length)) {
      throw const WebDavException(WebDavErrorCode.invalidResponse);
    }

    var cleanupWarning = false;
    if (kind == WebDavUploadKind.automatic) {
      try {
        final backups = await listBackups(connection, token: token);
        final prune = webDavBackupsToPrune(
          backups,
          scope: scope,
          keep: keepAutomaticBackups,
          protectName: fileName,
        );
        for (final old in prune) {
          try {
            await _client.deleteResource(
              connection,
              WebDavEndpoint.childUri(connection.folderUri, old.name),
              token: token,
            );
          } on WebDavException catch (error) {
            cleanupWarning = true;
            if (error.code == WebDavErrorCode.cancelled) break;
            AppLogger.warn('webdav prune failed: ${error.code.name}');
          }
        }
      } on WebDavException catch (error) {
        cleanupWarning = true;
        AppLogger.warn('webdav prune list failed: ${error.code.name}');
      }
    }
    return WebDavUploadResult(
      fileName: fileName,
      uploadedAt: now,
      cleanupWarning: cleanupWarning,
    );
  }

  Future<Uint8List> download(
    WebDavConnection connection,
    WebDavRemoteBackup backup, {
    WebDavCancelToken? token,
    void Function(int received, int? total)? onProgress,
  }) async {
    if (parseWebDavRemoteBackupName(backup.name) == null) {
      throw const WebDavException(WebDavErrorCode.notABackup);
    }
    final bytes = await _client.getBytes(
      connection,
      WebDavEndpoint.childUri(connection.folderUri, backup.name),
      maxBytes: VaultContainer.maxContainerBytes,
      token: token,
      onProgress: onProgress,
    );
    try {
      VaultContainer.inspect(bytes);
    } on VaultFormatException {
      throw const WebDavException(WebDavErrorCode.notABackup);
    }
    return bytes;
  }

  Future<List<WebDavResource>> _listResources(
    WebDavConnection connection, {
    WebDavCancelToken? token,
  }) async {
    try {
      return await _client.propfind(
        connection,
        connection.folderUri,
        depth: 1,
        token: token,
      );
    } on WebDavException catch (error) {
      if (error.code == WebDavErrorCode.notFound) return const [];
      rethrow;
    }
  }

  String? _nameFromHref(String href) {
    final Uri? uri;
    try {
      uri = Uri.tryParse(href);
    } on FormatException {
      return null;
    }
    if (uri == null) return null;
    final segments = uri.pathSegments;
    if (segments.isEmpty) return null;
    final name = segments.last;
    return name.isEmpty ? null : name;
  }
}
