import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/crypto/kdf.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/app/vault/vault_container.dart';

// 测试用低成本 KDF 参数：真实默认值在设备上要几百毫秒，单元测试不背这个成本。
const KdfParams testKdf = KdfParams(
  memoryKib: 64,
  iterations: 1,
  parallelism: 1,
);

VaultData emptyVault() =>
    VaultData(vaultId: '', createdAt: DateTime.utc(2026, 1, 1));

VaultItem item({String title = 'GitHub', String id = 'item-1'}) =>
    VaultItem.loginItem(
      id: id,
      title: title,
      login: const LoginData(
        username: 'user@example.com',
        password: 'p@ssw0rd',
        urls: <String>['https://github.com'],
      ),
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2),
    );

void main() {
  group('VaultContainer', () {
    test('创建后用同一口令可以解锁并读回条目', () async {
      final created = await VaultContainer.create(
        password: 'correct horse battery staple',
        data: emptyVault().copyWith(items: <VaultItem>[item()]),
        kdfParams: testKdf,
      );

      final unlocked = await VaultContainer.unlock(
        password: 'correct horse battery staple',
        bytes: created.bytes,
      );

      expect(unlocked.data.items, hasLength(1));
      expect(unlocked.data.items.single.title, 'GitHub');
      expect(unlocked.data.items.single.password, 'p@ssw0rd');
      expect(unlocked.data.vaultId, created.session.header.vaultId);
      expect(unlocked.data.vaultId, isNotEmpty);
    });

    test('错误口令抛 VaultFormatException', () async {
      final created = await VaultContainer.create(
        password: 'right',
        data: emptyVault(),
        kdfParams: testKdf,
      );
      await expectLater(
        VaultContainer.unlock(password: 'wrong', bytes: created.bytes),
        throwsA(isA<VaultFormatException>()),
      );
    });

    test('篡改正文会认证失败', () async {
      final created = await VaultContainer.create(
        password: 'right',
        data: emptyVault(),
        kdfParams: testKdf,
      );
      final tampered = Uint8List.fromList(created.bytes);
      tampered[tampered.length - 1] ^= 0xFF;
      await expectLater(
        VaultContainer.unlock(password: 'right', bytes: tampered),
        throwsA(isA<VaultFormatException>()),
      );
    });

    test('同一明文连续 seal 会换新 nonce 并产生不同密文', () async {
      final created = await VaultContainer.create(
        password: 'right',
        data: emptyVault().copyWith(items: <VaultItem>[item()]),
        kdfParams: testKdf,
      );
      final first = await VaultContainer.seal(created.session);
      final second = await VaultContainer.seal(created.session);
      final firstHeader = VaultContainer.inspect(first);
      final secondHeader = VaultContainer.inspect(second);

      expect(
        firstHeader.payloadNonce,
        isNot(equals(secondHeader.payloadNonce)),
      );
      expect(first, isNot(equals(second)));

      final firstUnlocked = await VaultContainer.unlock(
        password: 'right',
        bytes: first,
      );
      final secondUnlocked = await VaultContainer.unlock(
        password: 'right',
        bytes: second,
      );
      expect(firstUnlocked.data.items.single.title, 'GitHub');
      expect(secondUnlocked.data.items.single.title, 'GitHub');
    });

    test('改主密码后旧口令失效、新口令可用', () async {
      final created = await VaultContainer.create(
        password: 'old-password',
        data: emptyVault().copyWith(items: <VaultItem>[item()]),
        kdfParams: testKdf,
      );

      final rotated = await VaultContainer.changePassword(
        session: created.session,
        newPassword: 'new-password',
        kdfParams: testKdf,
      );
      expect(rotated.session.vaultKey, isNot(equals(created.session.vaultKey)));

      await expectLater(
        VaultContainer.unlock(password: 'old-password', bytes: rotated.bytes),
        throwsA(isA<VaultFormatException>()),
      );

      final unlocked = await VaultContainer.unlock(
        password: 'new-password',
        bytes: rotated.bytes,
      );
      expect(unlocked.data.items.single.title, 'GitHub');
      expect(unlocked.data.vaultId, created.session.header.vaultId);
    });

    test('拒绝内层版本或 KDF 算法不一致的头部', () async {
      final created = await VaultContainer.create(
        password: 'right',
        data: emptyVault(),
        kdfParams: testKdf,
      );
      for (final mutate in <void Function(Map<String, Object?>)>[
        (header) => header['formatVersion'] = 0,
        (header) {
          (header['kdf']! as Map<String, Object?>)['algorithm'] = 'pbkdf2';
        },
      ]) {
        final bytes = _rewriteHeader(created.bytes, mutate);
        await expectLater(
          VaultContainer.unlock(password: 'right', bytes: bytes),
          throwsA(
            isA<VaultFormatException>().having(
              (error) => error.code,
              'code',
              VaultErrorCode.corrupted,
            ),
          ),
        );
      }
    });

    test('用 vault key 直接解锁（生物识别路径）', () async {
      final created = await VaultContainer.create(
        password: 'right',
        data: emptyVault().copyWith(items: <VaultItem>[item()]),
        kdfParams: testKdf,
      );

      final unlocked = await VaultContainer.unlockWithVaultKey(
        bytes: created.bytes,
        vaultKey: created.session.vaultKey,
      );
      expect(unlocked.data.items.single.title, 'GitHub');
    });

    test('拒绝非法文件头', () async {
      await expectLater(
        VaultContainer.unlock(
          password: 'x',
          bytes: Uint8List.fromList(<int>[1, 2, 3]),
        ),
        throwsA(isA<VaultFormatException>()),
      );
    });

    test('条目 JSON 往返保持字段', () {
      final original = VaultItem.tokenItem(
        id: 'token-1',
        title: 'GitHub',
        token: const TokenData(
          secret: TotpSecret(secret: 'JBSWY3DPEHPK3PXP', digits: 8),
          account: 'user@example.com',
          notes: '备注',
        ),
        favorite: true,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 2),
      );
      final restored = VaultItem.fromJson(original.toJson());
      expect(restored.title, original.title);
      expect(restored.totp?.secret, 'JBSWY3DPEHPK3PXP');
      expect(restored.totp?.digits, 8);
      expect(restored.favorite, isTrue);
      expect(restored.notes, '备注');
      expect(restored.createdAt, original.createdAt);
    });
  });
}

Uint8List _rewriteHeader(
  Uint8List bytes,
  void Function(Map<String, Object?> header) mutate,
) {
  final headerLength = ByteData.sublistView(bytes, 5, 9).getUint32(0);
  final headerEnd = 9 + headerLength;
  final decoded = jsonDecode(utf8.decode(bytes.sublist(9, headerEnd)));
  final header = (decoded as Map).cast<String, Object?>();
  final kdf = (header['kdf']! as Map).cast<String, Object?>();
  header['kdf'] = kdf;
  mutate(header);
  final encoded = utf8.encode(jsonEncode(header));
  final payload = bytes.sublist(headerEnd);
  final out = Uint8List(9 + encoded.length + payload.length);
  out.setAll(0, bytes.sublist(0, 5));
  ByteData.sublistView(out, 5, 9).setUint32(0, encoded.length);
  out.setAll(9, encoded);
  out.setAll(9 + encoded.length, payload);
  return out;
}
