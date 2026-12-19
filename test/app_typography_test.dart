import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/app_theme.dart';
import 'package:keycase/app/app_typography.dart';
import 'package:keycase/app/models/models.dart';

void main() {
  test('界面主题沿用系统默认字体，保留字重设置', () {
    for (final brightness in Brightness.values) {
      final theme = buildKeyCaseTheme(
        brightness: brightness,
        preferences: const AppPreferences(),
      );
      final systemTheme = ThemeData(brightness: brightness, useMaterial3: true);

      expect(
        theme.textTheme.bodyMedium?.fontFamily,
        systemTheme.textTheme.bodyMedium?.fontFamily,
      );
      expect(theme.textTheme.bodyMedium?.fontFamily, isNot(kcCodeFontFamily));
      expect(theme.textTheme.headlineMedium?.fontWeight, FontWeight.w800);
    }
    expect(kcCodeFontFamily, 'KeyCaseCode');
  });

  testWidgets('验证码只打包精简的 JetBrains Mono 子集与许可证', (tester) async {
    final regular = await rootBundle.load(
      'assets/fonts/JetBrainsMono-Regular.ttf',
    );
    final bold = await rootBundle.load('assets/fonts/JetBrainsMono-Bold.ttf');
    final license = await rootBundle.loadString(
      'assets/fonts/JetBrainsMono-OFL.txt',
    );

    expect(regular.lengthInBytes, lessThan(25 * 1024));
    expect(bold.lengthInBytes, lessThan(25 * 1024));
    expect(license, contains('SIL OPEN FONT LICENSE'));
  });
}
