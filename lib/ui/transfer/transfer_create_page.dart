/// 创建传输任务（对应 MP pages/transfer/create/create）
///
/// Step1 选源（整盘单选 / 浏览多选）→ Step2 选目标（整盘 / 浏览选文件夹）
/// → Step3 命名+冲突策略提交。支持文件页「传输到」预设源直达 Step2。
library;

import 'package:flutter/material.dart';

import '../../api/drive_api.dart';
import '../../api/transfer_api.dart';
import '../../core/events.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../core/track.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';

class TransferCreatePage extends StatefulWidget {
  const TransferCreatePage({super.key});

  @override
  State<TransferCreatePage> createState() => _TransferCreatePageState();
}

class _TransferCreatePageState extends State<TransferCreatePage> {
  int _step = 1;
  List<Map<String, dynamic>> _drives = [];

  // ===== 源 =====
  String _sourceDriveId = '';
  String _sourceDriveName = '';
  String _sourceDriveDetails = '';
  bool _sourceSelected = false; // 是否进入浏览模式
  String _sourceRadioDriveId = ''; // 整盘单选
  String _folderId = 'myroot';
  List<Map<String, dynamic>> _routeList = [];
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _selectedItems = [];
  bool _loadingItems = false;
  bool _presetSource = false;

  // ===== 目标 =====
  String _destDriveId = '';
  String _destDriveName = '';
  String _destDriveDetails = '';
  String _destDriveType = '';
  bool _destSelected = false;
  String _destRadioDriveId = '';
  String _destFolderId = 'myroot';
  List<Map<String, dynamic>> _destRouteList = [];
  List<Map<String, dynamic>> _destItems = [];
  String _destSelectedFolderId = '';
  String _destSelectedFolderName = '';
  // 百度目标路径契约（对应 Web baiduPath/baiduOldPath）：只能选指定文件夹及子项
  String _destFolderPathDisplay = ''; // 当前所在目录全路径
  String _destSelectedFolderPath = ''; // 已选文件夹全路径

  // ===== 创建 =====
  String _taskName = '';
  String _conflict = 'skip';
  // 保留所选根目录：勾选=保留（默认），透传后端 removeRoot = !_keepRoot
  bool _keepRoot = true;
  bool _showSettings = false;
  bool _submitting = false;
  final _nameController = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_drives.isEmpty && !_drivesLoaded) {
      _drivesLoaded = true;
      _handlePreset();
      _loadDrives();
    }
  }

  bool _drivesLoaded = false;

  void _handlePreset() {
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    if (args == null || args['preset'] != true || args['driveId'] == null) return;
    final item = args['item'];
    final nodeList = args['nodeList'];
    if (item is Map && item['id'] != null) {
      final driveType = args['driveType']?.toString() ?? '';
      final typeName = driveTypeNames[driveType] ?? (driveType.isEmpty ? '云存储' : driveType);
      _presetSource = true;
      _sourceDriveId = args['driveId'].toString();
      _sourceDriveName = args['driveName']?.toString().isNotEmpty == true
          ? args['driveName'].toString()
          : typeName;
      _sourceDriveDetails = typeName;
      _routeList = nodeList is List && nodeList.isNotEmpty
          ? nodeList.map((r) => Map<String, dynamic>.from(r as Map)).toList()
          : [
              {'id': 'myroot', 'name': typeName}
            ];
      _selectedItems = [
        {
          'id': item['id'],
          'name': item['name'],
          'isDir': item['isDir'] == true,
          'size': item['size'] ?? 0,
        }
      ];
      _step = 2;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  // ==================== 云盘列表 ====================

  Future<void> _loadDrives() async {
    final cached = Store.getDrives();
    if (cached != null && cached.isNotEmpty) {
      _renderDrives(cached);
    }
    try {
      final drives = await DriveApi.getDriveList();
      if (drives.isNotEmpty) {
        Store.setDrives(drives);
        _renderDrives(drives);
      }
    } catch (_) {}
  }

  void _renderDrives(List<dynamic> drives) {
    final list = <Map<String, dynamic>>[];
    for (final d in drives) {
      final item = d is Map ? d : {};
      final driveType = item['driveType']?.toString() ?? '';
      final id = item['id'].toString();
      final typeName = driveTypeNames[driveType] ?? (driveType.isEmpty ? '云存储' : driveType);
      final username = item['driveUsername']?.toString() ?? '';
      list.add({
        'id': id,
        'driveType': driveType,
        'name': username.isNotEmpty ? username : typeName,
        'driveDetails': item['driveDetails']?.toString().isNotEmpty == true
            ? item['driveDetails'].toString()
            : typeName,
      });
    }
    setState(() {
      _drives = list;
      // 选源单选默认选中第一个云盘（仅未选择过时）
      if (_sourceRadioDriveId.isEmpty && list.isNotEmpty) {
        _sourceRadioDriveId = list.first['id'].toString();
      }
    });
  }

  // ==================== Step1: 源 ====================

  /// 按云盘 id 反查 driveType（埋点用）
  String _driveTypeOf(String id) {
    final hit = _drives.where((d) => d['id'].toString() == id).toList();
    return hit.isEmpty ? '' : hit[0]['driveType']?.toString() ?? '';
  }

  void _selectSourceEntireDrive(Map<String, dynamic> drive) {
    setState(() => _sourceRadioDriveId = drive['id'].toString());
  }

  void _confirmSourceEntireDrive() {
    final drive = _drives.where((d) => d['id'].toString() == _sourceRadioDriveId).toList();
    if (drive.isEmpty) return;
    setState(() {
      _sourceDriveId = drive[0]['id'].toString();
      _sourceDriveName = drive[0]['name'].toString();
      _sourceDriveDetails = drive[0]['driveDetails'].toString();
      _routeList = [
        {'id': 'myroot', 'name': drive[0]['name']}
      ];
      _selectedItems = [
        {'id': 'myroot', 'name': '整个云存储', 'isDir': true, 'size': 0}
      ];
      _step = 2;
    });
  }

  void _selectSourceDrive(Map<String, dynamic> drive) {
    setState(() {
      _sourceDriveId = drive['id'].toString();
      _sourceDriveName = drive['name'].toString();
      _sourceDriveDetails = drive['driveDetails'].toString();
      _sourceSelected = true;
      _folderId = 'myroot';
      _routeList = [
        {'id': 'myroot', 'name': drive['name']}
      ];
      _selectedItems = [];
      _items = [];
    });
    _loadSourceItems();
  }

  Future<void> _loadSourceItems() async {
    setState(() => _loadingItems = true);
    try {
      final result = await DriveApi.getDriveItemsCached(_sourceDriveId, _folderId);
      final data = result.data;
      final raw = (data is Map ? data['items'] : null) as List? ?? [];
      final items = <Map<String, dynamic>>[];
      for (final it in raw) {
        if (it is! Map) continue;
        final m = Map<String, dynamic>.from(it);
        final isDir = m['isDir'] == true;
        m['_fileType'] = isDir ? 'folder' : Formatters.getFileType(m['name']?.toString() ?? '');
        final size = m['size'];
        m['_fileSize'] = size != null && (size as num) > 0
            ? Formatters.formatFileSize(size, 1)
            : '';
        m['_selected'] = _selectedItems.any((s) => s['id'] == m['id']);
        items.add(m);
      }
      setState(() {
        _items = items;
        _loadingItems = false;
      });
    } catch (e) {
      setState(() => _loadingItems = false);
      Toast.show(e is ApiException ? e.message : '文件夹加载失败');
    }
  }

  void _openSourceFolder(Map<String, dynamic> item) {
    if (item['isDir'] != true) return;
    final id = item['id'].toString();
    if (_routeList.any((r) => r['id'].toString() == id)) return;
    setState(() {
      _folderId = id;
      _routeList.add({'id': item['id'], 'name': item['name']});
      _items = [];
      _selectedItems = [];
    });
    _loadSourceItems();
  }

  void _openSourceRoute(Map<String, dynamic> node) {
    final idx = _routeList.indexWhere((r) => r['id'].toString() == node['id'].toString());
    if (idx == -1) return;
    setState(() {
      _folderId = node['id'].toString();
      _routeList = _routeList.sublist(0, idx + 1);
      _items = [];
      _selectedItems = [];
    });
    _loadSourceItems();
  }

  void _toggleSelectItem(Map<String, dynamic> item) {
    setState(() {
      final idx = _selectedItems.indexWhere((s) => s['id'] == item['id']);
      if (idx > -1) {
        _selectedItems.removeAt(idx);
      } else {
        _selectedItems.add({
          'id': item['id'],
          'name': item['name'],
          'size': item['size'] ?? 0,
          'isDir': item['isDir'] == true,
        });
      }
      for (final it in _items) {
        it['_selected'] = _selectedItems.any((s) => s['id'] == it['id']);
      }
    });
  }

  void _goToStep2() {
    if (_selectedItems.isEmpty) {
      Toast.show('请至少选择一个文件或文件夹');
      return;
    }
    setState(() => _step = 2);
  }

  // ==================== Step2: 目标 ====================

  void _selectDestEntireDrive(Map<String, dynamic> drive) {
    setState(() => _destRadioDriveId = drive['id'].toString());
  }

  void _confirmDestEntireDrive() {
    final drive = _drives.where((d) => d['id'].toString() == _destRadioDriveId).toList();
    if (drive.isEmpty) return;
    setState(() {
      _destDriveId = drive[0]['id'].toString();
      _destDriveName = drive[0]['name'].toString();
      _destDriveDetails = drive[0]['driveDetails'].toString();
      _destDriveType = drive[0]['driveType']?.toString() ?? '';
      _destFolderId = 'myroot';
      _destFolderPathDisplay = '';
      _destRouteList = [
        {'id': 'myroot', 'name': drive[0]['name']}
      ];
      _destSelectedFolderId = '';
      _destSelectedFolderName = '';
      _destSelectedFolderPath = '';
    });
    _goToStep3();
  }

  void _selectDestDrive(Map<String, dynamic> drive) {
    setState(() {
      _destDriveId = drive['id'].toString();
      _destDriveName = drive['name'].toString();
      _destDriveDetails = drive['driveDetails'].toString();
      _destDriveType = drive['driveType']?.toString() ?? '';
      _destSelected = true;
      _destFolderId = 'myroot';
      _destFolderPathDisplay = '';
      _destRouteList = [
        {'id': 'myroot', 'name': drive['name']}
      ];
      _destSelectedFolderId = '';
      _destSelectedFolderName = '';
      _destSelectedFolderPath = '';
      _destItems = [];
    });
    _loadDestItems();
  }

  Future<void> _loadDestItems() async {
    setState(() => _loadingItems = true);
    try {
      final result = await DriveApi.getDriveItemsCached(_destDriveId, _destFolderId);
      final data = result.data;
      final raw = (data is Map ? data['items'] : null) as List? ?? [];
      // 目标只展示文件夹
      final items = <Map<String, dynamic>>[];
      for (final it in raw) {
        if (it is! Map || it['isDir'] != true) continue;
        final m = Map<String, dynamic>.from(it);
        m['_radioSelected'] = m['id'].toString() == _destSelectedFolderId;
        items.add(m);
      }
      setState(() {
        _destItems = items;
        _loadingItems = false;
      });
      // 百度作为目标：根目录自动跳进「我的应用数据」，/apps 层自动选中指定文件夹
      if (_destDriveType == 'baidu') {
        _baiduDestAutoNav(items);
      }
    } catch (e) {
      setState(() => _loadingItems = false);
      Toast.show(e is ApiException ? e.message : '文件夹加载失败');
    }
  }

  /// 百度目标允许的路径前缀（对应 Web baiduPath：仅 /apps/qc，旧目录由服务端 listFolder 自动改名收敛）
  bool _isBaiduDestPath(String path) => path.startsWith('/apps/qc');

  /// 百度作为目标的自动导航（参考 Web CloudLoader.selectCloud/pushCloudItem）：
  /// - 根目录列表 → 自动进入「我的应用数据」（根目录不可停留，含面包屑点回根目录的场景）
  /// - /apps 层列表 → 自动选中 pathDisplay == /apps/qc 的指定文件夹
  void _baiduDestAutoNav(List<Map<String, dynamic>> items) {
    if (items.isEmpty) return;
    if (_destFolderId == 'myroot') {
      final apps = items.where((it) => it['name'] == '我的应用数据').toList();
      if (apps.isNotEmpty) {
        _openDestFolder(apps[0]);
      }
      return;
    }
    final firstPath = items[0]['pathDisplay']?.toString() ?? '';
    if (firstPath.startsWith('/apps/')) {
      final target = items.where((it) => it['pathDisplay'] == '/apps/qc').toList();
      if (target.isNotEmpty) {
        _selectDestFolder(target[0]);
      }
    }
  }

  void _selectDestFolder(Map<String, dynamic> item) {
    final path = item['pathDisplay']?.toString() ?? '';
    if (_destDriveType == 'baidu' && !_isBaiduDestPath(path)) {
      Toast.show('只能选择" /我的应用数据/qc "文件夹及子项');
      return;
    }
    setState(() {
      _destSelectedFolderId = item['id'].toString();
      _destSelectedFolderName = item['name']?.toString() ?? '';
      _destSelectedFolderPath = path;
      for (final it in _destItems) {
        it['_radioSelected'] = it['id'].toString() == _destSelectedFolderId;
      }
    });
  }

  void _openDestFolder(Map<String, dynamic> item) {
    if (item['isDir'] != true) return;
    final id = item['id'].toString();
    if (_destRouteList.any((r) => r['id'].toString() == id)) return;
    setState(() {
      _destFolderId = id;
      _destFolderPathDisplay = item['pathDisplay']?.toString() ?? '';
      _destRouteList.add({
        'id': item['id'],
        'name': item['name'],
        'pathDisplay': item['pathDisplay'],
      });
      _destSelectedFolderId = '';
      _destSelectedFolderName = '';
      _destSelectedFolderPath = '';
      _destItems = [];
    });
    _loadDestItems();
  }

  void _openDestRoute(Map<String, dynamic> node) {
    final idx = _destRouteList.indexWhere((r) => r['id'].toString() == node['id'].toString());
    if (idx == -1) return;
    setState(() {
      _destFolderId = node['id'].toString();
      _destFolderPathDisplay = node['pathDisplay']?.toString() ?? '';
      _destRouteList = _destRouteList.sublist(0, idx + 1);
      _destSelectedFolderId = '';
      _destSelectedFolderName = '';
      _destSelectedFolderPath = '';
      _destItems = [];
    });
    _loadDestItems();
  }

  // ==================== Step3: 创建 ====================

  void _goToStep3() {
    // 百度作为目标：根目录/非指定文件夹不可作为目标（对应 Web BuildTransfer 提交校验）
    if (_destDriveType == 'baidu') {
      final path = _destSelectedFolderId.isNotEmpty
          ? _destSelectedFolderPath
          : _destFolderPathDisplay;
      if (!_isBaiduDestPath(path)) {
        Toast.show('只能选择" /我的应用数据/qc "文件夹及子项');
        return;
      }
    }
    // 目标文件夹：优先单选的，否则当前目录
    setState(() {
      _destFolderId = _destSelectedFolderId.isNotEmpty
          ? _destSelectedFolderId
          : _destFolderId;
      _step = 3;
    });
    TransferApi.createTransferName().then((name) {
      if (!mounted) return;
      final n = name?.toString();
      setState(() {
        _taskName = (n != null && n.isNotEmpty) ? n : '传输任务${DateTime.now().millisecondsSinceEpoch}';
        _nameController.text = _taskName;
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        _taskName = '传输任务${DateTime.now().millisecondsSinceEpoch}';
        _nameController.text = _taskName;
      });
    });
  }

  Future<void> _submitCreate() async {
    if (_taskName.trim().isEmpty) {
      Toast.show('请输入任务名称');
      return;
    }
    // 免费用户不支持文件夹作为源
    final mainGift = Store.getUserInfo()?['mainGift'];
    final isVip = mainGift is Map && mainGift['isVip'] == true;
    if (!isVip && _selectedItems.any((item) => item['isDir'] == true)) {
      Track.event('付费墙-文件夹限制', {'from': 'buildTransfer'});
      final upgrade = await showConfirm(
        context,
        title: '付费功能限制',
        content: '免费用户不支持文件夹作为源，请升级订阅。您可以仅选择文件作为源。',
        highlightKeys: '不支持文件夹,仅选择文件,升级订阅',
        confirmText: '升级订阅',
      );
      if (upgrade && mounted) {
        Navigator.pushNamed(context, '/gift/list');
      }
      return;
    }

    // 源盘 svip 限速确认（仅付费用户，对齐 Web BuildTransfer.vue）：
    // 名单=有官方会员体系且平台下载受其权益限速的盘型（与后端 setSvip 实现一致），
    // 未列入的盘型（webdav/ftp/海外盘等，svip 恒 false）不检查，防误伤。
    const svipCheckTypes = [
      'baidu', 'alicloud', 'quark', 'drive115', 'guangya', 'thunder', 'uc', 'drive123', 'drive189',
    ];
    // 弹窗「开通该云盘的{0}高速下载权益」的填充文案：各盘官方高速下载权益叫法
    const svipSlowDescs = {
      'baidu': 'SVIP',
      'alicloud': '三方VIP',
      'quark': 'SVIP',
      'drive115': 'VIP',
      'guangya': 'VIP',
      'thunder': 'SVIP',
      'uc': 'SVIP',
      'drive123': 'VIP',
      'drive189': 'VIP',
    };
    final sourceDriveType = _driveTypeOf(_sourceDriveId);
    if (isVip && svipCheckTypes.contains(sourceDriveType)) {
      // 账户信息优先读 Store 缓存（云存储列表加载时已逐盘预热，与 Web 同为零网络请求），
      // 未命中（如刚添加云盘未回列表页）才回源拉取
      Map<String, dynamic>? sourceAccount;
      try {
        sourceAccount =
            Store.getDriveAccount(_sourceDriveId) ?? await DriveApi.getDriveAccount(_sourceDriveId);
      } catch (_) {
        return; // 账户信息拉取失败：与 Web 一致，本次创建中止（错误已由 http_client 统一 toast）
      }
      if (!mounted) return;
      if (sourceAccount != null && sourceAccount['svip'] != true) {
        Track.event('传输-源盘限速提示');
        // {0}=官方权益叫法 / {1}=云盘中文名（对齐 Web svipSlowContent 的双占位符填充）
        final desc = svipSlowDescs[sourceDriveType] ?? '';
        final name = driveTypeNames[sourceDriveType] ?? '';
        final goOn = await showConfirm(
          context,
          title: '提示',
          content:
              '检测到源端'
              '$name'
              '为官方普通账号，官方对普通账号的下载速度有限制,无法畅享本平台提供的高速带宽通道，下载速度可能较慢。如需全速下载，请先在官方开通'
              '$name'
              '的'
              '$desc'
              '高速下载权益。现在是否继续？',
          confirmText: '继续',
          highlightKeys: '$name'
              '为官方普通账号,下载速度可能较慢,开通'
              '$name'
              '的'
              '$desc',
        );
        if (!goOn) return;
        Track.event('传输-源盘限速确认继续');
      }
    }
    if (_submitting) return;
    setState(() => _submitting = true);
    LoadingManager.show('创建中...');
    try {
      final sourceItems = _selectedItems.map((item) => {
            'id': item['id'],
            'name': item['name'],
            'isDir': item['isDir'] == true,
            'size': item['size'] ?? 0,
            'driveId': _sourceDriveId,
            'nodeList': _routeList,
          }).toList();

      // nodeList 仅上送 id/name（面包屑节点内部的 pathDisplay 仅为百度目标校验所用，不下发）
      final destNodeList = _destRouteList
          .map((r) => {'id': r['id'], 'name': r['name']})
          .toList();
      Map<String, dynamic> destinationItem;
      if (_destSelectedFolderId.isNotEmpty) {
        destinationItem = {
          'id': _destSelectedFolderId,
          'name': _destSelectedFolderName,
          'driveId': _destDriveId,
          'nodeList': destNodeList,
        };
      } else {
        final lastRoute = _destRouteList.isNotEmpty
            ? _destRouteList[_destRouteList.length - 1]
            : null;
        destinationItem = {
          'id': _destFolderId,
          'name': lastRoute != null ? lastRoute['name'] : '根目录',
          'driveId': _destDriveId,
          'nodeList': destNodeList,
        };
      }

      final actionModel = {
        'confict': _conflict,
        'notificationEmail': '',
        'removeRoot': !_keepRoot, // 保留根目录 → removeRoot=false（语义与原参数一致）
        'filter': {'action': 'exclude', 'list': []},
      };

      // 任务名追加(源云盘-目标云盘)
      final taskDetailsName =
          '$_taskName($_sourceDriveDetails-$_destDriveDetails)';

      await TransferApi.createTransfer(
        taskDetailsName,
        _sourceDriveId,
        sourceItems,
        _destDriveId,
        destinationItem,
        actionModel,
        null,
      );

      LoadingManager.hide();
      Track.event('创建传输成功', {
        'source': _driveTypeOf(_sourceDriveId),
        'dest': _destDriveType,
        'files': _selectedItems.length,
      });
      Toast.show('创建成功');
      Store.clearTransferList();
      UiEvents.bumpTasks();
      await Future.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;
      if (_presetSource) {
        // 「传输到」进入：回到根并切到传输 Tab
        Navigator.popUntil(context, (r) => r.isFirst);
        UiEvents.switchTab(1);
      } else {
        Navigator.pop(context);
      }
    } catch (e) {
      LoadingManager.hide();
      Track.event('创建传输失败', {
        'msg': e is ApiException ? e.message : '创建失败',
      });
      Toast.show(e is ApiException ? e.message : '创建失败');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _goBack() {
    // 顶部返回=退回上一步（第 1 步再返回即退出创建页）。目录层级回退交给顶部面包屑，
    // 避免在多级目录（尤其百度目标自动导航反复拉回）下返回键被拦截、无法退出。
    // 预设源（文件页「传输到」直达 Step2）没有 Step1 可选，Step2 返回直接退出。
    if (_presetSource && _step == 2) {
      Navigator.pop(context);
      return;
    }
    if (_step > 1) {
      setState(() => _step -= 1);
      return;
    }
    Navigator.pop(context);
  }

  // ==================== 视图 ====================

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
        backgroundColor: AppColors.pageBg,
        appBar: AppBar(
          title: Text('创建传输任务 $_step/3', style: const TextStyle(fontSize: 16)),
          leading: BackButton(onPressed: _goBack),
        ),
        body: SafeArea(
          child: Column(
            children: [
              _buildStepIndicator(),
              Expanded(
                child: switch (_step) {
                  1 => _sourceSelected ? _buildSourceBrowser() : _buildDrivePickList(isDest: false),
                  2 => _destSelected ? _buildDestBrowser() : _buildDrivePickList(isDest: true),
                  _ => _buildStep3Form(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 点击步骤指示器「选择源/选择目标」回退到对应云盘列表（重选整盘或换盘浏览）
  void _backToDriveList(int step) {
    if (step == 1) {
      // 已在源云盘列表则无需回退
      if (_step == 1 && !_sourceSelected) return;
      setState(() {
        _step = 1;
        _sourceSelected = false;
        _sourceRadioDriveId = '';
        _selectedItems = [];
        _items = [];
      });
    } else if (step == 2) {
      if (_step < 2) return;
      // 已在目标云盘列表则无需回退
      if (_step == 2 && !_destSelected) return;
      setState(() {
        _step = 2;
        _destSelected = false;
        _destRadioDriveId = '';
        _destSelectedFolderId = '';
        _destSelectedFolderName = '';
        _destSelectedFolderPath = '';
        _destItems = [];
      });
    }
  }

  Widget _buildStepIndicator() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
      child: Row(
        children: [
          _stepDot(1, '选择源', onTap: () => _backToDriveList(1)),
          _stepLine(1),
          _stepDot(2, '选择目标', onTap: () => _backToDriveList(2)),
          _stepLine(2),
          _stepDot(3, '创建'),
        ],
      ),
    );
  }

  Widget _stepDot(int n, String label, {VoidCallback? onTap}) {
    final active = _step >= n;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active ? AppColors.primary : AppColors.border,
              ),
              alignment: Alignment.center,
              child: Text('$n',
                  style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 11, color: active ? AppColors.textMain : AppColors.textWeak)),
          ],
        ),
      ),
    );
  }

  Widget _stepLine(int before) {
    return Expanded(
      child: Container(
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        color: _step > before ? AppColors.primary : AppColors.border,
      ),
    );
  }

  /// 云盘选择列表（Step1/Step2 共用）：行点击=整盘选中（radio），
  /// 云盘图标/名称/右侧打开 icon 才进入浏览
  Widget _buildDrivePickList({required bool isDest}) {
    final radioId = isDest ? _destRadioDriveId : _sourceRadioDriveId;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
          child: Text(
            isDest ? '选择目标云存储（整个云存储或浏览选择文件夹）' : '选择源云存储（整个云存储或浏览选择文件）',
            style: const TextStyle(fontSize: 12, color: AppColors.textWeak),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
            itemCount: _drives.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
              final drive = _drives[i];
              final checked = drive['id'].toString() == radioId;
              // 百度作为目标：整盘不可选（根目录受限），行点击不进入浏览，仅提示可选范围
              final baiduDest = isDest && drive['driveType'] == 'baidu';
              // 进入浏览（打开目录）：仅右侧打开 icon 一处可点
              void openBrowse() =>
                  isDest ? _selectDestDrive(drive) : _selectSourceDrive(drive);
              return AppCard(
                // 行点击默认触发选中（radio）；百度目标整盘不可选，点击行给提示
                onTap: () => baiduDest
                    ? Toast.show('百度云盘只能选择" /我的应用数据/qc "文件夹及子项')
                    : (isDest ? _selectDestEntireDrive(drive) : _selectSourceEntireDrive(drive)),
                child: Row(
                  children: [
                    Icon(
                      baiduDest
                          ? Icons.folder_open
                          : (checked ? Icons.check_circle : Icons.radio_button_unchecked),
                      size: 20,
                      color: baiduDest
                          ? AppColors.textWeak
                          : (checked ? AppColors.primary : AppColors.border),
                    ),
                    const SizedBox(width: 10),
                    // 云盘图标 + 名称：随行选中，不进入浏览
                    Expanded(
                      child: Row(
                        children: [
                          DriveIcon(driveType: drive['driveType']?.toString(), size: 36),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              drive['name']?.toString() ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textMain),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 打开 icon（原「浏览」胶囊）
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: openBrowse,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        child: Icon(Icons.folder_open, size: 20, color: AppColors.primary),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        _buildBottomBar(
          text: isDest ? '选择该云存储' : '确认选择整盘',
          enabled: radioId.isNotEmpty,
          onTap: isDest ? _confirmDestEntireDrive : _confirmSourceEntireDrive,
        ),
      ],
    );
  }

  Widget _buildBottomBar({required String text, required bool enabled, required VoidCallback onTap}) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: SizedBox(
        width: double.infinity,
        child: PrimaryButton(
          text: text,
          onTap: enabled ? onTap : null,
        ),
      ),
    );
  }

  /// 源文件浏览（多选）
  Widget _buildSourceBrowser() {
    return Column(
      children: [
        _buildBreadcrumb(
          _routeList,
          onNode: _openSourceRoute,
          trailing: '已选 ${_selectedItems.length} 项',
        ),
        Expanded(
          child: _loadingItems
              ? const SizedBox.shrink()
              : _items.isEmpty
                  ? const EmptyView(text: '文件夹为空')
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) =>
                          Divider(height: 1, color: AppColors.border.withValues(alpha:0.5)),
                      itemBuilder: (_, i) => _buildSourceItemRow(_items[i]),
                    ),
        ),
        _buildBottomBar(
          text: '下一步（已选 ${_selectedItems.length} 项）',
          enabled: _selectedItems.isNotEmpty,
          onTap: _goToStep2,
        ),
      ],
    );
  }

  Widget _buildSourceItemRow(Map<String, dynamic> item) {
    final selected = item['_selected'] == true;
    final isDir = item['isDir'] == true;
    return Material(
      color: Colors.white,
      child: InkWell(
        // 点击行=选中（与云盘层语义一致）；进入目录只走右侧打开 icon
        onTap: () => _toggleSelectItem(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => _toggleSelectItem(item),
                child: Icon(
                  selected ? Icons.check_box : Icons.check_box_outline_blank,
                  size: 20,
                  color: selected ? AppColors.primary : AppColors.border,
                ),
              ),
              const SizedBox(width: 10),
              FileTypeBadge(type: item['_fileType']?.toString() ?? 'file'),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item['name']?.toString() ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: AppColors.textMain),
                ),
              ),
              if ((item['_fileSize'] ?? '').toString().isNotEmpty)
                Text(item['_fileSize'].toString(),
                    style: const TextStyle(fontSize: 11, color: AppColors.textWeak)),
              if (isDir)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _openSourceFolder(item),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    child: Icon(Icons.folder_open, size: 20, color: AppColors.primary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 目标文件夹浏览（仅文件夹，单选）
  Widget _buildDestBrowser() {
    final selectedName = _destSelectedFolderId.isNotEmpty
        ? _destSelectedFolderName
        : (_destRouteList.isNotEmpty ? _destRouteList.last['name']?.toString() : '');
    return Column(
      children: [
        _buildBreadcrumb(
          _destRouteList,
          onNode: _openDestRoute,
          trailing: '当前：${selectedName ?? ''}',
        ),
        Expanded(
          child: _loadingItems
              ? const SizedBox.shrink()
              : _destItems.isEmpty
                  ? const EmptyView(text: '没有子文件夹')
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 80),
                      itemCount: _destItems.length,
                      separatorBuilder: (_, __) =>
                          Divider(height: 1, color: AppColors.border.withValues(alpha:0.5)),
                      itemBuilder: (_, i) => _buildDestItemRow(_destItems[i]),
                    ),
        ),
        _buildBottomBar(
          text: _destSelectedFolderId.isNotEmpty ? '选择该文件夹' : '选择当前目录',
          enabled: true,
          onTap: _goToStep3,
        ),
      ],
    );
  }

  Widget _buildDestItemRow(Map<String, dynamic> item) {
    final selected = item['_radioSelected'] == true;
    return Material(
      color: Colors.white,
      child: InkWell(
        // 点击行=选中该文件夹（与源/云盘层语义一致）；进入目录只走右侧打开 icon
        onTap: () => _selectDestFolder(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => _selectDestFolder(item),
                child: Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 20,
                  color: selected ? AppColors.primary : AppColors.border,
                ),
              ),
              const SizedBox(width: 10),
              const FileTypeBadge(type: 'folder'),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item['name']?.toString() ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: AppColors.textMain),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _openDestFolder(item),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: Icon(Icons.folder_open, size: 20, color: AppColors.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 面包屑（横向滚动 + 右侧附加信息）
  Widget _buildBreadcrumb(List<Map<String, dynamic>> routeList,
      {required void Function(Map<String, dynamic>) onNode, String? trailing}) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 22,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: routeList.length,
                itemBuilder: (_, i) {
                  final node = routeList[i];
                  final isLast = i == routeList.length - 1;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GestureDetector(
                        onTap: isLast ? null : () => onNode(node),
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
          ),
          if (trailing != null && trailing.isNotEmpty)
            Text(trailing, style: const TextStyle(fontSize: 11, color: AppColors.primary)),
        ],
      ),
    );
  }

  /// Step3 表单
  Widget _buildStep3Form() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
      children: [
        // 源/目标概览
        AppCard(
          child: Row(
            children: [
              Expanded(
                child: _buildPathColumn(_sourceDriveName, _summarizeItems(_selectedItems)),
              ),
              const Icon(Icons.arrow_forward, size: 18, color: AppColors.primary),
              Expanded(
                child: _buildPathColumn(
                  _destDriveName,
                  _destSelectedFolderId.isNotEmpty
                      ? _destSelectedFolderName
                      : (_destRouteList.isNotEmpty ? _destRouteList.last['name']?.toString() ?? '' : ''),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 任务名
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('任务名称', style: TextStyle(fontSize: 13, color: AppColors.textSub)),
              const SizedBox(height: 8),
              TextField(
                controller: _nameController,
                onChanged: (v) => _taskName = v,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: AppColors.pageBg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 文件策略（冲突处理）
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () => setState(() => _showSettings = !_showSettings),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('文件策略', style: TextStyle(fontSize: 13, color: AppColors.textSub)),
                    ),
                    Icon(
                      _showSettings ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                      size: 18,
                      color: AppColors.textWeak,
                    ),
                  ],
                ),
              ),
              if (_showSettings) ...[
                const SizedBox(height: 4),
                _buildConflictOption('skip', '跳过', '同名文件跳过，速度更快'),
                _buildConflictOption('rename', '重命名', '同名文件保留两份'),
                const SizedBox(height: 6),
                const Divider(height: 1, thickness: 0.6, color: AppColors.border),
                const SizedBox(height: 6),
                _buildKeepRootOption(),
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),
        PrimaryButton(
          text: _submitting ? '创建中...' : '开始传输',
          onTap: _submitting ? null : _submitCreate,
        ),
      ],
    );
  }

  String _summarizeItems(List<Map<String, dynamic>> items) {
    if (items.isEmpty) return '';
    if (items.length == 1) return items[0]['name']?.toString() ?? '';
    return '${items[0]['name']} 等${items.length}项';
  }

  Widget _buildPathColumn(String title, String sub) {
    return Column(
      children: [
        Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textMain)),
        const SizedBox(height: 4),
        Text(
          sub.isEmpty ? '/' : sub,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
        ),
      ],
    );
  }

  /// 保留所选根目录：勾选（默认）时保留所选根文件夹本身；取消勾选则后端
  /// （TransferIterator.removeRoot=true）跳过根文件夹、子项直接平铺到目标目录。
  /// 提交参数仍为 removeRoot，与原语义一致。
  Widget _buildKeepRootOption() {
    return GestureDetector(
      onTap: () => setState(() => _keepRoot = !_keepRoot),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _keepRoot ? Icons.check_box : Icons.check_box_outline_blank,
                  size: 20,
                  color: _keepRoot ? AppColors.primary : AppColors.border,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('保留所选根目录',
                      style: TextStyle(fontSize: 14, color: AppColors.textMain)),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(left: 30, top: 6),
              child: Text(
                '勾选后，传输到目标目录的结构将保留所选根文件夹本身；取消勾选则不包含根文件夹，其下子项直接平铺在目标中。',
                style: TextStyle(fontSize: 11, color: AppColors.textWeak, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConflictOption(String value, String title, String desc) {
    final checked = _conflict == value;
    return GestureDetector(
      onTap: () => setState(() => _conflict = value),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(
              checked ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 20,
              color: checked ? AppColors.primary : AppColors.border,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14, color: AppColors.textMain)),
                  Text(desc, style: const TextStyle(fontSize: 11, color: AppColors.textWeak)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
