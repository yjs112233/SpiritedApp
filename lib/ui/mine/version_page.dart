/// 版本信息页（账户设置 → 版本信息，2026-12 版本更新模块）
///
/// 展示：当前版本卡（版本名/编号/平台）+ 检查更新按钮 + 历史版本日志列表
/// （app_version 表全量已发布版本，update_log JSON 数组逐条渲染）。
library;

import 'package:flutter/material.dart';

import '../../api/version_api.dart';
import '../../core/updater.dart';
import '../../theme.dart';

class VersionPage extends StatefulWidget {
  const VersionPage({super.key});

  @override
  State<VersionPage> createState() => _VersionPageState();
}

class _VersionPageState extends State<VersionPage> {
  String _versionName = '';
  int _versionCode = 0;
  List<Map<String, dynamic>> _versions = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final name = await AppUpdater.currentVersionName();
    final code = await AppUpdater.currentVersionCode();
    final versions = await VersionApi.list();
    if (!mounted) return;
    setState(() {
      _versionName = name;
      _versionCode = code;
      _versions = versions;
      _loading = false;
    });
  }

  Future<void> _checkUpdate() async {
    final found = await AppUpdater.manualCheck(context);
    // 弹窗关闭后重拉列表（可能刚发布了新行 / 用户已更新返回）
    if (found && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(title: const Text('版本信息')),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
            : RefreshIndicator(
                color: AppColors.primary,
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics()),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  children: [
                    _buildCurrentCard(),
                    const SizedBox(height: 16),
                    _buildCheckButton(),
                    const SizedBox(height: 24),
                    if (_versions.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
                        child: Text('历史版本',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textWeak)),
                      ),
                      for (final v in _versions)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _buildVersionCard(v),
                        ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  /// 当前版本卡
  Widget _buildCurrentCard() {
    final latestCode = (_versions.firstOrNull?['versionCode'] as num?)?.toInt() ?? 0;
    final hasUpdate = latestCode > _versionCode;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.system_update_alt_rounded,
                size: 26, color: AppColors.primary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('当前版本 v$_versionName',
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    if (hasUpdate) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text('有新版本',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text('版本编号 $_versionCode · ${VersionApi.platform}',
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textWeak)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCheckButton() {
    return SizedBox(
      height: 46,
      child: FilledButton(
        onPressed: _checkUpdate,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: const Text('检查更新', style: TextStyle(fontSize: 15)),
      ),
    );
  }

  /// 单个历史版本卡：版本号 + 日期 + 日志条目
  Widget _buildVersionCard(Map<String, dynamic> v) {
    final code = (v['versionCode'] as num?)?.toInt() ?? 0;
    final name = v['versionName']?.toString() ?? code.toString();
    final isCurrent = code == _versionCode;
    final logs = AppUpdater.parseUpdateLog(v['updateLog']);
    final ts = (v['createTimeTs'] as num?)?.toInt();

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('v$name',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              if (isCurrent) ...[
                const SizedBox(width: 8),
                const Text('当前版本',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary)),
              ],
              const Spacer(),
              if (ts != null)
                Text(_fmtDate(ts),
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textWeak)),
            ],
          ),
          const SizedBox(height: 8),
          if (logs.isEmpty)
            const Text('优化体验，修复已知问题',
                style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.textSub)),
          for (final log in logs)
            for (final item in (log['items'] as List))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('· ',
                        style: TextStyle(
                            fontSize: 13, color: AppColors.primary)),
                    Expanded(
                      child: Text(item.toString(),
                          style: const TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: AppColors.textSub)),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  static String _fmtDate(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }
}
