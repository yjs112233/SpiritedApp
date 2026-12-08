/// 传输任务详情（对应 MP pages/transfer/detail/detail）
///
/// 基础信息 / 源目标路径 / sessionDone 统计（成功率）/ 失败明细分页（20条/页）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/transfer_api.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';
import '../../widgets/tab_kit.dart';

class TransferDetailPage extends StatefulWidget {
  const TransferDetailPage({super.key});

  @override
  State<TransferDetailPage> createState() => _TransferDetailPageState();
}

class _TransferDetailPageState extends State<TransferDetailPage> {
  dynamic _taskId;
  bool _loading = true;

  /// 是否已成功加载过详情（失败且从未成功时展示错误态）
  bool _loaded = false;

  String _taskName = '';
  String _status = '';
  String _sessionId = '';

  String _sourceDriveType = '';
  String _sourceDriveName = '';
  String _sourcePath = '';
  List<Map<String, dynamic>> _sourceItems = [];
  bool _showAllSources = false;
  String _destDriveType = '';
  String _destDriveName = '';
  String _destPath = '';

  String _time = '';
  String _startTime = '';
  String _endTime = '';
  String _timezone = '';

  int _totalFolder = 0, _successFolder = 0, _totalFile = 0, _successFile = 0, _skipFile = 0;
  String _skipSize = '0 B', _totalSize = '0 B', _successSize = '0 B';
  double _successRate = 0;

  bool _showFailDetails = false;
  int _failNumber = 0;
  final List<Map<String, dynamic>> _failItems = [];
  bool _showFailList = false;
  int _failPage = 1;
  int _failTotal = 0;
  bool _failLoading = false;
  bool _failHasMore = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_taskId == null) {
      final args =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      _taskId = args?['id'];
      if (_taskId != null) {
        _loadDetail();
      } else {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadDetail() async {
    setState(() => _loading = true);
    try {
      final task = await TransferApi.getTransferTask(_taskId);
      if (!mounted) return;
      if (task == null) {
        Toast.show('加载失败');
        return;
      }
      _renderDetail(task);
    } catch (e) {
      if (mounted) Toast.show(e is ApiException ? e.message : '加载失败');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _renderDetail(Map<String, dynamic> task) {
    final taskName = task['name']?.toString() ?? task['taskName']?.toString() ?? '传输任务';
    final session = (task['session'] as Map?) ?? {};
    final status = session['status']?.toString() ?? task['status']?.toString() ?? '';
    final sourceItemsRaw = (task['sourceItems'] as List?) ?? [];
    final destinationItem = (task['destinationItem'] as Map?) ?? {};
    final drives = Store.getDrives() ?? [];

    Map<String, dynamic>? findDrive(dynamic driveId) {
      if (driveId == null) return null;
      for (final d in drives) {
        if (d is Map && d['id'].toString() == driveId.toString()) {
          return Map<String, dynamic>.from(d);
        }
      }
      return null;
    }

    String driveNameOf(Map<String, dynamic>? drive) {
      if (drive == null) return '云存储';
      final type = drive['driveType']?.toString() ?? '';
      return drive['driveUsername']?.toString().isNotEmpty == true
          ? drive['driveUsername'].toString()
          : (driveTypeNames[type] ?? (type.isEmpty ? '云存储' : type));
    }

    // 盘内路径：文件夹/文件名（云盘名单独展示，不拼进路径）
    String buildPath(dynamic nodeArray, dynamic itemName) {
      var path = '';
      final nodes = nodeArray is List ? nodeArray : [];
      for (final n in nodes) {
        path += '/${n is Map ? n['name'] : ''}';
      }
      if (itemName != null && itemName.toString().isNotEmpty) {
        path += '/$itemName';
      }
      if (path.startsWith('/')) path = path.substring(1);
      return path;
    }

    // === 来源 ===
    final sourceItemsFormatted = <Map<String, dynamic>>[];
    for (final s in sourceItemsRaw) {
      if (s is! Map) continue;
      final drive = findDrive(s['driveId']);
      final nodes = (s['nodeArray'] is List ? s['nodeArray'] : s['nodeList']) ?? [];
      sourceItemsFormatted.add({
        'path': buildPath(nodes, s['name']),
        'drive': driveNameOf(drive),
        'name': s['name']?.toString() ?? '',
      });
    }

    final firstSource = sourceItemsFormatted.isNotEmpty ? sourceItemsFormatted[0] : null;
    final firstRaw = sourceItemsRaw.isNotEmpty && sourceItemsRaw[0] is Map
        ? sourceItemsRaw[0] as Map
        : null;
    final sourceDrive = findDrive(firstRaw?['driveId']);

    // === 目标 ===
    final destDrive = findDrive(destinationItem['driveId']);
    final destNodes =
        (destinationItem['nodeArray'] is List ? destinationItem['nodeArray'] : destinationItem['nodeList']) ?? [];

    // === sessionDone 统计 ===
    final done = (session['sessionDone'] as Map?) ?? {};
    _sessionId = session['id']?.toString() ?? '';
    final totalFolder = ((done['totalFolder'] ?? 0) as num).toInt();
    final successFolder = ((done['successFolder'] ?? 0) as num).toInt();
    final totalFile = ((done['totalFile'] ?? 0) as num).toInt();
    final successFile = ((done['successFile'] ?? 0) as num).toInt();
    final skipFile = ((done['skipFile'] ?? 0) as num).toInt();
    final totalAll = totalFolder + totalFile;
    final successAll = successFolder + successFile + skipFile;
    final successRate = totalAll > 0 ? (successAll / totalAll * 1000).floor() / 10 : 0.0;

    final sessionTime = session['time'];
    final failFile = ((done['failFile'] ?? 0) as num).toInt();

    setState(() {
      _taskName = taskName;
      _status = status;
      _loaded = true;
      _sourceDriveType = sourceDrive?['driveType']?.toString() ?? '';
      _sourceDriveName = driveNameOf(sourceDrive);
      _destDriveName = driveNameOf(destDrive);
      _sourcePath = firstSource?['path'] ?? '';
      _sourceItems = sourceItemsFormatted;
      _destDriveType = destDrive?['driveType']?.toString() ?? '';
      _destPath = buildPath(destNodes, destinationItem['name']);
      _time = sessionTime != null && (sessionTime as num) > 0
          ? Formatters.secondsToTime((sessionTime / 1000).floor())
          : '';
      _startTime = session['startTime']?.toString() ?? '';
      _endTime = session['endTime']?.toString() ?? '';
      _timezone = session['timezone']?.toString() ?? '';
      _totalFolder = totalFolder;
      _successFolder = successFolder;
      _totalFile = totalFile;
      _successFile = successFile;
      _skipFile = skipFile;
      _skipSize = Formatters.formatFileSize(done['skipSize'] ?? 0, 2);
      _totalSize = Formatters.formatFileSize(done['totalSize'] ?? 0, 2);
      _successSize = Formatters.formatFileSize(done['successSize'] ?? 0, 2);
      _successRate = successRate;
      _showFailDetails = failFile > 0;
      _failNumber = failFile;
      _failItems.clear();
      _showFailList = false;
      _failPage = 1;
      _failTotal = failFile;
      _failHasMore = false;
    });
  }

  Future<void> _openFailList() async {
    setState(() => _showFailList = true);
    if (_failItems.isEmpty) {
      await _loadFailPage(1);
    }
  }

  Future<void> _loadFailPage(int page) async {
    if (_failLoading || _sessionId.isEmpty) return;
    setState(() => _failLoading = true);
    try {
      final data = await TransferApi.getTransferErrors(_sessionId, page);
      final map = data is Map ? data : {};
      final errors = (map['errors'] as List?) ?? [];
      final total = ((map['total'] ?? 0) as num).toInt();
      final rows = errors.map((it) {
        final m = it is Map ? it : {};
        final size = m['filesize'];
        return <String, dynamic>{
          'itemRelative': m['itemRelative']?.toString() ?? '',
          'filesize': size is num && size > 0 ? Formatters.formatFileSize(size, 1) : '-',
          'errorCause': m['errorCause']?.toString().isNotEmpty == true
              ? m['errorCause'].toString()
              : '未知错误',
          'dir': m['dir'] == true,
        };
      }).toList();
      if (!mounted) return;
      setState(() {
        // 第 1 页覆盖，后续页追加（旧实现翻页会把已加载的条目整体替换掉）
        if (page == 1) _failItems.clear();
        _failItems.addAll(rows);
        _failPage = page;
        _failTotal = total;
        _failHasMore = rows.isNotEmpty && _failItems.length < total;
      });
    } catch (e) {
      if (mounted) Toast.show(e is ApiException ? e.message : '加载失败');
    } finally {
      if (mounted) setState(() => _failLoading = false);
    }
  }

  // ==================== 视图 ====================

  /// 状态文案 / 颜色 / 图标（任务状态原值如 done_fully_success 不直接展示）
  ({String label, Color color, IconData icon}) get _statusInfo {
    final s = _status;
    if (TaskUtils.isRunning(s)) {
      return (label: '传输中', color: AppColors.primary, icon: Icons.sync_rounded);
    }
    if (TaskUtils.isWaiting(s)) {
      return (label: '等待中', color: AppColors.textWeak, icon: Icons.schedule_rounded);
    }
    if (TaskUtils.isPause(s)) {
      return (label: '已暂停', color: AppColors.warning, icon: Icons.pause_circle_outline_rounded);
    }
    if (TaskUtils.isSuccess(s)) {
      return (label: '全部成功', color: AppColors.success, icon: Icons.check_circle_rounded);
    }
    if (TaskUtils.isFail(s)) {
      return (label: '传输失败', color: AppColors.danger, icon: Icons.cancel_rounded);
    }
    if (TaskUtils.isMostSuccess(s) || TaskUtils.isLessSuccess(s)) {
      return (label: '部分成功', color: AppColors.warning, icon: Icons.error_rounded);
    }
    if (TaskUtils.isOverLimit(s)) {
      return (label: '超出上限', color: AppColors.warning, icon: Icons.error_rounded);
    }
    if (TaskUtils.isCanceled(s)) {
      return (label: '已取消', color: AppColors.textWeak, icon: Icons.do_not_disturb_on_rounded);
    }
    return (label: '未知状态', color: AppColors.textWeak, icon: Icons.help_outline_rounded);
  }

  Future<void> _copy(String text, String what) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    Toast.show('$what已复制');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(
        title: const Text('任务详情'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 22),
            tooltip: '刷新',
            onPressed: _loading ? null : _loadDetail,
          ),
        ],
      ),
      body: SafeArea(
        child: _loading && !_loaded
            ? const SkeletonList(count: 3)
            : !_loaded
                ? EmptyView(
                    icon: Icons.cloud_off_rounded,
                    text: '加载失败',
                    desc: '任务信息获取失败，请稍后重试',
                    actionText: '重试',
                    actionIcon: Icons.refresh_rounded,
                    onAction: _loadDetail,
                  )
                : RefreshIndicator(
                    color: AppColors.primary,
                    backgroundColor: Colors.white,
                    onRefresh: _loadDetail,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        _buildOverviewCard(),
                        const SizedBox(height: 12),
                        _buildDataCard(),
                        if (_showFailDetails) ...[
                          const SizedBox(height: 12),
                          _buildFailCard(),
                        ],
                      ],
                    ),
                  ),
      ),
    );
  }

  // -------------------- 概览：名称 / 结果 / 线路 --------------------

  Widget _buildOverviewCard() {
    final info = _statusInfo;
    final total = _totalFolder + _totalFile;
    // 与完成率同口径：成功 + 跳过
    final success = _successFolder + _successFile + _skipFile;
    final hasResult = total > 0;

    return TabCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 状态胶囊在上、名称在下：长名称可以独占整行换行
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.fromLTRB(7, 4, 10, 4),
              decoration: BoxDecoration(
                color: info.color.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(info.icon, size: 14, color: info.color),
                  const SizedBox(width: 4),
                  Text(info.label,
                      style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700, color: info.color)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _taskName,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 18, height: 1.35, fontWeight: FontWeight.w800, color: kTabInk),
          ),
          if (hasResult) ...[
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(_rateText, style: AppText.num(34, color: kTabInk, weight: FontWeight.w700, height: 1.05)),
                Text('%', style: AppText.num(16, color: kTabInk, weight: FontWeight.w700)),
                const SizedBox(width: 8),
                const Text('完成率', style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
                const Spacer(),
                Text('$success / $total 项',
                    style: AppText.num(14, color: AppColors.textSub, weight: FontWeight.w500)),
              ],
            ),
            const SizedBox(height: 10),
            TabProgressBar(
              value: _successRate / 100,
              height: 8,
              colors: _failNumber > 0 && _successRate < 100
                  ? const [Color(0xFFFFC15C), AppColors.warning]
                  : kTabBrandGradient,
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Divider(height: 1, color: AppColors.border),
          ),
          _buildRoute(),
        ],
      ),
    );
  }

  String get _rateText {
    final r = _successRate;
    return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(1);
  }

  /// 纵向线路：源在上、目标在下，中间一条连接线。
  /// 路径独占整行宽度，长路径自然换行，不再挤在左右两个窄栏里。
  Widget _buildRoute() {
    final multi = _sourceItems.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _routeNode(
          label: '来源',
          driveType: _sourceDriveType,
          driveName: _sourceDriveName,
          path: _sourcePath,
          extra: multi ? '等 ${_sourceItems.length} 项' : null,
        ),
        // 连接线（与图标底座中轴对齐）
        Padding(
          padding: const EdgeInsets.only(left: 19),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 2,
              height: 14,
              margin: const EdgeInsets.symmetric(vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        ),
        _routeNode(
          label: '目标',
          driveType: _destDriveType,
          driveName: _destDriveName,
          path: _destPath,
        ),
        if (multi) ...[
          const SizedBox(height: 12),
          _buildSourceList(),
        ],
      ],
    );
  }

  Widget _routeNode({
    required String label,
    required String driveType,
    required String driveName,
    required String path,
    String? extra,
  }) {
    final shown = path.isEmpty ? '/' : '/$path';
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onLongPress: () => _copy('$driveName$shown', '$label路径'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFF3F6FC),
              borderRadius: BorderRadius.circular(13),
            ),
            child: DriveIcon(driveType: driveType, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textWeak)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        driveName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w700, color: kTabInk),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text.rich(
                  TextSpan(
                    text: shown,
                    children: [
                      if (extra != null)
                        TextSpan(
                          text: '  $extra',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, color: AppColors.primary),
                        ),
                    ],
                  ),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, height: 1.45, color: AppColors.textSub),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 多个来源：可展开的完整清单
  Widget _buildSourceList() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _showAllSources = !_showAllSources),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.list_alt_rounded, size: 16, color: AppColors.textSub),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('全部来源（${_sourceItems.length} 项）',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSub)),
                  ),
                  AnimatedRotation(
                    turns: _showAllSources ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        size: 20, color: AppColors.textWeak),
                  ),
                ],
              ),
            ),
          ),
          if (_showAllSources)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _sourceItems.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 22,
                            child: Text('${i + 1}',
                                style: AppText.num(12, color: AppColors.textWeak)),
                          ),
                          Expanded(
                            child: Text(
                              '/${_sourceItems[i]['path'] ?? ''}',
                              style: const TextStyle(
                                  fontSize: 12, height: 1.4, color: AppColors.textSub),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // -------------------- 数据：数量 / 大小 / 时间 --------------------

  Widget _sectionTitle(String text) {
    return Text(text,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kTabInk));
  }

  Widget _buildDataCard() {
    return TabCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle('传输统计'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _statTile('文件', '$_successFile', '/ $_totalFile')),
              const SizedBox(width: 8),
              Expanded(child: _statTile('文件夹', '$_successFolder', '/ $_totalFolder')),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _statTile('跳过', '$_skipFile', '项')),
              const SizedBox(width: 8),
              Expanded(
                child: _statTile('失败', '$_failNumber', '项',
                    color: _failNumber > 0 ? AppColors.danger : null),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _kvRow(Icons.data_usage_rounded, '总大小', _totalSize),
          _kvRow(Icons.cloud_done_outlined, '已传输', _successSize),
          _kvRow(Icons.skip_next_outlined, '已跳过', _skipSize),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: AppColors.border),
          ),
          _kvRow(Icons.play_circle_outline_rounded, '开始时间', _startTime.isEmpty ? '-' : _startTime),
          _kvRow(Icons.flag_outlined, '结束时间', _endTime.isEmpty ? '-' : _endTime),
          _kvRow(Icons.timer_outlined, '传输用时', _time.isEmpty ? '-' : _time),
          if (_timezone.isNotEmpty) _kvRow(Icons.public_rounded, '时区', _timezone),
        ],
      ),
    );
  }

  /// 数量格：标签在上，「成功数 / 总数」在下
  Widget _statTile(String label, String value, String suffix, {Color? color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color == null ? AppColors.fill : color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textWeak)),
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.num(20, color: color ?? kTabInk, weight: FontWeight.w700)),
              ),
              const SizedBox(width: 4),
              Text(suffix, style: AppText.num(12, color: AppColors.textWeak, weight: FontWeight.w500)),
            ],
          ),
        ],
      ),
    );
  }

  /// 明细行：图标 + 标签（左） + 数值（右对齐）
  Widget _kvRow(IconData icon, String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: AppColors.textWeak),
          ),
          const SizedBox(width: 8),
          Text(k, style: const TextStyle(fontSize: 13, color: AppColors.textWeak)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(v,
                textAlign: TextAlign.right,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textSub)),
          ),
        ],
      ),
    );
  }

  // -------------------- 失败明细 --------------------

  Widget _buildFailCard() {
    return TabCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 整行可点：展开 / 收起
          InkWell(
            onTap: _showFailList
                ? () => setState(() => _showFailList = false)
                : _openFailList,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.dangerSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.error_outline_rounded,
                        size: 18, color: AppColors.danger),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle('失败明细'),
                        const SizedBox(height: 1),
                        Text('$_failNumber 项未能传输',
                            style: const TextStyle(fontSize: 12, color: AppColors.textWeak)),
                      ],
                    ),
                  ),
                  Text(_showFailList ? '收起' : '查看',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary)),
                  AnimatedRotation(
                    turns: _showFailList ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        size: 20, color: AppColors.primary),
                  ),
                ],
              ),
            ),
          ),
          if (_showFailList)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_failItems.isEmpty && _failLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                        ),
                      ),
                    ),
                  if (_failItems.isEmpty && !_failLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('暂无失败记录',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, color: AppColors.textWeak)),
                    ),
                  for (var i = 0; i < _failItems.length; i++) ...[
                    if (i > 0) const Divider(height: 1, color: AppColors.border),
                    _buildFailItem(_failItems[i]),
                  ],
                  if (_failHasMore) ...[
                    const SizedBox(height: 6),
                    PrimaryButton(
                      text: '加载更多（${_failItems.length} / $_failTotal）',
                      outlined: true,
                      height: 40,
                      loading: _failLoading,
                      onTap: () => _loadFailPage(_failPage + 1),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 单条失败：文件路径（完整换行，长按复制）+ 大小；下方为失败原因
  Widget _buildFailItem(Map<String, dynamic> it) {
    final isDir = it['dir'] == true;
    final path = it['itemRelative']?.toString() ?? '';
    final size = it['filesize']?.toString() ?? '-';
    return InkWell(
      onLongPress: () => _copy(path, '文件路径'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                isDir ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                size: 16,
                color: isDir ? AppColors.folder : AppColors.textWeak,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    path.isEmpty ? '未知文件' : path,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, height: 1.4, fontWeight: FontWeight.w500, color: kTabInk),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    it['errorCause']?.toString() ?? '',
                    style: const TextStyle(fontSize: 12, height: 1.4, color: AppColors.danger),
                  ),
                ],
              ),
            ),
            if (size != '-') ...[
              const SizedBox(width: 10),
              Text(size, style: AppText.num(12, color: AppColors.textWeak, weight: FontWeight.w500)),
            ],
          ],
        ),
      ),
    );
  }
}
