/// 同步任务列表（对应 MP pages/sync/list/list）
///
/// 运行任务（含 relax 待执行，与同步中共用运行态卡面）5s 逐任务轮询；停止/恢复/删除；
/// 同步日志弹窗（10 条/页）；定时设置弹窗（TimerPlans 组件）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/drive_api.dart';
import '../../api/transfer_api.dart';
import '../../core/events.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../core/track.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';
import '../../widgets/flow_indicator.dart';
import '../../widgets/tab_kit.dart';
import '../../widgets/timer_plans.dart';

class SyncListPage extends StatefulWidget {
  const SyncListPage({super.key});

  @override
  State<SyncListPage> createState() => _SyncListPageState();
}

class _SyncListPageState extends State<SyncListPage>
    with WidgetsBindingObserver {
  /// 同步模式（当前仅单向同步，默认选中；卡中间与"更多"弹层共用）
  static const _syncModeLabel = '单向同步';

  List<Map<String, dynamic>> _list = [];
  bool _loading = true;
  bool _isEmpty = false;

  int _pollGeneration = 0;
  bool _pageHidden = false;
  final Set<dynamic> _syncPolling = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UiEvents.taskListVersion.addListener(_onTasksChanged);
    UiEvents.authVersion.addListener(_onAuthChanged);
    _loadSyncList();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    UiEvents.taskListVersion.removeListener(_onTasksChanged);
    UiEvents.authVersion.removeListener(_onAuthChanged);
    _pageHidden = true;
    _pollGeneration++;
    super.dispose();
  }

  void _onTasksChanged() {
    _loadSyncList(force: true);
  }

  /// 登录态变化（登录成功/退出登录）：强制重拉，登录后各 Tab 并行预载
  void _onAuthChanged() {
    _loadSyncList(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _pageHidden = true;
      _pollGeneration++;
    } else if (state == AppLifecycleState.resumed) {
      _pageHidden = false;
      _loadSyncList(force: true);
    }
  }

  Future<void> _sleep(int ms) => Future.delayed(Duration(milliseconds: ms));

  // ===================== 加载 =====================

  Future<void> _loadSyncList({bool silent = false, bool force = false}) async {
    if (Store.getToken().isEmpty) {
      setState(() {
        _list = [];
        _isEmpty = true;
        _loading = false;
      });
      return;
    }
    if (!silent) setState(() => _loading = true);

    if (!force) {
      final cached = Store.getSyncList();
      if (cached != null && cached.isNotEmpty) {
        final formatted = _formatSyncList(cached);
        setState(() {
          _list = formatted;
          _isEmpty = false;
          _loading = false;
        });
        _pollGeneration++;
        _pageHidden = false;
        _startSyncPolling(formatted);
        return;
      }
    }

    try {
      final fresh = await TransferApi.getSyncList(silent: silent);
      Store.setSyncList(fresh);
      final formatted = _formatSyncList(fresh);
      setState(() {
        _list = formatted;
        _isEmpty = fresh.isEmpty;
        _loading = false;
      });
      _pollGeneration++;
      _pageHidden = false;
      _startSyncPolling(formatted);
    } catch (_) {
      if (!silent) setState(() => _loading = false);
    }
  }

  // ===================== 格式化 =====================

  List<Map<String, dynamic>> _formatSyncList(List<dynamic> list) {
    return list
        .map((raw) => _formatSyncItem(Map<String, dynamic>.from(raw as Map)))
        .toList();
  }

  Map<String, dynamic> _formatSyncItem(Map<String, dynamic> item) {
    final status = item['status']?.toString();
    final running = SyncTaskUtils.isRunning(status);
    final statusInfo = _getSyncStatusInfo(status);
    final progress =
        (status == 'execute' || status == 'compare') ? (item['progress'] as Map?) : null;

    final streamItems = <Map<String, dynamic>>[];
    if (status == 'execute' && progress != null && progress['items'] is List) {
      for (final it in progress['items'] as List) {
        if (it is! Map) continue;
        final total = (it['totalSize'] ?? 0) as num;
        final stream = (it['stream'] ?? 0) as num;
        streamItems.add({
          'filename': it['filename'] ?? '未知文件',
          'dir': it['dir'] == true,
          'isRunning': it['run'] != false,
          // 百分比保留 2 位小数（先放大取整再回落，避免浮点尾差）
          'percent': total == 0 ? 0.0 : ((stream / total) * 10000).floor() / 100,
          'sizeText': total > 0 ? Formatters.formatFileSize(total, 1) : '',
        });
      }
    }

    return {
      ...item,
      'isRunning': running,
      'statusLabel': statusInfo.label,
      'statusColor': statusInfo.color,
      'statusText': _enrichSyncStatus(item),
      // relax 待执行：下次执行时间原文 + 剩余秒数（解析失败为 null，卡片回落 statusText）
      'nextTime': status == 'relax' ? _relaxNext(item)?.time : null,
      'nextSeconds': status == 'relax' ? _relaxNext(item)?.seconds : null,
      'sourcePath': _buildSyncPath(item['sourceItem']),
      'destPath': _buildSyncPath(item['destinationItem']),
      'sourceDriveType': item['sourceItem'] is Map
          ? (item['sourceItem']['driveType'] ?? '').toString()
          : '',
      'destDriveType': item['destinationItem'] is Map
          ? (item['destinationItem']['driveType'] ?? '').toString()
          : '',
      'percent': progress != null && progress['rate'] != null
          ? _parseSyncRate(progress['rate'])
          : 0.0,
      'speed': progress != null ? (progress['speed']?.toString() ?? '') : '',
      'streamItems': streamItems,
      'expanded': false,
    };
  }

  static ({String label, int color}) _getSyncStatusInfo(String? status) {
    switch (status) {
      case 'compare':
        return (label: '比对中', color: 0xFF4C7DFF);
      case 'execute':
        return (label: '同步中', color: 0xFF4C7DFF);
      case 'relax':
        return (label: '待执行', color: 0xFF00C48F);
      case 'init':
        return (label: '准备中', color: 0xFFFF9500);
      case 'complate':
        return (label: '已完成', color: 0xFF00C48F);
      case 'stop':
        return (label: '已停止', color: 0xFF999999);
      default:
        return (label: '未知', color: 0xFFCCCCCC);
    }
  }

  /// 富化状态描述（对应 Web convertSyncTime）
  String _enrichSyncStatus(Map<String, dynamic> item) {
    final status = item['status']?.toString();
    final desc = item['statusDesc']?.toString() ?? '';
    final progress = item['progress'] as Map?;
    if (status == 'compare' && progress != null) {
      return '$desc(${progress['totalCount'] ?? 0}项,${Formatters.formatFileSize(progress['totalSize'] ?? 0, 2)})';
    }
    if (status == 'execute') {
      // 进度与速度已在运行卡片其他区域展示，状态描述不再追加 (xx%,xx/s)
      return desc;
    }
    if (status == 'relax') {
      final next = _relaxNext(item);
      if (next == null) return desc;
      final seconds = next.seconds;
      String timeDesc;
      if (seconds < 60) {
        timeDesc = '$seconds秒';
      } else {
        final hours = seconds ~/ 3600;
        final minutes = (seconds % 3600) ~/ 60;
        timeDesc = '$hours时$minutes分';
      }
      return '$_relaxPrefix还有$timeDesc';
    }
    return desc;
  }

  static const _relaxPrefix = '下次同步时间：';

  /// relax 待执行：从 statusDesc（「下次同步时间：yyyy/MM/dd HH:mm:ss」）解析
  /// 下次执行时间原文与剩余秒数（已过点记 0）；解析失败返回 null
  static ({String time, int seconds})? _relaxNext(Map<String, dynamic> item) {
    var timeStr = item['statusDesc']?.toString() ?? '';
    if (timeStr.startsWith(_relaxPrefix)) {
      timeStr = timeStr.substring(_relaxPrefix.length);
    }
    timeStr = timeStr.trim();
    final target = DateTime.tryParse(timeStr.replaceAll('/', '-'))?.millisecondsSinceEpoch;
    if (target == null) return null;
    var seconds = ((target - DateTime.now().millisecondsSinceEpoch) / 1000).floor();
    if (seconds < 0) seconds = 0;
    return (time: timeStr, seconds: seconds);
  }

  /// 倒计时拆成（数字, 单位）片段，卡片上数字用数字字体、单位用小号正文；
  /// 空列表表示已到点（展示「即将执行」）
  static List<(String, String)> _countdownParts(int seconds) {
    if (seconds <= 0) return const [];
    if (seconds < 60) return [('$seconds', '秒')];
    final days = seconds ~/ 86400;
    final hours = (seconds % 86400) ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    if (days > 0) return [('$days', '天'), ('$hours', '时')];
    if (hours > 0) return [('$hours', '时'), ('$minutes', '分')];
    return [('$minutes', '分')];
  }

  static String _buildSyncPath(dynamic item) {
    if (item is! Map) return '';
    var path = '';
    final nodeArray = item['nodeArray'];
    if (nodeArray is List && nodeArray.isNotEmpty) {
      path = nodeArray.map((n) => n is Map ? n['name'] : '').join('/');
    }
    final name = item['name']?.toString() ?? '';
    return path.isNotEmpty ? '$path/$name' : name;
  }

  static double _parseSyncRate(dynamic rate) {
    final n = double.tryParse(rate?.toString() ?? '');
    if (n == null) return 0;
    return n.clamp(0, 100);
  }

  // ===================== 轮询 =====================

  void _startSyncPolling(List<Map<String, dynamic>> list) {
    final gen = _pollGeneration;
    for (final task in list) {
      if (task['isRunning'] == true) {
        _pollSyncTask(task['id'], gen);
      }
    }
  }

  Future<void> _pollSyncTask(dynamic taskId, int gen) async {
    if (_syncPolling.contains(taskId)) return;
    _syncPolling.add(taskId);
    try {
      while (mounted && !_pageHidden && gen == _pollGeneration) {
        await _sleep(5000);
        if (!mounted || _pageHidden || gen != _pollGeneration) break;

        final cur = _list.where((t) => t['id'] == taskId).toList();
        if (cur.isEmpty || !SyncTaskUtils.isRunning(cur[0]['status']?.toString())) break;

        try {
          final item = await TransferApi.getSyncTask(taskId);
          if (item == null || item['id'] == null) break;
          _applySyncItem(item);
          if (!SyncTaskUtils.isRunning(item['status']?.toString())) break;
        } catch (_) {
          // 瞬时失败继续下一轮
        }
      }
    } finally {
      _syncPolling.remove(taskId);
    }
  }

  /// 原地刷新（保留展开态）
  Map<String, dynamic>? _applySyncItem(Map<String, dynamic> item) {
    final idx = _list.indexWhere((t) => t['id'] == item['id']);
    if (idx == -1) return null;
    final old = _list[idx];
    final formatted = _formatSyncItem(item);
    formatted['expanded'] = old['expanded'];
    setState(() => _list[idx] = formatted);
    Store.updateSync(item);
    return formatted;
  }

  Future<Map<String, dynamic>?> _flushSyncTask(dynamic taskId) async {
    try {
      final item = await TransferApi.getSyncTask(taskId);
      if (item == null || item['id'] == null) return null;
      if (!mounted) return null;
      return _applySyncItem(item);
    } catch (_) {
      return null;
    }
  }

  // ===================== 操作 =====================

  Future<void> _goCreate() async {
    if (Store.getToken().isEmpty) {
      Toast.show('请先登录');
      Navigator.pushNamed(context, '/login');
      return;
    }
    var drives = Store.getDrives();
    if ((drives == null || drives.isEmpty) && Store.getToken().isNotEmpty) {
      LoadingManager.show('检查云存储...');
      try {
        drives = await DriveApi.getDriveList();
      } catch (_) {
        drives = [];
      }
      LoadingManager.hide();
    }
    if (!mounted) return;
    if (drives == null || drives.isEmpty) {
      Toast.show('请先授权云存储');
      Navigator.pushNamed(context, '/cloud/add');
      return;
    }
    Navigator.pushNamed(context, '/sync/create');
  }

  Future<void> _stopSyncTask(Map<String, dynamic> task) async {
    final ok = await showConfirm(
      context,
      title: '停止同步',
      content: '是否要停止当前正在运行的同步任务？',
      confirmText: '停止',
      danger: true,
    );
    if (!ok) return;
    LoadingManager.show('停止中...');
    try {
      await TransferApi.stopSync(task['id']);
      // 等后端状态落库后再刷新
      await _sleep(3000);
      await _flushSyncTask(task['id']);
      LoadingManager.hide();
      Track.event('任务-停止同步');
      Toast.show('已停止');
    } catch (e) {
      LoadingManager.hide();
      Toast.show(e is ApiException ? e.message : '操作失败');
    }
  }

  Future<void> _resumeSyncTask(Map<String, dynamic> task) async {
    final isDone = task['status']?.toString() == 'complate';
    final ok = await showConfirm(
      context,
      title: isDone ? '重新同步' : '恢复同步',
      content: '是否立即恢复同步',
    );
    if (!ok) return;
    LoadingManager.show('恢复中...');
    try {
      await TransferApi.resumeSync(task['id']);
      await _sleep(2000);
      final item = await _flushSyncTask(task['id']);
      LoadingManager.hide();
      Track.event('任务-恢复同步');
      Toast.show(isDone ? '已开始同步' : '已恢复');
      if (item != null && item['isRunning'] == true) {
        _pollSyncTask(task['id'], _pollGeneration);
      }
    } catch (e) {
      LoadingManager.hide();
      Toast.show(e is ApiException ? e.message : '操作失败');
    }
  }

  Future<void> _deleteSyncTask(Map<String, dynamic> task) async {
    final ok = await showConfirm(
      context,
      title: '删除任务',
      content: '确定删除该同步任务？',
      confirmText: '删除',
      danger: true,
    );
    if (!ok) return;
    try {
      await TransferApi.deleteSync(task['id']);
      Track.event('任务-删除同步');
      Toast.show('已删除');
      Store.removeSync(task['id']);
      setState(() {
        _list = _list.where((t) => t['id'] != task['id']).toList();
        _isEmpty = _list.isEmpty;
      });
    } catch (e) {
      Toast.show(e is ApiException ? e.message : '删除失败');
    }
  }

  /// 更多操作：同步模式 / 同步日志 / 定时设置 / 删除任务（运行中不可删）
  Future<void> _moreActions(Map<String, dynamic> task) async {
    final canDelete = task['isRunning'] != true;
    final actions = canDelete
        ? ['同步模式', '同步日志', '定时设置', '删除任务']
        : ['同步模式', '同步日志', '定时设置'];
    final idx = await showActionSheet(context, actions: actions);
    if (idx == null) return;
    if (idx == 0) {
      _openSyncMode();
    } else if (idx == 1) {
      Track.event('任务-同步日志');
      _openSyncLog(task);
    } else if (idx == 2) {
      Track.event('任务-同步定时设置');
      _openTimerSetting(task);
    } else if (canDelete && idx == 3) {
      _deleteSyncTask(task);
    }
  }

  /// 同步模式选择：当前仅「单向同步」一种，默认选中（预留多模式扩展位）
  Future<void> _openSyncMode() {
    return showAppSheet<void>(
      context,
      title: '同步模式',
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Row(
            children: [
              Icon(Icons.sync_alt_rounded, size: 20, color: AppColors.primary),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _syncModeLabel,
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.ink),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '仅将源目录的新增、删除、修改的版本变化同步到目标目录',
                      style: TextStyle(fontSize: 11.5, color: AppColors.textWeak),
                    ),
                  ],
                ),
              ),
              Icon(Icons.check_circle_rounded, size: 20, color: AppColors.primary),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleExpand(Map<String, dynamic> task) {
    setState(() => task['expanded'] = !(task['expanded'] == true));
  }

  // ===================== 同步日志面板 =====================

  Future<void> _openSyncLog(Map<String, dynamic> task) {
    return showAppSheet<void>(
      context,
      title: '同步日志',
      subtitle: task['name']?.toString(),
      builder: (_) => _SyncLogSheet(taskId: task['id']),
    );
  }

  // ===================== 定时设置面板 =====================

  Future<void> _openTimerSetting(Map<String, dynamic> task) async {
    LoadingManager.show('加载中...');
    List<Map<String, dynamic>> backendPlans;
    try {
      final timerModel = await TransferApi.getSyncTimer(task['id']);
      LoadingManager.hide();
      backendPlans = ((timerModel?['plans'] as List?) ?? [])
          .map((p) => p is Map ? Map<String, dynamic>.from(p) : <String, dynamic>{})
          .toList();
    } catch (e) {
      LoadingManager.hide();
      Toast.show(e is ApiException ? e.message : '加载失败');
      return;
    }
    if (!mounted) return;

    await showAppSheet<void>(
      context,
      title: '定时设置',
      subtitle: task['name']?.toString(),
      builder: (_) => _TimerSheet(
        initialPlans: backendPlans,
        onSave: (plans) async {
          // 任务已存在恒按计划态保存（showExecuteNow=false）
          await TransferApi.updateSyncTimer(task['id'], {
            'type': 'Plan',
            'timezone': Formatters.getTimezone(),
            'plans': plans,
          });
          await _sleep(1000);
          await _flushSyncTask(task['id']);
        },
      ),
    );
  }

  // ===================== 视图 =====================

  @override
  Widget build(BuildContext context) {
    final showEmpty = !_loading && (_isEmpty || _list.isEmpty);

    return Scaffold(
      backgroundColor: AppColors.pageBg,
      body: Stack(
        children: [
          tabBackdrop(),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TabHeader(
                  eyebrow: _eyebrow(),
                  title: '同步',
                  actions: [
                    TabRoundButton(
                      tooltip: '刷新',
                      icon: Icons.refresh_rounded,
                      onTap: () {
                        Track.event('任务-刷新列表', {'tab': 'sync'});
                        _loadSyncList(force: true);
                      },
                    ),
                    TabRoundButton(
                      tooltip: '新建同步任务',
                      icon: Icons.add_rounded,
                      filled: true,
                      onTap: _goCreate,
                    ),
                  ],
                ),
                Expanded(
                  child: _loading
                      ? const SkeletonList(count: 3)
                      : showEmpty
                          ? EmptyView(
                              text: '暂无同步任务',
                              actionText: '新建同步任务',
                              onAction: _goCreate,
                            )
                          : RefreshIndicator(
                              color: AppColors.primary,
                              backgroundColor: Colors.white,
                              onRefresh: () => _loadSyncList(force: true),
                              child: ListView.builder(
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                                itemCount: _list.length,
                                itemBuilder: (_, i) => Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: _buildTaskCard(_list[i]),
                                ),
                              ),
                            ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _eyebrow() {
    // 未登录不展示提示语（保留空位行，与其他 Tab 头部高度一致）
    if (Store.getToken().isEmpty) return '';
    if (_loading || _list.isEmpty) return '自动化文件同步';
    // 运行中 = 正在干活（准备/比对/同步）+ 待执行（等待下次定时触发）
    final live = _list.where((t) => _isLive(t['status']?.toString())).length;
    return live > 0 ? '共 ${_list.length} 个任务 · $live 个运行中' : '共 ${_list.length} 个任务';
  }

  Widget _buildTaskCard(Map<String, dynamic> task) {
    final isRunning = task['isRunning'] == true;
    final status = task['status']?.toString();
    final statusColor = Color(task['statusColor'] is int ? task['statusColor'] : 0xFFCCCCCC);
    final percent = (task['percent'] as num?)?.toDouble() ?? 0;

    // 运行中语义的任务走专属卡面：正在干活的（准备/比对/同步）与 relax「待执行」
    // 同一套设计，后者只是把进度换成「等待下次执行时间」的倒计时
    if (_isLive(status)) return _buildActiveCard(task, status!, percent);

    // 静止态白卡（已完成 / 已停止）：
    // 状态图标底座 + 任务名 + 富化状态副行 → 纵向路线面板 → 创建时间 + 操作
    final statusText = (task['statusText'] ?? '').toString();
    final createTime = Formatters.formatDateTime(task['createTimeTs'] ?? task['createTime']);
    final createText = createTime.isEmpty ? '' : '创建于 $createTime';
    // 副行：富化状态（下次同步时间/同步完成等），无则回落创建时间
    final subText = statusText.isNotEmpty ? statusText : createText;

    return TabCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // 状态图标底座：颜色跟随状态
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(_statusIcon(status), size: 21, color: statusColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task['name']?.toString() ?? '同步任务',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: kTabInk),
                    ),
                    if (subText.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: AppColors.textWeak),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  task['statusLabel']?.toString() ?? '未知',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: statusColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 源 → 目标路线面板（点击查看完整路径）
          _buildRoutePanel(task),
          const SizedBox(height: 10),
          // 操作行：创建时间靠左（已在副行展示时不重复），操作按钮靠右
          Row(
            children: [
              Expanded(
                child: Text(
                  statusText.isNotEmpty ? createText : '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
                ),
              ),
              if (isRunning)
                _actionChip('停止', Icons.stop, AppColors.danger, () => _stopSyncTask(task))
              else
                _actionChip(
                  status == 'complate' ? '重新同步' : '恢复',
                  Icons.play_arrow,
                  AppColors.success,
                  () => _resumeSyncTask(task),
                ),
              const SizedBox(width: 8),
              _actionChip('', Icons.more_horiz, AppColors.textSub, () => _moreActions(task)),
            ],
          ),
        ],
      ),
    );
  }

  /// 静止态卡片的状态图标
  static IconData _statusIcon(String? status) {
    switch (status) {
      case 'complate':
        return Icons.check_rounded;
      case 'stop':
        // 停止语义用方形停止符，与暂停（两竖条）区分
        return Icons.stop_rounded;
      default:
        return Icons.sync_rounded;
    }
  }

  /// execute 文件明细面板（[bg]：面板底色，运行态有色卡面上用白底）
  Widget _buildStreamPanel(List items, Color bg) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          for (final it in items)
            if (it is Map)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      it['dir'] == true ? Icons.folder : Icons.insert_drive_file_outlined,
                      size: 13,
                      color: it['dir'] == true ? AppColors.folder : AppColors.textWeak,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        it['filename']?.toString() ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: it['isRunning'] == true ? AppColors.textMain : AppColors.textWeak,
                        ),
                      ),
                    ),
                    Text(
                      '${it['sizeText']} ${(it['percent'] as num?)?.toStringAsFixed(2) ?? '0.00'}%',
                      style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  // ===================== 运行态任务卡 =====================

  /// 同步专属色：靛紫（与传输运行态卡的品牌蓝同属冷色、相邻色相，一眼可分）
  static const Color _violet = Color(0xFF6B5BEF);
  static const List<Color> _violetGradient = [Color(0xFF9D8CFF), Color(0xFF6B5BEF)];

  /// 正在干活：准备 / 比对 / 同步
  static bool _isActive(String? status) =>
      status == 'init' || status == 'compare' || status == 'execute';

  /// 运行中语义（走运行态卡面）：正在干活 + relax 待执行（等待下次定时触发）
  static bool _isLive(String? status) => _isActive(status) || status == 'relax';

  /// 运行态同步任务卡：与传输运行态卡同一套「晨雾」浅色卡面语言
  /// （淡渐变底 + 柔光晕 + 描边 + 投影 + 实心状态胶囊），但做了两处区分：
  /// 1. 色相：传输是品牌蓝→青绿，同步是靛紫→淡蓝；
  /// 2. 进度形态：传输是大号百分比 + 横向流光进度条（线性搬运），
  ///    同步是环形进度（循环同步语义）—— 同步中显示百分比圆环，
  ///    准备/比对阶段无进度时为旋转的不确定圆环 + 阶段图标。
  /// relax「待执行」同属运行中，沿用同一卡面，只换「正在等待」的表达：
  /// 圆环为缓慢绕行的拖尾弧 + 时钟图标，右侧主信息是距下次执行的倒计时、
  /// 辅以下次执行时间；路线圆点静止（此刻没有数据在流动）。
  /// 仅改视觉：展示字段与按钮回调和白卡完全一致。
  Widget _buildActiveCard(Map<String, dynamic> task, String status, double percent) {
    final isExecute = status == 'execute';
    final isWaiting = status == 'relax';
    final nextTime = task['nextTime']?.toString() ?? '';
    final nextSeconds = task['nextSeconds'] is int ? task['nextSeconds'] as int : null;
    final hasNext = isWaiting && nextSeconds != null && nextTime.isNotEmpty;
    final createTime = Formatters.formatDateTime(task['createTimeTs'] ?? task['createTime']);
    final hasItems = isExecute && (task['streamItems'] as List).isNotEmpty;
    final expanded = task['expanded'] == true;
    final statusText = (task['statusText'] ?? '').toString();
    final speed = (task['speed'] ?? '').toString();

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kTabCardRadius),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF0EDFF), Color(0xFFF8F7FF), Color(0xFFEAF2FF)],
          stops: [0, 0.55, 1],
        ),
        border: Border.all(color: _violet.withValues(alpha: 0.22), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: _violet.withValues(alpha: 0.15),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          // 柔光晕：左上靛紫、右下品牌蓝（与传输卡的 右上/左下 布局镜像）
          Positioned(left: -80, top: -100, child: _glow(240, const Color(0xFF9D8CFF), 0.28)),
          Positioned(right: -80, bottom: -110, child: _glow(230, const Color(0xFF6C96FF), 0.20)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 任务名 + 状态胶囊
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        task['name']?.toString() ?? '同步任务',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: kTabInk),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.fromLTRB(7, 3, 9, 3),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: _violetGradient),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const PulseDot(),
                          const SizedBox(width: 5),
                          Text(
                            task['statusLabel']?.toString() ?? '同步中',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // 环形进度（左） + 速度 / 富化状态（右）
                Row(
                  children: [
                    _SyncRing(
                      value: isExecute ? percent / 100 : null,
                      waiting: isWaiting,
                      colors: _violetGradient,
                      child: isExecute
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  percent.clamp(0.0, 100.0).toStringAsFixed(2),
                                  style: AppText.num(19, color: kTabInk, weight: FontWeight.w700, height: 1.0),
                                ),
                                Text('%', style: AppText.num(10, color: _violet, height: 1.0)),
                              ],
                            )
                          : Icon(
                              isWaiting
                                  ? Icons.schedule_rounded
                                  : status == 'compare'
                                      ? Icons.compare_arrows_rounded
                                      : Icons.hourglass_top_rounded,
                              size: 22,
                              color: _violet,
                            ),
                    ),
                    const SizedBox(width: 16),
                    // 速度 / 富化状态（右）：相对圆环垂直居中——
                    // execute 时速度为主信息、状态描述为辅（小一号）；
                    // 比对/准备阶段状态描述是唯一信息（放大一号），避免右侧过空；
                    // 待执行时倒计时为主信息（与速度同字号）、下次执行时间为辅
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isExecute && speed.isNotEmpty) ...[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.bolt_rounded, size: 17, color: _violet),
                                const SizedBox(width: 2),
                                Text('$speed/s', style: AppText.num(19, color: _violet)),
                              ],
                            ),
                            const SizedBox(height: 5),
                          ],
                          if (hasNext) ...[
                            _buildCountdown(nextSeconds),
                            const SizedBox(height: 5),
                            Text(
                              '下次同步 $nextTime',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, height: 1.45, color: AppColors.textSub),
                            ),
                          ] else
                            Text(
                              statusText.isNotEmpty ? statusText : createTime,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: isExecute ? 12 : 13,
                                height: 1.45,
                                color: AppColors.textSub,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // 源/目标路径
                _buildRoutePanel(task, tint: _violet),
                // execute 文件明细（展开后展示）：白色内嵌面板
                if (hasItems && expanded) _buildStreamPanel(task['streamItems'] as List, Colors.white),
                const SizedBox(height: 12),
                // 操作行：展开明细靠左（有明细时；待执行时为创建时间），停止 / 更多靠右
                Row(
                  children: [
                    if (hasItems)
                      Expanded(
                        child: GestureDetector(
                          onTap: () => _toggleExpand(task),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                expanded ? '收起明细' : '展开明细',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: _violet,
                                ),
                              ),
                              Icon(
                                expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                                size: 14,
                                color: _violet,
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (isWaiting && createTime.isNotEmpty)
                      Expanded(
                        child: Text(
                          '创建于 $createTime',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
                        ),
                      )
                    else
                      const Spacer(),
                    TabActionButton(
                      label: '停止',
                      icon: Icons.stop,
                      color: AppColors.danger,
                      background: Colors.white,
                      onTap: () => _stopSyncTask(task),
                    ),
                    const SizedBox(width: 8),
                    TabActionButton(
                      icon: Icons.more_horiz,
                      color: AppColors.textSub,
                      background: Colors.white,
                      onTap: () => _moreActions(task),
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

  /// 待执行卡的倒计时：数字用数字字体（与同步中的速度同字号），单位与
  /// 「后执行」用小号正文；已到点显示「即将执行」
  Widget _buildCountdown(int seconds) {
    final parts = _countdownParts(seconds);
    if (parts.isEmpty) {
      return const Text(
        '即将执行',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _violet),
      );
    }
    const unit = TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: _violet);
    return Text.rich(
      TextSpan(
        children: [
          for (final (n, u) in parts) ...[
            TextSpan(text: n, style: AppText.num(19, color: _violet)),
            TextSpan(text: ' $u ', style: unit),
          ],
          const TextSpan(
            text: '后执行',
            style: TextStyle(fontSize: 12, color: AppColors.textSub),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// 柔光晕：中心 [alpha] 浓度的 [color]，向边缘径向渐隐
  static Widget _glow(double size, Color color, double alpha) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }

  /// 源 → 目标路线面板：源在上、目标在下，中间一段纵向连接线 + 同步模式，
  /// 整块可点击，弹层查看完整路径。
  /// 路径占满整行宽度（原先的 96px 等宽胶囊只能露出几个字）。
  ///
  /// [tint]：位于运行态有色卡面上时传入卡片主色 —— 面板改半透明白底、
  /// 连接线与模式文字跟随该色；正在干活时（准备/比对/同步）连接线上的圆点向下流动，
  /// 待执行时圆点静止、取该色的淡色
  Widget _buildRoutePanel(Map<String, dynamic> task, {Color? tint}) {
    final flowing = _isActive(task['status']?.toString());
    final accent = tint ?? AppColors.primary;
    final onTint = tint != null;
    return Material(
      color: onTint ? Colors.white.withValues(alpha: 0.78) : AppColors.pageBg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showFullPathSheet(task),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildRouteEnd(task['sourceDriveType'], task['sourcePath'], onTint: onTint),
                    Row(
                      children: [
                        SizedBox(
                          width: 28,
                          height: 18,
                          child: _RouteFlow(
                            active: flowing,
                            color: flowing
                                ? accent
                                : onTint
                                    ? accent.withValues(alpha: 0.45)
                                    : AppColors.btnDisabled,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _syncModeLabel,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: flowing || onTint ? accent : AppColors.textWeak,
                          ),
                        ),
                      ],
                    ),
                    _buildRouteEnd(task['destDriveType'], task['destPath'], onTint: onTint),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textWeak),
            ],
          ),
        ),
      ),
    );
  }

  /// 路线一端：云盘图标底座 + 路径（单行，超长省略）+ 云盘名
  Widget _buildRouteEnd(dynamic driveType, dynamic path, {bool onTint = false}) {
    final type = driveType?.toString() ?? '';
    final raw = path?.toString() ?? '';
    final p = raw.isEmpty ? '/' : raw;
    final driveName = driveTypeNames[type] ?? '';
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: onTint ? _violet.withValues(alpha: 0.08) : Colors.white,
            borderRadius: BorderRadius.circular(9),
          ),
          child: DriveIcon(driveType: type, size: 17),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            p,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: kTabInk),
          ),
        ),
        if (driveName.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(driveName, style: const TextStyle(fontSize: 11, color: AppColors.textWeak)),
        ],
      ],
    );
  }

  /// 完整路径弹层（源/目标全称 + 复制，与传输卡片一致）
  void _showFullPathSheet(Map<String, dynamic> task) {
    showAppSheet(
      context,
      title: '同步路径',
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _fullPathItem(task['sourceDriveType'], task['sourcePath'], '源路径'),
            const SizedBox(height: 16),
            _fullPathItem(task['destDriveType'], task['destPath'], '目标路径'),
          ],
        ),
      ),
    );
  }

  Widget _fullPathItem(String? driveType, String? path, String label) {
    final p = (path ?? '').isEmpty ? '/' : path!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textWeak)),
            const SizedBox(width: 6),
            DriveIcon(driveType: driveType ?? '', size: 16),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                driveTypeNames[driveType] ?? '云盘',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kTabInk),
              ),
            ),
            GestureDetector(
              onTap: () {
                Clipboard.setData(ClipboardData(text: p));
                Toast.show('已复制$label');
              },
              child: const Icon(Icons.copy_rounded, size: 15, color: AppColors.textWeak),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: AppColors.pageBg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: SelectableText(
            p,
            style: const TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.ink),
          ),
        ),
      ],
    );
  }

  Widget _actionChip(String label, IconData icon, Color color, VoidCallback onTap) {
    return TabActionButton(label: label, icon: icon, color: color, onTap: onTap);
  }
}

// ============================================================================
// 运行态环形进度
// ============================================================================

/// 同步运行态卡片的环形进度（60px）：
/// - [value] 非空（0~1）：浅色轨道 + 渐变进度弧（变化 800ms 平滑过渡），
///   轨道上另有一小段高光弧持续绕行，表示任务仍在进行；
/// - [value] 为空：不确定态，两段对向圆弧匀速旋转；
/// - [waiting]：待执行，一段渐隐拖尾弧 + 弧头圆点缓慢绕行（6s 一圈，
///   像走时的指针），表示正在等待下次执行而非干活。
/// 圆心放 [child]（百分比或阶段图标）。
class _SyncRing extends StatefulWidget {
  const _SyncRing({
    required this.value,
    required this.colors,
    required this.child,
    this.waiting = false,
  });

  final double? value;
  final bool waiting;
  final List<Color> colors;
  final Widget child;

  @override
  State<_SyncRing> createState() => _SyncRingState();
}

class _SyncRingState extends State<_SyncRing> with SingleTickerProviderStateMixin {
  // 控制器在 initState 创建（勿用 late final 字段初始化：元素在首次
  // build 前被移除时 dispose 会抛 LateInitializationError）
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: _period)..repeat();
  }

  Duration get _period => Duration(milliseconds: widget.waiting ? 6000 : 2000);

  @override
  void didUpdateWidget(covariant _SyncRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 待执行 ↔ 开始干活：切换绕行速度
    if (widget.waiting != oldWidget.waiting) {
      _c
        ..duration = _period
        ..repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.value;
    final v = raw == null || raw.isNaN ? null : raw.clamp(0.0, 1.0).toDouble();
    return SizedBox(
      width: 60,
      height: 60,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: v ?? 0),
        duration: const Duration(milliseconds: 800),
        curve: Curves.easeOut,
        builder: (_, animated, child) => AnimatedBuilder(
          animation: _c,
          builder: (_, __) => CustomPaint(
            painter: _SyncRingPainter(
              value: v == null ? null : animated,
              spin: _c.value,
              waiting: widget.waiting,
              colors: widget.colors,
            ),
            child: child,
          ),
        ),
        child: Center(child: widget.child),
      ),
    );
  }
}

class _SyncRingPainter extends CustomPainter {
  _SyncRingPainter({
    required this.value,
    required this.spin,
    required this.colors,
    this.waiting = false,
  });

  final double? value;
  final double spin;
  final bool waiting;
  final List<Color> colors;

  static const double _twoPi = 6.283185307179586;
  static const double _stroke = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - _stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;

    // 白色盘面 + 浅色轨道
    canvas.drawCircle(center, radius, Paint()..color = Colors.white.withValues(alpha: 0.7));
    canvas.drawCircle(center, radius, base..color = colors.last.withValues(alpha: 0.14));

    // 12 点方向起，顺时针
    final start = -_twoPi / 4;
    final spinAngle = start + spin * _twoPi;
    final v = value;
    if (waiting) {
      // 待执行：渐隐拖尾弧（尾 → 头由透明到实色）+ 弧头圆点，缓慢绕行
      const tail = 1.5;
      final shader = SweepGradient(
        startAngle: 0,
        endAngle: tail,
        colors: [colors.last.withValues(alpha: 0), colors.last],
        tileMode: TileMode.decal,
        transform: GradientRotation(spinAngle - tail),
      ).createShader(rect);
      canvas.drawArc(
        rect,
        spinAngle - tail,
        tail,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..shader = shader,
      );
      final head = center + Offset.fromDirection(spinAngle, radius);
      canvas.drawCircle(head, _stroke / 2, Paint()..color = colors.last);
      return;
    }
    if (v == null) {
      // 不确定态：主弧 + 对侧次弧旋转
      canvas.drawArc(rect, spinAngle, 1.9, false, base..color = colors.last);
      canvas.drawArc(rect, spinAngle + _twoPi / 2, 1.0, false,
          base..color = colors.last.withValues(alpha: 0.4));
      return;
    }
    if (v > 0) {
      final shader = SweepGradient(
        startAngle: 0,
        endAngle: _twoPi,
        colors: [colors.first, colors.last],
        transform: GradientRotation(start),
      ).createShader(rect);
      canvas.drawArc(
        rect,
        start,
        _twoPi * v,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..strokeCap = StrokeCap.round
          ..shader = shader,
      );
    }
    // 绕行高光：一小段半透明弧沿轨道匀速转动
    canvas.drawArc(rect, spinAngle, 0.5, false, base..color = colors.first.withValues(alpha: 0.55));
  }

  @override
  bool shouldRepaint(covariant _SyncRingPainter old) =>
      old.value != value || old.spin != spin || old.waiting != waiting || old.colors != colors;
}

// ============================================================================
// 路线连接线
// ============================================================================

/// 路线面板中源 → 目标之间的纵向连接线：三枚圆点。
/// [active] 时圆点自上而下循环流动（两端渐隐），表示数据正从源流向目标；
/// 否则为静止的等距圆点。
class _RouteFlow extends StatefulWidget {
  const _RouteFlow({required this.active, required this.color});

  final bool active;
  final Color color;

  @override
  State<_RouteFlow> createState() => _RouteFlowState();
}

class _RouteFlowState extends State<_RouteFlow> with SingleTickerProviderStateMixin {
  // 控制器在 initState 创建（同 _SyncRingState）
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    if (widget.active) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant _RouteFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => CustomPaint(
        painter: _RouteFlowPainter(
          phase: widget.active ? _c.value : null,
          color: widget.color,
        ),
      ),
    );
  }
}

class _RouteFlowPainter extends CustomPainter {
  _RouteFlowPainter({required this.phase, required this.color});

  /// 流动相位 0~1；为空表示静止
  final double? phase;
  final Color color;

  static const int _dots = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final paint = Paint();
    final t = phase;
    for (var i = 0; i < _dots; i++) {
      // 静止：等距居中；流动：整体下移一个间距后循环
      final f = (i + (t ?? 0.5)) / _dots;
      // 流动时两端渐隐（抛物线 0 → 1 → 0），避免圆点出入时突兀
      final fade = t == null ? 1.0 : (1 - (2 * f - 1) * (2 * f - 1)).clamp(0.0, 1.0);
      paint.color = color.withValues(alpha: color.a * (0.25 + 0.75 * fade));
      canvas.drawCircle(Offset(x, f * size.height), 1.7, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RouteFlowPainter old) =>
      old.phase != phase || old.color != color;
}

// ============================================================================
// 同步日志面板
// ============================================================================

/// 同步日志：分页列表（10 条/页），每条为执行时间段 + 新增 / 删除 / 更新计数
class _SyncLogSheet extends StatefulWidget {
  const _SyncLogSheet({required this.taskId});

  final dynamic taskId;

  @override
  State<_SyncLogSheet> createState() => _SyncLogSheetState();
}

class _SyncLogSheetState extends State<_SyncLogSheet> {
  static const _pageSize = 10;

  final List<Map<String, dynamic>> _items = [];
  int _page = 1;
  int _pages = 1;
  int _total = 0;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int p) async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final res = await TransferApi.getSyncLog(widget.taskId, p);
      if (!mounted) return;
      final map = res is Map ? res : {};
      final logs = (map['logs'] as List?) ?? [];
      final total = ((map['total'] ?? 0) as num).toInt();
      setState(() {
        _items
          ..clear()
          ..addAll(logs.map((l) => l is Map ? Map<String, dynamic>.from(l) : <String, dynamic>{}));
        _page = p;
        _total = total;
        _pages = total == 0 ? 1 : (total / _pageSize).ceil();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  static int _count(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

  /// 时间段：同一天时结束时间只显示时分秒
  static (String, String) _range(Map<String, dynamic> log) {
    final start = log['startTime']?.toString() ?? '';
    var end = log['endTime']?.toString() ?? '';
    if (start.length >= 19 && end.length >= 19 && start.substring(0, 10) == end.substring(0, 10)) {
      end = end.substring(11);
    }
    return (start, end);
  }

  @override
  Widget build(BuildContext context) {
    // 首次加载 / 失败 / 空：居中的占位，保持面板有稳定高度
    if (_items.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(
          child: _loading
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.primary),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_failed ? Icons.cloud_off_rounded : Icons.history_toggle_off_rounded,
                        size: 34, color: AppColors.btnDisabled),
                    const SizedBox(height: 10),
                    Text(_failed ? '日志加载失败' : '暂无同步日志',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textSub)),
                    const SizedBox(height: 4),
                    if (_failed)
                      TextButton(onPressed: () => _load(_page), child: const Text('重试'))
                    else
                      const Text('任务执行后会在这里留下记录',
                          style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
                  ],
                ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 翻页加载中：列表半透明，避免面板高度跳动
        AnimatedOpacity(
          opacity: _loading ? 0.4 : 1,
          duration: const Duration(milliseconds: 150),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _items.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: AppColors.border),
                _buildItem(_items[i]),
              ],
            ],
          ),
        ),
        if (_failed)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('加载失败，请重试',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppColors.danger)),
          ),
        if (_pages > 1) ...[
          const SizedBox(height: 12),
          _buildPager(),
        ],
      ],
    );
  }

  Widget _buildItem(Map<String, dynamic> log) {
    final (start, end) = _range(log);
    final add = _count(log['addCount']);
    final del = _count(log['deleteCount']);
    final upd = _count(log['updateCount']);
    final changed = add + del + upd > 0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: changed ? AppColors.primaryLight : AppColors.fill,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              changed ? Icons.sync_alt_rounded : Icons.check_rounded,
              size: 17,
              color: changed ? AppColors.primary : AppColors.textWeak,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: start.isEmpty ? '-' : start,
                    children: [
                      if (end.isNotEmpty)
                        TextSpan(
                          text: '  →  $end',
                          style: const TextStyle(
                              fontWeight: FontWeight.w400, color: AppColors.textWeak),
                        ),
                    ],
                  ),
                  style: AppText.num(14, color: AppColors.textMain, weight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                if (!changed)
                  const Text('文件无变化', style: TextStyle(fontSize: 12, color: AppColors.textWeak))
                else
                  Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      _countChip(Icons.add_circle_outline_rounded, '新增', add, AppColors.success),
                      _countChip(Icons.change_circle_outlined, '更新', upd, AppColors.warning),
                      _countChip(Icons.remove_circle_outline_rounded, '删除', del, AppColors.danger),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 计数：为 0 时置灰，只有发生变化的项才上色
  Widget _countChip(IconData icon, String label, int n, Color color) {
    final c = n > 0 ? color : AppColors.textWeak;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: c),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(fontSize: 12, color: c)),
        const SizedBox(width: 3),
        Text('$n', style: AppText.num(13, color: c, weight: FontWeight.w700)),
      ],
    );
  }

  Widget _buildPager() {
    Widget btn(IconData icon, String tip, bool enabled, VoidCallback onTap) {
      return IconButton(
        onPressed: enabled && !_loading ? onTap : null,
        tooltip: tip,
        style: IconButton.styleFrom(
          backgroundColor: AppColors.fill,
          disabledBackgroundColor: AppColors.fill.withValues(alpha: 0.5),
          foregroundColor: AppColors.ink,
          disabledForegroundColor: AppColors.btnDisabled,
        ),
        icon: Icon(icon, size: 20),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Text('共 $_total 条',
              style: const TextStyle(fontSize: 12, color: AppColors.textWeak)),
        ),
        btn(Icons.chevron_left_rounded, '上一页', _page > 1, () => _load(_page - 1)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('$_page / $_pages',
              style: AppText.num(14, color: AppColors.textSub)),
        ),
        btn(Icons.chevron_right_rounded, '下一页', _page < _pages, () => _load(_page + 1)),
      ],
    );
  }
}

// ============================================================================
// 定时设置面板
// ============================================================================

class _TimerSheet extends StatefulWidget {
  const _TimerSheet({required this.initialPlans, required this.onSave});

  /// 后端模型 [{planType, num?, time}]
  final List<Map<String, dynamic>> initialPlans;

  /// 保存（抛异常表示失败）
  final Future<void> Function(List<Map<String, dynamic>> plans) onSave;

  @override
  State<_TimerSheet> createState() => _TimerSheetState();
}

class _TimerSheetState extends State<_TimerSheet> {
  late List<Map<String, dynamic>> _plans = widget.initialPlans;
  bool _saving = false;

  Future<void> _save() async {
    if (hasDuplicatePlans(_plans)) {
      Toast.show('存在相同的定时计划，请修改');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.onSave(_plans);
      if (!mounted) return;
      Navigator.pop(context);
      Toast.show('已保存');
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      Toast.show(e is ApiException ? e.message : '保存失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 保存中禁止继续编辑
        IgnorePointer(
          ignoring: _saving,
          child: TimerPlans(
            initialPlans: widget.initialPlans,
            max: 2,
            onChanged: (p) => _plans = p,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.info_outline_rounded, size: 14, color: AppColors.textWeak),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                '按当前时区（${Formatters.getTimezone()}）执行；不设置计划则不会自动同步',
                style: const TextStyle(fontSize: 12, height: 1.4, color: AppColors.textWeak),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        PrimaryButton(
          text: _saving ? '保存中...' : '保存',
          loading: _saving,
          onTap: _save,
        ),
      ],
    );
  }
}
