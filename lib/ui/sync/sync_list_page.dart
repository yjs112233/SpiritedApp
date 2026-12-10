/// 同步任务列表（对应 MP pages/sync/list/list）
///
/// 运行任务（含 relax 待执行）5s 逐任务轮询；停止/恢复/删除；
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
          'percent': total == 0 ? 0 : ((stream / total) * 100).floor(),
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
      if (progress != null && progress['rate'] != null) {
        final speed = progress['speed']?.toString() ?? '0M';
        return '$desc(${progress['rate']}%,$speed/s)';
      }
      return '$desc(0.00%)';
    }
    if (status == 'relax') {
      const prefix = '下次同步时间：';
      var timeStr = desc;
      if (timeStr.startsWith(prefix)) {
        timeStr = timeStr.substring(prefix.length);
      }
      final target = DateTime.tryParse(timeStr.replaceAll('/', '-'))?.millisecondsSinceEpoch;
      if (target == null) return desc;
      var seconds = ((target - DateTime.now().millisecondsSinceEpoch) / 1000).floor();
      if (seconds < 0) seconds = 0;
      String timeDesc;
      if (seconds < 60) {
        timeDesc = '$seconds秒';
      } else {
        final hours = seconds ~/ 3600;
        final minutes = (seconds % 3600) ~/ 60;
        timeDesc = '$hours时$minutes分';
      }
      return '$prefix还有$timeDesc';
    }
    return desc;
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
      _openSyncLog(task);
    } else if (idx == 2) {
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
                      onTap: () => _loadSyncList(force: true),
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
    return '共 ${_list.length} 个任务';
  }

  Widget _buildTaskCard(Map<String, dynamic> task) {
    final isRunning = task['isRunning'] == true;
    final status = task['status']?.toString();
    final statusColor = Color(task['statusColor'] is int ? task['statusColor'] : 0xFFCCCCCC);
    final percent = (task['percent'] as num?)?.toDouble() ?? 0;

    return TabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题行 + 状态徽标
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
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha:0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  task['statusLabel']?.toString() ?? '未知',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: statusColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 源/目标路径行（与传输卡片一致：等宽胶囊 + 点击查看完整路径）
          _buildPathRow(task),
          const SizedBox(height: 8),
          // 进度条（execute）
          if (status == 'execute') ...[
            const SizedBox(height: 8),
            TabProgressBar(value: percent / 100),
          ],
          // execute 文件明细
          if (status == 'execute' && (task['streamItems'] as List).isNotEmpty) ...[
            const SizedBox(height: 6),
            GestureDetector(
              onTap: () => _toggleExpand(task),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    task['expanded'] == true ? '收起明细' : '展开明细',
                    style: const TextStyle(fontSize: 12, color: AppColors.primary),
                  ),
                  Icon(
                    task['expanded'] == true ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                    size: 14,
                    color: AppColors.primary,
                  ),
                ],
              ),
            ),
            if (task['expanded'] == true)
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.pageBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: [
                    for (final it in task['streamItems'] as List)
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
                                '${it['sizeText']} ${it['percent']}%',
                                style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 10),
          // 操作行：左侧富化状态（同步完成/比对中/下次同步时间等，无则回落创建时间）
          Row(
            children: [
              Expanded(
                child: Builder(builder: (_) {
                  final statusText = (task['statusText'] ?? '').toString();
                  if (statusText.isEmpty) {
                    return Text(
                      Formatters.formatDateTime(task['createTimeTs'] ?? task['createTime']),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
                    );
                  }
                  return Text(
                    statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: status == 'relax' ? AppColors.success : AppColors.primary,
                    ),
                  );
                }),
              ),
              if (isRunning) ...[
                _actionChip('停止', Icons.stop, AppColors.danger, () => _stopSyncTask(task)),
                const SizedBox(width: 8),
              ] else ...[
                _actionChip(
                  status == 'complate' ? '重新同步' : '恢复',
                  Icons.play_arrow,
                  AppColors.success,
                  () => _resumeSyncTask(task),
                ),
                const SizedBox(width: 8),
              ],
              _actionChip('', Icons.more_horiz, AppColors.textSub, () => _moreActions(task)),
            ],
          ),
        ],
      ),
    );
  }

  /// 源/目标路径行（与传输卡片 _buildPathRow 一致）：
  /// 源靠左、目标靠右、箭头居中，两侧等宽胶囊，点击弹层查看完整路径
  Widget _buildPathRow(Map<String, dynamic> task) {
    final isRunning = task['isRunning'] == true;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showFullPathSheet(task),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: _buildPathSide(task['sourceDriveType'], task['sourcePath']),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 运行中：圆环循环动效（同步语义）；静止：静态对向箭头
                if (isRunning)
                  const SyncLoop(size: 22)
                else
                  const Icon(Icons.sync_alt_rounded, size: 18, color: AppColors.border),
                const SizedBox(height: 2),
                const Text(
                  _syncModeLabel,
                  style: TextStyle(fontSize: 10, color: AppColors.primary),
                ),
              ],
            ),
          ),
          Flexible(
            child: _buildPathSide(task['destDriveType'], task['destPath']),
          ),
        ],
      ),
    );
  }

  /// 单侧路径摘要：logo + 固定宽度灰底胶囊，源/目标等宽对称；
  /// 路径过长时直接截断（无省略号），尾部展开角标提示可点击查看完整路径
  Widget _buildPathSide(String? driveType, String? path) {
    final p = (path ?? '').isEmpty ? '/' : path!;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DriveIcon(driveType: driveType ?? '', size: 15),
        const SizedBox(width: 4),
        Container(
          width: 96,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.pageBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  p,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textSub),
                ),
              ),
              const SizedBox(width: 2),
              const Icon(Icons.unfold_more, size: 10, color: AppColors.textWeak),
            ],
          ),
        ),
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
