import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/app_theme.dart';
import 'package:keycase/app/app_typography.dart';
import 'package:keycase/app/models/models.dart';

void main() {
  test('内置字体主题使用 IBM Plex Sans SC', () {
    final theme = buildKeyCaseTheme(
      brightness: Brightness.light,
      preferences: const AppPreferences(),
    );

    expect(theme.textTheme.bodyMedium?.fontFamily, kcBundledFontFamily);
    expect(theme.textTheme.headlineMedium?.fontWeight, FontWeight.w800);
  });

  test('系统字体主题不指定内置字体家族', () {
    final theme = buildKeyCaseTheme(
      brightness: Brightness.light,
      preferences: const AppPreferences(
        fontPreference: AppFontPreference.system,
      ),
    );

    expect(theme.textTheme.bodyMedium?.fontFamily, isNot(kcBundledFontFamily));
  });
}
