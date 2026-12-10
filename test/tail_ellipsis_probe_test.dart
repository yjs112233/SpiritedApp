// 临时探针：验证 TextPainter 在 maxWidth 约束下 width 的钳制行为，
// 以及 _tailEllipsis 的保尾部省略逻辑
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const style = TextStyle(fontSize: 11.5, color: Colors.black);

  test('TextPainter maxWidth 约束下 width 被钳制', () {
    final painter = TextPainter(
      text: const TextSpan(text: '百度网盘/Test/2023/pig.txt', style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    painter.layout(maxWidth: 72);
    final clampedWidth = painter.width;
    painter.layout(maxWidth: double.infinity);
    final intrinsicWidth = painter.width;
    painter.dispose();
    // 关键断言：约束布局的 width 不反映真实溢出
    debugPrint('clamped=$clampedWidth intrinsic=$intrinsicWidth');
    expect(clampedWidth < intrinsicWidth, isTrue,
        reason: '若失败说明钳制假设不成立，需另找原因');
  });

  test('保尾部省略：…+最长可行后缀', () {
    String tail(String p, double maxWidth) {
      final painter = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
      bool fits(String s) {
        painter.text = TextSpan(text: s, style: style);
        painter.layout(maxWidth: double.infinity);
        return painter.width <= maxWidth;
      }

      if (fits(p)) {
        painter.dispose();
        return p;
      }
      var lo = 0, hi = p.length, best = 0;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (fits('…${p.substring(p.length - mid)}')) {
          best = mid;
          lo = mid + 1;
        } else {
          hi = mid - 1;
        }
      }
      painter.dispose();
      return best == 0 ? '…' : '…${p.substring(p.length - best)}';
    }

    // 测试环境 Ahem 字体每字形宽=fontSize 11.5px：112px 可放 9 字形「…/pig.txt」
    final r = tail('百度网盘/Test/2023/pig.txt', 112);
    debugPrint('tail=$r');
    expect(r, '…/pig.txt');
  });
}
