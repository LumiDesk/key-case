import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/pages/sheets.dart';

void main() {
  testWidgets('连续复制同一敏感值会重置计时，不被旧计时器提前清除', (tester) async {
    var clipboard = '';
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>;
        clipboard = args['text'] as String? ?? '';
        return null;
      }
      if (call.method == 'Clipboard.getData') {
        return <String, Object?>{'text': clipboard};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  copyToClipboard(context, 'top-secret', feedback: false),
              child: const Text('copy'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('copy'));
    await tester.pump();
    expect(clipboard, 'top-secret');

    await tester.pump(const Duration(seconds: 40));
    await tester.tap(find.text('copy'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(clipboard, 'top-secret');

    await tester.pump(const Duration(seconds: 40));
    expect(clipboard, isEmpty);
  });
}
