import 'dart:convert';
import 'dart:io';

import '../crypto/random.dart';

/// WebDAV 错误的稳定分类。它只携带原因码，不携带 URL、响应正文或账号。
enum WebDavErrorCode {
  invalidUrl,
  insecureUrlNotAllowed,
  insecureHttpNotConfirmed,
  invalidCredentials,
  notConfigured,
  credentialsUnavailable,
  unauthorized,
  forbidden,
  notFound,
  methodNotAllowed,
  conflict,
  preconditionFailed,
  rateLimited,
  serverError,
  redirected,
  networkUnavailable,
  timeout,
  tlsFailed,
  responseTooLarge,
  invalidResponse,
  notABackup,
  cancelled,
  busy,
}

extension WebDavErrorCodeX on WebDavErrorCode {
  /// 网络/服务端瞬时故障可在后续自然触发点重试；认证和配置问题进入暂停态。
  bool get retryable => switch (this) {
    WebDavErrorCode.networkUnavailable ||
    WebDavErrorCode.timeout ||
    WebDavErrorCode.rateLimited ||
    WebDavErrorCode.serverError => true,
    _ => false,
  };
}

class WebDavException implements Exception {
  const WebDavException(this.code);

  final WebDavErrorCode code;

  bool get retryable => code.retryable;

  @override
  String toString() => 'WebDavException(${code.name})';
}

WebDavErrorCode? webDavErrorCodeFromName(String name) {
  for (final value in WebDavErrorCode.values) {
    if (value.name == name) return value;
  }
  return null;
}

/// WebDAV 集合地址与私网 HTTP 策略。
class WebDavEndpoint {
  const WebDavEndpoint._();

  static const String folderName = 'KeyCase';

  /// 规范化集合 URL：校验 scheme/host/userinfo/query/fragment，保留路径层级与
  /// 各段的百分号编码语义，并保证路径以 `/` 结束。
  static Uri normalize(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || RegExp(r'\s').hasMatch(trimmed)) {
      throw const WebDavException(WebDavErrorCode.invalidUrl);
    }
    final Uri parsed;
    try {
      parsed = Uri.parse(trimmed);
    } on FormatException {
      throw const WebDavException(WebDavErrorCode.invalidUrl);
    }
    final scheme = parsed.scheme.toLowerCase();
    final validScheme = scheme == 'https' || scheme == 'http';
    if (!validScheme ||
        !parsed.hasAuthority ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty ||
        parsed.hasQuery ||
        parsed.hasFragment) {
      throw const WebDavException(WebDavErrorCode.invalidUrl);
    }
    if (scheme == 'http' && !isPrivateOrLocalHost(parsed.host)) {
      throw const WebDavException(WebDavErrorCode.insecureUrlNotAllowed);
    }
    final segments = List<String>.from(parsed.pathSegments);
    while (segments.isNotEmpty && segments.last.isEmpty) {
      segments.removeLast();
    }
    if (segments.isEmpty) {
      return Uri(
        scheme: scheme,
        host: parsed.host.toLowerCase(),
        port: parsed.hasPort ? parsed.port : null,
        path: '/',
      );
    }
    return Uri(
      scheme: scheme,
      host: parsed.host.toLowerCase(),
      port: parsed.hasPort ? parsed.port : null,
      pathSegments: <String>[...segments, ''],
    );
  }

  static void validateTransport(
    Uri normalized, {
    required bool allowInsecureHttp,
  }) {
    if (normalized.scheme == 'https') return;
    if (normalized.scheme != 'http') {
      throw const WebDavException(WebDavErrorCode.invalidUrl);
    }
    if (!isPrivateOrLocalHost(normalized.host)) {
      throw const WebDavException(WebDavErrorCode.insecureUrlNotAllowed);
    }
    if (!allowInsecureHttp) {
      throw const WebDavException(WebDavErrorCode.insecureHttpNotConfirmed);
    }
  }

  /// 只按主机名或字面 IP 判断，绝不通过 DNS 解析“看起来是内网”的普通域名。
  static bool isPrivateOrLocalHost(String host) {
    var value = host.toLowerCase();
    if (value.startsWith('[') && value.endsWith(']')) {
      value = value.substring(1, value.length - 1);
    }
    if (value.endsWith('.')) {
      value = value.substring(0, value.length - 1);
    }
    if (value == 'localhost' ||
        value.endsWith('.localhost') ||
        value.endsWith('.local') ||
        value.endsWith('.home.arpa')) {
      return true;
    }
    final address = InternetAddress.tryParse(value);
    if (address == null) return false;
    final bytes = address.rawAddress;
    if (bytes.length == 4) return _isPrivateIpv4(bytes);
    if (bytes.length != 16) return false;

    // ::ffff:a.b.c.d（IPv4-mapped IPv6）按嵌入的 IPv4 判断。
    var mapped = true;
    for (var i = 0; i < 10; i++) {
      if (bytes[i] != 0) mapped = false;
    }
    if (mapped && bytes[10] == 0xff && bytes[11] == 0xff) {
      return _isPrivateIpv4(bytes.sublist(12));
    }
    var loopback = true;
    for (var i = 0; i < 15; i++) {
      if (bytes[i] != 0) loopback = false;
    }
    if (loopback && bytes[15] == 1) return true;
    // fc00::/7（唯一本地）
    if ((bytes[0] & 0xfe) == 0xfc) return true;
    // fe80::/10（链路本地）
    if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
    return false;
  }

  static bool _isPrivateIpv4(List<int> b) {
    if (b.length != 4) return false;
    final a = b[0];
    final second = b[1];
    return a == 127 ||
        a == 10 ||
        (a == 172 && second >= 16 && second <= 31) ||
        (a == 192 && second == 168) ||
        (a == 169 && second == 254) ||
        (a == 100 && second >= 64 && second <= 127);
  }

  static Uri folderUri(Uri normalizedBase) =>
      childUri(normalizedBase, folderName, directory: true);

  static Uri childUri(
    Uri normalizedCollection,
    String name, {
    bool directory = false,
  }) {
    final segments = List<String>.from(normalizedCollection.pathSegments);
    while (segments.isNotEmpty && segments.last.isEmpty) {
      segments.removeLast();
    }
    segments.add(name);
    if (directory) segments.add('');
    return Uri(
      scheme: normalizedCollection.scheme,
      host: normalizedCollection.host,
      port: normalizedCollection.hasPort ? normalizedCollection.port : null,
      pathSegments: segments,
    );
  }
}

/// 一次配置的临时草稿。password 为 null 表示编辑已有配置时沿用已保存密码。
class WebDavDraft {
  const WebDavDraft({required this.url, required this.username, this.password});

  final String url;
  final String username;
  final String? password;

  @override
  String toString() =>
      'WebDavDraft(url: $url, username: <redacted>, password: <redacted>)';
}

/// 已保存/正在使用的 WebDAV 连接。只在内存与 Keystore 密文中存在。
class WebDavConnection {
  const WebDavConnection({
    required this.baseUri,
    required this.username,
    required this.password,
    this.allowInsecureHttp = false,
  });

  final Uri baseUri;
  final String username;
  final String password;
  final bool allowInsecureHttp;

  Uri get folderUri => WebDavEndpoint.folderUri(baseUri);

  String get hostSummary {
    final host = baseUri.host;
    final defaultPort = baseUri.scheme == 'https' ? 443 : 80;
    return baseUri.hasPort && baseUri.port != defaultPort
        ? '$host:${baseUri.port}'
        : host;
  }

  WebDavConnection copyWith({
    Uri? baseUri,
    String? username,
    String? password,
    bool? allowInsecureHttp,
  }) {
    return WebDavConnection(
      baseUri: baseUri ?? this.baseUri,
      username: username ?? this.username,
      password: password ?? this.password,
      allowInsecureHttp: allowInsecureHttp ?? this.allowInsecureHttp,
    );
  }

  String encodeSecret() => jsonEncode(<String, Object?>{
    'version': 1,
    'url': baseUri.toString(),
    'username': username,
    'password': password,
    'allowInsecureHttp': allowInsecureHttp,
  });

  static WebDavConnection decodeSecret(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('invalid WebDAV credential blob');
    }
    if (decoded is! Map) {
      throw const FormatException('invalid WebDAV credential blob');
    }
    final map = decoded.cast<String, Object?>();
    if (map['version'] != 1) {
      throw const FormatException('unsupported WebDAV credential version');
    }
    final url = map['url'];
    final username = map['username'];
    final password = map['password'];
    final allow = map['allowInsecureHttp'];
    if (url is! String ||
        username is! String ||
        password is! String ||
        allow is! bool) {
      throw const FormatException('invalid WebDAV credential fields');
    }
    try {
      final base = WebDavEndpoint.normalize(url);
      WebDavEndpoint.validateTransport(base, allowInsecureHttp: allow);
      validateCredentials(username, password);
      return WebDavConnection(
        baseUri: base,
        username: username,
        password: password,
        allowInsecureHttp: allow,
      );
    } on WebDavException {
      throw const FormatException('invalid WebDAV credential fields');
    }
  }

  static void validateCredentials(String username, String password) {
    if (username.isEmpty ||
        password.isEmpty ||
        username.contains(':') ||
        username.codeUnits.any(_isControl) ||
        password.codeUnits.any(_isControl)) {
      throw const WebDavException(WebDavErrorCode.invalidCredentials);
    }
  }

  static bool _isControl(int codeUnit) => codeUnit < 0x20 || codeUnit == 0x7f;

  @override
  String toString() =>
      'WebDavConnection(baseUri: $baseUri, username: <redacted>, '
      'password: <redacted>)';
}

class WebDavRemoteBackup {
  const WebDavRemoteBackup({
    required this.name,
    required this.createdAt,
    required this.sizeBytes,
    required this.automatic,
    this.scope,
  });

  final String name;
  final DateTime createdAt;
  final int sizeBytes;
  final bool automatic;
  final String? scope;
}

class WebDavUploadResult {
  const WebDavUploadResult({
    required this.fileName,
    required this.uploadedAt,
    this.cleanupWarning = false,
  });

  final String fileName;
  final DateTime uploadedAt;
  final bool cleanupWarning;
}

enum WebDavUploadKind { automatic, manual }

final RegExp _manualBackupPattern = RegExp(
  r'^keycase-manual-(\d{8}-\d{6}-\d{3})-([0-9a-f]{8})\.kcbak$',
);
final RegExp _automaticBackupPattern = RegExp(
  r'^keycase-auto-([0-9a-f]{8})-(\d{8}-\d{6}-\d{3})-([0-9a-f]{8})\.kcbak$',
);
final RegExp _scopePattern = RegExp(r'^[0-9a-f]{8}$');

String generateWebDavBackupScope() =>
    randomBytes(4).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

String generateWebDavFileSuffix() =>
    randomBytes(4).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

String formatWebDavStamp(DateTime time) {
  final utc = time.toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  String three(int value) => value.toString().padLeft(3, '0');
  return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}'
      '${two(utc.day)}-${two(utc.hour)}${two(utc.minute)}'
      '${two(utc.second)}-${three(utc.millisecond)}';
}

String buildManualWebDavBackupName(DateTime time, String suffix) =>
    'keycase-manual-${formatWebDavStamp(time)}-$suffix.kcbak';

String buildAutomaticWebDavBackupName(
  String scope,
  DateTime time,
  String suffix,
) {
  if (!_scopePattern.hasMatch(scope)) {
    throw const WebDavException(WebDavErrorCode.invalidUrl);
  }
  return 'keycase-auto-$scope-${formatWebDavStamp(time)}-$suffix.kcbak';
}

DateTime? _parseWebDavStamp(String value) {
  final match = RegExp(r'^(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})-(\d{3})$')
      .firstMatch(value);
  if (match == null) return null;
  final parts = <int>[for (var i = 1; i <= 7; i++) int.parse(match.group(i)!)];
  final time = DateTime.utc(
    parts[0],
    parts[1],
    parts[2],
    parts[3],
    parts[4],
    parts[5],
    parts[6],
  );
  if (time.year != parts[0] ||
      time.month != parts[1] ||
      time.day != parts[2] ||
      time.hour != parts[3] ||
      time.minute != parts[4] ||
      time.second != parts[5] ||
      time.millisecond != parts[6]) {
    return null;
  }
  return time;
}

WebDavRemoteBackup? parseWebDavRemoteBackupName(
  String name, {
  int sizeBytes = 0,
}) {
  final automatic = _automaticBackupPattern.firstMatch(name);
  if (automatic != null) {
    final createdAt = _parseWebDavStamp(automatic.group(2)!);
    if (createdAt == null) return null;
    return WebDavRemoteBackup(
      name: name,
      createdAt: createdAt,
      sizeBytes: sizeBytes,
      automatic: true,
      scope: automatic.group(1),
    );
  }
  final manual = _manualBackupPattern.firstMatch(name);
  if (manual != null) {
    final createdAt = _parseWebDavStamp(manual.group(1)!);
    if (createdAt == null) return null;
    return WebDavRemoteBackup(
      name: name,
      createdAt: createdAt,
      sizeBytes: sizeBytes,
      automatic: false,
    );
  }
  return null;
}

List<WebDavRemoteBackup> sortWebDavBackups(
  Iterable<WebDavRemoteBackup> backups,
) {
  final sorted = List<WebDavRemoteBackup>.from(backups);
  sorted.sort((a, b) {
    final byTime = b.createdAt.compareTo(a.createdAt);
    return byTime != 0 ? byTime : b.name.compareTo(a.name);
  });
  return sorted;
}

/// 只选当前 scope 的自动备份，按文件名内时间保留最新 [keep] 份；
/// 本次上传的 [protectName] 无论排序如何都不被清理。
List<WebDavRemoteBackup> webDavBackupsToPrune(
  Iterable<WebDavRemoteBackup> backups, {
  required String scope,
  int keep = 10,
  String? protectName,
}) {
  final automatic = sortWebDavBackups(
    backups.where((backup) => backup.automatic && backup.scope == scope),
  );
  if (keep < 1) return automatic;
  final retained = automatic.take(keep).map((backup) => backup.name).toSet();
  if (protectName != null && automatic.any((b) => b.name == protectName)) {
    retained.add(protectName);
  }
  return automatic
      .where((backup) => !retained.contains(backup.name))
      .toList(growable: false);
}
