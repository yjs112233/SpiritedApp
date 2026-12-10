/// 定时计划编辑器（对应 MP components/timer-plans）
///
/// 计划模型与后端 TimerPlanModel 对齐：{planType: 'day'|'week'|'month', num?, time: 'HH:mm'}
/// - day 每天：仅需时间；week 每周：num=1~7；month 每月：num=1~28；分钟级精度
/// - 交互对齐 Web TimerDialog：每个计划一行下拉框（周期 / 星期或日期 / 时 : 分），
///   列表下方「添加计划」按钮（达到上限后隐藏），新增默认 每周一 08:00
library;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../utils/formatters.dart';

class TimerPlans extends StatefulWidget {
  const TimerPlans({
    super.key,
    this.initialPlans = const [],
    this.max = 2,
    this.showEmptyHint = true,
    this.onChanged,
  });

  /// 回填计划：[{type, num?, time}]（页面模型）或后端模型 [{planType, num?, time}]
  final List<Map<String, dynamic>> initialPlans;

  /// 最多计划条数（同步 timerMaxPlans=2）
  final int max;

  /// 无计划时是否显示「暂无定时计划…」占位提示（创建页关闭，仅保留添加按钮）
  final bool showEmptyHint;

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

  void _setTime(int idx, {String? hour, String? minute}) {
    final old = _rows[idx]['time'].toString().split(':');
    final h = hour ?? _two(old.isNotEmpty ? old[0] : '08');
    final m = minute ?? _two(old.length > 1 ? old[1] : '00');
    setState(() {
      _rows[idx] = _toRow({
        'type': _rows[idx]['type'],
        'num': _rows[idx]['num'],
        'time': '$h:$m',
      });
    });
    _emit();
  }

  static String _two(String v) => v.padLeft(2, '0');

  static final _hours = List.generate(24, (i) => _two('$i'));
  static final _minutes = List.generate(60, (i) => _two('$i'));

  @override
  Widget build(BuildContext context) {
    final duplicate = hasDuplicatePlans(toPlans());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Text('定时计划',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textMain)),
            const SizedBox(width: 8),
            Text('已设 ${_rows.length}/${widget.max}',
                style: const TextStyle(fontSize: 12, color: AppColors.textWeak)),
          ],
        ),
        const SizedBox(height: 10),
        if (_rows.isEmpty && widget.showEmptyHint)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text('暂无定时计划，添加后将按计划自动执行',
                style: TextStyle(fontSize: 12.5, color: AppColors.textWeak)),
          ),
        for (var i = 0; i < _rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _buildRow(i),
          ),
        if (duplicate)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(Icons.error_outline_rounded, size: 14, color: AppColors.danger),
                SizedBox(width: 4),
                Text('存在相同的定时计划，请修改',
                    style: TextStyle(fontSize: 12, color: AppColors.danger)),
              ],
            ),
          ),
        // 未达上限才显示添加按钮（与 Web 一致）
        if (_rows.length < widget.max)
          Material(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _addPlan,
              child: const SizedBox(
                height: 42,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_rounded, size: 18, color: AppColors.primary),
                    SizedBox(width: 4),
                    Text('添加计划',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.primary)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 单个计划一行：周期 ▾ [星期/日期 ▾] 时 ▾ : 分 ▾  删除
  Widget _buildRow(int i) {
    final row = _rows[i];
    final type = row['type'] as String;
    final num = row['num'] as int;
    final time = row['time'].toString().split(':');
    final hour = _two(time.isNotEmpty ? time[0] : '08');
    final minute = _two(time.length > 1 ? time[1] : '00');

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: _dropdown<int>(
              value: row['typeIndex'] as int,
              label: _typeNames[row['typeIndex'] as int],
              items: {for (var t = 0; t < _typeNames.length; t++) t: _typeNames[t]},
              onSelected: (t) => _onTypeChange(i, t),
            ),
          ),
          if (type == 'week') ...[
            const SizedBox(width: 6),
            Expanded(
              flex: 5,
              child: _dropdown<int>(
                value: num,
                label: _weekNames[num - 1],
                items: {for (var d = 1; d <= 7; d++) d: _weekNames[d - 1]},
                onSelected: (d) => _onNumChange(i, d),
              ),
            ),
          ],
          if (type == 'month') ...[
            const SizedBox(width: 6),
            Expanded(
              flex: 5,
              child: _dropdown<int>(
                value: num,
                label: _monthNames[num - 1],
                items: {for (var d = 1; d <= 28; d++) d: _monthNames[d - 1]},
                onSelected: (d) => _onNumChange(i, d),
              ),
            ),
          ],
          const SizedBox(width: 6),
          Expanded(
            flex: 4,
            child: _dropdown<String>(
              value: hour,
              label: hour,
              items: {for (final h in _hours) h: h},
              onSelected: (h) => _setTime(i, hour: h),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 3),
            child: Text(':',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textSub)),
          ),
          Expanded(
            flex: 4,
            child: _dropdown<String>(
              value: minute,
              label: minute,
              items: {for (final m in _minutes) m: m},
              onSelected: (m) => _setTime(i, minute: m),
            ),
          ),
          SizedBox(
            width: 34,
            height: 36,
            child: IconButton(
              onPressed: () => _removePlan(i),
              tooltip: '删除计划',
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textWeak),
            ),
          ),
        ],
      ),
    );
  }

  /// 下拉框：白底小块 + 下拉箭头，点开为可滚动的选项菜单（当前项高亮）
  Widget _dropdown<T>({
    required T value,
    required String label,
    required Map<T, String> items,
    required ValueChanged<T> onSelected,
  }) {
    return PopupMenuButton<T>(
      initialValue: value,
      onSelected: onSelected,
      tooltip: '',
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 84, maxHeight: 280),
      itemBuilder: (_) => [
        for (final e in items.entries)
          PopupMenuItem<T>(
            value: e.key,
            height: 40,
            child: Text(
              e.value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: e.key == value ? FontWeight.w700 : FontWeight.w400,
                color: e.key == value ? AppColors.primary : AppColors.textMain,
              ),
            ),
          ),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.only(left: 8, right: 2),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textMain),
              ),
            ),
            const Icon(Icons.arrow_drop_down_rounded, size: 18, color: AppColors.textWeak),
          ],
        ),
      ),
    );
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
