import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'logging/app_logger.dart';

/// 随应用打包的 IBM Plex Sans SC 在 Flutter 资源清单里的家族名。
const String kcBundledFontFamily = 'KeyCasePlex';
const String kcCodeFontFamily = 'KeyCasePlexMono';
const String _fontLicenseAsset = 'assets/fonts/LICENSE-IBMPlex.txt';

/// 给局部文字指定字重；内置字体注册了 Regular 与 Bold 两个静态字重。
TextStyle kcFontWeightStyle(FontWeight weight, {TextStyle? base}) =>
    (base ?? const TextStyle()).copyWith(fontWeight: weight);

/// 把随应用分发的字体许可证登记到设置页的“开源许可证”。
void registerBundledFontLicense() {
  LicenseRegistry.addLicense(() async* {
    try {
      final text = await rootBundle.loadString(_fontLicenseAsset);
      yield LicenseEntryWithLineBreaks(<String>['IBM Plex Sans SC'], text);
      yield LicenseEntryWithLineBreaks(<String>['IBM Plex Mono'], text);
    } catch (error) {
      AppLogger.warn('bundled font license missing: $error');
    }
  });
}
