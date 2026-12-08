import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spirited_app/core/http_client.dart';

/// 回归：页面在 didChangeDependencies（构建阶段）里发起带 loading 的请求时，
/// LoadingManager.show 不能抛异常，且随后的 hide 必须能把遮罩移除。
/// 旧实现在构建阶段直接 overlay.insert 会抛 "setState() called during build"，
/// 请求因此根本没发出、也就没有对应的 hide，遮罩永久残留（返回上一页仍在转圈）。
class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    LoadingManager.show('构建期加载');
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}

void main() {
  testWidgets('构建阶段 show 不抛异常，hide 后遮罩消失', (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: ApiClient.navigatorKey,
      home: const Scaffold(body: SizedBox()),
    ));

    ApiClient.navigatorKey.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => const _Probe()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('构建期加载'), findsOneWidget);

    LoadingManager.hide();
    await tester.pump();
    expect(find.text('构建期加载'), findsNothing);
  });

  testWidgets('构建阶段 show 后立即 hide：遮罩不会在下一帧冒出来', (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: ApiClient.navigatorKey,
      home: const Scaffold(body: SizedBox()),
    ));

    ApiClient.navigatorKey.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => Builder(builder: (_) {
        LoadingManager.show('闪现');
        LoadingManager.hide();
        return const Scaffold(body: SizedBox());
      }),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('闪现'), findsNothing);
  });
}
