/// Base32（RFC 4648）编解码。
///
/// otpauth / Aegis / 手动输入的密钥都用这种编码；解码要容忍小写、空格、
/// 分组连字符和尾部 `=`，否则用户从别处粘贴的密钥会失败。
library;

import 'dart:typed_data';

const String _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

Uint8List base32Decode(String input) {
  final normalized = input.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
  if (normalized.isEmpty) {
    throw const FormatException('Base32 内容为空');
  }

  final paddingStart = normalized.indexOf('=');
  final dataText = paddingStart < 0
      ? normalized
      : normalized.substring(0, paddingStart);
  final padding = paddingStart < 0 ? '' : normalized.substring(paddingStart);
  if (padding.isNotEmpty && padding.replaceAll('=', '').isNotEmpty) {
    throw FormatException('Base32 填充位置不合法', input);
  }
  if (dataText.isEmpty) {
    throw const FormatException('Base32 内容为空');
  }
  const validRemainders = <int>{0, 2, 4, 5, 7};
  final remainder = dataText.length % 8;
  if (!validRemainders.contains(remainder)) {
    throw FormatException('Base32 长度不合法', input);
  }
  if (padding.isNotEmpty) {
    final expectedPadding = remainder == 0 ? 0 : 8 - remainder;
    if (padding.length != expectedPadding) {
      throw FormatException('Base32 填充数量不合法', input);
    }
  }

  final buffer = StringBuffer();
  for (final rune in dataText.split('')) {
    buffer.write(rune);
  }
  final text = buffer.toString();

  final out = BytesBuilder(copy: false);
  var bitBuffer = 0;
  var bitCount = 0;
  for (var i = 0; i < text.length; i++) {
    final value = _alphabet.indexOf(text[i]);
    if (value < 0) {
      throw FormatException('非法的 Base32 字符：${text[i]}', input, i);
    }
    bitBuffer = ((bitBuffer & 0xFFFFF) << 5) | value;
    bitCount += 5;
    if (bitCount >= 8) {
      bitCount -= 8;
      out.addByte((bitBuffer >> bitCount) & 0xFF);
    }
  }
  if (out.length == 0) {
    throw const FormatException('Base32 内容不足');
  }
  if (bitCount > 0 && (bitBuffer & ((1 << bitCount) - 1)) != 0) {
    throw FormatException('Base32 尾随位不为零', input);
  }
  return out.toBytes();
}

String base32Encode(Uint8List bytes) {
  final out = StringBuffer();
  var bitBuffer = 0;
  var bitCount = 0;
  for (final byte in bytes) {
    bitBuffer = ((bitBuffer & 0xFFFF) << 8) | byte;
    bitCount += 8;
    while (bitCount >= 5) {
      bitCount -= 5;
      out.write(_alphabet[(bitBuffer >> bitCount) & 0x1F]);
    }
  }
  if (bitCount > 0) {
    out.write(_alphabet[(bitBuffer << (5 - bitCount)) & 0x1F]);
  }
  return out.toString();
}

/// 规范化用户输入的密钥：去空格、连字符、填充符并转大写。
String normalizeBase32(String input) {
  return input.toUpperCase().replaceAll(RegExp(r'[\s\-=]'), '');
}
