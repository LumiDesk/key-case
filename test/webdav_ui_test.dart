import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/keycase_controller.dart';
import 'package:keycase/app/keycase_state.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/app/webdav/webdav_models.dart';
import 'package:keycase/pages/auth_pages.dart';
import 'package:keycase/pages/webdav_restore_page.dart';
import 'package:keycase/pages/webdav_settings_page.dart';
import 'package:solid_dialog/solid_dialog.dart';

import 'support/controller_factory.dart';
import 'support/hosts.dart';

const _draft = WebDavDraft(
  url: 'https://dav.example.com/dav/',
  username: 'alice',
  password: 'secret-app-password',
);

Future<void> prime(ControllerTestHarness test, {bool configured = true}) async {
  await test.controller.bootstrap();
  await test.controller.unlock('pw');
  if (configured) {
    expect(await test.controller.saveWebDavConnection(_draft), isTrue);
  }
}

Future<void> fillConfigDialog(
  WidgetTester tester, {
  String url = 'https://dav.example.com/dav/',
  String username = 'alice',
  String password = 'secret-app-password',
}) async {
  await tester.enterText(find.byKey(const ValueKey('webdav_url')), url);
  await tester.enterText(
    find.byKey(const ValueKey('webdav_username')),
    username,
  );
  await tester.enterText(
    find.byKey(const ValueKey('webdav_password')),
    password,
  );
  await tester.pump();
}

void main() {
  testWidgets('设置页配置 WebDAV：密码隐藏、测试前不能保存、重开不回填密码', (tester) async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await pumpKcPage(
      tester,
      controller: test.controller,
      page: const WebDavSettingsPage(),
    );
    expect(find.text('未配置'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('webdav_config')));
    await tester.pumpAndSettle();
    expect(find.byType(SolidDialog), findsOneWidget);
    final passwordField = tester.widget<TextField>(
      find.byKey(const ValueKey('webdav_password')),
    );
    expect(passwordField.obscureText, isTrue);
    expect(passwordField.enableSuggestions, isFalse);
    final saveBeforeTest = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '保存'),
    );
    expect(saveBeforeTest.onPressed, isNull);

    await fillConfigDialog(tester);
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(test.webdav.testCalls, 1);
    expect(test.webdavCredentials.payload, isNull);
    expect(find.text('连接正常，可以保存'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SolidDialog), findsNothing);
    expect(test.preferences.value.webdavConfigured, isTrue);
    expect(find.text('已配置'), findsOneWidget);
    final originalSecret = test.webdavCredentials.payload;

    await tester.tap(find.byKey(const ValueKey('webdav_config')));
    await tester.pumpAndSettle();
    final reopened = tester.widget<TextField>(
      find.byKey(const ValueKey('webdav_password')),
    );
    expect(reopened.controller!.text, isEmpty);
    expect(find.text('留空则沿用已保存的密码'), findsOneWidget);
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(test.webdav.connections.last.password, 'secret-app-password');
    expect(test.webdavCredentials.payload, isNotNull);
    expect(originalSecret, isNotNull);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('公网 HTTP 在本地被拒绝；私网 HTTP 先警告确认再测试保存', (tester) async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    await pumpKcPage(
      tester,
      controller: test.controller,
      page: const WebDavSettingsPage(),
    );
    await tester.tap(find.byKey(const ValueKey('webdav_config')));
    await tester.pumpAndSettle();
    await fillConfigDialog(
      tester,
      url: 'http://example.com/dav/',
      password: 'pw1',
    );
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(test.webdav.testCalls, 0);
    expect(find.textContaining('公网地址必须使用 HTTPS'), findsOneWidget);

    await fillConfigDialog(
      tester,
      url: 'http://192.168.1.20:5005/dav/',
      password: 'pw1',
    );
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.text('使用不加密的 HTTP 连接？'), findsOneWidget);
    expect(test.webdav.testCalls, 0);
    await tester.tap(find.text('仍然继续'));
    await tester.pumpAndSettle();
    expect(test.webdav.testCalls, 1);
    expect(find.text('连接正常，可以保存'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(test.preferences.value.webdavConfigured, isTrue);
    expect(test.webdav.connections.last.allowInsecureHttp, isTrue);
    expect(
      test.webdav.connections.last.baseUri.toString(),
      contains('192.168.1.20'),
    );

    // 改到另一个 HTTP 地址后，之前的确认不再有效，必须重新警告。
    final callsBefore = test.webdav.testCalls;
    await tester.tap(find.byKey(const ValueKey('webdav_config')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('webdav_url')),
      'http://192.168.1.21:5005/dav/',
    );
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.text('使用不加密的 HTTP 连接？'), findsOneWidget);
    expect(test.webdav.testCalls, callsBefore);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    await disposeTestController(tester, test.controller);
  });

  testWidgets('设置页立即上传与自动上传开关', (tester) async {
    final test = makeController();
    await prime(test);
    await pumpKcPage(
      tester,
      controller: test.controller,
      page: const WebDavSettingsPage(),
    );
    expect(find.text('从未上传'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('webdav_upload_now')));
    await tester.pumpAndSettle();
    expect(test.webdav.uploads, hasLength(1));
    expect(test.webdav.uploads.single.kind, WebDavUploadKind.manual);
    expect(test.controller.state.notice, KeyCaseNotice.webdavUploaded);
    expect(find.text('从未上传'), findsNothing);

    await tester.tap(find.text('自动上传'));
    await tester.pumpAndSettle();
    expect(test.preferences.value.webdavAutoUpload, isTrue);
    expect(test.webdav.uploads, hasLength(2));
    expect(test.webdav.uploads.last.kind, WebDavUploadKind.automatic);
    expect(find.text('自动上传'), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('设置页恢复：确认、下载、输入备份密码并调用整库导入', (tester) async {
    final test = makeController(items: <VaultItem>[testLogin()]);
    await prime(test);
    final auto = parseWebDavRemoteBackupName(
      buildAutomaticWebDavBackupName(
        'aaaaaaaa',
        DateTime.utc(2026, 1, 2),
        'deadbeef',
      ),
      sizeBytes: 2048,
    )!;
    final manual = parseWebDavRemoteBackupName(
      buildManualWebDavBackupName(DateTime.utc(2026, 1, 1), 'cafebabe'),
      sizeBytes: 1024,
    )!;
    test.webdav.backups = <WebDavRemoteBackup>[auto, manual];

    await pumpKcPage(
      tester,
      controller: test.controller,
      page: const WebDavRestorePage(),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('webdav_backup_${auto.name}')), findsOneWidget);
    expect(
      find.byKey(ValueKey('webdav_backup_${manual.name}')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(ValueKey('webdav_backup_${auto.name}')));
    await tester.pumpAndSettle();
    expect(find.text('用这份备份替换当前保险库？'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(test.webdav.downloadCalls, 1);
    expect(find.text('导入加密备份'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.obscureText, isTrue);
    await tester.enterText(find.byType(TextField).last, 'pw');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(test.controller.state.notice, KeyCaseNotice.backupImported);
    expect(test.webdavCredentials.writeCount, 1);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('空列表显示空态；认证页恢复使用临时连接且不写凭据', (tester) async {
    final test = makeController(exists: false);
    await test.controller.bootstrap();
    await pumpKcPage(
      tester,
      controller: test.controller,
      page: const WebDavRestorePage(transient: true),
    );
    expect(find.text('请先连接 WebDAV 服务器'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('webdav_transient_connect')));
    await tester.pumpAndSettle();
    await fillConfigDialog(tester);
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('WebDAV 上没有找到 KeyCase 加密备份'), findsOneWidget);
    expect(test.webdavCredentials.writeCount, 0);
    expect(test.preferences.value.webdavConfigured, isFalse);
    expect(test.webdav.listCalls, 1);
    expect(test.webdav.connections.last.password, 'secret-app-password');
    await disposeTestController(tester, test.controller);
  });

  testWidgets('创建页提供从 WebDAV 恢复入口', (tester) async {
    final test = makeController(exists: false);
    await test.controller.bootstrap();
    await pumpKcPage(
      tester,
      controller: test.controller,
      page: const CreateVaultPage(),
    );
    expect(find.text('从 WebDAV 恢复'), findsOneWidget);
    await tester.ensureVisible(find.text('从 WebDAV 恢复'));
    await tester.tap(find.text('从 WebDAV 恢复'));
    await tester.pumpAndSettle();
    expect(find.byType(WebDavRestorePage), findsOneWidget);
    expect(find.text('请先连接 WebDAV 服务器'), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });
}
