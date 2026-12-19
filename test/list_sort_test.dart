import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/pages/list_pages.dart';

import 'support/controller_factory.dart';
import 'support/hosts.dart';

void main() {
  testWidgets('最近更新排序跨首字母分组仍然生效', (tester) async {
    final now = DateTime.utc(2026, 1, 1);
    final alpha = testLogin(
      id: 'alpha',
      title: 'Alpha',
    ).copyWith(updatedAt: now);
    final zeta = testLogin(
      id: 'zeta',
      title: 'Zeta',
    ).copyWith(updatedAt: now.add(const Duration(days: 2)));
    final test = makeController(items: <VaultItem>[alpha, zeta]);
    await test.controller.bootstrap();
    await test.controller.unlock('pw');

    await pumpKcPage(
      tester,
      controller: test.controller,
      page: LoginsPage(onOpenItem: (_) {}, onAdd: () {}),
    );
    expect(
      tester.getTopLeft(find.text('Alpha')).dy,
      lessThan(tester.getTopLeft(find.text('Zeta')).dy),
    );

    await tester.tap(find.byTooltip('排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按最近更新').last);
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('Zeta')).dy,
      lessThan(tester.getTopLeft(find.text('Alpha')).dy),
    );
    await disposeTestController(tester, test.controller);
  });
}
