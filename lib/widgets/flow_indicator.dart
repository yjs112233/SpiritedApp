/// 传输流动指示器（替代原 transfer-right.gif，纯代码动画）
///
/// 设计：三道右向双箭头错峰淡入淡出 + 轻微右滑，
/// 形成「数据向右流动」的节奏感；颜色跟随主题色，与卡片风格统一。
/// 1.2s 无限循环，任意尺寸渲染（矢量，无位图锯齿）。
///
/// [SyncLoop]：同步任务运行指示，圆环上两段圆弧旋转 + 箭头，
/// 体现「循环同步」语义，区别于传输的线性流动。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

class FlowArrow extends StatefulWidget {
  const FlowArrow({super.key, this.size = 22, this.color = AppColors.primary});

  /// 整体占位尺寸（正方形）
  final double size;
  final Color color;

  @override
  State<FlowArrow> createState() => _FlowArrowState();
}

class _FlowArrowState extends State<FlowArrow>
    with SingleTickerProviderStateMixin {
  // 注意：不能写成 late final 字段初始化 —— 那样首次 build 才创建，
  // 元素若在 build 前被移除（如热重载重组树），dispose 访问会抛
  // LateInitializationError；initState 挂载即执行，dispose 恒安全
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 三道箭头横向排列后由 FittedBox 等比缩放进 size 见方区域，
    // 避免直接排布超出占位宽触发 RenderFlex overflow
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) => SizedBox(
        width: widget.size,
        height: widget.size,
        child: FittedBox(
          fit: BoxFit.contain,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(3, (i) {
              // 第 i 道箭头整体相位错开 22%
              final phase = (_controller.value - i * 0.22) % 1.0;
              // 单道生命周期占 55%，其余时间完全透明（形成节奏间隔）
              final t = (phase / 0.55).clamp(0.0, 1.0);
              // 淡入淡出：sin 曲线 0 → 1 → 0
              final opacity = _fade(t);
              // 同步右滑：-1.5px → +1.5px（FittedBox 缩放前坐标）
              final dx = (t - 0.5) * 3.0;
              return Transform.translate(
                offset: Offset(dx, 0),
                child: Opacity(
                  opacity: opacity,
                  child: Icon(Icons.keyboard_double_arrow_right,
                      size: 16, color: widget.color),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  static double _fade(double t) {
    // 抛物线：t=0/1 时为 0，t=0.5 时为 1
    final v = 1 - (2 * t - 1) * (2 * t - 1);
    return v.clamp(0.0, 1.0);
  }
}

/// 同步运行指示：浅色圆环轨道 + 两段错位圆弧顺时针旋转 + 前端箭头，
/// 「绕圈循环」语义，用于同步任务卡（区别于传输的线性箭头流）。
class SyncLoop extends StatefulWidget {
  const SyncLoop({super.key, this.size = 26, this.color = AppColors.primary});

  /// 整体占位尺寸（正方形）
  final double size;
  final Color color;

  @override
  State<SyncLoop> createState() => _SyncLoopState();
}

class _SyncLoopState extends State<SyncLoop>
    with SingleTickerProviderStateMixin {
  // 同 _FlowArrowState：控制器在 initState 创建，保证 dispose 恒安全
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) => SizedBox(
        width: widget.size,
        height: widget.size,
        child: CustomPaint(
          painter: _SyncLoopPainter(progress: _controller.value, color: widget.color),
        ),
      ),
    );
  }
}

class _SyncLoopPainter extends CustomPainter {
  _SyncLoopPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const strokeWidth = 2.2;
    final radius = (size.shortestSide - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // 轨道
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color = color.withValues(alpha: 0.16),
    );

    // 角度基准：0 点在 12 点方向，随时间顺时针增长
    final base = progress * 2 * math.pi - math.pi / 2;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = color;

    // 主弧（亮）+ 对侧次弧（半透明），形成两段错位旋转
    const sweepMain = 2.05;
    canvas.drawArc(rect, base, sweepMain, false, arcPaint);
    canvas.drawArc(
      rect,
      base + math.pi,
      1.15,
      false,
      arcPaint..color = color.withValues(alpha: 0.45),
    );

    // 主弧前端箭头（沿切线指向运动方向）
    final end = base + sweepMain;
    final dir = Offset(math.cos(end), math.sin(end));
    final pos = center + dir * radius;
    final tangent = Offset(-math.sin(end), math.cos(end));
    final tip = pos + tangent * 4.2;
    final w1 = pos + dir * 2.6 - tangent * 1.2;
    final w2 = pos - dir * 2.6 - tangent * 1.2;
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(w1.dx, w1.dy)
      ..lineTo(w2.dx, w2.dy)
      ..close();
    canvas.drawPath(arrow, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SyncLoopPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// 运行中信号点（传输 / 同步运行态卡片的状态胶囊共用）：荧光绿实心点 + 向外扩散淡出的光环（1.6s 循环）
class PulseDot extends StatefulWidget {
  const PulseDot({super.key});

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  // 同 _FlowArrowState：控制器在 initState 创建，保证 dispose 恒安全
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 10,
      height: 10,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          final t = Curves.easeOut.transform(_c.value);
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 5 + 5 * t,
                height: 5 + 5 * t,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.lime.withValues(alpha: 0.55 * (1 - t)),
                ),
              ),
              Container(
                width: 5,
                height: 5,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.lime),
              ),
            ],
          );
        },
      ),
    );
  }
}
