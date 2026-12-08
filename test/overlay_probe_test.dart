import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spirited_app/core/http_client.dart';

/// 回归：LoadingManager/Toast 通过 navigatorKey 取 Overlay。
/// 旧实现 Overlay.of(navigatorKey.currentContext) 在 Navigator context 上方
/// 找不到 Overlay 祖先，release 下抛 "Null check operator used on a null value"。
void main() {
  testWidgets('LoadingManager.show / Toast.show 不抛异常且能插入', (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: ApiClient.navigatorKey,
      home: const Scaffold(body: SizedBox()),
    ));

    LoadingManager.show('测试');
    await tester.pump();
    expect(find.text('测试'), findsOneWidget);

    Toast.show('toast内容');
    await tester.pump();
    expect(find.text('toast内容'), findsOneWidget);

    LoadingManager.hide();
    await tester.pump();
    expect(find.text('测试'), findsNothing);

    // 消化 Toast 的 2 秒自动移除定时器
    await tester.pump(const Duration(seconds: 3));
  });
}
