import 'package:flutter/material.dart';
import 'package:solid_dialog/solid_dialog.dart';

import '../app/app_theme.dart';
import '../app/feedback.dart';
import '../app/keycase_controller.dart';
import '../app/keycase_scope.dart';
import '../app/messages.dart';
import '../app/util/date_format.dart';
import '../common_widgets.dart';
import '../l10n/app_localizations.dart';
import 'sheets.dart';
import 'webdav_config_dialog.dart';
import 'webdav_restore_page.dart';

/// WebDAV 连接、自动上传与远端恢复入口。
class WebDavSettingsPage extends StatelessWidget {
  const WebDavSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = KeyCaseScope.of(context);
    final preferences = controller.preferences;
    final state = controller.state;
    final l10n = AppLocalizations.of(context);
    final configured = preferences.webdavConfigured;
    final ready = configured && !state.webdavCredentialUnavailable;
    final lastError = controller.webdavLastErrorCode;
    final connectionSubtitle = !configured
        ? l10n.webdavNotConfigured
        : state.webdavCredentialUnavailable
        ? l10n.webdavCredentialBadge
        : l10n.webdavConfigured;
    final autoSubtitle = !preferences.webdavAutoUpload
        ? l10n.webdavAutoUploadDesc
        : state.webdavUploading
        ? l10n.webdavUploading
        : controller.webdavAutoUploadPaused
        ? l10n.webdavAutoUploadPaused
        : preferences.webdavPending
        ? l10n.webdavPending
        : l10n.webdavAutoUploadDesc;

    return KcSettingsSubpage(
      title: l10n.webdavPageTitle,
      children: <Widget>[
        const SizedBox(height: 8),
        KcSectionLabel(l10n.webdavConnectionSection),
        _card(<Widget>[
          KcSettingsRow(
            key: const ValueKey<String>('webdav_config'),
            icon: configured ? Icons.cloud_done_outlined : Icons.cloud_outlined,
            title: l10n.webdavServerAndAccount,
            subtitle: connectionSubtitle,
            onTap: () => _editConnection(context),
          ),
          if (configured) ...<Widget>[
            const KcRowDivider(),
            KcSettingsRow(
              key: const ValueKey<String>('webdav_disconnect'),
              icon: Icons.cloud_off_outlined,
              title: l10n.webdavDisconnect,
              destructive: true,
              onTap: () => _disconnect(context),
            ),
          ],
        ]),
        KcSectionLabel(l10n.webdavBackupSection),
        _card(<Widget>[
          KcSwitchRow(
            key: const ValueKey<String>('webdav_auto_upload'),
            icon: Icons.sync_outlined,
            title: l10n.webdavAutoUpload,
            subtitle: autoSubtitle,
            value: preferences.webdavAutoUpload,
            onChanged: ready
                ? (value) => controller.setWebDavAutoUpload(value)
                : null,
          ),
          const KcRowDivider(),
          KcSettingsRow(
            key: const ValueKey<String>('webdav_upload_now'),
            icon: Icons.cloud_upload_outlined,
            title: l10n.webdavUploadNow,
            subtitle: l10n.webdavUploadNowDesc,
            onTap: ready && !state.webdavUploading
                ? () => _uploadNow(context)
                : null,
          ),
          const KcRowDivider(),
          KcSettingsRow(
            icon: Icons.schedule_outlined,
            title: l10n.webdavLastUpload,
            subtitle: preferences.webdavLastBackupAt == 0
                ? l10n.webdavNeverUploaded
                : formatDateTime(
                    context,
                    DateTime.fromMillisecondsSinceEpoch(
                      preferences.webdavLastBackupAt,
                    ),
                  ),
          ),
        ]),
        if (lastError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: KcInlineError(
              l10n.webdavLastUploadFailed(
                errorText(l10n, keyCaseErrorForWebDav(lastError)),
              ),
            ),
          ),
        if (state.webdavCleanupWarning)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: kcSemantic(context, kcWarning),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.webdavCleanupWarning,
                    key: const ValueKey<String>('webdav_cleanup_warning'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: kcSemantic(context, kcWarning),
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        KcSectionLabel(l10n.webdavRestoreSection),
        _card(<Widget>[
          KcSettingsRow(
            key: const ValueKey<String>('webdav_restore'),
            icon: Icons.cloud_download_outlined,
            title: l10n.webdavRestore,
            subtitle: l10n.webdavRestoreDesc,
            onTap: ready
                ? () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WebDavRestorePage(),
                    ),
                  )
                : null,
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            l10n.webdavNote,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: kcMutedTextColor(context), height: 1.5),
          ),
        ),
      ],
    );
  }

  Widget _card(List<Widget> children) {
    return KcCard(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: EdgeInsets.zero,
      child: Column(children: children),
    );
  }

  Future<void> _editConnection(BuildContext context) async {
    final controller = KeyCaseScope.read(context);
    await showWebDavConfigDialog(
      context,
      existing: controller.webDavDraftForEditing(),
      saveToController: true,
    );
  }

  Future<void> _disconnect(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final controller = KeyCaseScope.read(context);
    final confirmed = await showKcConfirm(
      context: context,
      title: l10n.webdavDisconnectTitle,
      message: l10n.webdavDisconnectMessage,
      confirmLabel: l10n.webdavDisconnect,
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await controller.disconnectWebDav();
  }

  Future<void> _uploadNow(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final controller = KeyCaseScope.read(context);
    final progress = ValueNotifier<SolidDialogProgress?>(
      SolidDialogProgress(label: l10n.webdavUploadProgress),
    );
    var cancelRequested = false;
    final ok = await runWithKcProgressDialog<bool>(
      context: context,
      title: l10n.webdavUploadNow,
      progress: progress,
      task: controller.uploadToWebDavNow,
      onCancel: () {
        cancelRequested = true;
        controller.cancelWebDavTransfer();
      },
    );
    progress.dispose();
    if (!context.mounted) return;
    if (!ok && cancelRequested) {
      KcFeedbackScope.maybeOf(context)?.show(l10n.webdavCancelledNotice);
    }
  }
}
