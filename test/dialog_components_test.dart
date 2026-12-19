import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/app_theme.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/l10n/app_localizations.dart';
import 'package:keycase/pages/sheets.dart';
import 'package:solid_dialog/solid_dialog.dart';

Future<BuildContext> pumpDialogHost(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
  AppPreferences preferences = const AppPreferences(),
}) async {
  late BuildContext pageContext;
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: buildKeyCaseTheme(
        brightness: brightness,
        preferences: preferences,
      ),
      home: Builder(
        builder: (context) {
          pageContext = context;
          return const Scaffold(body: SizedBox.expand());
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return pageContext;
}

void main() {
  test('SolidDialog 主题全部来自 KeyCase 令牌并能满足正文对比度', () {
    final preferences = <AppPreferences>[
      const AppPreferences(colorMode: ThemeColorMode.system),
      for (var i = 0; i < kcAccentPresets.length; i++)
        AppPreferences(colorMode: ThemeColorMode.preset, presetIndex: i),
      for (final value in <int>[0xFFFFFFFF, 0xFFAAAA00, 0xFF2563EB])
        AppPreferences(
          colorMode: ThemeColorMode.custom,
          customColorValue: value,
        ),
    ];
    for (final brightness in Brightness.values) {
      for (final item in preferences) {
        final theme = buildKeyCaseTheme(
          brightness: brightness,
          preferences: item,
        );
        final extension = theme.extension<SolidDialogThemeData>();
        expect(extension, isNotNull);
        expect(extension!.surfaceColor, kcElevatedSurfaceColor(brightness));
        expect(extension.warningColor, kcSemanticFor(brightness, kcWarning));
        expect(extension.dangerColor, kcSemanticFor(brightness, kcDanger));
        expect(extension.panelBorderRadius?.topLeft.x, kcRadiusXl);
        expect(extension.actionBorderRadius?.topLeft.x, kcRadiusMd);
        expect(
          kcContrastRatio(
            extension.messageStyle!.color!,
            extension.surfaceColor!,
          ),
          greaterThanOrEqualTo(4.5),
          reason: '$brightness $item',
        );
        expect(
          kcContrastRatio(
            kcOnColor(extension.dangerColor!),
            extension.dangerColor!,
          ),
          greaterThanOrEqualTo(4.5),
          reason: '$brightness $item',
        );
      }
    }
  });

  testWidgets('showKcInfo 使用 SolidDialog 并由关闭按钮返回', (tester) async {
    final context = await pumpDialogHost(tester);
    final future = showKcInfo(context: context, title: '隐私说明', message: '测试说明');
    await tester.pumpAndSettle();

    expect(find.byType(SolidDialog), findsOneWidget);
    expect(find.text('隐私说明'), findsOneWidget);
    expect(find.text('测试说明'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await future;
    expect(find.byType(SolidDialog), findsNothing);
  });

  testWidgets('showKcConfirm 取消为 false，破坏性确认有可读前景并返回 true', (tester) async {
    final context = await pumpDialogHost(tester);

    final cancelled = showKcConfirm(
      context: context,
      title: '删除？',
      message: '不可恢复',
      confirmLabel: '删除',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await cancelled, isFalse);

    final confirmed = showKcConfirm(
      context: context,
      title: '删除？',
      message: '不可恢复',
      confirmLabel: '删除',
      destructive: true,
    );
    await tester.pumpAndSettle();
    final label = tester.renderObject<RenderParagraph>(find.text('删除').last);
    expect(
      label.text.style?.color,
      kcOnColor(kcSemanticFor(Brightness.light, kcDanger)),
    );
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(await confirmed, isTrue);

    final darkContext = await pumpDialogHost(
      tester,
      brightness: Brightness.dark,
      preferences: const AppPreferences(colorMode: ThemeColorMode.system),
    );
    final darkConfirmed = showKcConfirm(
      context: darkContext,
      title: '删除？',
      message: '不可恢复',
      confirmLabel: '删除',
      destructive: true,
    );
    await tester.pumpAndSettle();
    final darkLabel = tester.renderObject<RenderParagraph>(
      find.text('删除').last,
    );
    expect(
      darkLabel.text.style?.color,
      kcOnColor(kcSemanticFor(Brightness.dark, kcDanger)),
    );
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(await darkConfirmed, isTrue);
  });

  testWidgets('showKcTextInput 保留原始文本，支持密码隐藏与多行', (tester) async {
    final context = await pumpDialogHost(tester);

    final raw = showKcTextInput(
      context: context,
      title: '计数器',
      initialValue: '  1024 ',
      hint: '计数器',
      keyboardType: TextInputType.number,
    );
    await tester.pumpAndSettle();
    final single = tester.widget<TextField>(
      find.descendant(
        of: find.byType(SolidDialog),
        matching: find.byType(TextField),
      ),
    );
    expect(single.maxLines, 1);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(await raw, '  1024 ');

    final secret = showKcTextInput(
      context: context,
      title: '导入加密备份',
      hint: '备份的主密码',
      obscure: true,
    );
    await tester.pumpAndSettle();
    final secretField = tester.widget<TextField>(
      find.descendant(
        of: find.byType(SolidDialog),
        matching: find.byType(TextField),
      ),
    );
    expect(secretField.obscureText, isTrue);
    expect(secretField.enableSuggestions, isFalse);
    await tester.enterText(find.byType(TextField), ' pass phrase ');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(await secret, ' pass phrase ');

    final multiline = showKcTextInput(
      context: context,
      title: '迁移链接',
      hint: 'otpauth-migration://…',
      maxLines: 2,
    );
    await tester.pumpAndSettle();
    final multilineField = tester.widget<TextField>(
      find.descendant(
        of: find.byType(SolidDialog),
        matching: find.byType(TextField),
      ),
    );
    expect(multilineField.maxLines, 2);
    expect(multilineField.obscureText, isFalse);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await multiline, isNull);
  });
}
