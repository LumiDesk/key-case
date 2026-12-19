import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/app/otp/otp_clock.dart';

import 'support/controller_factory.dart';
import 'support/hosts.dart';

void main() {
  testWidgets('时钟对齐整秒边界，暂停时不走时、恢复后立即补 tick', (tester) async {
    var now = DateTime(2026, 1, 1, 0, 0, 0, 900);
    final clock = OtpClock(now: () => now);
    addTearDown(clock.dispose);
    final initial = now.millisecondsSinceEpoch ~/ 1000;
    expect(clock.seconds.value, initial);

    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(clock.seconds.value, initial + 1);

    clock.pause();
    now = now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(clock.seconds.value, initial + 1);

    clock.resume();
    expect(clock.seconds.value, initial + 6);
    clock.dispose();
  });

  testWidgets('锁定后回前台不会重新启动令牌时钟', (tester) async {
    var now = DateTime(2026, 1, 1, 0, 0, 0);
    final test = makeController(
      items: <VaultItem>[testToken()],
      now: () => now,
    );
    await test.controller.bootstrap();
    await test.controller.unlock('pw');
    final clock = test.controller.clock;
    final initial = clock.seconds.value;

    test.controller.handleAppPaused();
    test.controller.handleAppResumed();
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));

    expect(clock.seconds.value, initial);
    test.controller.dispose();
  });
}
