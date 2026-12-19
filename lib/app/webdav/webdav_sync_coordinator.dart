import 'dart:async';
import 'dart:typed_data';

import 'webdav_client.dart';
import 'webdav_models.dart';

class WebDavSyncJob {
  const WebDavSyncJob({
    required this.connection,
    required this.bytes,
    required this.revision,
    required this.generation,
    required this.scope,
    required this.token,
  });

  final WebDavConnection connection;
  final Uint8List bytes;
  final int revision;
  final int generation;
  final String scope;
  final WebDavCancelToken token;
}

class _QueuedJob {
  const _QueuedJob({
    required this.connection,
    required this.bytes,
    required this.revision,
    required this.generation,
    required this.scope,
  });

  final WebDavConnection connection;
  final Uint8List bytes;
  final int revision;
  final int generation;
  final String scope;
}

/// 自动上传协调器：只保留一个 worker 和一个 latest-wins 等待槽位。
///
/// 它不持有偏好/Controller；真正上传与状态提交由 [perform] 回调完成。
/// [perform] 返回 false 表示本次失败/已暂停，不再继续消费等待槽位。
class WebDavSyncCoordinator {
  WebDavSyncCoordinator({
    required this.perform,
    required this.onUploadingChanged,
  });

  final Future<bool> Function(WebDavSyncJob job) perform;
  final void Function(bool uploading) onUploadingChanged;

  _QueuedJob? _waiting;
  Future<void>? _worker;
  WebDavCancelToken? _token;
  bool _uploading = false;
  bool _disposed = false;

  bool get isUploading => _uploading;
  bool get hasPending => _waiting != null;
  WebDavCancelToken? get currentToken => _token;

  void schedule({
    required WebDavConnection connection,
    required Uint8List bytes,
    required int revision,
    required int generation,
    required String scope,
  }) {
    if (_disposed) return;
    _waiting = _QueuedJob(
      connection: connection,
      bytes: bytes,
      revision: revision,
      generation: generation,
      scope: scope,
    );
    _ensureWorker();
  }

  void _ensureWorker() {
    if (_worker != null || _disposed || _waiting == null) return;
    final worker = _drain();
    _worker = worker;
    worker.whenComplete(() {
      if (identical(_worker, worker)) _worker = null;
      if (!_disposed && _waiting != null) _ensureWorker();
    });
  }

  Future<void> _drain() async {
    while (!_disposed && _waiting != null) {
      final queued = _waiting!;
      _waiting = null;
      final token = WebDavCancelToken();
      _token = token;
      _setUploading(true);
      var continueDrain = false;
      try {
        continueDrain = await perform(
          WebDavSyncJob(
            connection: queued.connection,
            bytes: queued.bytes,
            revision: queued.revision,
            generation: queued.generation,
            scope: queued.scope,
            token: token,
          ),
        );
      } catch (_) {
        // perform 负责记录有界的错误；这里只保证 worker 不会被异常卡死。
        continueDrain = false;
      } finally {
        if (identical(_token, token)) _token = null;
        _setUploading(false);
      }
      if (!continueDrain) {
        // 旧会话的取消不能吞掉锁定后新会话已经排入的等待项。
        if (_waiting != null && _waiting!.generation != queued.generation) {
          continue;
        }
        _waiting = null;
        break;
      }
    }
  }

  void _setUploading(bool value) {
    if (_uploading == value) return;
    _uploading = value;
    onUploadingChanged(value);
  }

  /// 取消防抖/在途上传并丢弃等待槽位；等待当前 worker 退出。
  void cancelAndClear() {
    _waiting = null;
    _token?.cancel();
  }

  Future<void> cancelAndWait() async {
    cancelAndClear();
    while (_worker != null) {
      try {
        await _worker;
      } catch (_) {
        // worker 已把异常归一到 perform 的返回值，这里只处理异常收尾。
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _waiting = null;
    _token?.cancel();
  }
}
