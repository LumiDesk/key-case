import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/app_typography.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/app/otp/otp.dart';
import 'package:keycase/common_widgets.dart';
import 'package:keycase/pages/detail_page.dart';
import 'package:keycase/pages/item_tiles.dart';

import 'support/controller_factory.dart';
import 'support/hosts.dart';

const int fixedSeconds = 1767225600;

String codeAt(TotpSecret secret, {int offset = 0}) {
  final time = DateTime.fromMillisecondsSinceEpoch(fixedSeconds * 1000);
  return generateOtpCode(
    secret: secret,
    counter: otpCounterAt(secret, time) + offset,
  );
}

String formattedAt(TotpSecret secret, {int offset = 0}) {
  return formatOtpCode(
    codeAt(secret, offset: offset),
    CodeGrouping.auto,
    steam: secret.type == OtpType.steam,
  );
}

DateTime _fixedNow() =>
    DateTime.fromMillisecondsSinceEpoch(fixedSeconds * 1000);

void main() {
  test('隐藏布局为每个非空字符生成等径同心的圆', () {
    const style = TextStyle(fontFamily: kcCodeFontFamily, fontSize: 30);
    final layout = kcLayoutHiddenOtp(
      '•••• ••••',
      style,
      textDirection: TextDirection.ltr,
    );
    expect(layout.circles, hasLength(8));
    for (final circle in layout.circles) {
      expect(circle.width, closeTo(30 * 0.64, 0.01));
      expect(circle.height, closeTo(30 * 0.64, 0.01));
      expect(circle.center.dy, closeTo(layout.circles.first.center.dy, 0.01));
    }
  });

  testWidgets('隐藏令牌显示与原始位数一致的圆点，下一组也只显示圆点', (tester) async {
    final token = testToken();
    final test = makeController(
      preferences: const AppPreferences(codeAnimation: CodeAnimation.off),
      items: <VaultItem>[token],
      now: _fixedNow,
    );
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    test.controller.clock.seconds.value = fixedSeconds;

    await pumpKcPage(
      tester,
      controller: test.controller,
      page: Scaffold(
        body: Column(
          children: <Widget>[
            KcTokenTile(
              item: token,
              clock: test.controller.clock,
              showCode: false,
              showNext: true,
              grouping: CodeGrouping.auto,
              onTap: () {},
            ),
            const Text('outside'),
          ],
        ),
      ),
    );

    final secret = token.totp!;
    final formatted = formattedAt(secret);
    final nextFormatted = formattedAt(secret, offset: 1);
    final hidden = hiddenOtpCode(formatted);

    expect(hidden.replaceAll(' ', '').length, 6);
    // 主验证码与「下一组」都隐藏，两行都是同样位数的圆点。
    expect(find.byType(KcHiddenOtpCode), findsNWidgets(2));
    expect(find.text(formatted), findsNothing);
    expect(find.text(nextFormatted), findsNothing);
    expect(
      tester
          .getSemantics(find.byType(KcCodeCapsule).first)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );
    await disposeTestController(tester, test.controller);
  });

  testWidgets('点击隐藏验证码会揭开并复制，点别处立即隐藏', (tester) async {
    final token = testToken();
    final test = makeController(
      preferences: const AppPreferences(codeAnimation: CodeAnimation.off),
      items: <VaultItem>[token],
      now: _fixedNow,
    );
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    test.controller.clock.seconds.value = fixedSeconds;

    await pumpKcPage(
      tester,
      controller: test.controller,
      page: Scaffold(
        body: Column(
          children: <Widget>[
            KcTokenTile(
              item: token,
              clock: test.controller.clock,
              showCode: false,
              showNext: true,
              grouping: CodeGrouping.auto,
              onTap: () {},
            ),
            const Text('outside'),
          ],
        ),
      ),
    );

    final secret = token.totp!;
    final formatted = formattedAt(secret);
    final nextFormatted = formattedAt(secret, offset: 1);
    final hiddenWidth = tester.getSize(find.byType(KcCodeCapsule).first).width;
    final hiddenCode = tester.widget<KcHiddenOtpCode>(
      find.byType(KcHiddenOtpCode).first,
    );
    final hiddenCodeWidth = tester
        .getSize(find.byType(KcHiddenOtpCode).first)
        .width;
    expect(hiddenCode.style?.fontFamily, kcCodeFontFamily);

    await tester.tap(find.byType(KcHiddenOtpCode).first);
    await tester.pump();

    expect(find.text(formatted), findsOneWidget);
    expect(find.text(nextFormatted), findsOneWidget);
    expect(
      tester.widget<Text>(find.text(formatted)).style?.fontFamily,
      kcCodeFontFamily,
    );
    expect(tester.getSize(find.byType(KcCodeCapsule).first).width, hiddenWidth);
    expect(tester.getSize(find.text(formatted)).width, hiddenCodeWidth);

    await tester.tap(find.text('outside'));
    await tester.pump();

    expect(find.byType(KcHiddenOtpCode), findsNWidgets(2));
    expect(find.text(formatted), findsNothing);
    expect(find.text(nextFormatted), findsNothing);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('揭开后 10 秒自动隐藏', (tester) async {
    final token = testToken();
    final test = makeController(
      preferences: const AppPreferences(codeAnimation: CodeAnimation.off),
      items: <VaultItem>[token],
      now: _fixedNow,
    );
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    test.controller.clock.seconds.value = fixedSeconds;

    await pumpKcPage(
      tester,
      controller: test.controller,
      page: Scaffold(
        body: KcTokenTile(
          item: token,
          clock: test.controller.clock,
          showCode: false,
          showNext: false,
          grouping: CodeGrouping.auto,
          onTap: () {},
        ),
      ),
    );

    await tester.tap(find.byType(KcHiddenOtpCode));
    await tester.pump();
    expect(find.byType(KcHiddenOtpCode), findsNothing);

    await tester.pump(const Duration(seconds: 11));
    expect(find.byType(KcHiddenOtpCode), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('8 位令牌隐藏后仍是 8 个圆点', (tester) async {
    final token = testToken(digits: 8);
    final test = makeController(
      preferences: const AppPreferences(codeAnimation: CodeAnimation.off),
      items: <VaultItem>[token],
      now: _fixedNow,
    );
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    test.controller.clock.seconds.value = fixedSeconds;

    await pumpKcPage(
      tester,
      controller: test.controller,
      page: Scaffold(
        body: KcTokenTile(
          item: token,
          clock: test.controller.clock,
          showCode: false,
          showNext: false,
          grouping: CodeGrouping.auto,
          onTap: () {},
        ),
      ),
    );

    final formatted = formattedAt(token.totp!);
    expect(formatted.length, 9);
    expect(hiddenOtpCode(formatted), '•••• ••••');
    expect(find.byType(KcHiddenOtpCode), findsOneWidget);
    await disposeTestController(tester, test.controller);
  });

  testWidgets('详情页点击隐藏验证码后揭开并复制，点外部隐藏', (tester) async {
    final token = testToken();
    final test = makeController(
      preferences: const AppPreferences(
        showTokenCodes: false,
        showNextToken: true,
        codeAnimation: CodeAnimation.off,
      ),
      items: <VaultItem>[token],
      now: _fixedNow,
    );
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    test.controller.clock.seconds.value = fixedSeconds;

    await pumpKcPage(
      tester,
      controller: test.controller,
      page: const ItemDetailPage(itemId: 'token-1'),
    );

    final formatted = formattedAt(token.totp!);
    // 主验证码与下一组各一行圆点。
    expect(find.byType(KcHiddenOtpCode), findsNWidgets(2));

    await tester.tap(find.byType(KcHiddenOtpCode).first);
    await tester.pump();
    expect(find.text(formatted), findsOneWidget);

    await tester.tap(find.text('GitHub').first);
    await tester.pump();
    expect(find.byType(KcHiddenOtpCode), findsNWidgets(2));
    await disposeTestController(tester, test.controller);
  });
}
