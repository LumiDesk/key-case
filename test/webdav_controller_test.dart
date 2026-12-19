import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/keycase_controller.dart';
import 'package:keycase/app/keycase_state.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/app/webdav/webdav_models.dart';

import 'support/controller_factory.dart';
import 'support/fakes.dart';
import 'support/hosts.dart';

const _draft = WebDavDraft(
  url: 'https://dav.example.com/dav/',
  username: 'alice',
  password: 'secret-app-password',
);

Future<void> waitFor(bool Function() condition, {int tries = 500}) async {
  for (var i = 0; i < tries; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('condition was not met');
}

Future<void> connect(
  ControllerTestHarness test, {
  bool auto = false,
  WebDavDraft draft = _draft,
  bool allowInsecureHttp = false,
}) async {
  expect(
    await test.controller.testWebDavConnection(
      draft,
      allowInsecureHttp: allowInsecureHttp,
    ),
    isNull,
  );
  expect(
    await test.controller.saveWebDavConnection(
      draft,
      allowInsecureHttp: allowInsecureHttp,
    ),
    isTrue,
  );
  if (auto) {
    expect(await test.controller.setWebDavAutoUpload(true), isTrue);
  }
}

void main() {
  test('配置先测试后保存，偏好不写明文凭据，重启会话可重新载入', () async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');

    expect(await test.controller.testWebDavConnection(_draft), isNull);
    expect(test.webdav.testCalls, 1);
    expect(test.webdavCredentials.payload, isNull);
    expect(test.preferences.value.webdavConfigured, isFalse);

    expect(await test.controller.saveWebDavConnection(_draft), isTrue);
    expect(test.preferences.value.webdavConfigured, isTrue);
    expect(test.preferences.value.webdavAutoUpload, isFalse);
    expect(test.preferences.value.webdavPending, isFalse);
    expect(test.preferences.value.webdavScopeVaultId, 'test-vault');
    expect(
      test.preferences.value.webdavBackupScope,
      matches(RegExp(r'^[0-9a-f]{8}$')),
    );
    expect(test.controller.state.notice, KeyCaseNotice.webdavSaved);

    final stored = WebDavConnection.decodeSecret(
      test.webdavCredentials.payload!,
    );
    expect(stored.password, 'secret-app-password');
    expect(stored.baseUri.toString(), 'https://dav.example.com/dav/');
    final prefsJson = jsonEncode(test.preferences.value.toJson());
    expect(prefsJson, isNot(contains('dav.example.com')));
    expect(prefsJson, isNot(contains('alice')));
    expect(prefsJson, isNot(contains('secret-app-password')));

    final reloaded = makeController(
      preferences: test.preferences.value,
      webdavCredentials: test.webdavCredentials,
    );
    await reloaded.controller.bootstrap();
    expect(await reloaded.controller.unlock('pw'), isTrue);
    expect(reloaded.controller.state.webdavCredentialUnavailable, isFalse);
    final listed = await reloaded.controller.fetchWebDavBackups();
    expect(listed.error, isNull);
    expect(listed.backups, isEmpty);
    expect(reloaded.webdav.connections.single.password, 'secret-app-password');
  });

  test('私网 HTTP 必须显式确认后才发请求，公网 HTTP 一律拒绝', () async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    const localDraft = WebDavDraft(
      url: 'http://192.168.1.20:5005/dav/',
      username: 'alice',
      password: 'secret-app-password',
    );

    expect(
      await test.controller.testWebDavConnection(localDraft),
      WebDavErrorCode.insecureHttpNotConfirmed,
    );
    expect(test.webdav.testCalls, 0);
    expect(
      await test.controller.testWebDavConnection(
        localDraft,
        allowInsecureHttp: true,
      ),
      isNull,
    );
    expect(test.webdav.testCalls, 1);
    expect(test.webdav.connections.last.baseUri.scheme, 'http');
    expect(test.webdav.connections.last.allowInsecureHttp, isTrue);

    expect(await test.controller.saveWebDavConnection(localDraft), isFalse);
    expect(test.controller.state.error, KeyCaseError.webdavHttpNotConfirmed);
    expect(test.webdavCredentials.payload, isNull);
    expect(
      await test.controller.saveWebDavConnection(
        localDraft,
        allowInsecureHttp: true,
      ),
      isTrue,
    );
    final stored = WebDavConnection.decodeSecret(
      test.webdavCredentials.payload!,
    );
    expect(stored.allowInsecureHttp, isTrue);

    final callsBefore = test.webdav.testCalls;
    expect(
      await test.controller.testWebDavConnection(
        const WebDavDraft(
          url: 'http://example.com/dav/',
          username: 'alice',
          password: 'secret-app-password',
        ),
        allowInsecureHttp: true,
      ),
      WebDavErrorCode.insecureUrlNotAllowed,
    );
    expect(test.webdav.testCalls, callsBefore);
  });

  test('开启自动上传立即尝试，保存数据触发上传且完成后记录独立时间', () async {
    final test = makeController(items: <VaultItem>[testLogin()]);
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test, auto: true);
    await waitFor(
      () =>
          test.webdav.uploads.length == 1 &&
          !test.controller.state.webdavUploading &&
          test.preferences.value.webdavLastBackupAt != 0,
    );
    expect(test.webdav.uploads.single.kind, WebDavUploadKind.automatic);
    expect(test.webdav.uploads.single.scope, matches(RegExp(r'^[0-9a-f]{8}$')));
    expect(test.preferences.value.webdavPending, isFalse);
    expect(test.preferences.value.lastBackupAt, 0);

    final gate = Completer<void>();
    test.webdav.uploadGate = gate;
    test.webdav.uploadedAt = DateTime.utc(2026, 12, 20, 8);
    test.vault.lastSavedBytes = Uint8List.fromList(<int>[9, 8, 7]);
    expect(
      await test.controller.saveItem(testLogin(id: 'new', title: 'New')),
      isTrue,
    );
    await waitFor(() => test.webdav.uploads.length == 2);
    expect(test.controller.state.webdavUploading, isTrue);
    expect(test.preferences.value.webdavPending, isTrue);
    expect(test.preferences.value.webdavLastBackupAt, isNot(0));

    gate.complete();
    await waitFor(
      () =>
          !test.controller.state.webdavUploading &&
          test.preferences.value.webdavPending == false,
    );
    expect(test.webdav.uploads[1].kind, WebDavUploadKind.automatic);
    expect(test.webdav.uploads[1].bytes, <int>[9, 8, 7]);
    expect(
      test.preferences.value.webdavLastBackupAt,
      DateTime.utc(2026, 12, 20, 8).millisecondsSinceEpoch,
    );
  });

  test('上传中连续修改不阻塞本地保存，只补传最新版本', () async {
    final test = makeController(items: <VaultItem>[testLogin()]);
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test, auto: true);
    await waitFor(
      () =>
          test.webdav.uploads.length == 1 &&
          !test.controller.state.webdavUploading &&
          !test.preferences.value.webdavPending,
    );

    final gate = Completer<void>();
    test.webdav.uploadGate = gate;
    test.vault.lastSavedBytes = Uint8List.fromList(<int>[1]);
    expect(
      await test.controller.saveItem(testLogin(id: 'a', title: 'A')),
      isTrue,
    );
    await waitFor(() => test.webdav.uploads.length == 2);
    test.vault.lastSavedBytes = Uint8List.fromList(<int>[2]);
    expect(
      await test.controller.saveItem(testLogin(id: 'b', title: 'B')),
      isTrue,
    );
    test.vault.lastSavedBytes = Uint8List.fromList(<int>[3]);
    expect(
      await test.controller.saveItem(testLogin(id: 'c', title: 'C')),
      isTrue,
    );
    expect(test.webdav.uploads.length, 2);
    expect(test.preferences.value.webdavPending, isTrue);
    expect(test.controller.state.data!.activeItems, hasLength(4));

    gate.complete();
    await waitFor(
      () =>
          test.webdav.uploads.length == 3 &&
          !test.controller.state.webdavUploading &&
          !test.preferences.value.webdavPending,
    );
    expect(test.webdav.uploads[2].bytes, <int>[3]);
  });

  test('上传中锁定取消旧请求，不记成功；解锁后重传 pending', () async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test);
    final gate = Completer<void>();
    test.webdav.uploadGate = gate;
    expect(await test.controller.setWebDavAutoUpload(true), isTrue);
    await waitFor(() => test.webdav.uploads.length == 1);
    expect(test.controller.state.webdavUploading, isTrue);

    test.controller.lock();
    expect(test.controller.state.status, VaultStatus.locked);
    expect(test.controller.state.webdavUploading, isFalse);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(test.preferences.value.webdavLastBackupAt, 0);
    expect(test.preferences.value.webdavPending, isTrue);
    expect(test.webdav.uploads, hasLength(1));
    expect(test.controller.state.notice, isNull);

    test.webdav.uploadGate = null;
    test.webdav.uploadedAt = DateTime.utc(2026, 12, 21, 9);
    expect(await test.controller.unlock('pw'), isTrue);
    await waitFor(
      () =>
          test.webdav.uploads.length == 2 &&
          !test.controller.state.webdavUploading &&
          !test.preferences.value.webdavPending,
    );
    expect(
      test.preferences.value.webdavLastBackupAt,
      DateTime.utc(2026, 12, 21, 9).millisecondsSinceEpoch,
    );
  });

  test('旧会话上传未收尾时解锁，新会话等待的备份不会被旧取消吞掉', () async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test);
    final gate = Completer<void>();
    test.webdav.uploadGate = gate;
    expect(await test.controller.setWebDavAutoUpload(true), isTrue);
    await waitFor(() => test.webdav.uploads.length == 1);

    test.controller.lock();
    expect(await test.controller.unlock('pw'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(test.webdav.uploads.length, 1);

    gate.complete();
    await waitFor(
      () =>
          test.webdav.uploads.length == 2 &&
          !test.controller.state.webdavUploading &&
          !test.preferences.value.webdavPending,
    );
    expect(test.preferences.value.webdavLastBackupAt, isNot(0));
    expect(test.preferences.value.webdavLastError, '');
  });

  test('认证失败暂停自动上传，不随编辑反复请求；手动上传可恢复', () async {
    final test = makeController(items: <VaultItem>[testLogin()]);
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test);
    test.webdav.uploadError = WebDavErrorCode.unauthorized;
    expect(await test.controller.setWebDavAutoUpload(true), isTrue);
    await waitFor(
      () =>
          test.preferences.value.webdavLastError == 'unauthorized' &&
          !test.controller.state.webdavUploading,
    );
    expect(test.webdav.uploads, hasLength(1));
    expect(test.preferences.value.webdavPending, isTrue);

    test.controller.lock();
    await test.controller.unlock('pw');
    await Future<void>.delayed(Duration.zero);
    expect(test.webdav.uploads, hasLength(1));
    expect(
      await test.controller.saveItem(testLogin(id: 'x', title: 'X')),
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);
    expect(test.webdav.uploads, hasLength(1));
    expect(test.preferences.value.webdavPending, isTrue);

    test.webdav.uploadError = null;
    test.webdav.uploadedAt = DateTime.utc(2026, 12, 22, 10);
    expect(await test.controller.uploadToWebDavNow(), isTrue);
    expect(test.webdav.uploads.last.kind, WebDavUploadKind.manual);
    expect(test.controller.state.notice, KeyCaseNotice.webdavUploaded);
    expect(test.preferences.value.webdavLastError, '');
    expect(test.preferences.value.webdavPending, isFalse);
  });

  test('配置保存失败回滚旧 Keystore 密文与内存连接', () async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test);
    final previousPayload = test.webdavCredentials.payload;
    test.preferences.saveError = StateError('disk full');
    const replacement = WebDavDraft(
      url: 'https://new.example.com/dav/',
      username: 'bob',
      password: 'new-secret',
    );
    expect(await test.controller.saveWebDavConnection(replacement), isFalse);
    expect(test.controller.state.error, KeyCaseError.saveFailed);
    expect(test.webdavCredentials.payload, previousPayload);

    test.preferences.saveError = null;
    final result = await test.controller.fetchWebDavBackups();
    expect(result.error, isNull);
    expect(test.webdav.connections.last.hostSummary, 'dav.example.com');
    expect(test.webdav.connections.last.password, 'secret-app-password');
  });

  test('手动上传可取消，成功和清理警告分别映射提示', () async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test);
    final gate = Completer<void>();
    test.webdav.uploadGate = gate;
    final cancelled = test.controller.uploadToWebDavNow();
    await waitFor(() => test.webdav.uploads.length == 1);
    test.controller.cancelWebDavTransfer();
    gate.complete();
    expect(await cancelled, isFalse);
    expect(test.preferences.value.webdavLastBackupAt, 0);
    expect(test.controller.state.notice, isNot(KeyCaseNotice.webdavUploaded));
    expect(test.controller.state.error, isNull);

    test.webdav.uploadGate = null;
    test.webdav.uploadedAt = DateTime.utc(2026, 12, 23, 11);
    expect(await test.controller.uploadToWebDavNow(), isTrue);
    expect(test.controller.state.notice, KeyCaseNotice.webdavUploaded);
    expect(
      test.preferences.value.webdavLastBackupAt,
      DateTime.utc(2026, 12, 23, 11).millisecondsSinceEpoch,
    );
    test.webdav.cleanupWarning = true;
    expect(await test.controller.uploadToWebDavNow(), isTrue);
    expect(
      test.controller.state.notice,
      KeyCaseNotice.webdavUploadedCleanupWarning,
    );
    expect(test.controller.state.webdavCleanupWarning, isTrue);
  });

  test('凭据无法解密时不崩溃、暂停自动上传并提示重新配置', () async {
    final credentials = FakeWebDavCredentialStore()..payload = '{broken';
    final test = makeController(
      preferences: const AppPreferences(
        webdavConfigured: true,
        webdavAutoUpload: true,
        webdavPending: true,
        webdavBackupScope: 'aaaaaaaa',
        webdavScopeVaultId: 'test-vault',
      ),
      webdavCredentials: credentials,
    );
    await test.controller.bootstrap();
    expect(await test.controller.unlock('pw'), isTrue);
    expect(test.controller.state.webdavCredentialUnavailable, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(test.webdav.uploads, isEmpty);
    expect(await test.controller.setWebDavAutoUpload(true), isFalse);
    expect(
      test.controller.state.error,
      KeyCaseError.webdavCredentialsUnavailable,
    );
    final result = await test.controller.fetchWebDavBackups();
    expect(result.error, WebDavErrorCode.credentialsUnavailable);
  });

  test('断开 WebDAV 与删除保险库清除凭据和自动上传状态', () async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await connect(test);
    expect(await test.controller.disconnectWebDav(), isTrue);
    expect(test.webdavCredentials.payload, isNull);
    expect(test.preferences.value.webdavConfigured, isFalse);
    expect(test.preferences.value.webdavAutoUpload, isFalse);
    expect(test.preferences.value.webdavBackupScope, '');
    expect(test.controller.state.notice, KeyCaseNotice.webdavDisconnected);

    await connect(test);
    final clearsBefore = test.webdavCredentials.clearCount;
    await test.controller.deleteVault();
    expect(test.webdavCredentials.clearCount, greaterThan(clearsBefore));
    expect(test.webdavCredentials.payload, isNull);
    expect(test.preferences.value.webdavConfigured, isFalse);
    expect(test.preferences.value.webdavPending, isFalse);
    expect(test.preferences.value.webdavLastError, '');
    expect(test.controller.state.status, VaultStatus.missing);
  });

  test('锁定的认证页可用临时连接列目录/下载，不写偏好也不要求解锁', () async {
    final test = makeController(
      exists: false,
      preferences: const AppPreferences(webdavConfigured: false),
    );
    await test.controller.bootstrap();
    final backup = parseWebDavRemoteBackupName(
      buildManualWebDavBackupName(DateTime.utc(2026, 1, 1), 'deadbeef'),
    )!;
    test.webdav.backups = <WebDavRemoteBackup>[backup];
    test.webdav.downloadBytes = Uint8List.fromList(<int>[4, 5, 6]);
    const transient = WebDavDraft(
      url: 'https://restore.example.com/dav/',
      username: 'recovery',
      password: 'temporary-password',
    );
    final listed = await test.controller.fetchWebDavBackups(
      transient: transient,
    );
    expect(listed.error, isNull);
    expect(listed.backups!.single.name, backup.name);
    final downloaded = await test.controller.fetchWebDavBackup(
      backup,
      transient: transient,
    );
    expect(downloaded.error, isNull);
    expect(downloaded.bytes, <int>[4, 5, 6]);
    expect(test.webdavCredentials.writeCount, 0);
    expect(test.preferences.value.webdavConfigured, isFalse);
    expect(test.webdav.connections.last.password, 'temporary-password');
    expect(test.controller.state.isUnlocked, isFalse);
  });
}
