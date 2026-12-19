import 'package:flutter/material.dart';

import '../common_widgets.dart';
import '../l10n/app_localizations.dart';
import 'icon_library_page.dart';
import 'settings_sections.dart';

/// 设置首页：按类别进入二级设置页。
///
/// 外观、安全、令牌与数据由 [KcSettingsRow] 打开各自的二级页；图标入口直接
/// 打开只读图标库。
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.onLock,
    required this.onOpenTrash,
    required this.onOpenSecurity,
  });

  final VoidCallback onLock;
  final VoidCallback onOpenTrash;
  final VoidCallback onOpenSecurity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return SafeArea(
      bottom: false,
      child: KcPage(
        child: Column(
          children: <Widget>[
            KcHeader(title: l10n.settingsTitle),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: <Widget>[
                  const SizedBox(height: 8),
                  KcCard(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: <Widget>[
                        KcSettingsRow(
                          key: const ValueKey<String>(
                            'settings_open_appearance',
                          ),
                          icon: Icons.palette_outlined,
                          title: l10n.settingsAppearance,
                          subtitle: l10n.settingsAppearanceDesc,
                          onTap: () =>
                              _open(context, const AppearanceSettingsPage()),
                        ),
                        const KcRowDivider(),
                        KcSettingsRow(
                          key: const ValueKey<String>('settings_open_security'),
                          icon: Icons.shield_outlined,
                          title: l10n.settingsSecurity,
                          subtitle: l10n.settingsSecurityDesc,
                          onTap: () => _open(
                            context,
                            SecuritySettingsPage(
                              onLock: onLock,
                              onOpenSecurity: onOpenSecurity,
                            ),
                          ),
                        ),
                        const KcRowDivider(),
                        KcSettingsRow(
                          key: const ValueKey<String>('settings_open_tokens'),
                          icon: Icons.pin_outlined,
                          title: l10n.settingsTokens,
                          subtitle: l10n.settingsTokensDesc,
                          onTap: () =>
                              _open(context, const TokenSettingsPage()),
                        ),
                        const KcRowDivider(),
                        KcSettingsRow(
                          key: const ValueKey<String>('settings_open_icons'),
                          icon: Icons.apps_rounded,
                          title: l10n.settingsIcons,
                          subtitle: l10n.settingsBrowseIconsDesc,
                          onTap: () => _open(context, const IconLibraryPage()),
                        ),
                        const KcRowDivider(),
                        KcSettingsRow(
                          key: const ValueKey<String>('settings_open_data'),
                          icon: Icons.inventory_2_outlined,
                          title: l10n.settingsDataBackup,
                          subtitle: l10n.settingsDataBackupDesc,
                          onTap: () => _open(
                            context,
                            DataBackupSettingsPage(onOpenTrash: onOpenTrash),
                          ),
                        ),
                        const KcRowDivider(),
                        KcSettingsRow(
                          key: const ValueKey<String>('settings_open_about'),
                          icon: Icons.info_outline_rounded,
                          title: l10n.settingsAbout,
                          subtitle: l10n.settingsAboutDesc,
                          onTap: () =>
                              _open(context, const AboutSettingsPage()),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }
}
