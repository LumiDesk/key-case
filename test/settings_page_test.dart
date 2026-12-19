import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/pages/settings_page.dart';

import 'support/controller_factory.dart';
import 'support/hosts.dart';

SettingsPage settingsPage() =>
    SettingsPage(onLock: () {}, onOpenTrash: () {}, onOpenSecurity: () {});

void main() {
  testWidgets('回收站副标题显示条数而不是裸数字', (tester) async {
    final trashed = testLogin(title: '旧账号')
        .copyWith(deletedAt: DateTime.utc(2026, 1, 2));
    final test = makeController(items: <VaultItem>[trashed]);
    await test.controller.bootstrap();
    await test.controller.unlock('pw');

    await pumpKcPage(tester, controller: test.controller, page: settingsPage());
    await tester.scrollUntilVisible(
      find.text('回收站'),
      400,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('共 1 条'), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('空回收站显示暂无，关于区包含 GitHub 链接', (tester) async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');

    await pumpKcPage(tester, controller: test.controller, page: settingsPage());
    await tester.scrollUntilVisible(
      find.text('GitHub'),
      400,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('暂无'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('github.com/LumiDesk/keycase'), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('换码动画可切换并写进偏好', (tester) async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');

    await pumpKcPage(tester, controller: test.controller, page: settingsPage());
    await tester.scrollUntilVisible(
      find.text('换码动画'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('飘散'), findsOneWidget);

    await tester.tap(find.text('换码动画'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('滚动').last);
    await tester.pumpAndSettle();

    expect(test.controller.preferences.codeAnimation, CodeAnimation.roll);
    expect(find.text('滚动'), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('应用字体可切换并写进偏好', (tester) async {
    final test = makeController();
    await test.controller.bootstrap();
    await test.controller.unlock('pw');

    await pumpKcPage(tester, controller: test.controller, page: settingsPage());
    expect(find.text('内置字体'), findsOneWidget);

    await tester.tap(find.text('应用字体'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统字体').last);
    await tester.pumpAndSettle();

    expect(
      test.controller.preferences.fontPreference,
      AppFontPreference.system,
    );
    expect(find.text('系统字体'), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('取消 Aegis 密码输入后不会导入明文导出', (tester) async {
    final test = makeController(items: <VaultItem>[testLogin()]);
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    test.backups.importBytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'version': 1,
          'db': <String, Object?>{
            'entries': <Object?>[
              <String, Object?>{
                'type': 'totp',
                'name': 'alice',
                'issuer': 'Example',
                'info': <String, Object?>{'secret': 'JBSWY3DPEHPK3PXP'},
              },
            ],
          },
        }),
      ),
    );

    await pumpKcPage(tester, controller: test.controller, page: settingsPage());
    await tester.scrollUntilVisible(
      find.text('从 Aegis 导入'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('从 Aegis 导入'));
    await tester.pumpAndSettle();
    expect(find.text('Aegis 备份密码'), findsOneWidget);

    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();

    expect(test.controller.state.activeItems, hasLength(1));
    expect(test.controller.state.notice, isNull);
    await disposeTestController(tester, test.controller);
  });
}
