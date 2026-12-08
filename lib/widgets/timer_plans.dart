/// 定时计划编辑器（对应 MP components/timer-plans）
///
/// 计划模型与后端 TimerPlanModel 对齐：{planType: 'day'|'week'|'month', num?, time: 'HH:mm'}
/// - day 每天：仅需时间；week 每周：num=1~7；month 每月：num=1~28；分钟级精度
/// - 自带一栏头部（左「定时计划 n/max」右「+添加」），新增默认 每周一 08:00
/// - 每个计划一块：摘要行 + 周期分段选择 + 星期快选 / 日期宫格 + 时间
library;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../utils/formatters.dart';
import 'common.dart';

class TimerPlans extends StatefulWidget {
  const TimerPlans({
    super.key,
    this.initialPlans = const [],
    this.max = 2,
    this.onChanged,
  });

  /// 回填计划：[{type, num?, time}]（页面模型）或后端模型 [{planType, num?, time}]
  final List<Map<String, dynamic>> initialPlans;

  /// 最多计划条数（同步 timerMaxPlans=2）
  final int max;

  /// 计划变化回调：detail = {plans: [{planType, num?, time}]}（后端模型）
  final ValueChanged<List<Map<String, dynamic>>>? onChanged;

  @override
  State<TimerPlans> createState() => TimerPlansState();
}

class TimerPlansState extends State<TimerPlans> {
  static const _typeNames = ['每天', '每周', '每月'];
  static const _typeValues = ['day', 'week', 'month'];
  static const _weekNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  static final _monthNames =
      List.generate(28, (d) => '${d + 1}日');

  List<Map<String, dynamic>> _rows = [];

  @override
  void initState() {
    super.initState();
    _rows = widget.initialPlans.map(_toRow).toList();
  }

  Map<String, dynamic> _toRow(Map<dynamic, dynamic> p) {
    final type = _typeValues.contains(p['type'] ?? p['planType'])
        ? (p['type'] ?? p['planType']).toString()
        : 'day';
    var num = int.tryParse((p['num'] ?? 1).toString()) ?? 1;
    // 每周只有 1~7：从「每月 15 日」切到「每周」时收敛，避免星期下标越界
    num = num.clamp(1, type == 'week' ? 7 : 28);
    return {
      'type': type,
      'typeIndex': _typeValues.indexOf(type),
      'num': num,
      'time': (p['time'] ?? '08:00').toString(),
    };
  }

  /// 输出后端模型（day 不带 num）
  List<Map<String, dynamic>> toPlans() {
    return _rows.map((r) {
      final plan = <String, dynamic>{
        'planType': r['type'],
        'time': r['time'],
      };
      if (r['type'] == 'week' || r['type'] == 'month') {
        plan['num'] = r['num'];
      }
      return plan;
    }).toList();
  }

  void _emit() => widget.onChanged?.call(toPlans());

  void _addPlan() {
    if (_rows.length >= widget.max) return;
    setState(() => _rows.add(_toRow({'type': 'week', 'num': 1, 'time': '08:00'})));
    _emit();
  }

  void _removePlan(int idx) {
    setState(() => _rows.removeAt(idx));
    _emit();
  }

  void _onTypeChange(int idx, int typeIndex) {
    setState(() {
      _rows[idx] = _toRow({
        'type': _typeValues[typeIndex],
        'num': _rows[idx]['num'],
        'time': _rows[idx]['time'],
      });
    });
    _emit();
  }

  void _onNumChange(int idx, int num) {
    setState(() {
      _rows[idx] = _toRow({
        'type': _rows[idx]['type'],
        'num': num,
        'time': _rows[idx]['time'],
      });
    });
    _emit();
  }

  Future<void> _onTimeChange(int idx) async {
    final old = _rows[idx]['time'].toString().split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime:
          TimeOfDay(hour: int.tryParse(old[0]) ?? 8, minute: int.tryParse(old[1]) ?? 0),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null) return;
    final time =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    setState(() {
      _rows[idx] = _toRow({
        'type': _rows[idx]['type'],
        'num': _rows[idx]['num'],
        'time': time,
      });
    });
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final full = _rows.length >= widget.max;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 头部：标题 + 已用/上限 + 添加
        Row(
          children: [
            const Text('定时计划',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textMain)),
            const SizedBox(width: 8),
            Text('${_rows.length}/${widget.max}',
                style: AppText.num(13, color: AppColors.textWeak, weight: FontWeight.w500)),
            const Spacer(),
            Material(
              color: full ? AppColors.fill : AppColors.primaryLight,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: full ? null : _addPlan,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded,
                          size: 16, color: full ? AppColors.textWeak : AppColors.primary),
                      const SizedBox(width: 2),
                      Text(full ? '已达上限' : '添加',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: full ? AppColors.textWeak : AppColors.primary)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_rows.isEmpty)
          _buildEmpty()
        else
          for (var i = 0; i < _rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _buildRow(i),
          ],
      ],
    );
  }

  Widget _buildEmpty() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(AppDims.radiusTile),
      ),
      child: const Row(
        children: [
          Icon(Icons.event_busy_outlined, size: 22, color: AppColors.textWeak),
          SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('暂无定时计划',
                    style: TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textSub)),
                SizedBox(height: 2),
                Text('添加后将按计划自动执行同步',
                    style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 计划摘要（如「每周一 08:00」）
  String _summary(Map<String, dynamic> row) {
    final type = row['type'] as String;
    final num = row['num'] as int;
    final time = row['time'].toString();
    if (type == 'week') return '每${_weekNames[num.clamp(1, 7) - 1]} $time';
    if (type == 'month') return '每月${_monthNames[num - 1]} $time';
    return '每天 $time';
  }

  /// 单个计划：摘要行 + 周期分段选择 +（每周：星期快选）+ 日期/时间
  Widget _buildRow(int i) {
    final row = _rows[i];
    final type = row['type'] as String;
    final num = row['num'] as int;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 12),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(AppDims.radiusTile),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.event_repeat_rounded, size: 17, color: AppColors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _summary(row),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textMain),
                ),
              ),
              IconButton(
                onPressed: () => _removePlan(i),
                tooltip: '删除计划',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.delete_outline_rounded, size: 19, color: AppColors.textWeak),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTypeSegment(i, row['typeIndex'] as int),
                if (type == 'week') ...[
                  const SizedBox(height: 10),
                  _buildWeekChips(i, num.clamp(1, 7)),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (type == 'month') ...[
                      Expanded(
                        child: _fieldTile(
                          icon: Icons.calendar_today_rounded,
                          label: '日期',
                          value: _monthNames[num - 1],
                          onTap: () => _pickMonthDay(i),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: _fieldTile(
                        icon: Icons.access_time_rounded,
                        label: '时间',
                        value: row['time'].toString(),
                        onTap: () => _onTimeChange(i),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 周期分段选择：每天 / 每周 / 每月（直接点选，不再弹二级面板）
  Widget _buildTypeSegment(int i, int typeIndex) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.border.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          for (var t = 0; t < _typeNames.length; t++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: t == typeIndex ? null : () => _onTypeChange(i, t),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t == typeIndex ? Colors.white : Colors.white.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _typeNames[t],
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: t == typeIndex ? FontWeight.w700 : FontWeight.w500,
                      color: t == typeIndex ? AppColors.primary : AppColors.textSub,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 星期快选：一 ~ 日 七个圆点
  Widget _buildWeekChips(int i, int num) {
    const short = ['一', '二', '三', '四', '五', '六', '日'];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var d = 1; d <= 7; d++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: d == num ? null : () => _onNumChange(i, d),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: d == num ? AppColors.primary : Colors.white,
              ),
              child: Text(
                short[d - 1],
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: d == num ? FontWeight.w700 : FontWeight.w500,
                  color: d == num ? Colors.white : AppColors.textSub,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 字段块：图标 + 标签 + 当前值 + 箭头，整块可点
  Widget _fieldTile({
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(11),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
          child: Row(
            children: [
              Icon(icon, size: 16, color: AppColors.textWeak),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.textWeak)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.num(15, color: AppColors.textMain),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textWeak),
            ],
          ),
        ),
      ),
    );
  }

  /// 每月几号：7 列日期宫格面板
  Future<void> _pickMonthDay(int i) async {
    final current = _rows[i]['num'] as int;
    final picked = await showAppSheet<int>(
      context,
      title: '每月执行日期',
      subtitle: '为保证每月都能执行，可选 1 ~ 28 日',
      builder: (ctx) => GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        children: [
          for (var d = 1; d <= 28; d++)
            Material(
              color: d == current ? AppColors.primary : AppColors.fill,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Navigator.pop(ctx, d),
                child: Center(
                  child: Text(
                    '$d',
                    style: AppText.num(15,
                        color: d == current ? Colors.white : AppColors.textMain),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (picked != null) _onNumChange(i, picked);
  }
}

/// 重复计划校验（与 Web TimerDialog isPlanDuplicate 同口径）
bool hasDuplicatePlans(List<Map<String, dynamic>> plans) {
  final keys =
      plans.map((p) => '${p['planType']}-${p['num'] ?? ''}-${p['time']}').toList();
  return keys.asMap().entries.any((e) => keys.indexOf(e.value) != e.key);
}

/// 获取时区（TimerPlans 保存时构建 timerModel 用）
String currentTimezone() => Formatters.getTimezone();
