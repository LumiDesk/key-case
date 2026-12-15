/// 设备偏好。
///
/// 全部是「这台设备怎么显示/怎么锁」这类设置，与保险库内容无关：
/// 导入别人的备份不会覆盖它们，它们也不会进入加密备份。
library;

enum ThemeModePreference { system, light, dark }

/// 主题色来源。system = 跟随 Android 动态色；preset = 内置色板；custom = 用户调色。
enum ThemeColorMode { system, preset, custom }

/// 验证码分组方式：自动按位数、固定 3 位/4 位、不分组。
enum CodeGrouping { auto, three, four, none }

/// 验证码换码动效：关闭（直接替换）、飘散、滚动。
enum CodeAnimation { off, dust, roll }

/// 应用字体来源。内置字体随安装包提供，系统字体跟随 Android。
enum AppFontPreference { bundled, system }

class AppPreferences {
  const AppPreferences({
    this.themeMode = ThemeModePreference.system,
    this.fontPreference = AppFontPreference.bundled,
    this.colorMode = ThemeColorMode.preset,
    this.presetIndex = 0,
    this.customColorValue = 0xFF2563EB,
    this.showTokenCodes = true,
    this.showNextToken = false,
    this.secureScreen = true,
    this.clipboardAutoClear = true,
    this.autoLockSeconds = 0,
    this.codeGrouping = CodeGrouping.auto,
    this.codeAnimation = CodeAnimation.dust,
    this.languageCode = '',
    this.biometricEnabled = false,
    this.autoSnapshot = false,
    this.backupTreeUri = '',
    this.backupFolderName = '',
    this.lastBackupAt = 0,
  });

  final ThemeModePreference themeMode;
  final AppFontPreference fontPreference;
  final ThemeColorMode colorMode;
  final int presetIndex;

  /// ARGB 整数；只在 colorMode == custom 时生效。
  final int customColorValue;
  final bool showTokenCodes;
  final bool showNextToken;

  /// 防止截屏/录屏（FLAG_SECURE）。
  final bool secureScreen;

  /// 复制密码/验证码后是否在 60 秒后自动清除剪贴板。
  final bool clipboardAutoClear;

  /// 进入后台后多久锁定：0 = 立即，负数 = 从不。
  final int autoLockSeconds;
  final CodeGrouping codeGrouping;

  /// 换码时的数字过渡效果，见 [CodeAnimation]。
  final CodeAnimation codeAnimation;

  /// 空串 = 跟随系统语言；否则是 zh / en。
  final String languageCode;

  /// 仅表示用户是否启用过生物识别解锁；真正的密钥在 Android Keystore。
  final bool biometricEnabled;

  /// 每次保存后写一份加密快照到用户选定的备份目录（保留最近 10 份）。
  final bool autoSnapshot;

  /// SAF 目录 URI 与显示名；空串表示还没选过目录。
  final String backupTreeUri;
  final String backupFolderName;

  /// 上次成功备份的时间（毫秒时间戳，0 表示从未备份）。
  final int lastBackupAt;

  AppPreferences copyWith({
    ThemeModePreference? themeMode,
    AppFontPreference? fontPreference,
    ThemeColorMode? colorMode,
    int? presetIndex,
    int? customColorValue,
    bool? showTokenCodes,
    bool? showNextToken,
    bool? secureScreen,
    bool? clipboardAutoClear,
    int? autoLockSeconds,
    CodeGrouping? codeGrouping,
    CodeAnimation? codeAnimation,
    String? languageCode,
    bool? biometricEnabled,
    bool? autoSnapshot,
    String? backupTreeUri,
    String? backupFolderName,
    int? lastBackupAt,
  }) {
    return AppPreferences(
      themeMode: themeMode ?? this.themeMode,
      fontPreference: fontPreference ?? this.fontPreference,
      colorMode: colorMode ?? this.colorMode,
      presetIndex: presetIndex ?? this.presetIndex,
      customColorValue: customColorValue ?? this.customColorValue,
      showTokenCodes: showTokenCodes ?? this.showTokenCodes,
      showNextToken: showNextToken ?? this.showNextToken,
      secureScreen: secureScreen ?? this.secureScreen,
      clipboardAutoClear: clipboardAutoClear ?? this.clipboardAutoClear,
      autoLockSeconds: autoLockSeconds ?? this.autoLockSeconds,
      codeGrouping: codeGrouping ?? this.codeGrouping,
      codeAnimation: codeAnimation ?? this.codeAnimation,
      languageCode: languageCode ?? this.languageCode,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      autoSnapshot: autoSnapshot ?? this.autoSnapshot,
      backupTreeUri: backupTreeUri ?? this.backupTreeUri,
      backupFolderName: backupFolderName ?? this.backupFolderName,
      lastBackupAt: lastBackupAt ?? this.lastBackupAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'themeMode': themeMode.name,
    'fontPreference': fontPreference.name,
    'colorMode': colorMode.name,
    'presetIndex': presetIndex,
    'customColorValue': customColorValue,
    'showTokenCodes': showTokenCodes,
    'showNextToken': showNextToken,
    'secureScreen': secureScreen,
    'clipboardAutoClear': clipboardAutoClear,
    'autoLockSeconds': autoLockSeconds,
    'codeGrouping': codeGrouping.name,
    'codeAnimation': codeAnimation.name,
    'languageCode': languageCode,
    'biometricEnabled': biometricEnabled,
    'autoSnapshot': autoSnapshot,
    'backupTreeUri': backupTreeUri,
    'backupFolderName': backupFolderName,
    'lastBackupAt': lastBackupAt,
  };

  factory AppPreferences.fromJson(Map<String, Object?> json) {
    return AppPreferences(
      themeMode: ThemeModePreference.values.firstWhere(
        (value) => value.name == json['themeMode'],
        orElse: () => ThemeModePreference.system,
      ),
      fontPreference: AppFontPreference.values.firstWhere(
        (value) => value.name == json['fontPreference'],
        orElse: () => AppFontPreference.bundled,
      ),
      colorMode: ThemeColorMode.values.firstWhere(
        (value) => value.name == json['colorMode'],
        orElse: () => ThemeColorMode.preset,
      ),
      presetIndex: (json['presetIndex'] as num?)?.toInt() ?? 0,
      customColorValue:
          (json['customColorValue'] as num?)?.toInt() ?? 0xFF2563EB,
      showTokenCodes: json['showTokenCodes'] as bool? ?? true,
      showNextToken: json['showNextToken'] as bool? ?? false,
      secureScreen: json['secureScreen'] as bool? ?? true,
      clipboardAutoClear: json['clipboardAutoClear'] as bool? ?? true,
      autoLockSeconds: (json['autoLockSeconds'] as num?)?.toInt() ?? 0,
      codeGrouping: CodeGrouping.values.firstWhere(
        (value) => value.name == json['codeGrouping'],
        orElse: () => CodeGrouping.auto,
      ),
      codeAnimation: CodeAnimation.values.firstWhere(
        (value) => value.name == json['codeAnimation'],
        orElse: () => CodeAnimation.dust,
      ),
      languageCode: json['languageCode'] as String? ?? '',
      biometricEnabled: json['biometricEnabled'] as bool? ?? false,
      autoSnapshot: json['autoSnapshot'] as bool? ?? false,
      backupTreeUri: json['backupTreeUri'] as String? ?? '',
      backupFolderName: json['backupFolderName'] as String? ?? '',
      lastBackupAt: (json['lastBackupAt'] as num?)?.toInt() ?? 0,
    );
  }
}
