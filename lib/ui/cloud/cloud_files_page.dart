/// 云盘文件浏览（对应 MP pages/cloud/files/files）
///
/// 面包屑导航 + 缓存优先加载 + 新建文件夹 + 三点菜单
/// （文件夹：打开/传输到/重命名/删除；文件：传输到/重命名/删除）。
/// 文件下载预览：图片 App 内预览，其他格式提示走 Web 端（无系统打开插件）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/drive_api.dart';
import '../../core/http_client.dart';
import '../../core/track.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';

class CloudFilesPage extends StatefulWidget {
  const CloudFilesPage({super.key});

  @override
  State<CloudFilesPage> createState() => _CloudFilesPageState();
}

class _CloudFilesPageState extends State<CloudFilesPage> {
  dynamic _authId;
  String _driveName = '';
  String _driveType = '';
  String _folderId = 'myroot';
  List<Map<String, dynamic>> _routeList = [];
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _isEmpty = false;
  bool _loadFailed = false;

  /// 加载代次：进入子目录/切面包屑/刷新时自增，过期请求的结果直接丢弃
  int _loadGen = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_authId == null) {
      final args =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      _authId = args?['authId'];
      _driveName = args?['name']?.toString() ?? '';
      _driveType = args?['type']?.toString() ?? '';
      _routeList = [
        {'id': 'myroot', 'name': _driveName}
      ];
      // 可选：直接定位到指定文件夹（全云搜索结果「打开文件夹」）
      final folderId = args?['folderId']?.toString() ?? '';
      if (folderId.isNotEmpty && folderId != 'myroot') {
        _folderId = folderId;
        _routeList.add({'id': folderId, 'name': args?['folderName']?.toString() ?? ''});
      }
      _loadFiles();
    }
  }

  /// 加载当前目录。不弹全屏遮罩（慢网盘会长时间挡住返回），改用页内加载态；
  /// 返回是否加载成功。
  ///
  /// [keepList] 为 true（下拉刷新）时保留当前列表，不切骨架屏，失败也不清空。
  Future<bool> _loadFiles({bool forceRefresh = false, bool keepList = false}) async {
    final gen = ++_loadGen;
    final folderId = _folderId;
    if (!keepList) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      final result = forceRefresh
          ? await DriveApi.getDriveItemsRefresh(_authId, folderId, showLoading: false)
          : await DriveApi.getDriveItemsCached(_authId, folderId, showLoading: false);
      // 页面已退出，或用户已切到别的目录：丢弃这次结果
      if (!mounted || gen != _loadGen) return false;
      final data = result.data;
      final rawItems = (data is Map ? data['items'] : null) as List? ?? [];
      final items = <Map<String, dynamic>>[];
      for (final it in rawItems) {
        final item = it is Map ? Map<String, dynamic>.from(it) : <String, dynamic>{};
        final isDir = item['isDir'] == true;
        final name = item['name']?.toString() ?? '';
        item['_fileType'] = isDir ? 'folder' : Formatters.getFileType(name);
        final size = item['size'];
        item['_fileSize'] =
            size is num && size > 0 ? Formatters.formatFileSize(size, 1) : '';
        items.add(item);
      }
      setState(() {
        _items = items;
        _isEmpty = items.isEmpty;
        _loading = false;
        _loadFailed = false;
      });
      return true;
    } catch (_) {
      if (!mounted || gen != _loadGen) return false;
      if (!keepList) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
      return false;
    }
  }

  // ============ 导航 ============

  void _enterFolder(Map<String, dynamic> item) {
    // 去重：已在路径链中则不处理
    final id = item['id']?.toString() ?? '';
    if (_routeList.any((r) => r['id'].toString() == id)) return;
    Track.event('云管理-打开目录');
    setState(() {
      _folderId = item['id']?.toString() ?? 'myroot';
      _routeList.add({'id': item['id'], 'name': item['name']?.toString() ?? ''});
      _items = [];
    });
    _loadFiles();
  }

  void _openRoute(Map<String, dynamic> node) {
    final folderId = node['id'].toString();
    final idx = _routeList.indexWhere((r) => r['id'].toString() == folderId);
    if (idx == -1) return;
    setState(() {
      _folderId = folderId;
      _routeList = _routeList.sublist(0, idx + 1);
      _items = [];
    });
    _loadFiles();
  }

  Future<void> _refreshFiles() async {
    final ok = await _loadFiles(forceRefresh: true);
    if (ok) Toast.show('已刷新');
  }

  /// 左滑返回上一层；已在根目录则退出文件管理器回到云存储列表
  void _goBackUp() {
    if (_routeList.length > 1) {
      _openRoute(_routeList[_routeList.length - 2]);
    } else {
      Navigator.of(context).pop();
    }
  }

  // ============ 新建文件夹 ============

  Future<void> _toggleMkdir() async {
    final name = await showInputDialog(
      context,
      title: '新建文件夹',
      placeholder: '请输入文件夹名称',
      initialValue: '新建文件夹',
    );
    if (name == null) return;
    final n = name.trim();
    if (n.isEmpty) {
      Toast.show('请输入文件夹名称');
      return;
    }
    try {
      await DriveApi.mkdir(_authId, _folderId, n);
      Toast.show('创建成功');
      _loadFiles(forceRefresh: true);
    } catch (_) {
      Toast.show('创建失败');
    }
  }

  // ============ 三点菜单 ============

  Future<void> _onItemMenu(Map<String, dynamic> item) async {
    final isDir = item['isDir'] == true;
    final actions = isDir
        ? ['打开', '传输到', '详情', '重命名', '删除']
        : ['传输到', '详情', '重命名', '删除'];
    final idx = await showActionSheet(context, actions: actions);
    if (idx == null) return;
    final action = isDir
        ? ['open', 'transfer', 'detail', 'rename', 'delete'][idx]
        : ['transfer', 'detail', 'rename', 'delete'][idx];
    if (action == 'open') {
      _enterFolder(item);
    } else if (action == 'transfer') {
      _transferItem(item);
    } else if (action == 'detail') {
      _showItemDetail(item);
    } else if (action == 'rename') {
      _renameItemDialog(item);
    } else if (action == 'delete') {
      _deleteItemDialog(item);
    }
  }

  /// 详情弹层：名称过长被省略时在此查看全称；含全路径/类型/大小（文件）
  Future<void> _showItemDetail(Map<String, dynamic> item) async {
    final isDir = item['isDir'] == true;
    final name = item['name']?.toString() ?? '';
    // 全路径 = 面包屑各级（含云盘名）+ 条目本身
    final path =
        '${_routeList.map((r) => r['name']?.toString() ?? '').where((s) => s.isNotEmpty).join('/')}/$name';
    final size = item['size'];
    final sizeText = !isDir && size is num && size > 0
        ? Formatters.formatFileSize(size, 1)
        : null;
    if (!mounted) return;
    await showAppSheet(
      context,
      title: '详情',
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _detailRow('名称', name),
            _detailRow('类型', isDir ? '文件夹' : '文件'),
            if (sizeText != null) _detailRow('大小', sizeText),
            const SizedBox(height: 6),
            const Text('路径', style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: AppColors.pageBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      path,
                      style: const TextStyle(
                          fontSize: 12.5, height: 1.4, color: AppColors.ink),
                    ),
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: path));
                      Toast.show('已复制路径');
                    },
                    child: const Icon(Icons.copy_rounded, size: 15, color: AppColors.textWeak),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 44,
            child: Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textWeak)),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w500, color: AppColors.textMain),
            ),
          ),
        ],
      ),
    );
  }

  /// 传输到：携带源信息直达传输创建页（跳过选源直接选目标）
  void _transferItem(Map<String, dynamic> item) {
    if (_driveType == 'thunder') {
      Toast.show('迅雷云盘暂不支持作为传输源');
      return;
    }
    Navigator.pushNamed(context, '/transfer/create', arguments: {
      'preset': true,
      'driveId': _authId,
      'driveType': _driveType,
      'driveName': _driveName,
      'item': {
        'id': item['id'],
        'name': item['name'],
        'isDir': item['isDir'] == true,
        'size': item['size'] ?? 0,
      },
      'nodeList': _routeList.map((r) => Map<String, dynamic>.from(r)).toList(),
    });
  }

  Future<void> _renameItemDialog(Map<String, dynamic> item) async {
    final name = await showInputDialog(
      context,
      title: '重命名',
      placeholder: '请输入名称',
      initialValue: item['name']?.toString() ?? '',
    );
    if (name == null) return;
    final n = name.trim();
    if (n.isEmpty || n == item['name']) return;
    try {
      await DriveApi.rename(_authId, item['id'], n);
      Toast.show('已重命名');
      _loadFiles(forceRefresh: true);
    } catch (_) {}
  }

  Future<void> _deleteItemDialog(Map<String, dynamic> item) async {
    final ok = await showConfirm(
      context,
      title: '删除文件',
      content: '确定要删除「${item['name']}」到回收站吗？',
      confirmText: '删除',
      danger: true,
    );
    if (!ok || !mounted) return;
    // 二次确认防误触（与 MP 一致）
    final ok2 = await showConfirm(
      context,
      title: '再次确认',
      content: '删除后将移入网盘回收站，是否继续？',
      confirmText: '继续删除',
      danger: true,
    );
    if (!ok2) return;
    try {
      await DriveApi.delete(_authId, item['id']);
      Toast.show('已删除');
      _loadFiles(forceRefresh: true);
    } catch (_) {}
  }

  // ============ 视图 ============

  @override
  Widget build(BuildContext context) {
    // 拦截系统返回（返回键/边缘滑动均为「返回」，无「前进」手势）：
    // 子目录时返回=回上一层，根目录时才真正退出页面
    return PopScope(
      canPop: _routeList.length <= 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBackUp();
      },
      child: Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(
        title: Text(_driveName, style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.create_new_folder_outlined, size: 22),
            tooltip: '新建文件夹',
            onPressed: _toggleMkdir,
          ),
          IconButton(
            icon: const Icon(Icons.refresh, size: 22),
            tooltip: '刷新',
            onPressed: _refreshFiles,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildBreadcrumb(),
            Divider(height: 1, color: AppColors.border.withValues(alpha:0.6)),
            Expanded(
              child: _loading
                  ? const _FilesSkeleton()
                  : _loadFailed
                      ? EmptyView(
                          icon: Icons.cloud_off_rounded,
                          text: '加载失败',
                          desc: '网盘响应超时或网络异常',
                          actionText: '重试',
                          actionIcon: Icons.refresh_rounded,
                          onAction: _loadFiles,
                        )
                      : _isEmpty || _items.isEmpty
                          ? const EmptyView(text: '文件夹为空')
                      : RefreshIndicator(
                          color: AppColors.primary,
                          onRefresh: () => _loadFiles(forceRefresh: true, keepList: true),
                          child: ListView.separated(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                            itemCount: _items.length,
                            separatorBuilder: (_, __) =>
                                Divider(height: 1, color: AppColors.border.withValues(alpha:0.5)),
                            itemBuilder: (_, i) => _buildItemRow(_items[i]),
                          ),
                        ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  /// 面包屑（横向滚动）
  Widget _buildBreadcrumb() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SizedBox(
        height: 22,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount: _routeList.length,
          itemBuilder: (_, i) {
            final node = _routeList[i];
            final isLast = i == _routeList.length - 1;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: isLast ? null : () => _openRoute(node),
                  child: Text(
                    node['name']?.toString() ?? '',
                    style: TextStyle(
                      fontSize: 13,
                      color: isLast ? AppColors.textMain : AppColors.primary,
                      fontWeight: isLast ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
                if (!isLast)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.chevron_right, size: 14, color: AppColors.textWeak),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildItemRow(Map<String, dynamic> item) {
    final isDir = item['isDir'] == true;
    return Material(
      color: Colors.white,
      child: InkWell(
        // 点击文件不再触发下载/预览（下载请使用 Web 端），仅文件夹可点击进入
        onTap: isDir ? () => _enterFolder(item) : null,
        // 长按整行弹出操作菜单（与尾部三点入口一致），文件行无 onTap 也靠它触达菜单
        onLongPress: () => _onItemMenu(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              FileTypeBadge(type: item['_fileType']?.toString() ?? 'file'),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item['name']?.toString() ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, color: AppColors.textMain),
                    ),
                    if ((item['_fileSize'] ?? '').toString().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          item['_fileSize'].toString(),
                          style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
                        ),
                      ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: () => _onItemMenu(item),
                behavior: HitTestBehavior.opaque,
                // 加大热区（约 46×42），避免误触行本身进入下一层
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Icon(Icons.more_horiz, size: 18, color: AppColors.textWeak),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 文件列表骨架屏（行结构与真实文件行一致：图标块 + 两行文字）
class _FilesSkeleton extends StatelessWidget {
  const _FilesSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: 8,
        itemBuilder: (_, i) => Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              const SkeletonBox(width: 40, height: 40, radius: 12),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: i.isEven ? 170 : 120, height: 13),
                  const SizedBox(height: 7),
                  const SkeletonBox(width: 56, height: 10),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
