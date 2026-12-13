/// 传输任务列表（对应 MP pages/transfer/list/list）
///
/// 缓存优先加载；running 任务 while 循环逐任务轮询进度（5s，生成计数器
/// 控制生命周期）；waiting 任务统一轮询等状态迁移；done 任务拉取成功/失败
/// 计数；暂停/恢复/停止/删除/续传全套操作。
library;

import 'dart:async';
import 'dart:math' as math;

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

class TransferListPage extends StatefulWidget {
  const TransferListPage({super.key});

  @override
  State<TransferListPage> createState() => _TransferListPageState();
}

class _TransferListPageState extends State<TransferListPage>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>> _list = [];
  bool _loading = true;
  bool _isEmpty = false;

  int _pollGeneration = 0;
  bool _isWaitPolling = false;
  bool _pageHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UiEvents.taskListVersion.addListener(_onTasksChanged);
    UiEvents.authVersion.addListener(_onAuthChanged);
    _loadList();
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
    _loadList(force: true);
  }

  /// 登录态变化（登录成功/退出登录）：强制重拉，登录后各 Tab 并行预载
  void _onAuthChanged() {
    _loadList(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 对应 MP onShow/onHide：切后台停轮询，切回重启
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _pageHidden = true;
      _pollGeneration++;
      _isWaitPolling = false;
    } else if (state == AppLifecycleState.resumed) {
      _pageHidden = false;
      _loadList(force: true);
    }
  }

  Future<void> _sleep(int ms) => Future.delayed(Duration(milliseconds: ms));

  // ===================== 数据加载 =====================

  Future<void> _loadList({bool silent = false, bool force = false}) async {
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
      final cached = Store.getTransferList();
      if (cached != null && cached.isNotEmpty) {
        final formatted = _formatList(cached);
        setState(() {
          _list = formatted;
          _isEmpty = false;
          _loading = false;
        });
        _pollGeneration++;
        _pageHidden = false;
        _startProgressPolling(formatted);
        _startWaitPolling(formatted);
        _loadDoneDetails(formatted);
        _loadPausedProgress(formatted);
        return;
      }
    }

    try {
      final fresh = await TransferApi.getTransferList(silent: silent);
      Store.setTransferList(fresh);
      final formatted = _formatList(fresh);
      setState(() {
        _list = formatted;
        _isEmpty = fresh.isEmpty;
        _loading = false;
      });
      _pollGeneration++;
      _pageHidden = false;
      _startProgressPolling(formatted);
      _startWaitPolling(formatted);
      _loadDoneDetails(formatted);
      _loadPausedProgress(formatted);
    } catch (_) {
      if (!silent) setState(() => _loading = false);
    }
  }

  // ===================== 格式化 =====================

  /// 源/目标路径（对应 Web TaskShowUtils.buildItemPath）
  static String buildTransferPath(dynamic items) {
    if (items == null) return '';
    final item = items is List ? (items.isNotEmpty ? items[0] : null) : items;
    if (item is! Map) return '';
    var path = '';
    final nodeArray = item['nodeArray'];
    if (nodeArray is List) {
      for (var n = 0; n < nodeArray.length; n++) {
        final node = nodeArray[n];
        path += (n > 0 ? '/' : '') + ((node is Map ? node['name'] : '') ?? '');
      }
    }
    path += (path.isNotEmpty ? '/' : '') + (item['name']?.toString() ?? '');
    if (items is List && items.length > 1) {
      path += ' 等${items.length}项';
    }
    return path;
  }

  /// 源/目标云盘 driveType（按首项取）
  static String buildTransferDriveType(dynamic items) {
    final item = items is List ? (items.isNotEmpty ? items[0] : null) : items;
    if (item is Map && item['driveType'] != null) {
      return item['driveType'].toString();
    }
    return '';
  }

  List<Map<String, dynamic>> _formatList(List<dynamic> list) {
    return list.map((raw) {
      final item = Map<String, dynamic>.from(raw as Map);
      final status = item['status']?.toString();
      final session = item['session'];
      final s = _getStatusInfo(status);
      item['sessionId'] = session is Map ? session['id'] : '';
      item['sourceDriveType'] = buildTransferDriveType(item['sourceItems']);
      item['sourcePath'] = buildTransferPath(item['sourceItems']);
      item['destDriveType'] = buildTransferDriveType(item['destinationItem']);
      item['destPath'] = buildTransferPath(item['destinationItem']);
      item['statusLabel'] = s.label;
      item['statusColor'] = s.color;
      item['isRunning'] = TaskUtils.isRunning(status);
      item['isWaiting'] = TaskUtils.isWaiting(status);
      item['isPause'] = TaskUtils.isPause(status);
      item['isDone'] = TaskUtils.isDone(status);
      item['percent'] = item['percent'] ?? 0.0;
      item['speed'] = item['speed'] ?? '';
      item['timeRemaining'] = item['timeRemaining'] ?? '';
      item['totalAll'] = item['totalAll'] ?? 0;
      item['successCount'] = item['successCount'] ?? 0;
      item['failedCount'] = item['failedCount'] ?? 0;
      item['totalSize'] = item['totalSize'] ?? '0 B';
      item['streamSize'] = item['streamSize'] ?? '0 B';
      item['streamItems'] = item['streamItems'] ?? <dynamic>[];
      item['expanded'] = item['expanded'] ?? false;
      return item;
    }).toList();
  }

  static const List<int> _statusColors = [
    0xFF4C7DFF, // running
    0xFF999999, // waiting
    0xFFFF9500, // pause
    0xFF00C48F, // success
    0xFFFF4D4F, // fail
    0xFFFF9500, // less success
    0xFF9EB34D, // most success
    0xFF999999, // canceled
    0xFFCCCCCC, // unknown
  ];

  static ({String label, int color}) _getStatusInfo(String? status) {
    if (TaskUtils.isRunning(status)) return (label: '运行中', color: _statusColors[0]);
    if (TaskUtils.isWaiting(status)) return (label: '等待', color: _statusColors[1]);
    if (TaskUtils.isPause(status)) return (label: '暂停', color: _statusColors[2]);
    if (TaskUtils.isSuccess(status)) return (label: '成功', color: _statusColors[3]);
    if (TaskUtils.isFail(status)) return (label: '失败', color: _statusColors[4]);
    if (TaskUtils.isLessSuccess(status)) return (label: '部分成功', color: _statusColors[5]);
    if (TaskUtils.isMostSuccess(status)) return (label: '大部分成功', color: _statusColors[6]);
    if (TaskUtils.isCanceled(status)) return (label: '取消', color: _statusColors[7]);
    if (TaskUtils.isOverLimit(status)) return (label: '超出上限', color: _statusColors[5]);
    return (label: '未知', color: _statusColors[8]);
  }

  // ===================== done 任务详情 =====================

  void _loadDoneDetails(List<Map<String, dynamic>> list) {
    for (final task in list) {
      if (task['isDone'] != true) continue;
      TransferApi.getTransferTask(task['id']).then((detail) {
        if (!mounted || detail == null) return;
        final session = detail['session'];
        final done = session is Map ? session['sessionDone'] : null;
        var successCount = 0, failedCount = 0, totalAll = 0;
        if (done is Map) {
          successCount = ((done['successFolder'] ?? 0) as num).toInt() +
              ((done['successFile'] ?? 0) as num).toInt() +
              ((done['skipFile'] ?? 0) as num).toInt();
          totalAll = ((done['totalFolder'] ?? 0) as num).toInt() +
              ((done['totalFile'] ?? 0) as num).toInt();
          failedCount = ((done['failFile'] ?? 0) as num).toInt();
        }
        final idx = _list.indexWhere((t) => t['id'] == task['id']);
        if (idx == -1) return;
        setState(() {
          _list[idx]['successCount'] = successCount;
          _list[idx]['failedCount'] = failedCount;
          _list[idx]['totalAll'] = totalAll;
        });
      }).catchError((_) {});
    }
  }

  // ===================== 暂停任务补拉进度（一次性） =====================

  /// 暂停中的任务复用运行卡展示，需要把后端 session 上缓存的进度回填出来；
  /// 有则显示缓存进度，无（接口无数据/无 session）才停留在 0。
  /// 仅一次性拉取，不进入轮询循环（恢复运行后由常规轮询接管）。
  void _loadPausedProgress(List<Map<String, dynamic>> list) {
    for (final task in list) {
      if (task['isPause'] != true) continue;
      if ((task['sessionId'] ?? '') == '') continue;
      TransferApi.getTransferProgress(task['sessionId']).then((progress) {
        if (!mounted || progress == null) return;
        final idx = _list.indexWhere((t) => t['id'] == task['id']);
        if (idx == -1) return;
        // 请求返回前任务可能已被恢复/停止：非暂停态交给轮询或详情刷新，不回填
        if (_list[idx]['isPause'] != true) return;
        // 注意：暂停态下后端 progress 固定回 finishedJob=true（见
        // TansferServiceImpl.progress：PAUSE/DONE 会补 finishedJob），
        // 它只标记「不在传输」，不代表任务结束——Redis 缓存的进度字段照常回填；
        // Redis 无缓存时各字段为空，_applyProgress 自然落 0（即「无值显示 0」）。
        _applyProgress(task['id'], progress);
        // 暂停态没有实时速度/剩余时间，清掉缓存里的脏值，只保留进度与计数
        setState(() {
          _list[idx]['speed'] = '';
          _list[idx]['timeRemaining'] = '';
        });
      }).catchError((_) {});
    }
  }

  // ===================== 进度轮询（while 循环模式） =====================

  void _startProgressPolling(List<Map<String, dynamic>> list) {
    final gen = _pollGeneration;
    for (final task in list) {
      if (task['isRunning'] == true && (task['sessionId'] ?? '') != '') {
        _pollProgress(task, gen);
      }
    }
  }

  Future<void> _pollProgress(Map<String, dynamic> task, int gen) async {
    Map<String, dynamic>? progress;

    try {
      progress = await TransferApi.getTransferProgress(task['sessionId']);
      if (progress != null && progress['finishedJob'] != true) {
        _applyProgress(task['id'], progress);
      }
    } catch (_) {}

    while (mounted && !_pageHidden && gen == _pollGeneration) {
      await _sleep(5000);
      if (!mounted || _pageHidden || gen != _pollGeneration) break;

      final currentItem = _list.where((t) => t['id'] == task['id']).toList();
      if (currentItem.isEmpty || !TaskUtils.isRunning(currentItem[0]['status']?.toString())) {
        break;
      }

      try {
        progress = await TransferApi.getTransferProgress(currentItem[0]['sessionId']);
        if (progress == null) continue;
        if (progress['finishedJob'] == true) break;
        _applyProgress(task['id'], progress);
      } catch (_) {}
    }

    if (progress != null &&
        progress['finishedJob'] == true &&
        mounted &&
        !_pageHidden &&
        gen == _pollGeneration) {
      _flushTask(task['id']);
    }
  }

  /// 单任务刷新（不刷新整个列表）
  Future<void> _flushTask(dynamic taskId) async {
    try {
      final detail = await TransferApi.getTransferTask(taskId);
      if (!mounted || detail == null) return;
      Store.updateTransfer(detail);
      final idx = _list.indexWhere((t) => t['id'] == taskId);
      if (idx == -1) return;
      final formatted = _formatList([detail])[0];
      setState(() => _list[idx] = formatted);
      if (formatted['isRunning'] == true && (formatted['sessionId'] ?? '') != '') {
        _pollProgress(formatted, _pollGeneration);
      }
      if (formatted['isDone'] == true) {
        _loadDoneDetails([formatted]);
      }
      if (formatted['isPause'] == true) {
        _loadPausedProgress([formatted]);
      }
    } catch (_) {}
  }

  /// 应用进度到任务（严格对应 Web caclulaterItem）
  void _applyProgress(dynamic taskId, Map<String, dynamic> progress) {
    // 进度请求是异步返回的，页面可能已被销毁或切走（IndexedStack 不销毁，但 dispose 后必须跳过）
    if (!mounted) return;
    final idx = _list.indexWhere((t) => t['id'] == taskId);
    if (idx == -1) return;
    final item = _list[idx];

    final totalFiles = ((progress['totalFiles'] ?? 0) as num).toDouble();
    final totalFolders = ((progress['totalFolders'] ?? 0) as num).toDouble();
    final successFolders = ((progress['successFolders'] ?? 0) as num).toDouble();
    final failedFiles = ((progress['failedFiles'] ?? 0) as num).toDouble();
    final complateFiles = ((progress['complateFiles'] ?? 0) as num).toDouble();
    final overCount = progress['overCount'] == true;
    final totalAll = (totalFiles + totalFolders).toInt();

    // 成功计数（对应 Web 显示逻辑：完成数 + 成功文件夹数）
    final successCount = (complateFiles + successFolders).toInt();
    final failedCount = failedFiles.toInt();

    // 跳过（对齐 Web：overCount 且 skipFiles>0 时显示橙色「跳过 N (大小)」徽标）
    final skipFiles = ((progress['skipFiles'] ?? 0) as num).toInt();
    final skipSize = (progress['skipSize'] ?? 0) as num;
    final skipSizeText = Formatters.formatFileSize(skipSize, 2);

    final totalSize = (progress['totalSize'] ?? 0) as num;
    final stream = (progress['stream'] ?? 0) as num;
    final totalSizeText = totalSize > 0 ? Formatters.formatFileSize(totalSize, 2) : '0 B';
    final streamSizeText = stream > 0 ? Formatters.formatFileSize(stream, 2) : '0 B';
    final speed = progress['speed']?.toString() ?? '';
    final remainTime = progress['remainTime'];
    final timeRemaining = remainTime != null && (remainTime as num) > 0
        ? Formatters.secondsToTime(remainTime)
        : '';

    // 进度百分比：计数中（overCount=false）比例封顶 5%
    var rate = (progress['rate'] ?? 0) as num;
    if (!overCount) {
      rate = totalSize == 0
          ? 0
          : ((stream / totalSize) * 10000).floor() / 100;
      if (rate > 5) rate = 5;
    }
    var val = totalSize == 0 ? 0.0 : rate.toDouble();
    final oldPercent = (item['percent'] ?? 0) is num
        ? ((item['percent'] ?? 0) as num).toDouble()
        : double.tryParse(item['percent'].toString()) ?? 0;
    if (val < oldPercent) val = oldPercent; // 进度不回退
    if (val >= 100) val = 99.99;

    // 文件级详情
    final streamItems = <Map<String, dynamic>>[];
    final items = progress['items'];
    if (items is List) {
      for (final it in items) {
        if (it is! Map) continue;
        final itTotal = (it['totalSize'] ?? 0) as num;
        final itStream = (it['stream'] ?? 0) as num;
        streamItems.add({
          'filename': it['filename'] ?? '未知文件',
          'dir': it['dir'] == true,
          'isRunning': it['run'] != false,
          // 百分比保留 2 位小数（先放大取整再回落，避免浮点尾差）
          'percent': itTotal == 0 ? 0.0 : ((itStream / itTotal) * 10000).floor() / 100,
          'sizeText': itTotal > 0 ? Formatters.formatFileSize(itTotal, 1) : '',
          // 双段相位（对齐 Web TransferDetails）：后端 stream=(下载+上传)/2，
          // r<0.5 下载中；r≈0.5 校验窗口（哈希/秒传）；r>0.5 上传中
          'stream': itStream.toDouble(),
          'total': itTotal.toDouble(),
          'instant': it['completeByInstant'] == true,
        });
      }
    }

    setState(() {
      _list[idx]['percent'] = val;
      _list[idx]['speed'] = speed;
      _list[idx]['timeRemaining'] = timeRemaining;
      _list[idx]['totalAll'] = totalAll;
      _list[idx]['successCount'] = successCount;
      _list[idx]['failedCount'] = failedCount;
      _list[idx]['totalSize'] = totalSizeText;
      _list[idx]['streamSize'] = streamSizeText;
      _list[idx]['skipFiles'] = skipFiles;
      _list[idx]['skipSize'] = skipSizeText;
      _list[idx]['streamItems'] = streamItems;
      // 扫描完成标志（对齐 Web）：暂停按钮仅在 overCount 后显示
      _list[idx]['overCount'] = overCount;
    });
  }

  // ===================== waiting 统一轮询 =====================

  void _startWaitPolling(List<Map<String, dynamic>> list) {
    final hasWaiting = list.any((t) => t['isWaiting'] == true);
    if (hasWaiting && !_isWaitPolling) {
      _isWaitPolling = true;
      _waitPoll(_pollGeneration);
    }
    if (!hasWaiting) {
      _isWaitPolling = false;
    }
  }

  Future<void> _waitPoll(int gen) async {
    while (_isWaitPolling && !_pageHidden && gen == _pollGeneration) {
      await _sleep(5000);
      if (!_isWaitPolling || !mounted || _pageHidden || gen != _pollGeneration) break;

      try {
        final fresh = await TransferApi.getTransferList(silent: true);
        Store.setTransferList(fresh);
        var statusChanged = false;
        for (final raw in fresh) {
          final freshItem = raw as Map;
          final local = _list.where((t) => t['id'] == freshItem['id']).toList();
          if (local.isEmpty) continue;
          if (!TaskUtils.isWaiting(local[0]['status']?.toString())) continue;
          if (local[0]['status'] == freshItem['status']) continue;
          if (TaskUtils.isRunning(freshItem['status']?.toString())) {
            statusChanged = true;
            break;
          }
        }
        if (statusChanged) {
          _isWaitPolling = false;
          _loadList(silent: true);
        }
      } catch (_) {}
    }
  }

  // ===================== 操作 =====================

  /// 新建任务（无云盘时引导授权）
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
    Navigator.pushNamed(context, '/transfer/create');
  }

  void _goDetail(Map<String, dynamic> task) {
    Track.event('任务-查看传输详情');
    Navigator.pushNamed(context, '/transfer/detail', arguments: {
      'id': task['id'],
      'task': task,
    });
  }

  Future<void> _pauseTask(Map<String, dynamic> task) async {
    if ((task['sessionId'] ?? '') == '') {
      Toast.show('任务信息异常');
      return;
    }
    try {
      await TransferApi.pauseTransfer(task['id'], task['sessionId']);
      Toast.show('已暂停');
      final idx = _list.indexWhere((t) => t['id'] == task['id']);
      if (idx != -1) {
        setState(() {
          _list[idx]['status'] = 'pause';
          _list[idx]['isRunning'] = false;
          _list[idx]['isPause'] = true;
          _list[idx]['statusLabel'] = '暂停';
          _list[idx]['statusColor'] = 0xFFFF9500;
          // 暂停即无实时速度/剩余时间，清掉最后一次轮询的脏值（进度保留）
          _list[idx]['speed'] = '';
          _list[idx]['timeRemaining'] = '';
        });
      }
    } catch (e) {
      Toast.show(e is ApiException ? e.message : '操作失败');
    }
  }

  Future<void> _resumeTask(Map<String, dynamic> task) async {
    if ((task['sessionId'] ?? '') == '') {
      Toast.show('任务信息异常');
      return;
    }
    try {
      await TransferApi.resumeTransfer(task['id'], task['sessionId']);
      Toast.show('已恢复');
      _flushTask(task['id']);
    } catch (e) {
      Toast.show(e is ApiException ? e.message : '操作失败');
    }
  }

  Future<void> _stopTask(Map<String, dynamic> task) async {
    if ((task['sessionId'] ?? '') == '') {
      Toast.show('任务信息异常');
      return;
    }
    final ok = await showConfirm(
      context,
      title: '停止传输',
      content: '是否要停止当前正在运行的任务？',
      confirmText: '停止',
      danger: true,
    );
    if (!ok) return;
    try {
      await TransferApi.stopTransfer(task['sessionId']);
      Track.event('任务-停止传输');
      Toast.show('已停止');
      _flushTask(task['id']);
    } catch (e) {
      Toast.show(e is ApiException ? e.message : '操作失败');
    }
  }

  /// 续传判定（对应 Web isTaskContinue）：已结束、非全成功、非超限截断，
  /// 且冲突策略为 skip（断点续传）；其余结束任务走「再次执行」全量重扫
  static bool _canContinue(Map<String, dynamic> task) {
    final status = task['status']?.toString();
    final action = task['action'];
    final confict = action is Map ? action['confict'] : null;
    return TaskUtils.isDone(status) &&
        !TaskUtils.isSuccess(status) &&
        !TaskUtils.isOverLimit(status) &&
        confict == 'skip';
  }

  /// 续传（对应 Web restart(item, 2)：continueStart=true 跳过已完成项）
  Future<void> _continueTask(Map<String, dynamic> task) async {
    if ((task['sessionId'] ?? '') == '') {
      Toast.show('任务信息异常');
      return;
    }
    LoadingManager.show('续传中...');
    try {
      await TransferApi.executeTransfer(task['id'], task['sessionId'], true);
      LoadingManager.hide();
      Track.event('任务-续传传输');
      Toast.show('已开始续传');
      _flushTask(task['id']);
    } catch (e) {
      LoadingManager.hide();
      Toast.show(e is ApiException ? e.message : '续传失败');
    }
  }

  /// 再次执行（对应 Web restart(item, 1)：continueStart=false 全量重扫）
  Future<void> _restartTask(Map<String, dynamic> task) async {
    if ((task['sessionId'] ?? '') == '') {
      Toast.show('任务信息异常');
      return;
    }
    try {
      await TransferApi.executeTransfer(task['id'], task['sessionId'], false);
      Track.event('任务-重启传输');
      Toast.show('已开始执行');
      _flushTask(task['id']);
    } catch (e) {
      Toast.show(e is ApiException ? e.message : '执行失败');
    }
  }

  Future<void> _deleteTask(Map<String, dynamic> task) async {
    final ok = await showConfirm(
      context,
      title: '删除任务',
      content: '确定删除该传输任务？',
      confirmText: '删除',
      danger: true,
    );
    if (!ok) return;
    try {
      await TransferApi.deleteTransfer(task['id']);
      Track.event('任务-删除传输');
      Toast.show('已删除');
      Store.removeTransfer(task['id']);
      setState(() {
        _list = _list.where((t) => t['id'] != task['id']).toList();
        _isEmpty = _list.isEmpty;
      });
    } catch (e) {
      Toast.show(e is ApiException ? e.message : '删除失败');
    }
  }

  /// 更多操作（对应 Web 更多菜单）：任务详情收敛到此，续传/再次执行已上卡片按钮；
  /// 成功态的「再次执行」也收敛在此（卡片上不再展示）
  Future<void> _moreActions(Map<String, dynamic> task) async {
    final actions = [
      if (TaskUtils.isSuccess(task['status']?.toString())) '再次执行',
      '任务详情',
      '删除任务',
    ];
    final idx = await showActionSheet(context, actions: actions);
    if (idx == null) return;
    switch (actions[idx]) {
      case '任务详情':
        _goDetail(task);
        break;
      case '再次执行':
        _restartTask(task);
        break;
      case '删除任务':
        _deleteTask(task);
        break;
    }
  }

  void _toggleExpand(Map<String, dynamic> task) {
    setState(() => task['expanded'] = !(task['expanded'] == true));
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
                  title: '传输',
                  actions: [
                    TabRoundButton(
                      tooltip: '刷新',
                      icon: Icons.refresh_rounded,
                      onTap: () {
                        Track.event('任务-刷新列表', {'tab': 'transfer'});
                        _loadList(force: true);
                      },
                    ),
                    TabRoundButton(
                      tooltip: '新建传输任务',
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
                              text: '暂无传输任务',
                              actionText: '新建传输任务',
                              onAction: _goCreate,
                            )
                          : RefreshIndicator(
                              color: AppColors.primary,
                              backgroundColor: Colors.white,
                              onRefresh: () => _loadList(force: true),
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
    if (_loading || _list.isEmpty) return '实时传输进度';
    return '共 ${_list.length} 个任务';
  }

  Widget _buildTaskCard(Map<String, dynamic> task) {
    final percent = _num(task['percent']);

    // 运行态与暂停态走品牌渐变卡（见 _buildRunningCard）：暂停是运行中的
    // 临时操作，卡面风格与运行态保持一致；其余状态走静止态白卡
    if (task['isRunning'] == true || task['isPause'] == true) {
      return _buildRunningCard(task, percent);
    }
    return _buildIdleCard(task);
  }

  // ===================== 静止态任务卡（等待 / 已结束） =====================

  /// 静止态白卡，三段式（与同步页静止态卡同一套语言）：
  /// 状态图标底座 + 任务名 + 结果摘要副行 + 状态胶囊 → 源/目标路径 →
  /// 操作（靠右）。
  /// 等待态图标底座与状态胶囊点亮为品牌蓝（呼应运行态主色，示意即将开始）。
  /// 仅改视觉：按钮回调与出现条件和原白卡完全一致。
  Widget _buildIdleCard(Map<String, dynamic> task) {
    final status = task['status']?.toString();
    final isDone = task['isDone'] == true;
    final isWaiting = task['isWaiting'] == true;
    final isSuccess = TaskUtils.isSuccess(status);
    // 成功/大部分成功/部分成功/取消/失败共用「实心圆形 + 白色加粗符号」徽记
    // （成功绿对勾、大部分成功草绿对勾、部分成功橙对勾、取消浅灰对勾、失败淡红叉）
    final isCanceled = TaskUtils.isCanceled(status);
    final isFail = TaskUtils.isFail(status);
    final isMostSuccess = TaskUtils.isMostSuccess(status);
    final isLessSuccess = TaskUtils.isLessSuccess(status);
    final isBadge = isSuccess || isCanceled || isFail || isMostSuccess || isLessSuccess;
    // 等待态：时间漏斗图标与状态胶囊统一用品牌蓝，其余状态沿用状态色
    final statusColor = isWaiting
        ? AppColors.primary
        : Color(task['statusColor'] is int ? task['statusColor'] : 0xFFCCCCCC);
    final summary = _buildIdleSummary(task, status);
    // 等待态没有底部操作行，补充描述留在任务名下方；
    // 已结束的补充描述移到底部操作行左侧（与更多功能栏同行）
    final headSummary = isWaiting ? summary : null;
    final footSummary = isDone ? summary : null;

    return TabCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      // 仅 done_ 开头的结束任务可查看详情；等待/暂停点卡片不进详情
      onTap: isDone ? () => _goDetail(task) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // 状态图标底座：颜色跟随状态；成功/大部分成功/部分成功/取消/失败为
              // 实心圆形徽记 + 白色符号（成功绿对勾、大部分成功草绿对勾、
              // 部分成功橙对勾、取消浅灰对勾、失败淡红叉），比其他状态的底座更小
              Container(
                width: isBadge ? 20 : 36,
                height: isBadge ? 20 : 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isBadge
                      ? (isCanceled
                          ? const Color(0xFFBDBDBD)
                          : isFail
                              ? const Color(0xFFFF7370)
                              : statusColor)
                      : statusColor.withValues(alpha: 0.12),
                  // 徽记态为圆形底座，其余状态保持圆角方形
                  borderRadius: BorderRadius.circular(isBadge ? 10 : 13),
                ),
                // 等待态：动态翻转的沙漏（见 _WaitingHourglass），其余状态为静态图标；
                // 符号叠一层亚像素偏移的同形图标，视觉上加粗笔画
                child: isWaiting
                    ? _WaitingHourglass(color: statusColor)
                    : isBadge
                        ? Stack(
                            alignment: Alignment.center,
                            children: [
                              Icon(
                                isFail ? Icons.close_rounded : Icons.check_rounded,
                                size: 11,
                                color: Colors.white,
                              ),
                              Transform.translate(
                                offset: const Offset(0.4, 0.4),
                                child: Icon(
                                  isFail ? Icons.close_rounded : Icons.check_rounded,
                                  size: 11,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          )
                        : Icon(_statusIcon(status), size: 18, color: statusColor),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task['name']?.toString() ?? '传输任务',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kTabInk),
                    ),
                    if (headSummary != null) ...[
                      const SizedBox(height: 4),
                      headSummary,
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
          const SizedBox(height: 18),
          // 源/目标路径（点击查看完整路径）
          _buildPathRow(task, false),
          // 操作行：补充描述（靠左）；
          // done=续传（断点续传）/再次执行（全量重扫）+ 更多（详情/删除）（靠右）；
          // 成功态不再上卡片按钮，「再次执行」收入更多菜单
          if (isDone) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                if (footSummary != null) Expanded(child: footSummary),
                if (_canContinue(task))
                  _actionChip('续传', Icons.restart_alt, kTabInk, () => _continueTask(task))
                else if (!TaskUtils.isSuccess(status))
                  _actionChip('再次执行', Icons.play_arrow, AppColors.primary, () => _restartTask(task)),
                const SizedBox(width: 8),
                _actionChip('', Icons.more_horiz, AppColors.textSub, () => _moreActions(task)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 静止态卡片的状态图标
  static IconData _statusIcon(String? status) {
    if (TaskUtils.isWaiting(status)) return Icons.hourglass_top_rounded;
    if (TaskUtils.isPause(status)) return Icons.pause_rounded;
    if (TaskUtils.isSuccess(status)) return Icons.check_rounded;
    if (TaskUtils.isFail(status)) return Icons.close_rounded;
    if (TaskUtils.isLessSuccess(status) || TaskUtils.isMostSuccess(status)) {
      return Icons.rule_rounded;
    }
    if (TaskUtils.isCanceled(status)) return Icons.block_rounded;
    if (TaskUtils.isOverLimit(status)) return Icons.warning_amber_rounded;
    return Icons.swap_horiz_rounded;
  }

  /// 静止态卡片副行：
  /// - 等待：一句状态说明；
  /// - 已结束：一句结果说明（计数摘要「共 N 项 · 成功 a · 失败 m」已按要求移除）。
  /// （暂停态已改走运行卡 _buildRunningCard，不再进入白卡。）
  Widget? _buildIdleSummary(Map<String, dynamic> task, String? status) {
    const style = TextStyle(fontSize: 12, color: AppColors.textWeak);
    Widget line(String text) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);

    if (TaskUtils.isWaiting(status)) return line('排队等待中，轮到后自动开始');
    if (!TaskUtils.isDone(status)) return null;
    if (TaskUtils.isSuccess(status)) return line('全部传输完成');
    if (TaskUtils.isFail(status)) return line('传输失败');
    if (TaskUtils.isCanceled(status)) return line('任务已取消');
    if (TaskUtils.isOverLimit(status)) return line('文件数超出上限');
    return line('传输已结束');
  }

  // ===================== 运行态任务卡 =====================

  /// 运行态任务卡：浅色「晨雾」卡面 —— 极淡的蓝→青绿渐变底 + 两团柔光晕 +
  /// 主色描边与蓝色投影，在一列白卡中一眼可辨；
  /// 刻意不用云存储/我的页概览卡那套深色品牌渐变，文字保持深色墨字，阅读不受影响。
  /// 信息层级：呼吸信号点 + 状态 → 大号百分比 / 速度 / 剩余时间 →
  /// 流光进度条 → 源/目标路径 → 统计 → 操作。
  /// 仅改视觉：展示字段与按钮回调和白卡完全一致。
  Widget _buildRunningCard(Map<String, dynamic> task, double percent) {
    final hasItems = (task['streamItems'] as List).isNotEmpty;
    final expanded = task['expanded'] == true;
    final speed = _speedText(task['speed']).trim();
    final remaining = (task['timeRemaining'] ?? '').toString();
    // 暂停态：复用运行卡面（临时停顿，非终态），冻结流光、切换操作按钮
    final isPause = task['isPause'] == true;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kTabCardRadius),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEAF0FF), Color(0xFFF5F8FF), Color(0xFFEAF8F6)],
          stops: [0, 0.55, 1],
        ),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.22), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.16),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          // 柔光晕：右上品牌蓝、左下青绿，边缘渐隐到透明
          Positioned(right: -70, top: -90, child: _glow(240, const Color(0xFF6C96FF), 0.26)),
          Positioned(left: -80, bottom: -110, child: _glow(230, const Color(0xFF4FD6C4), 0.20)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 任务名 + 运行中信号
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        task['name']?.toString() ?? '传输任务',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: kTabInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.fromLTRB(7, 3, 9, 3),
                      // 实心品牌色胶囊：卡面上唯一的深色块，作为定位锚点
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: kTabBrandGradient),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 暂停态信号点换成静态暂停符号（呼吸点只在真正传输中跳动）
                          if (isPause)
                            const Icon(Icons.pause_rounded, size: 11, color: Colors.white)
                          else
                            const PulseDot(),
                          const SizedBox(width: 5),
                          Text(
                            task['statusLabel']?.toString() ?? '运行中',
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
                const SizedBox(height: 14),
                // 大号百分比（左） + 速度 / 剩余时间（右）
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      percent.toStringAsFixed(2),
                      style: AppText.num(38, color: kTabInk, weight: FontWeight.w700, height: 1.0),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 3, bottom: 4),
                      child: Text('%', style: AppText.num(16, color: AppColors.primary)),
                    ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (speed.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.bolt_rounded, size: 15, color: AppColors.primary),
                              const SizedBox(width: 1),
                              Text(speed, style: AppText.num(16, color: AppColors.primary)),
                            ],
                          ),
                        if (remaining.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 1, bottom: 3),
                            child: Text('剩余 $remaining',
                                style: const TextStyle(fontSize: 11, color: AppColors.textSub)),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _ShimmerProgressBar(value: percent / 100, paused: isPause),
                const SizedBox(height: 16),
                // 源/目标路径
                _buildPathRow(task, true, onTint: true),
                const SizedBox(height: 14),
                // 运行中统计（对齐 Web）：已传文件/总文件 · 已传大小/总大小
                Text(
                  '文件 ${_num(task['successCount']).toInt()}/${_num(task['totalAll']).toInt()}'
                  ' · ${task['streamSize'] ?? '0 B'}/${task['totalSize'] ?? '0 B'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textSub),
                ),
                // 运行中文件明细（展开后展示）：白色内嵌面板，内部配色沿用白卡
                if (expanded && hasItems) ..._buildStreamItems(task['streamItems'] as List, bg: Colors.white),
                const SizedBox(height: 16),
                // 操作行：展开明细靠左（有明细时），暂停/停止靠右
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
                                  color: AppColors.primary,
                                ),
                              ),
                              Icon(
                                expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                                size: 14,
                                color: AppColors.primary,
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    if (isPause) ...[
                      // 暂停态仅「恢复」（对齐 Web：后端 stop 只处理 RUNNING，
                      // 暂停 session 停止会被静默忽略；要停止需先恢复再停）
                      TabActionButton(
                        label: '恢复',
                        icon: Icons.play_arrow,
                        color: AppColors.success,
                        background: Colors.white,
                        onTap: () => _resumeTask(task),
                      ),
                    ] else ...[
                      // 暂停仅在扫描完成后显示（对齐 Web：running && overCount）
                      if (task['overCount'] == true) ...[
                        TabActionButton(
                          label: '暂停',
                          icon: Icons.pause,
                          color: AppColors.warning,
                          background: Colors.white,
                          onTap: () => _pauseTask(task),
                        ),
                        const SizedBox(width: 8),
                      ],
                      // 停止仅运行态可用（对齐 Web：v-if="getStatus(item).running"）
                      TabActionButton(
                        label: '停止',
                        icon: Icons.stop,
                        color: AppColors.danger,
                        background: Colors.white,
                        onTap: () => _stopTask(task),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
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

  // ===================== 明细行：双段进度 + 相位徽标（对齐 Web TransferDetails） =====================

  /// 传输是服务器中转两段串行（先下满、再上传），全局进度对折：
  /// 前 50%=从源盘下载（主题蓝，从中缝向左推进），后 50%=向目标盘上传
  /// （成功绿，从中缝向右推进），中缝细分隔线；100% 时两段全满
  Widget _phaseBar(double percent) {
    final v = (percent / 100).clamp(0.0, 1.0);
    final down = v.clamp(0.0, 0.5);
    final up = (v - 0.5).clamp(0.0, 0.5);
    return SizedBox(
      width: 56,
      height: 4,
      child: Stack(
        children: [
          // 底轨：左半下载色淡底、右半上传色淡底
          Row(
            children: [
              Expanded(child: Container(color: AppColors.primary.withValues(alpha: 0.14))),
              Expanded(child: Container(color: AppColors.success.withValues(alpha: 0.14))),
            ],
          ),
          // 两段填充各占半区：下载段从左侧起、上传段从中缝起（对齐 Web 50% 划分）
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: (down * 2).clamp(0.0, 1.0),
                    child: Container(color: AppColors.primary),
                  ),
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: (up * 2).clamp(0.0, 1.0),
                    child: Container(color: AppColors.success),
                  ),
                ),
              ),
            ],
          ),
          // 中缝分隔线
          const Align(
            alignment: Alignment.center,
            child: VerticalDivider(width: 1, thickness: 1, color: Colors.white),
          ),
        ],
      ),
    );
  }

  /// 相位徽标：秒传 > （大文件时）下载/校验/上传百分比；小文件只显大小不显徽标
  Widget? _phaseBadge(Map it) {
    if (it['instant'] == true) {
      return _miniBadge('秒传', Icons.bolt, const Color(0xFF8B5CF6));
    }
    final total = (it['total'] as num?)?.toDouble() ?? 0;
    // 对齐 Web：小文件（<10MB）进度意义不大，不展示相位徽标
    if (total < 10 * 1024 * 1024) return null;
    final r = total == 0 ? 0.0 : ((it['stream'] as num?)?.toDouble() ?? 0) / total;
    if (r > 0.5) {
      // 上传相位百分比保留 2 位小数
      final pct = ((r - 0.5) * 200).clamp(0.0, 100.0);
      return _miniBadge('${pct.toStringAsFixed(2)}%', Icons.arrow_upward, AppColors.success);
    }
    if (r >= 0.4995) {
      return _miniBadge('校验中', Icons.hourglass_empty, AppColors.warning);
    }
    // 下载相位百分比保留 2 位小数
    final pct = (r * 200).clamp(0.0, 99.0);
    return _miniBadge('${pct.toStringAsFixed(2)}%', Icons.arrow_downward, AppColors.primary);
  }

  Widget _miniBadge(String text, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 9, color: color),
          const SizedBox(width: 1),
          Text(
            text,
            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: color),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildStreamItems(List items, {Color bg = AppColors.pageBg}) {
    return [
      Container(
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
                      const SizedBox(width: 6),
                      _phaseBar(((it['percent'] as num?)?.toDouble() ?? 0)),
                      const SizedBox(width: 6),
                      if ((it['sizeText'] ?? '').toString().isNotEmpty)
                        Text(
                          it['sizeText'].toString(),
                          style: const TextStyle(fontSize: 10.5, color: AppColors.textWeak),
                        ),
                      if (_phaseBadge(it) != null) ...[
                        const SizedBox(width: 4),
                        _phaseBadge(it)!,
                      ],
                    ],
                  ),
                ),
          ],
        ),
      ),
    ];
  }

  /// 源/目标路径行（紧凑单行：小logo+盘名+末级目录；点击弹层查看完整路径）
  /// 源/目标路径行：源靠左、目标靠右、流动箭头居中悬浮，
  /// 两侧内容短时空间均分（spaceBetween），长时 Flexible 均匀压缩
  ///
  /// [onTint]：位于运行态浅色卡面上，胶囊改用白底（灰底在有色卡面上会发脏）
  Widget _buildPathRow(Map<String, dynamic> task, bool isRunning, {bool onTint = false}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showFullPathSheet(task),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: _buildPathSide(task['sourceDriveType'], task['sourcePath'], onTint: onTint),
          ),
          // 中间向右箭头独立可点：点击进入「任务详情」
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _goDetail(task),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: isRunning
                  ? const FlowArrow(size: 26)
                  : const Icon(Icons.arrow_forward, size: 16, color: AppColors.border),
            ),
          ),
          Flexible(
            child: _buildPathSide(task['destDriveType'], task['destPath'], onTint: onTint),
          ),
        ],
      ),
    );
  }

  /// 单侧路径摘要：盘 logo 收入固定宽度的灰底胶囊内（logo + 路径 + 展开角标），
  /// 源/目标等宽对称；路径过长时直接截断（无省略号，如 百度网盘/Test），
  /// 尾部展开角标提示可点击查看完整路径
  Widget _buildPathSide(String? driveType, String? path, {bool onTint = false}) {
    final p = (path ?? '').isEmpty ? '/' : path!;
    return Container(
      // logo 入胶囊后整体加宽 16，保持路径文字的可视宽度与旧版一致
      width: 112,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: onTint ? Colors.white.withValues(alpha: 0.85) : AppColors.pageBg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          // 文件夹到文件夹（盘标 driveType 为空）时，沿用云存储文件管理器的文件夹图标；
          // 其余有明确 driveType 的任务仍显示对应云盘 logo
          if ((driveType ?? '').isEmpty)
            const FileTypeBadge(type: 'folder', size: 15)
          else
            DriveIcon(driveType: driveType, size: 15),
          const SizedBox(width: 4),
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
    );
  }

  /// 完整路径弹层（源/目标全称 + 复制）
  void _showFullPathSheet(Map<String, dynamic> task) {
    showAppSheet(
      context,
      title: '传输路径',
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

  static double _num(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0;
  }

  /// 速度文案：后端给 "7.5M" 字样，展示补 "/s"（对齐 Web），空值不占位
  static String _speedText(dynamic speed) {
    final s = speed?.toString() ?? '';
    if (s.isEmpty) return '';
    if (s.endsWith('/s')) return '  $s';
    return '  $s/s';
  }
}

/// 等待态时间漏斗：模拟沙漏「静置 → 快速翻面 180°」的周期动画（2.4s/轮，
/// 前 70% 静置、后 30% 翻转），示意任务正在排队等待中。
class _WaitingHourglass extends StatefulWidget {
  const _WaitingHourglass({required this.color});

  final Color color;

  @override
  State<_WaitingHourglass> createState() => _WaitingHourglassState();
}

class _WaitingHourglassState extends State<_WaitingHourglass>
    with SingleTickerProviderStateMixin {
  // 注意：controller 必须在 initState 中创建，
  // late final 字段初始化是惰性的，未 build 就 unmount 会抛 LateInitializationError
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))..repeat();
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
      builder: (_, __) {
        final t = _c.value;
        // 前 70% 保持不动，后 30% 用 easeInOut 快速翻 180°，周而复始
        final double angle = t < 0.7
            ? 0
            : Curves.easeInOut.transform((t - 0.7) / 0.3) * math.pi;
        return Transform.rotate(
          angle: angle,
          child: Icon(Icons.hourglass_top_rounded, size: 18, color: widget.color),
        );
      },
    );
  }
}

/// 运行态进度条：浅蓝轨 + 品牌渐变填充，
/// 填充段上有一道白色流光自左向右扫过（1.8s 循环），进度变化 800ms 平滑过渡；
/// [paused] 为 true（任务暂停）时停止流光扫描，只保留静态填充
class _ShimmerProgressBar extends StatefulWidget {
  const _ShimmerProgressBar({required this.value, this.paused = false});

  /// 0~1
  final double value;

  /// 暂停：冻结流光动画
  final bool paused;

  @override
  State<_ShimmerProgressBar> createState() => _ShimmerProgressBarState();
}

class _ShimmerProgressBarState extends State<_ShimmerProgressBar>
    with SingleTickerProviderStateMixin {
  // controller 必须在 initState 创建：late final 字段初始化是惰性的，
  // 未 build 就 unmount 会抛 LateInitializationError
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
    if (!widget.paused) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant _ShimmerProgressBar old) {
    super.didUpdateWidget(old);
    if (widget.paused == old.paused) return;
    if (widget.paused) {
      _c.stop();
    } else {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value.isNaN ? 0.0 : widget.value.clamp(0.0, 1.0).toDouble();
    const h = 8.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(h),
      child: SizedBox(
        height: h,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: AppColors.primary.withValues(alpha: 0.13)),
            ),
            TweenAnimationBuilder<double>(
              tween: Tween(end: v),
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOut,
              builder: (_, value, child) => FractionallySizedBox(
                widthFactor: value,
                heightFactor: 1,
                alignment: Alignment.centerLeft,
                child: child,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(h),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: kTabBrandGradient),
                      ),
                    ),
                    AnimatedBuilder(
                      animation: _c,
                      builder: (_, child) => Align(
                        // -1.8 → 1.8：流光从填充段左外侧扫到右外侧
                        alignment: Alignment(-1.8 + 3.6 * _c.value, 0),
                        child: child,
                      ),
                      child: FractionallySizedBox(
                        widthFactor: 0.4,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.white.withValues(alpha: 0),
                                Colors.white.withValues(alpha: 0.6),
                                Colors.white.withValues(alpha: 0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
