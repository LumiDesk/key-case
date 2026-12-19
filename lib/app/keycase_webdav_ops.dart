part of 'keycase_controller.dart';

/// WebDAV 配置、手动操作与自动上传协调。
extension KeyCaseWebDavOps on KeyCaseController {
  bool get webdavAutoUploadPaused => _state.isUnlocked && _isWebDavAutoPaused();

  WebDavErrorCode? get webdavLastErrorCode =>
      webDavErrorCodeFromName(_preferences.webdavLastError);

  WebDavConnection _resolveWebDavDraft(
    WebDavDraft draft,
    WebDavConnection? existing, {
    required bool allowInsecureHttp,
  }) {
    final base = WebDavEndpoint.normalize(draft.url);
    final username = draft.username.trim();
    final typed = draft.password;
    final password = typed == null || (typed.isEmpty && existing != null)
        ? (existing?.password ?? '')
        : typed;
    WebDavConnection.validateCredentials(username, password);
    final approved =
        existing != null &&
        existing.allowInsecureHttp &&
        existing.baseUri == base;
    final effectiveAllow =
        base.scheme == 'http' && (allowInsecureHttp || approved);
    WebDavEndpoint.validateTransport(base, allowInsecureHttp: effectiveAllow);
    return WebDavConnection(
      baseUri: base,
      username: username,
      password: password,
      allowInsecureHttp: base.scheme == 'http' && effectiveAllow,
    );
  }

  bool _isWebDavAutoPaused() {
    if (_state.webdavCredentialUnavailable) return true;
    final code = webDavErrorCodeFromName(_preferences.webdavLastError);
    return code != null && !code.retryable;
  }

  bool _isWebDavAutoReady() {
    return _state.isUnlocked &&
        _preferences.webdavAutoUpload &&
        _preferences.webdavConfigured &&
        _webdavConnection != null &&
        !_state.webdavCredentialUnavailable &&
        !_webdavManualBusy &&
        !_isWebDavAutoPaused();
  }

  bool _stillSameWebDavJob(WebDavSyncJob job) {
    return !_disposed &&
        _state.isUnlocked &&
        _sessionGeneration == job.generation &&
        identical(_webdavConnection, job.connection) &&
        _preferences.webdavBackupScope == job.scope &&
        _preferences.webdavAutoUpload &&
        _preferences.webdavConfigured &&
        !_state.webdavCredentialUnavailable;
  }

  /// 解锁、创建或恢复替换后调用：只在解锁会话内加载 Keystore 凭据。
  Future<void> _afterVaultSessionEstablished() async {
    if (!_state.isUnlocked) return;
    if (!_preferences.webdavConfigured) {
      _webdavConnection = null;
      if (_state.webdavCredentialUnavailable) {
        _emit(_state.copyWith(webdavCredentialUnavailable: false));
      }
      return;
    }
    final generation = _sessionGeneration;
    String? raw;
    try {
      raw = await _webdavCredentials.read();
    } catch (error) {
      AppLogger.warn('read webdav credentials failed');
      raw = null;
    }
    if (!_state.isUnlocked || generation != _sessionGeneration) return;
    WebDavConnection? connection;
    if (raw != null && raw.isNotEmpty) {
      try {
        connection = WebDavConnection.decodeSecret(raw);
      } catch (error) {
        AppLogger.warn('stored webdav credentials are invalid');
      }
    }
    if (connection == null) {
      _webdavConnection = null;
      _emit(_state.copyWith(webdavCredentialUnavailable: true));
      return;
    }
    _webdavConnection = connection;

    final vaultId = _state.data?.vaultId ?? '';
    final identityChanged =
        _preferences.webdavScopeVaultId != vaultId ||
        _preferences.webdavBackupScope.isEmpty;
    var updated = true;
    if (identityChanged) {
      updated = await _updatePreferencesWith(
        (preferences) => preferences.copyWith(
          webdavBackupScope: generateWebDavBackupScope(),
          webdavScopeVaultId: vaultId,
          webdavPending: preferences.webdavAutoUpload,
          webdavLastBackupAt: 0,
          webdavLastError: '',
        ),
      );
    } else if (_preferences.webdavLastError ==
        WebDavErrorCode.credentialsUnavailable.name) {
      updated = await _updatePreferencesWith(
        (preferences) => preferences.copyWith(webdavLastError: ''),
      );
    }
    if (!_state.isUnlocked || generation != _sessionGeneration) return;
    _emit(_state.copyWith(webdavCredentialUnavailable: false));
    if (updated &&
        _preferences.webdavAutoUpload &&
        _preferences.webdavPending &&
        !_isWebDavAutoPaused()) {
      await _scheduleWebDavFromVault();
    }
  }

  Future<void> _scheduleWebDavFromVault() async {
    if (!_isWebDavAutoReady()) return;
    for (var attempt = 0; attempt < 2; attempt++) {
      final generation = _sessionGeneration;
      final revision = _vaultRevision;
      final Uint8List bytes;
      try {
        bytes = await _vault.readBytes();
      } catch (error) {
        AppLogger.warn('read vault bytes for webdav failed');
        return;
      }
      if (!_state.isUnlocked || generation != _sessionGeneration) return;
      if (revision != _vaultRevision) continue;
      if (!_isWebDavAutoReady()) return;
      final connection = _webdavConnection;
      if (connection == null || _preferences.webdavBackupScope.isEmpty) return;
      _webdavSync.schedule(
        connection: connection,
        bytes: bytes,
        revision: revision,
        generation: generation,
        scope: _preferences.webdavBackupScope,
      );
      return;
    }
  }

  Future<void> _resumeWebDavAutoIfPending() async {
    if (!_preferences.webdavPending) return;
    if (!_isWebDavAutoReady()) return;
    await _scheduleWebDavFromVault();
  }

  /// 每次保险库内容成功落盘后标记 pending，并立即启动/合并自动上传。
  /// 网络过程不在 `_opTail` 中等待；异常不能改变本地保存结果。
  Future<void> _noteVaultChangedForWebDav(Uint8List bytes) async {
    _vaultRevision++;
    if (!_state.isUnlocked) return;
    if (!_preferences.webdavConfigured || !_preferences.webdavAutoUpload) {
      return;
    }
    final generation = _sessionGeneration;
    final marked = await _updatePreferencesWith(
      (preferences) => preferences.copyWith(webdavPending: true),
    );
    if (!marked || !_state.isUnlocked || generation != _sessionGeneration) {
      return;
    }
    if (!_isWebDavAutoReady()) return;
    final connection = _webdavConnection;
    if (connection == null) return;
    _webdavSync.schedule(
      connection: connection,
      bytes: bytes,
      revision: _vaultRevision,
      generation: generation,
      scope: _preferences.webdavBackupScope,
    );
  }

  void _onWebDavUploadingChanged(bool uploading) {
    if (_disposed) return;
    _emit(_state.copyWith(webdavUploading: uploading));
  }

  Future<bool> _performWebDavAutoUpload(WebDavSyncJob job) async {
    if (!_stillSameWebDavJob(job)) return false;
    try {
      final result = await _webdav.upload(
        job.connection,
        job.bytes,
        kind: WebDavUploadKind.automatic,
        scope: job.scope,
        token: job.token,
      );
      if (!_stillSameWebDavJob(job)) return false;
      final latest = job.revision == _vaultRevision;
      final saved = await _updatePreferencesWith((preferences) {
        if (!preferences.webdavAutoUpload || !preferences.webdavConfigured) {
          return preferences;
        }
        return preferences.copyWith(
          webdavLastBackupAt: result.uploadedAt.millisecondsSinceEpoch,
          webdavLastError: '',
          webdavPending: latest ? false : preferences.webdavPending,
        );
      });
      if (!saved || !_stillSameWebDavJob(job)) return false;
      _emit(_state.copyWith(webdavCleanupWarning: result.cleanupWarning));
      return !_isWebDavAutoPaused();
    } on WebDavException catch (error) {
      if (error.code == WebDavErrorCode.cancelled ||
          !_stillSameWebDavJob(job)) {
        return false;
      }
      await _recordWebDavAutoFailure(job, error.code);
      return false;
    } catch (error) {
      AppLogger.warn('webdav automatic upload failed unexpectedly');
      if (_stillSameWebDavJob(job)) {
        await _recordWebDavAutoFailure(job, WebDavErrorCode.invalidResponse);
      }
      return false;
    }
  }

  Future<void> _recordWebDavAutoFailure(
    WebDavSyncJob job,
    WebDavErrorCode code,
  ) async {
    if (!_stillSameWebDavJob(job)) return;
    AppLogger.warn('webdav automatic upload failed: ${code.name}');
    await _updatePreferencesWith(
      (preferences) =>
          preferences.copyWith(webdavLastError: code.name, webdavPending: true),
    );
  }

  void _endWebDavManualOperation() {
    _webdavManualBusy = false;
    if (!_disposed) {
      unawaited(_resumeWebDavAutoIfPending());
    }
  }

  Future<T> _runWebDavManual<T>({
    required T Function(WebDavErrorCode code) onBusy,
    required Future<T> Function(WebDavCancelToken token) action,
  }) async {
    if (_webdavManualBusy) return onBusy(WebDavErrorCode.busy);
    _webdavManualBusy = true;
    await _webdavSync.cancelAndWait();
    if (_disposed) {
      _webdavManualBusy = false;
      return onBusy(WebDavErrorCode.cancelled);
    }
    final token = WebDavCancelToken();
    _activeWebDavManualToken = token;
    try {
      return await action(token);
    } finally {
      if (identical(_activeWebDavManualToken, token)) {
        _activeWebDavManualToken = null;
      }
      _endWebDavManualOperation();
    }
  }

  /// 取消当前手动 WebDAV 上传/下载/列目录（进度弹窗的取消动作）。
  void cancelWebDavTransfer() {
    _activeWebDavManualToken?.cancel();
  }

  /// 设置页编辑连接时回填 URL 与账号；密码始终不回填。
  WebDavDraft? webDavDraftForEditing() {
    if (!_state.isUnlocked) return null;
    final connection = _webdavConnection;
    if (connection == null) return null;
    return WebDavDraft(
      url: connection.baseUri.toString(),
      username: connection.username,
    );
  }

  /// 配置对话框的连通性测试；不改偏好，也不使用未保存的草稿做后续自动上传。
  Future<WebDavErrorCode?> testWebDavConnection(
    WebDavDraft draft, {
    bool allowInsecureHttp = false,
  }) async {
    try {
      final connection = _resolveWebDavDraft(
        draft,
        _state.isUnlocked ? _webdavConnection : null,
        allowInsecureHttp: allowInsecureHttp,
      );
      await _webdav.testConnection(connection);
      return null;
    } on WebDavException catch (error) {
      return error.code;
    } catch (error) {
      AppLogger.warn('webdav connection test failed unexpectedly');
      return WebDavErrorCode.networkUnavailable;
    }
  }

  Future<bool> saveWebDavConnection(
    WebDavDraft draft, {
    bool allowInsecureHttp = false,
  }) {
    if (!_state.isUnlocked) {
      _fail(KeyCaseError.vaultLocked);
      return Future<bool>.value(false);
    }
    return _runWebDavManual<bool>(
      onBusy: (code) {
        _fail(keyCaseErrorForWebDav(code));
        return false;
      },
      action: (token) async {
        final previous = _webdavConnection;
        final WebDavConnection resolved;
        try {
          resolved = _resolveWebDavDraft(
            draft,
            previous,
            allowInsecureHttp: allowInsecureHttp,
          );
        } on WebDavException catch (error) {
          _fail(keyCaseErrorForWebDav(error.code));
          return false;
        }
        final previousSecret = previous?.encodeSecret();
        final stored = await _webdavCredentials.write(resolved.encodeSecret());
        if (!stored) {
          _fail(KeyCaseError.webdavCredentialsUnavailable);
          return false;
        }
        final vaultId = _state.data?.vaultId ?? '';
        final keepTime =
            previous != null &&
            previous.baseUri == resolved.baseUri &&
            previous.username == resolved.username;
        final needsScope =
            _preferences.webdavBackupScope.isEmpty ||
            _preferences.webdavScopeVaultId != vaultId;
        final scope = needsScope
            ? generateWebDavBackupScope()
            : _preferences.webdavBackupScope;
        final saved = await _updatePreferencesWith(
          (preferences) => preferences.copyWith(
            webdavConfigured: true,
            webdavBackupScope: scope,
            webdavScopeVaultId: vaultId,
            webdavLastBackupAt: keepTime ? preferences.webdavLastBackupAt : 0,
            webdavLastError: '',
            webdavPending: preferences.webdavAutoUpload,
          ),
        );
        if (!saved) {
          final rolledBack = previousSecret == null
              ? await _webdavCredentials.clear()
              : await _webdavCredentials.write(previousSecret);
          if (!rolledBack) {
            AppLogger.warn('rollback webdav credentials failed');
          }
          return false;
        }
        if (!_state.isUnlocked) return false;
        _webdavConnection = resolved;
        _emit(
          _state.copyWith(
            webdavCredentialUnavailable: false,
            webdavCleanupWarning: false,
            clearError: true,
            notice: KeyCaseNotice.webdavSaved,
          ),
        );
        return true;
      },
    );
  }

  Future<bool> setWebDavAutoUpload(bool enabled) {
    if (!_state.isUnlocked) {
      _fail(KeyCaseError.vaultLocked);
      return Future<bool>.value(false);
    }
    return _runWebDavManual<bool>(
      onBusy: (code) {
        _fail(keyCaseErrorForWebDav(code));
        return false;
      },
      action: (token) async {
        if (enabled &&
            (_webdavConnection == null ||
                !_preferences.webdavConfigured ||
                _state.webdavCredentialUnavailable)) {
          _fail(
            _state.webdavCredentialUnavailable
                ? KeyCaseError.webdavCredentialsUnavailable
                : KeyCaseError.webdavNotConfigured,
          );
          return false;
        }
        final saved = await _updatePreferencesWith(
          (preferences) => preferences.copyWith(
            webdavAutoUpload: enabled,
            webdavPending: enabled,
            webdavLastError: '',
          ),
        );
        if (!saved) return false;
        if (!_state.isUnlocked) return false;
        _emit(
          _state.copyWith(
            webdavCleanupWarning: false,
            clearError: true,
            clearNotice: true,
          ),
        );
        return true;
      },
    );
  }

  Future<bool> disconnectWebDav() {
    if (!_state.isUnlocked) {
      _fail(KeyCaseError.vaultLocked);
      return Future<bool>.value(false);
    }
    return _runWebDavManual<bool>(
      onBusy: (code) {
        _fail(keyCaseErrorForWebDav(code));
        return false;
      },
      action: (token) async {
        final cleared = await _webdavCredentials.clear();
        if (!cleared) {
          _fail(KeyCaseError.webdavCredentialsUnavailable);
          return false;
        }
        final saved = await _updatePreferencesWith(
          (preferences) => preferences.copyWith(
            webdavConfigured: false,
            webdavAutoUpload: false,
            webdavPending: false,
            webdavBackupScope: '',
            webdavScopeVaultId: '',
            webdavLastBackupAt: 0,
            webdavLastError: '',
          ),
        );
        _webdavConnection = null;
        if (!saved) {
          if (_state.isUnlocked) {
            _emit(_state.copyWith(webdavCredentialUnavailable: true));
          }
          return false;
        }
        if (!_state.isUnlocked) return false;
        _emit(
          _state.copyWith(
            webdavCredentialUnavailable: false,
            webdavCleanupWarning: false,
            clearError: true,
            notice: KeyCaseNotice.webdavDisconnected,
          ),
        );
        return true;
      },
    );
  }

  Future<bool> uploadToWebDavNow() {
    if (!_state.isUnlocked) {
      _fail(KeyCaseError.vaultLocked);
      return Future<bool>.value(false);
    }
    return _runWebDavManual<bool>(
      onBusy: (code) {
        _fail(keyCaseErrorForWebDav(code));
        return false;
      },
      action: (token) async {
        final connection = _webdavConnection;
        if (connection == null || !_preferences.webdavConfigured) {
          _fail(KeyCaseError.webdavNotConfigured);
          return false;
        }
        final generation = _sessionGeneration;
        final revision = _vaultRevision;
        final Uint8List bytes;
        try {
          bytes = await _vault.readBytes();
        } catch (error) {
          AppLogger.warn('read vault bytes for manual webdav upload failed');
          _fail(KeyCaseError.webdavFailed);
          return false;
        }
        if (!_state.isUnlocked ||
            generation != _sessionGeneration ||
            !identical(_webdavConnection, connection)) {
          return false;
        }
        try {
          final result = await _webdav.upload(
            connection,
            bytes,
            kind: WebDavUploadKind.manual,
            scope: _preferences.webdavBackupScope,
            token: token,
          );
          if (!_state.isUnlocked ||
              generation != _sessionGeneration ||
              !identical(_webdavConnection, connection)) {
            return false;
          }
          final latest = revision == _vaultRevision;
          final saved = await _updatePreferencesWith(
            (preferences) => preferences.copyWith(
              webdavLastBackupAt: result.uploadedAt.millisecondsSinceEpoch,
              webdavLastError: '',
              webdavPending: latest ? false : preferences.webdavPending,
            ),
          );
          if (!saved ||
              !_state.isUnlocked ||
              generation != _sessionGeneration) {
            return false;
          }
          _emit(
            _state.copyWith(
              webdavCleanupWarning: result.cleanupWarning,
              clearError: true,
              notice: result.cleanupWarning
                  ? KeyCaseNotice.webdavUploadedCleanupWarning
                  : KeyCaseNotice.webdavUploaded,
            ),
          );
          return true;
        } on WebDavException catch (error) {
          if (error.code == WebDavErrorCode.cancelled) return false;
          if (_state.isUnlocked && generation == _sessionGeneration) {
            _fail(keyCaseErrorForWebDav(error.code));
          }
          return false;
        } catch (error) {
          AppLogger.warn('webdav manual upload failed unexpectedly');
          if (_state.isUnlocked && generation == _sessionGeneration) {
            _fail(KeyCaseError.webdavFailed);
          }
          return false;
        }
      },
    );
  }

  Future<({List<WebDavRemoteBackup>? backups, WebDavErrorCode? error})>
  fetchWebDavBackups({WebDavDraft? transient, bool allowInsecureHttp = false}) {
    return _runWebDavManual<
      ({List<WebDavRemoteBackup>? backups, WebDavErrorCode? error})
    >(
      onBusy: (code) => (backups: null, error: code),
      action: (token) async {
        final WebDavConnection connection;
        try {
          if (transient != null) {
            connection = _resolveWebDavDraft(
              transient,
              null,
              allowInsecureHttp: allowInsecureHttp,
            );
          } else {
            if (!_state.isUnlocked) {
              return (
                backups: null,
                error: WebDavErrorCode.credentialsUnavailable,
              );
            }
            final saved = _webdavConnection;
            if (saved == null) {
              return (
                backups: null,
                error: _state.webdavCredentialUnavailable
                    ? WebDavErrorCode.credentialsUnavailable
                    : WebDavErrorCode.notConfigured,
              );
            }
            connection = saved;
          }
        } on WebDavException catch (error) {
          return (backups: null, error: error.code);
        }
        try {
          final list = await _webdav.listBackups(connection, token: token);
          return (backups: list, error: null);
        } on WebDavException catch (error) {
          return (backups: null, error: error.code);
        } catch (error) {
          AppLogger.warn('webdav list backups failed unexpectedly');
          return (backups: null, error: WebDavErrorCode.networkUnavailable);
        }
      },
    );
  }

  Future<({Uint8List? bytes, WebDavErrorCode? error})> fetchWebDavBackup(
    WebDavRemoteBackup backup, {
    WebDavDraft? transient,
    bool allowInsecureHttp = false,
    void Function(int received, int? total)? onProgress,
  }) {
    return _runWebDavManual<({Uint8List? bytes, WebDavErrorCode? error})>(
      onBusy: (code) => (bytes: null, error: code),
      action: (token) async {
        final WebDavConnection connection;
        try {
          if (transient != null) {
            connection = _resolveWebDavDraft(
              transient,
              null,
              allowInsecureHttp: allowInsecureHttp,
            );
          } else {
            if (!_state.isUnlocked) {
              return (
                bytes: null,
                error: WebDavErrorCode.credentialsUnavailable,
              );
            }
            final saved = _webdavConnection;
            if (saved == null) {
              return (
                bytes: null,
                error: _state.webdavCredentialUnavailable
                    ? WebDavErrorCode.credentialsUnavailable
                    : WebDavErrorCode.notConfigured,
              );
            }
            connection = saved;
          }
        } on WebDavException catch (error) {
          return (bytes: null, error: error.code);
        }
        try {
          final bytes = await _webdav.download(
            connection,
            backup,
            token: token,
            onProgress: onProgress,
          );
          return (bytes: bytes, error: null);
        } on WebDavException catch (error) {
          return (bytes: null, error: error.code);
        } catch (error) {
          AppLogger.warn('webdav download failed unexpectedly');
          return (bytes: null, error: WebDavErrorCode.networkUnavailable);
        }
      },
    );
  }

  /// 删除保险库前清除独立 Keystore 凭据；返回是否清除成功。
  Future<bool> _clearWebDavStateForDeletion() async {
    _activeWebDavManualToken?.cancel();
    await _webdavSync.cancelAndWait();
    _webdavConnection = null;
    try {
      final cleared = await _webdavCredentials.clear();
      if (!cleared) AppLogger.warn('clear webdav credentials failed');
      return cleared;
    } catch (error) {
      AppLogger.warn('clear webdav credentials failed unexpectedly');
      return false;
    }
  }
}
