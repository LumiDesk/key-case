import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/app_theme.dart';
import 'package:keycase/app/app_typography.dart';
import 'package:keycase/app/models/models.dart';

void main() {
  test('内置字体为主题字重设置可变字体轴', () {
    final theme = buildKeyCaseTheme(
      brightness: Brightness.light,
      preferences: const AppPreferences(),
    );

    expect(theme.textTheme.bodyMedium?.fontFamily, kcBundledFontFamily);
    expect(
      theme.extension<KcFontTheme>()?.preference,
      AppFontPreference.bundled,
    );
    expect(theme.textTheme.headlineMedium?.fontVariations?.single.axis, 'wght');
    expect(theme.textTheme.headlineMedium?.fontVariations?.single.value, 800);
  });

  test('系统字体主题不附加字体家族与可变字体轴', () {
    final theme = buildKeyCaseTheme(
      brightness: Brightness.light,
      preferences: const AppPreferences(
        fontPreference: AppFontPreference.system,
      ),
    );

    expect(theme.textTheme.bodyMedium?.fontFamily, isNot(kcBundledFontFamily));
    expect(
      theme.extension<KcFontTheme>()?.preference,
      AppFontPreference.system,
    );
    expect(theme.textTheme.headlineMedium?.fontVariations, isNull);
  });
}
