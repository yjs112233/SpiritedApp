/// 全云搜索（对应 Web components/search/SearchPage.vue）
///
/// 输入关键词 → 一次搜索全部已授权云盘 → 结果按云盘分组展示。
/// 不支持搜索 / 授权过期 / 搜索失败的云盘在分组头给出说明；
/// 点击结果弹出详情面板（大小 / 更新时间 / 全路径），文件夹可直接打开。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/drive_api.dart';
import '../../core/http_client.dart';
import '../../core/track.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';

class CloudSearchPage extends StatefulWidget {
  const CloudSearchPage({super.key});

  @override
  State<CloudSearchPage> createState() => _CloudSearchPageState();
}

class _CloudSearchPageState extends State<CloudSearchPage> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// 已发起搜索的关键词（空 = 尚未搜索，展示引导态）
  String _keyword = '';
  bool _loading = false;
  bool _failed = false;
  List<Map<String, dynamic>> _groups = [];

  /// 搜索代次：重新搜索/清空时自增，过期请求的结果直接丢弃
  int _searchGen = 0;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ============ 搜索 ============

  Future<void> _search() async {
    final keyword = _input.text.trim();
    if (keyword.isEmpty) {
      Toast.show('请输入关键词');
      return;
    }
    _focus.unfocus();
    Track.event('云搜索-执行');
    final gen = ++_searchGen;
    setState(() {
      _keyword = keyword;
      _loading = true;
      _failed = false;
    });
    try {
      final list = await DriveApi.searchAll(keyword);
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _groups = _buildGroups(list);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _groups = [];
        _loading = false;
        _failed = true;
      });
    }
  }

  /// 接口结果 → 分组；有命中的云盘排前面，其余（无结果/不可搜索）靠后
  List<Map<String, dynamic>> _buildGroups(List<dynamic> list) {
    final groups = <Map<String, dynamic>>[];
    for (final g in list) {
      if (g is! Map) continue;
      final driveType = g['driveType']?.toString() ?? '';
      final username = g['driveUsername']?.toString() ?? '';
      final items = <Map<String, dynamic>>[];
      for (final it in (g['items'] as List? ?? const [])) {
        if (it is! Map) continue;
        final item = Map<String, dynamic>.from(it);
        final isDir = item['isDir'] == true;
        item['_fileType'] =
            isDir ? 'folder' : Formatters.getFileType(item['name']?.toString() ?? '');
        final size = item['size'];
        item['_fileSize'] =
            !isDir && size is num && size > 0 ? Formatters.formatFileSize(size, 1) : '';
        items.add(item);
      }
      String? note;
      if (g['authInvalid'] == true) {
        note = '授权已过期，请更新授权';
      } else if (g['searchFail'] == true) {
        note = '搜索失败，请稍后重试';
      } else if (g['supportSearch'] != true) {
        note = '该云盘不支持搜索';
      }
      groups.add({
        'authId': g['authId'],
        'driveType': driveType,
        'name': username.isNotEmpty
            ? username
            : (driveTypeNames[driveType] ?? (driveType.isEmpty ? '未知云存储' : driveType)),
        'items': items,
        'note': note,
        'warn': g['authInvalid'] == true || g['searchFail'] == true,
      });
    }
    int rank(Map<String, dynamic> g) =>
        (g['items'] as List).isNotEmpty ? 0 : (g['note'] == null ? 1 : 2);
    // 稳定排序：同档保持接口返回顺序
    final indexed = groups.asMap().entries.toList()
      ..sort((a, b) {
        final r = rank(a.value).compareTo(rank(b.value));
        return r != 0 ? r : a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  void _clear() {
    _searchGen++;
    _input.clear();
    setState(() {
      _keyword = '';
      _groups = [];
      _loading = false;
      _failed = false;
    });
    _focus.requestFocus();
  }

  int get _hitCount =>
      _groups.fold(0, (sum, g) => sum + (g['items'] as List).length);

  // ============ 详情 ============

  void _openDetails(Map<String, dynamic> group, Map<String, dynamic> item) {
    _focus.unfocus();
    showAppSheet<void>(
      context,
      title: '文件详情',
      builder: (_) => _DetailsSheet(
        group: group,
        item: item,
        onOpenFolder: (folder) {
          Navigator.pop(context);
          _openFolder(group, folder);
        },
      ),
    );
  }

  void _openFolder(Map<String, dynamic> group, Map<String, dynamic> folder) {
    Navigator.pushNamed(context, '/cloud/files', arguments: {
      'authId': group['authId'],
      'name': group['name'],
      'type': group['driveType'],
      'folderId': folder['id'],
      'folderName': folder['name']?.toString() ?? '',
    });
  }

  // ============ 视图 ============

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSearchBar(),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: AppColors.ink),
          ),
          Expanded(
            child: SizedBox(
              height: 44,
              child: TextField(
                controller: _input,
                focusNode: _focus,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                onChanged: (_) => setState(() {}),
                inputFormatters: [LengthLimitingTextInputFormatter(50)],
                style: const TextStyle(fontSize: 15, color: AppColors.textMain),
                decoration: InputDecoration(
                  hintText: '输入关键词，搜索全部云盘',
                  fillColor: Colors.white,
                  contentPadding: EdgeInsets.zero,
                  prefixIcon:
                      const Icon(Icons.search_rounded, size: 20, color: AppColors.textWeak),
                  suffixIcon: _input.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          onPressed: _clear,
                          icon: const Icon(Icons.cancel_rounded,
                              size: 18, color: AppColors.textWeak),
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            onPressed: _loading ? null : _search,
            child: const Text('搜索', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text('正在搜索全部云盘，云盘较多时请稍候…', style: AppText.caption),
                ),
              ],
            ),
          ),
          const Expanded(child: SkeletonList()),
        ],
      );
    }
    if (_failed) {
      return EmptyView(
        icon: Icons.cloud_off_rounded,
        text: '搜索失败',
        desc: '网络异常或云盘响应超时，请稍后重试',
        actionText: '重试',
        actionIcon: Icons.refresh_rounded,
        onAction: _search,
      );
    }
    if (_keyword.isEmpty) {
      return const EmptyView(
        icon: Icons.travel_explore_rounded,
        text: '全云搜索',
        desc: '输入文件名关键词，一次搜索所有已绑定的云盘',
      );
    }
    if (_groups.isEmpty) {
      return const EmptyView(
        icon: Icons.search_off_rounded,
        text: '没有找到匹配项',
        desc: '尚未绑定云盘，或换个关键词试试',
      );
    }

    final hit = _hitCount;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text(
            hit > 0 ? '在 ${_groups.length} 个云盘中找到 $hit 项' : '没有找到与「$_keyword」匹配的文件',
            style: AppText.caption,
          ),
        ),
        for (final g in _groups) _buildGroup(g),
      ],
    );
  }

  Widget _buildGroup(Map<String, dynamic> group) {
    final items = (group['items'] as List).cast<Map<String, dynamic>>();
    final note = group['note'] as String?;
    final warn = group['warn'] == true;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.cardBg,
        borderRadius: BorderRadius.circular(AppDims.radiusCard),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              children: [
                DriveTile(driveType: group['driveType'] as String?, size: 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group['name']?.toString() ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMain,
                        ),
                      ),
                      if (note != null || items.isEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          note ?? '没有找到匹配项',
                          style: TextStyle(
                            fontSize: 12,
                            color: warn ? AppColors.warning : AppColors.textWeak,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (items.isNotEmpty)
                  Text('${items.length} 项', style: AppText.caption),
              ],
            ),
          ),
          for (final item in items) ...[
            const Divider(height: 1, thickness: 1, indent: 14, endIndent: 14, color: AppColors.border),
            _buildItem(group, item),
          ],
        ],
      ),
    );
  }

  Widget _buildItem(Map<String, dynamic> group, Map<String, dynamic> item) {
    final sub = [
      if ((item['_fileSize'] as String).isNotEmpty) item['_fileSize'] as String,
      if ((item['updateTime']?.toString() ?? '').isNotEmpty) item['updateTime'].toString(),
    ].join(' · ');
    return InkWell(
      onTap: () {
        Track.event('云搜索-查看结果', {'type': group['driveType']});
        _openDetails(group, item);
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            FileTypeBadge(type: item['_fileType'] as String, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _HighlightText(text: item['name']?.toString() ?? '', keyword: _keyword),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.textWeak),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textWeak),
          ],
        ),
      ),
    );
  }
}

/// 文件名：命中关键词的片段用主色高亮（不区分大小写）
class _HighlightText extends StatelessWidget {
  const _HighlightText({required this.text, required this.keyword});

  final String text;
  final String keyword;

  @override
  Widget build(BuildContext context) {
    const base = TextStyle(fontSize: 14, height: 1.35, color: AppColors.textMain);
    final lower = text.toLowerCase();
    final kw = keyword.toLowerCase();
    final spans = <TextSpan>[];
    // toLowerCase 改变长度的极少数字符下放弃高亮，避免下标错位
    if (kw.isNotEmpty && lower.length == text.length) {
      var start = 0;
      while (true) {
        final i = lower.indexOf(kw, start);
        if (i == -1) break;
        if (i > start) spans.add(TextSpan(text: text.substring(start, i)));
        spans.add(TextSpan(
          text: text.substring(i, i + kw.length),
          style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700),
        ));
        start = i + kw.length;
      }
      if (spans.isNotEmpty && start < text.length) {
        spans.add(TextSpan(text: text.substring(start)));
      }
    }
    return Text.rich(
      spans.isEmpty ? TextSpan(text: text) : TextSpan(children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: base,
    );
  }
}

/// 详情面板：先用搜索结果已有字段渲染，再异步补全大小/时间/全路径
class _DetailsSheet extends StatefulWidget {
  const _DetailsSheet({
    required this.group,
    required this.item,
    required this.onOpenFolder,
  });

  final Map<String, dynamic> group;
  final Map<String, dynamic> item;
  final void Function(Map<String, dynamic> folder) onOpenFolder;

  @override
  State<_DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<_DetailsSheet> {
  Map<String, dynamic>? _details;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await DriveApi.searchDetails(widget.group['authId'], widget.item['id']);
      if (!mounted) return;
      setState(() {
        _details = d;
        _loading = false;
      });
    } catch (_) {
      // 详情取不到时保留搜索结果里的已有信息
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final d = _details;
    final isDir = item['isDir'] == true;
    final name = (d?['name'] ?? item['name'])?.toString() ?? '';
    final size = d?['size'] ?? item['size'];
    final sizeText =
        !isDir && size is num && size > 0 ? Formatters.formatFileSize(size, 1) : '';
    final time = (d?['updateTime'] ?? item['updateTime'])?.toString() ?? '';
    final path = (d?['pathDisplay'] ?? item['pathDisplay'])?.toString() ?? '';
    // 详情仍在加载时，未知字段显示占位
    final pending = _loading ? '加载中…' : '--';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FileTypeBadge(type: item['_fileType'] as String, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                name,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMain,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.fill,
            borderRadius: BorderRadius.circular(AppDims.radiusTile),
          ),
          child: Column(
            children: [
              _row('所在云盘', widget.group['name']?.toString() ?? ''),
              _row('类型', isDir ? '文件夹' : '文件'),
              if (!isDir) _row('大小', sizeText.isNotEmpty ? sizeText : pending),
              _row('更新时间', time.isNotEmpty ? time : pending),
              _row('路径', path.isNotEmpty ? path : pending, copyable: path.isNotEmpty),
            ],
          ),
        ),
        if (isDir) ...[
          const SizedBox(height: 16),
          PrimaryButton(
            text: '打开文件夹',
            icon: Icons.folder_open_rounded,
            height: 48,
            onTap: () => widget.onOpenFolder(item),
          ),
        ],
      ],
    );
  }

  Widget _row(String label, String value, {bool copyable = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textWeak)),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.textMain),
            ),
          ),
          if (copyable)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Clipboard.setData(ClipboardData(text: value));
                Toast.show('路径已复制');
              },
              child: const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(Icons.copy_rounded, size: 16, color: AppColors.textWeak),
              ),
            ),
        ],
      ),
    );
  }
}
