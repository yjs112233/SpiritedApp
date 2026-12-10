/// Tab 页共用视觉组件（传输 / 同步 / 我的）
///
/// 与「云存储」首页保持同一套设计语言：问候式页头（小字 eyebrow + 26pt 粗体大标题）、
/// 圆形图标按钮（白底柔影 / 渐变实心）、渐变概览卡、白色柔影卡片、胶囊操作按钮。
/// 颜色、圆角、投影取值与 cloud_list_page.dart 的私有令牌保持同值。
library;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 标题墨色（与云存储首页一致，比 textMain 略偏蓝）
const Color kTabInk = Color(0xFF1D2233);

/// 品牌渐变（概览卡 / 实心按钮 / 进度条）
const List<Color> kTabBrandGradient = [Color(0xFF6C96FF), Color(0xFF3F63F0)];

/// 卡片圆角
const double kTabCardRadius = 18;

/// 卡片柔和投影
const List<BoxShadow> kTabSoftShadow = [
  BoxShadow(
    color: Color(0x0F1F3A8A),
    blurRadius: 20,
    offset: Offset(0, 6),
  ),
];

/// 页面顶部淡蓝氛围渐变（放在 Stack 最底层，向下融入页面底色）
Widget tabBackdrop() {
  return const Positioned(
    top: 0,
    left: 0,
    right: 0,
    height: 320,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFE3EBFF), AppColors.pageBg],
        ),
      ),
    ),
  );
}

/// 页头：小字 eyebrow + 大标题，右侧为操作按钮组
class TabHeader extends StatelessWidget {
  const TabHeader({
    super.key,
    required this.eyebrow,
    required this.title,
    this.actions = const [],
  });

  final String eyebrow;
  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  eyebrow,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textWeak,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 26,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                    color: kTabInk,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            actions[i],
          ],
        ],
      ),
    );
  }
}

/// 40 圆形图标按钮：白底柔影（默认）或品牌渐变实心（[filled]）
class TabRoundButton extends StatelessWidget {
  const TabRoundButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.filled = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: filled ? null : Colors.white,
          gradient: filled
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: kTabBrandGradient,
                )
              : null,
          boxShadow: filled
              ? [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                ]
              : kTabSoftShadow,
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: Icon(
                icon,
                size: filled ? 22 : 20,
                color: filled ? Colors.white : kTabInk,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 白色柔影卡片（圆角 18，无描边；可点击时带水波纹）
class TabCard extends StatelessWidget {
  const TabCard({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 14),
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kTabCardRadius),
        boxShadow: kTabSoftShadow,
      ),
      child: Material(
        color: AppColors.cardBg,
        borderRadius: BorderRadius.circular(kTabCardRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// 渐变概览卡（与云存储「已用空间」卡同源：渐变 + 光斑 + 投影）
class TabSummaryCard extends StatelessWidget {
  const TabSummaryCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: kTabBrandGradient,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.32),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(right: -46, top: -56, child: _glow(170, 0.10)),
          Positioned(right: 36, bottom: -84, child: _glow(150, 0.07)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: child,
          ),
        ],
      ),
    );
  }

  static Widget _glow(double size, double alpha) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: alpha),
      ),
    );
  }
}

/// 分组标题（如「我的云盘 3」）
class TabSectionTitle extends StatelessWidget {
  const TabSectionTitle({super.key, required this.title, this.count});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 26, 4, 12),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: kTabInk,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 胶囊操作按钮（浅色底 + 同色字与图标，命中区域不小于 32）
/// [label] 为空串时只显示图标（如卡片右上「更多」）
class TabActionButton extends StatelessWidget {
  const TabActionButton({
    super.key,
    this.label = '',
    required this.icon,
    required this.color,
    required this.onTap,
    this.background,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  /// 底色，默认取 [color] 的 10% 浅底；放在深色/渐变卡面上时可传白色
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return Material(
      color: background ?? color.withValues(alpha: 0.10),
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                if (label.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 圆角渐变进度条（[value] 取 0~1）
class TabProgressBar extends StatelessWidget {
  const TabProgressBar({
    super.key,
    required this.value,
    this.height = 6,
    this.colors = kTabBrandGradient,
    this.track = const Color(0xFFEEF1F7),
  });

  final double value;
  final double height;
  final List<Color> colors;
  final Color track;

  @override
  Widget build(BuildContext context) {
    final v = value.isNaN ? 0.0 : value.clamp(0.0, 1.0).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: track)),
            // heightFactor 必须给：Stack 对非定位子节点是松约束，
            // 不撑满高度的话填充层高度为 0（表现为进度条永远是灰色轨道）
            FractionallySizedBox(
              widthFactor: v,
              heightFactor: 1,
              alignment: Alignment.centerLeft,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: colors),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
