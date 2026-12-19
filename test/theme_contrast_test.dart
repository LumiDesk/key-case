import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/app_theme.dart';
import 'package:keycase/app/models/models.dart';

void main() {
  test('预设与自定义主色在浅色/深色主题都满足正文对比度', () {
    final preferences = <AppPreferences>[
      for (var i = 0; i < kcAccentPresets.length; i++)
        AppPreferences(colorMode: ThemeColorMode.preset, presetIndex: i),
      for (final value in <int>[0xFFFFFFFF, 0xFF000000, 0xFF808080, 0xFFAAAA00])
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
        final primary = theme.colorScheme.primary;
        final surface = kcContentSurfaceColor(brightness);
        expect(
          kcContrastRatio(primary, surface),
          greaterThanOrEqualTo(4.5),
          reason: '$brightness $item',
        );
        expect(
          kcContrastRatio(theme.colorScheme.onPrimary, primary),
          greaterThanOrEqualTo(4.5),
          reason: '$brightness $item',
        );
      }
    }
  });

  test('黑白前景选择使用实际对比度而不是固定阈值', () {
    for (final color in <Color>[
      const Color(0xFF808080),
      const Color(0xFFAAAA00),
      const Color(0xFFE84D6A),
    ]) {
      final foreground = kcOnColor(color);
      expect(kcContrastRatio(foreground, color), greaterThanOrEqualTo(4.5));
    }
  });

  test('开关选中态始终使用白色圆点并保持足够对比度', () {
    final preferences = <AppPreferences>[
      const AppPreferences(colorMode: ThemeColorMode.system),
      for (var i = 0; i < kcAccentPresets.length; i++)
        AppPreferences(colorMode: ThemeColorMode.preset, presetIndex: i),
      for (final value in <int>[
        0xFFFFFFFF,
        0xFF000000,
        0xFF808080,
        0xFFAAAA00,
        0xFF2563EB,
      ])
        AppPreferences(
          colorMode: ThemeColorMode.custom,
          customColorValue: value,
        ),
    ];
    const selected = <WidgetState>{WidgetState.selected};
    for (final brightness in Brightness.values) {
      for (final item in preferences) {
        final theme = buildKeyCaseTheme(
          brightness: brightness,
          preferences: item,
        );
        final thumb = theme.switchTheme.thumbColor?.resolve(selected);
        final track = theme.switchTheme.trackColor?.resolve(selected);

        expect(thumb, const Color(0xFFFFFFFF), reason: '$brightness $item');
        expect(track, isNotNull, reason: '$brightness $item');
        expect(
          kcContrastRatio(thumb!, track!),
          greaterThanOrEqualTo(3),
          reason: '$brightness $item',
        );
        expect(
          kcContrastRatio(track, kcContentSurfaceColor(brightness)),
          greaterThanOrEqualTo(3),
          reason: '$brightness $item',
        );
      }
    }
  });
}
