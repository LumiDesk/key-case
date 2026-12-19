import '../crypto/base32.dart';
import '../models/models.dart';

/// otpauth URI 解析结果。
class OtpauthPayload {
  const OtpauthPayload({
    required this.type,
    required this.secret,
    this.issuer = '',
    this.account = '',
    this.algorithm = OtpHashAlgorithm.sha1,
    this.digits = 6,
    this.period = 30,
    this.counter = 0,
  });

  final OtpType type;
  final String secret;
  final String issuer;
  final String account;
  final OtpHashAlgorithm algorithm;
  final int digits;
  final int period;
  final int counter;

  String get displayTitle =>
      issuer.trim().isNotEmpty ? issuer.trim() : account.trim();

  TotpSecret toSecret() => TotpSecret(
    type: type,
    secret: secret,
    algorithm: algorithm,
    digits: digits,
    period: period,
    counter: counter,
  );

  VaultItem toItem(DateTime now) => VaultItem.tokenItem(
    id: now.microsecondsSinceEpoch.toString(),
    title: displayTitle,
    token: TokenData(secret: toSecret(), account: account.trim()),
    createdAt: now,
    updatedAt: now,
  );
}

/// 解析 `otpauth://totp/Issuer:account?secret=...`。
///
/// 容错范围：大小写、URL 编码、缺 issuer（从 label 前缀取）、
/// 数字与周期越界时回退默认值。密钥非法（不是 Base32）返回 null。
OtpauthPayload? parseOtpauthUri(String raw) {
  final Uri uri;
  try {
    uri = Uri.parse(raw.trim());
  } on FormatException {
    return null;
  }
  try {
    if (uri.scheme.toLowerCase() != 'otpauth') return null;
    final hostType = switch (uri.host.toLowerCase()) {
      'hotp' => OtpType.hotp,
      'totp' => OtpType.totp,
      'steam' => OtpType.steam,
      _ => null,
    };
    if (hostType == null) return null;

    final params = uri.queryParameters;
    final encoder = (params['encoder'] ?? '').trim().toLowerCase();
    final isSteam = hostType == OtpType.steam || encoder == 'steam';
    if (hostType == OtpType.hotp && encoder == 'steam') return null;
    final type = isSteam ? OtpType.steam : hostType;

    final rawSecret = params['secret'] ?? '';
    final secret = normalizeBase32(rawSecret);
    if (secret.isEmpty) return null;
    try {
      final decoded = base32Decode(rawSecret);
      if (decoded.isEmpty) return null;
    } on FormatException {
      return null;
    }

    final rawLabel = uri.path.startsWith('/')
        ? uri.path.substring(1)
        : uri.path;
    final label = Uri.decodeComponent(rawLabel);
    var issuer = (params['issuer'] ?? '').trim();
    var account = label.trim();
    final separator = label.indexOf(':');
    if (separator > 0) {
      if (issuer.isEmpty) issuer = label.substring(0, separator).trim();
      account = label.substring(separator + 1).trim();
    }

    final OtpHashAlgorithm algorithm;
    if (type == OtpType.steam) {
      algorithm = OtpHashAlgorithm.sha1;
    } else {
      final rawAlgorithm = params['algorithm'];
      if (rawAlgorithm == null || rawAlgorithm.trim().isEmpty) {
        algorithm = OtpHashAlgorithm.sha1;
      } else {
        algorithm = switch (rawAlgorithm.trim().toUpperCase()) {
          'SHA1' => OtpHashAlgorithm.sha1,
          'SHA256' => OtpHashAlgorithm.sha256,
          'SHA512' => OtpHashAlgorithm.sha512,
          _ => throw const FormatException('不支持的 OTP 算法'),
        };
      }
    }

    final int digits;
    if (type == OtpType.steam) {
      digits = 5;
    } else {
      final rawDigits = params['digits'];
      if (rawDigits == null || rawDigits.trim().isEmpty) {
        digits = 6;
      } else {
        digits = switch (int.tryParse(rawDigits)) {
          6 => 6,
          8 => 8,
          _ => throw const FormatException('不支持的验证码位数'),
        };
      }
    }

    final int period;
    if (type == OtpType.steam) {
      period = 30;
    } else {
      final rawPeriod = params['period'];
      if (rawPeriod == null || rawPeriod.trim().isEmpty) {
        period = 30;
      } else {
        final parsed = int.tryParse(rawPeriod);
        if (parsed == null || parsed < 1 || parsed > 300) {
          throw const FormatException('不支持的 OTP 周期');
        }
        period = parsed;
      }
    }

    var counter = 0;
    if (type == OtpType.hotp) {
      final rawCounter = params['counter'];
      if (rawCounter != null && rawCounter.trim().isNotEmpty) {
        final parsed = int.tryParse(rawCounter);
        if (parsed == null || parsed < 0 || parsed > 0x7fffffffffffffff) {
          throw const FormatException('不支持的 HOTP 计数器');
        }
        counter = parsed;
      }
    }

    return OtpauthPayload(
      type: type,
      secret: secret,
      issuer: issuer,
      account: account,
      algorithm: algorithm,
      digits: digits,
      period: period,
      counter: counter,
    );
  } on FormatException {
    return null;
  }
}

/// 生成 otpauth URI（导出/分享用）。
String buildOtpauthUri(
  TotpSecret secret, {
  String issuer = '',
  String account = '',
}) {
  final label = issuer.isEmpty
      ? Uri.encodeComponent(account)
      : '${Uri.encodeComponent(issuer)}:${Uri.encodeComponent(account)}';
  final type = secret.type == OtpType.hotp ? 'hotp' : 'totp';
  final params = <String, String>{
    'secret': secret.secret,
    'algorithm': secret.algorithm.name.toUpperCase(),
    'digits': '${secret.digits}',
    'period': '${secret.period}',
    if (secret.type == OtpType.hotp) 'counter': '${secret.counter}',
    if (issuer.isNotEmpty) 'issuer': issuer,
    if (secret.type == OtpType.steam) 'encoder': 'steam',
  };
  final query = params.entries
      .map((entry) => '${entry.key}=${Uri.encodeQueryComponent(entry.value)}')
      .join('&');
  return 'otpauth://$type/$label?$query';
}
