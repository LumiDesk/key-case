import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:solid_dialog/solid_dialog.dart';

import '../app/app_theme.dart';
import '../app/feedback.dart';
import '../app/keycase_controller.dart';
import '../app/keycase_scope.dart';
import '../app/messages.dart';
import '../app/util/date_format.dart';
import '../app/webdav/webdav_models.dart';
import '../common_widgets.dart';
import '../l10n/app_localizations.dart';
import 'sheets.dart';
import 'webdav_config_dialog.dart';

/// 远端备份列表与恢复流程。
///
/// `transient == true` 用于首次安装/锁屏页：连接信息只存在于本页 State 的
/// 内存中，成功后调用现有 importBackup 会话替换；不写偏好或 Keystore。
class WebDavRestorePage extends StatefulWidget {
  const WebDavRestorePage({super.key, this.transient = false});

  final bool transient;

  @override
  State<WebDavRestorePage> createState() => _WebDavRestorePageState();
}

class _WebDavRestorePageState extends State<WebDavRestorePage> {
  WebDavConfigResult? _transient;
  List<WebDavRemoteBackup>? _backups;
  WebDavErrorCode? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (!widget.transient) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  @override
  void dispose() {
    _transient = null;
    _backups = null;
    super.dispose();
  }

  Future<void> _configureTransient() async {
    final result = await showWebDavConfigDialog(
      context,
      saveToController: false,
    );
    if (result == null || !mounted) return;
    setState(() => _transient = result);
    await _load();
  }

  Future<void> _load() async {
    if (!mounted || _loading) return;
    if (widget.transient && _transient == null) return;
    final l10n = AppLocalizations.of(context);
    final controller = KeyCaseScope.read(context);
    setState(() {
      _loading = true;
      _error = null;
      _backups = null;
    });
    final progress = ValueNotifier<SolidDialogProgress?>(
      SolidDialogProgress(label: l10n.webdavRestoreLoading),
    );
    var cancelRequested = false;
    final result =
        await runWithKcProgressDialog<
          ({List<WebDavRemoteBackup>? backups, WebDavErrorCode? error})
        >(
          context: context,
          title: l10n.webdavRestoreTitle,
          progress: progress,
          task: () => controller.fetchWebDavBackups(
            transient: _transient?.draft,
            allowInsecureHttp: _transient?.allowInsecureHttp ?? false,
          ),
          onCancel: () {
            cancelRequested = true;
            controller.cancelWebDavTransfer();
          },
        );
    progress.dispose();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = result.error;
      _backups = result.error == null ? (result.backups ?? const []) : null;
    });
    if (cancelRequested && result.error == WebDavErrorCode.cancelled) {
      KcFeedbackScope.maybeOf(context)?.show(l10n.webdavCancelledNotice);
    }
  }

  Future<void> _restore(WebDavRemoteBackup backup) async {
    final l10n = AppLocalizations.of(context);
    final controller = KeyCaseScope.read(context);
    final confirmed = await showKcConfirm(
      context: context,
      title: l10n.webdavRestoreConfirmTitle,
      message: l10n.webdavRestoreConfirmMessage(backup.name),
      confirmLabel: l10n.actionRestore,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final progress = ValueNotifier<SolidDialogProgress?>(
      SolidDialogProgress(label: l10n.webdavRestoreDownloading),
    );
    var cancelRequested = false;
    final result =
        await runWithKcProgressDialog<
          ({Uint8List? bytes, WebDavErrorCode? error})
        >(
          context: context,
          title: l10n.webdavRestoreTitle,
          progress: progress,
          task: () => controller.fetchWebDavBackup(
            backup,
            transient: _transient?.draft,
            allowInsecureHttp: _transient?.allowInsecureHttp ?? false,
            onProgress: (received, total) {
              final fraction = total != null && total > 0
                  ? (received / total).clamp(0.0, 1.0)
                  : null;
              progress.value = SolidDialogProgress(
                label: l10n.webdavRestoreDownloading,
                fraction: fraction,
              );
            },
          ),
          onCancel: () {
            cancelRequested = true;
            controller.cancelWebDavTransfer();
          },
        );
    progress.dispose();
    if (!mounted) return;
    if (result.error != null) {
      if (result.error == WebDavErrorCode.cancelled) {
        if (cancelRequested) {
          KcFeedbackScope.maybeOf(context)?.show(l10n.webdavCancelledNotice);
        }
        return;
      }
      KcFeedbackScope.maybeOf(context)
          ?.show(errorText(l10n, keyCaseErrorForWebDav(result.error!)));
      return;
    }
    final bytes = result.bytes;
    if (bytes == null) return;
    final password = await showKcTextInput(
      context: context,
      title: l10n.importBackupTitle,
      hint: l10n.importBackupPassword,
      obscure: true,
    );
    if (password == null || password.isEmpty || !mounted) return;
    final wasUnlocked = controller.state.isUnlocked;
    final ok = await controller.importBackup(bytes: bytes, password: password);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    if (!wasUnlocked || !controller.state.isUnlocked) {
      final error = controller.lastOperationError;
      if (error != null) {
        KcFeedbackScope.maybeOf(context)?.show(errorText(l10n, error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final connected = !widget.transient || _transient != null;
    return Scaffold(
      body: SafeArea(
        child: KcPage(
          child: Column(
            children: <Widget>[
              KcSubHeader(
                title: l10n.webdavRestoreTitle,
                onBack: () => Navigator.of(context).maybePop(),
              ),
              Expanded(child: _buildBody(context, l10n, connected)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppLocalizations l10n,
    bool connected,
  ) {
    if (!connected) {
      return KcEmptyState(
        icon: Icons.cloud_outlined,
        title: l10n.webdavRestoreNeedConnection,
        description: l10n.webdavAuthTransientNote,
        action: FilledButton.icon(
          key: const ValueKey<String>('webdav_transient_connect'),
          onPressed: _configureTransient,
          icon: const Icon(Icons.link_rounded, size: 18),
          label: Text(l10n.webdavConfigTitle),
        ),
      );
    }
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(l10n.webdavRestoreLoading),
          ],
        ),
      );
    }
    if (_error != null) {
      return KcEmptyState(
        icon: Icons.cloud_off_outlined,
        title: errorText(l10n, keyCaseErrorForWebDav(_error!)),
        description: widget.transient ? l10n.webdavAuthTransientNote : null,
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FilledButton.icon(
              key: const ValueKey<String>('webdav_restore_retry'),
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(l10n.actionRetry),
            ),
            if (widget.transient)
              TextButton(
                onPressed: _configureTransient,
                child: Text(l10n.webdavEditConnection),
              ),
          ],
        ),
      );
    }
    final backups = _backups;
    if (backups == null) return const SizedBox.shrink();
    if (backups.isEmpty) {
      return KcEmptyState(
        icon: Icons.cloud_download_outlined,
        title: l10n.webdavRestoreEmpty,
        description: l10n.webdavRestoreEmptyDesc,
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FilledButton.icon(
              key: const ValueKey<String>('webdav_restore_refresh'),
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(l10n.webdavRestoreRefresh),
            ),
            if (widget.transient)
              TextButton(
                onPressed: _configureTransient,
                child: Text(l10n.webdavEditConnection),
              ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: <Widget>[
        if (widget.transient)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Text(
              l10n.webdavAuthTransientNote,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: kcMutedTextColor(context), height: 1.45),
            ),
          ),
        KcSectionLabel(l10n.webdavRestorePickTitle),
        KcCard(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: EdgeInsets.zero,
          child: Column(
            children: <Widget>[
              for (var i = 0; i < backups.length; i++) ...<Widget>[
                KcSettingsRow(
                  key: ValueKey<String>('webdav_backup_${backups[i].name}'),
                  icon: backups[i].automatic
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_upload_outlined,
                  title: formatDateTime(context, backups[i].createdAt),
                  subtitle:
                      '${backups[i].automatic ? l10n.webdavAutoLabel : l10n.webdavManualLabel}'
                      ' · ${_formatSize(backups[i].sizeBytes)}',
                  onTap: () => _restore(backups[i]),
                ),
                const KcRowDivider(),
              ],
              KcSettingsRow(
                key: const ValueKey<String>('webdav_restore_refresh'),
                icon: Icons.refresh_rounded,
                title: l10n.webdavRestoreRefresh,
                onTap: _load,
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _formatSize(int bytes) {
    if (bytes <= 0) return '—';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
    final mb = kb / 1024;
    return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  }
}
