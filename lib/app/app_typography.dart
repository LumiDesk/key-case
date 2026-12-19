import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'logging/app_logger.dart';

/// 验证码专用字体家族名。
///
/// 资源是 JetBrains Mono 的子集，只覆盖空格、数字与大写字母；界面文字不指定
/// 字体家族，跟随 Android 系统字体。
const String kcCodeFontFamily = 'KeyCaseCode';
const String _fontLicenseAsset = 'assets/fonts/JetBrainsMono-OFL.txt';

/// 给局部文字指定字重；验证码字体提供 Regular 与 Bold 两个静态字重。
TextStyle kcFontWeightStyle(FontWeight weight, {TextStyle? base}) =>
    (base ?? const TextStyle()).copyWith(fontWeight: weight);

/// 把随应用分发的字体许可证登记到设置页的“开源许可证”。
void registerBundledFontLicense() {
  LicenseRegistry.addLicense(() async* {
    try {
      final text = await rootBundle.loadString(_fontLicenseAsset);
      yield LicenseEntryWithLineBreaks(<String>['JetBrains Mono'], text);
    } catch (error) {
      AppLogger.warn('bundled font license missing: $error');
    }
  });
}
