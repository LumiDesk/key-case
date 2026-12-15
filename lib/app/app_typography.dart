import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'logging/app_logger.dart';
import 'models/models.dart';

/// 随应用打包的 Noto Sans SC 可变字体在 Flutter 资源清单里的家族名。
const String kcBundledFontFamily = 'KeyCaseSans';
const String _fontLicenseAsset = 'assets/fonts/LICENSE-NotoSansSC.txt';

List<FontVariation>? kcFontVariationsFor(
  AppFontPreference preference,
  FontWeight weight,
) {
  if (preference != AppFontPreference.bundled) return null;
  return <FontVariation>[FontVariation('wght', weight.value.toDouble())];
}

/// 给局部显式指定的字重补上可变字体轴；系统字体不附加字体轴。
TextStyle kcFontWeightStyle(
  BuildContext context,
  FontWeight weight, {
  TextStyle? base,
}) {
  final preference =
      Theme.of(context).extension<KcFontTheme>()?.preference ??
      AppFontPreference.bundled;
  return (base ?? const TextStyle()).copyWith(
    fontWeight: weight,
    fontVariations: kcFontVariationsFor(preference, weight),
  );
}

TextTheme applyKcFontVariations(TextTheme theme, AppFontPreference preference) {
  TextStyle? styled(TextStyle? style) {
    if (style == null || preference != AppFontPreference.bundled) return style;
    final weight = style.fontWeight ?? FontWeight.w400;
    return style.copyWith(
      fontVariations: kcFontVariationsFor(preference, weight),
    );
  }

  return theme.copyWith(
    displayLarge: styled(theme.displayLarge),
    displayMedium: styled(theme.displayMedium),
    displaySmall: styled(theme.displaySmall),
    headlineLarge: styled(theme.headlineLarge),
    headlineMedium: styled(theme.headlineMedium),
    headlineSmall: styled(theme.headlineSmall),
    titleLarge: styled(theme.titleLarge),
    titleMedium: styled(theme.titleMedium),
    titleSmall: styled(theme.titleSmall),
    bodyLarge: styled(theme.bodyLarge),
    bodyMedium: styled(theme.bodyMedium),
    bodySmall: styled(theme.bodySmall),
    labelLarge: styled(theme.labelLarge),
    labelMedium: styled(theme.labelMedium),
    labelSmall: styled(theme.labelSmall),
  );
}

/// 把随应用分发的字体许可证登记到设置页的“开源许可证”。
void registerBundledFontLicense() {
  LicenseRegistry.addLicense(() async* {
    try {
      final text = await rootBundle.loadString(_fontLicenseAsset);
      yield LicenseEntryWithLineBreaks(<String>['Noto Sans SC'], text);
    } catch (error) {
      AppLogger.warn('bundled font license missing: $error');
    }
  });
}

@immutable
class KcFontTheme extends ThemeExtension<KcFontTheme> {
  const KcFontTheme({required this.preference});

  final AppFontPreference preference;

  @override
  KcFontTheme copyWith({AppFontPreference? preference}) {
    return KcFontTheme(preference: preference ?? this.preference);
  }

  @override
  KcFontTheme lerp(KcFontTheme? other, double t) {
    if (other == null) return this;
    return t < 0.5 ? this : other;
  }
}
