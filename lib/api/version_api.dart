/// 版本更新 API（2026-12 版本更新模块）
///
/// 对应后端 spirited-user-center AppVersionController（网关白名单放行，匿名可查）。
/// 一个 list 接口同时服务：冷启动检查、手动检查、版本信息页历史日志；
/// hasUpdate / force 由 App 端比对本地 versionCode 计算。
library;

import 'dart:io';

import '../core/http_client.dart';
import '../utils/formatters.dart';

class VersionApi {
  VersionApi._();

  static final ApiClient _req = ApiClient.instance;

  /// 当前平台标识（与后端 app_version.platform 一致）
  static String get platform => Platform.isIOS ? 'ios' : 'android';

  /// 某平台全部已发布版本（versionCode 倒序，首位即最新）。
  /// POST + uuid 跳过网关幂等；静默失败返回空列表由调用方兜底。
  static Future<List<Map<String, dynamic>>> list(
      {bool silent = true, bool showLoading = false}) async {
    final result = await _req.postJson('/user/app/version/list', {
      'platform': platform,
      'uuid': Formatters.getUuid(),
    }, showLoading: showLoading, silent: silent, timeout: const Duration(seconds: 15));
    if (result.data is List) {
      return (result.data as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return [];
  }
}
