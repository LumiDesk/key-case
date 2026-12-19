import 'package:flutter/material.dart';
import 'package:solid_dialog/solid_dialog.dart';

import '../app/app_theme.dart';
import '../app/keycase_controller.dart';
import '../app/keycase_scope.dart';
import '../app/keycase_state.dart';
import '../app/messages.dart';
import '../app/webdav/webdav_models.dart';
import '../common_widgets.dart';
import '../l10n/app_localizations.dart';

class WebDavConfigResult {
  const WebDavConfigResult({
    required this.draft,
    required this.allowInsecureHttp,
  });

  final WebDavDraft draft;
  final bool allowInsecureHttp;
}

/// 配置 WebDAV 连接。`saveToController` 为 true 时保存成功才关闭；
/// 为 false 时只返回经测试通过的临时草稿（灾难恢复入口使用）。
Future<WebDavConfigResult?> showWebDavConfigDialog(
  BuildContext context, {
  WebDavDraft? existing,
  bool saveToController = false,
}) {
  return showSolidDialog<WebDavConfigResult>(
    context: context,
    builder: (_) => _WebDavConfigDialog(
      existing: existing,
      saveToController: saveToController,
    ),
  );
}

class _WebDavConfigDialog extends StatefulWidget {
  const _WebDavConfigDialog({
    required this.existing,
    required this.saveToController,
  });

  final WebDavDraft? existing;
  final bool saveToController;

  @override
  State<_WebDavConfigDialog> createState() => _WebDavConfigDialogState();
}

class _WebDavConfigDialogState extends State<_WebDavConfigDialog> {
  late final TextEditingController _url = TextEditingController(
    text: widget.existing?.url ?? '',
  );
  late final TextEditingController _username = TextEditingController(
    text: widget.existing?.username ?? '',
  );
  final TextEditingController _password = TextEditingController();
  bool _testing = false;
  bool _saving = false;
  bool _testPassed = false;
  bool _allowInsecureHttp = false;
  String _lastUrl = '';
  WebDavErrorCode? _testError;
  KeyCaseError? _saveError;

  bool get _busy => _testing || _saving;

  @override
  void initState() {
    super.initState();
    _lastUrl = _url.text;
    _url.addListener(_onFieldsChanged);
    _username.addListener(_onFieldsChanged);
    _password.addListener(_onFieldsChanged);
  }

  @override
  void dispose() {
    _url.removeListener(_onFieldsChanged);
    _username.removeListener(_onFieldsChanged);
    _password.removeListener(_onFieldsChanged);
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _onFieldsChanged() {
    final urlChanged = _url.text != _lastUrl;
    _lastUrl = _url.text;
    if (!mounted || _busy) return;
    setState(() {
      if (urlChanged) _allowInsecureHttp = false;
      _testPassed = false;
      _testError = null;
      _saveError = null;
    });
  }

  WebDavDraft _draft() {
    final rawPassword = _password.text;
    return WebDavDraft(
      url: _url.text.trim(),
      username: _username.text.trim(),
      password: rawPassword.isEmpty && widget.existing != null
          ? null
          : rawPassword,
    );
  }

  bool get _looksHttp =>
      Uri.tryParse(_url.text.trim())?.scheme.toLowerCase() == 'http';

  Future<void> _test() async {
    if (_busy) return;
    final controller = KeyCaseScope.read(context);
    final draft = _draft();
    setState(() {
      _testing = true;
      _testPassed = false;
      _testError = null;
      _saveError = null;
    });
    var allowInsecureHttp = _allowInsecureHttp;
    WebDavErrorCode? result;
    try {
      result = await controller.testWebDavConnection(
        draft,
        allowInsecureHttp: allowInsecureHttp,
      );
      if (!mounted) return;
      if (result == WebDavErrorCode.insecureHttpNotConfirmed) {
        setState(() => _testing = false);
        final confirmed = await _confirmInsecureHttp();
        if (!mounted || !confirmed) return;
        allowInsecureHttp = true;
        setState(() => _testing = true);
        result = await controller.testWebDavConnection(
          draft,
          allowInsecureHttp: true,
        );
      }
      if (!mounted) return;
      setState(() {
        _testing = false;
        _allowInsecureHttp = allowInsecureHttp;
        _testPassed = result == null;
        _testError = result;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testPassed = false;
        _testError = WebDavErrorCode.networkUnavailable;
      });
    }
  }

  Future<bool> _confirmInsecureHttp() async {
    final l10n = AppLocalizations.of(context);
    final result = await showSolidDialog<bool>(
      context: context,
      builder: (dialogContext) => SolidDialog(
        title: l10n.webdavHttpConfirmTitle,
        message: l10n.webdavHttpConfirmMessage,
        icon: Icons.warning_amber_rounded,
        tone: SolidDialogTone.warning,
        actions: <SolidDialogAction>[
          SolidDialogAction(
            label: l10n.actionCancel,
            onPressed: (context) => Navigator.of(context).pop(false),
          ),
          SolidDialogAction(
            label: l10n.webdavHttpConfirmAction,
            kind: SolidDialogActionKind.primary,
            onPressed: (context) => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _save() async {
    if (_busy || !_testPassed) return;
    final controller = KeyCaseScope.read(context);
    final draft = _draft();
    final result = WebDavConfigResult(
      draft: draft,
      allowInsecureHttp: _allowInsecureHttp,
    );
    if (!widget.saveToController) {
      Navigator.of(context).pop(result);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final saved = await controller.saveWebDavConnection(
      draft,
      allowInsecureHttp: _allowInsecureHttp,
    );
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(result);
      return;
    }
    setState(() {
      _saving = false;
      _saveError = controller.lastOperationError ?? KeyCaseError.webdavFailed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final error = _testError != null
        ? errorText(l10n, keyCaseErrorForWebDav(_testError!))
        : _saveError != null
        ? errorText(l10n, _saveError!)
        : null;
    final statusText = _testing
        ? l10n.webdavTesting
        : _testPassed
        ? l10n.webdavTestOk
        : l10n.webdavTestRequired;
    return PopScope(
      canPop: !_busy,
      child: SolidDialog(
        title: l10n.webdavConfigTitle,
        icon: Icons.cloud_sync_outlined,
        tone: SolidDialogTone.info,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              key: const ValueKey<String>('webdav_url'),
              controller: _url,
              enabled: !_busy,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: l10n.webdavServerUrl,
                hintText: l10n.webdavServerUrlHint,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.webdavAppFolderNote,
              style: theme.textTheme.bodySmall?.copyWith(
                color: kcSecondaryTextColor(context),
                height: 1.4,
              ),
            ),
            if (_looksHttp) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                l10n.webdavHttpWarning,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: kcSemantic(context, kcWarning),
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('webdav_username'),
              controller: _username,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: l10n.webdavUsername),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('webdav_password'),
              controller: _password,
              enabled: !_busy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: l10n.webdavPassword,
                helperText: widget.existing != null
                    ? l10n.webdavPasswordKeepHint
                    : null,
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            if (error != null)
              KcInlineError(error)
            else
              Text(
                statusText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _testPassed
                      ? kcSemantic(context, kcSuccess)
                      : kcMutedTextColor(context),
                  height: 1.4,
                ),
              ),
          ],
        ),
        actions: <SolidDialogAction>[
          SolidDialogAction(
            label: l10n.actionCancel,
            onPressed: _busy ? null : (context) => Navigator.of(context).pop(),
          ),
          SolidDialogAction(
            label: _testing ? l10n.webdavTesting : l10n.webdavTestConnection,
            onPressed: _busy || _url.text.trim().isEmpty
                ? null
                : (_) => _test(),
          ),
          SolidDialogAction(
            label: _saving ? l10n.loading : l10n.actionSave,
            kind: SolidDialogActionKind.primary,
            onPressed: _busy || !_testPassed ? null : (_) => _save(),
          ),
        ],
      ),
    );
  }
}
