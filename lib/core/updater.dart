/// 版本更新器（2026-12 版本更新模块）
///
/// 职责：
///   - 冷启动静默检查（ShellPage 首帧后触发，游客也检查：接口匿名）
///   - 更新弹窗：forceFlag=1 强更（不可关闭），否则「稍后再说」（记住已忽略版本）
///   - Android：下载 OSS apk（进度弹窗 + MD5 校验）→ MethodChannel 唤起系统安装
///   - iOS：url_launcher 跳转 download_url（商店链接）
///
/// 日志格式（app_version.update_log，JSON 数组）：
///   [{"title":"1.2.3","date":"2026-12-15","items":["新增xx","优化xx"]}]
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/version_api.dart';
import '../theme.dart';
import 'http_client.dart';
import 'store.dart';

class AppUpdater {
  AppUpdater._();

  /// Android 安装桥（MainActivity.kt 中注册）
  static const MethodChannel _installChannel =
      MethodChannel('com.qianclouds.app/updater');

  static bool _checking = false;

  /// 当前 versionCode（pubspec build number）
  static Future<int> currentVersionCode() async {
    final info = await PackageInfo.fromPlatform();
    return int.tryParse(info.buildNumber) ?? 0;
  }

  /// 当前版本名（如 1.0.0）
  static Future<String> currentVersionName() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  // ===================== 更新日志解析（版本信息页共用） =====================

  /// 解析 update_log JSON：[{title, date, items:[...]}]，异常/为空返回 []
  static List<Map<String, dynamic>> parseUpdateLog(dynamic updateLog) {
    if (updateLog is! String || updateLog.isEmpty) return [];
    try {
      final decoded = jsonDecode(updateLog);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => (e['items'] as List?)?.isNotEmpty == true)
          .toList();
    } catch (_) {
      return [];
    }
  }

  // ===================== 检查入口 =====================

  /// 冷启动静默检查：有更新且（强更 或 未忽略过该版本）才弹窗
  static Future<void> checkOnStartup() async {
    if (_checking) return;
    _checking = true;
    try {
      final versions = await VersionApi.list();
      if (versions.isEmpty) return;
      final latest = versions.first;
      final latestCode = (latest['versionCode'] as num?)?.toInt() ?? 0;
      final localCode = await currentVersionCode();
      if (latestCode <= localCode) return;
      final force = (latest['forceFlag'] as num?)?.toInt() == 1;
      // 非强更 + 已忽略过该版本 → 不再骚扰（手动检查不受限）
      if (!force && Store.getIgnoredUpdateVersion() == latestCode) return;
      final ctx = ApiClient.navigatorKey.currentContext;
      if (ctx == null) return;
      await _showUpdateDialog(ctx, latest, startup: true);
    } catch (_) {
      // 静默失败：不打扰启动
    } finally {
      _checking = false;
    }
  }

  /// 手动检查（版本信息页「检查更新」按钮）：无更新 toast 提示，有更新弹窗
  /// 返回是否发现新版本（页面可据此刷新列表）
  static Future<bool> manualCheck(BuildContext context) async {
    final versions = await VersionApi.list(showLoading: true);
    if (versions.isEmpty) {
      Toast.show('已是最新版本');
      return false;
    }
    final latest = versions.first;
    final latestCode = (latest['versionCode'] as num?)?.toInt() ?? 0;
    final localCode = await currentVersionCode();
    if (latestCode <= localCode) {
      Toast.show('已是最新版本');
      return false;
    }
    await _showUpdateDialog(context, latest, startup: false);
    return true;
  }

  // ===================== 弹窗 =====================

  static Future<void> _showUpdateDialog(
      BuildContext context, Map<String, dynamic> latest,
      {required bool startup}) async {
    final localCode = await currentVersionCode();
    final latestCode = (latest['versionCode'] as num?)?.toInt() ?? 0;
    if (latestCode <= localCode) return;

    final force = (latest['forceFlag'] as num?)?.toInt() == 1;
    // 非强更 + 启动检查 + 用户已忽略过该版本 → 不再骚扰
    if (startup && !force && Store.getIgnoredUpdateVersion() == latestCode) {
      return;
    }

    final versionName = latest['versionName']?.toString() ?? latestCode.toString();
    final logs = parseUpdateLog(latest['updateLog']);

    if (!context.mounted) return;
    await showDialog(
      context: context,
      barrierDismissible: !force,
      builder: (dialogCtx) => PopScope(
        canPop: !force,
        child: AlertDialog(
          title: Text(force ? '重要更新' : '发现新版本'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('新版本 v$versionName',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              if (logs.isEmpty)
                const Text('优化体验，修复已知问题',
                    style: TextStyle(fontSize: 13, color: AppColors.textWeak)),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final log in logs) ...[
                        if (logs.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 4),
                            child: Text(
                              'v${log['title'] ?? ''} ${log['date'] ?? ''}',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                        for (final item in (log['items'] as List))
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 4),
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
                                          height: 1.4,
                                          color: AppColors.textSub)),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            if (!force)
              TextButton(
                onPressed: () {
                  // 记住忽略：下次冷启动不再弹（版本信息页手动检查不受限）
                  Store.setIgnoredUpdateVersion(latestCode);
                  Navigator.of(dialogCtx).pop();
                },
                child: const Text('稍后再说',
                    style: TextStyle(color: AppColors.textWeak)),
              ),
              FilledButton(
                onPressed: () => _handleUpdate(dialogCtx, latest),
                child: const Text('立即更新'),
              ),
          ],
        ),
      ),
    );
  }

  // ===================== 更新执行 =====================

  static Future<void> _handleUpdate(
      BuildContext dialogCtx, Map<String, dynamic> latest) async {
    final url = latest['downloadUrl']?.toString() ?? '';
    if (url.isEmpty) {
      Toast.show('下载地址无效');
      return;
    }

    if (Platform.isIOS) {
      // iOS：download_url 为商店链接，跳系统浏览器/商店
      final ok = await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
      if (!ok) Toast.show('打开更新链接失败');
      return;
    }

    // Android：关闭更新弹窗（强更弹窗关闭后由下载进度弹窗接管）→ 下载安装
    Navigator.of(dialogCtx).pop();
    await _downloadAndInstall(latest);
  }

  /// Android 下载 + MD5 校验 + 唤起安装
  static Future<void> _downloadAndInstall(Map<String, dynamic> latest) async {
    final url = latest['downloadUrl'].toString();
    final versionCode = (latest['versionCode'] as num?)?.toInt() ?? 0;
    final expectMd5 = latest['fileMd5']?.toString() ?? '';
    final fileSize = (latest['fileSize'] as num?)?.toInt() ?? 0;

    final ctx = ApiClient.navigatorKey.currentContext;
    if (ctx == null) return;

    final cancelToken = CancelToken();
    final progress = ValueNotifier<double>(0);
    final speed = ValueNotifier<String>('准备下载...');

    // 进度弹窗（可取消；取消后不再安装）
    // ignore: discarded_futures
    showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogCtx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('正在下载更新'),
          content: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (_, v, __) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                    value: v > 0 ? v : null,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3)),
                const SizedBox(height: 10),
                ValueListenableBuilder<String>(
                  valueListenable: speed,
                  builder: (_, s, __) => Text(
                    v > 0 ? '${(v * 100).toStringAsFixed(0)}%' : s,
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.textWeak),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelToken.cancel();
                Navigator.of(dialogCtx).pop();
              },
              child: const Text('取消',
                  style: TextStyle(color: AppColors.textWeak)),
            ),
          ],
        ),
      ),
    );

    try {
      final dir = await getTemporaryDirectory();
      final updateDir = Directory('${dir.path}/update');
      if (!updateDir.existsSync()) updateDir.createSync(recursive: true);
      final file = File('${updateDir.path}/qianclouds-$versionCode.apk');

      final sw = Stopwatch()..start();
      await Dio().download(
        url,
        file.path,
        cancelToken: cancelToken,
        onReceiveProgress: (count, total) {
          if (total > 0) {
            progress.value = count / total;
          } else if (fileSize > 0) {
            progress.value = (count / fileSize).clamp(0.0, 1.0);
          }
          // OSS 无 content-length 时用 fileSize 兜底展示
          if (sw.elapsedMilliseconds > 500) {
            final kb = count / 1024 / (sw.elapsedMilliseconds / 1000);
            speed.value = '${_fmtSpeed(kb)}';
            sw.reset();
          }
        },
      );

      // MD5 校验（表里配置了才校验）
      if (expectMd5.isNotEmpty) {
        final digest = md5.convert(await file.readAsBytes()).toString();
        if (digest.toLowerCase() != expectMd5.toLowerCase()) {
          file.delete().catchError((_) => true);
          Toast.show('安装包校验失败，请稍后重试');
          return;
        }
      }

      // 唤起系统安装（Android 8+ 首次需用户允许「安装未知应用」）
      await _installChannel
          .invokeMethod('installApk', {'path': file.path});
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        // 用户主动取消
      } else {
        Toast.show('下载失败，请检查网络后重试');
      }
    } finally {
      progress.dispose();
      speed.dispose();
    }
  }

  static String _fmtSpeed(double kbPerSecond) {
    if (kbPerSecond >= 1024) {
      return '${(kbPerSecond / 1024).toStringAsFixed(1)} MB/s';
    }
    return '${kbPerSecond.toStringAsFixed(0)} KB/s';
  }
}
