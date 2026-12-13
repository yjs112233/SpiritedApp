/// 云盘相关 API（对应 MP api/drive.js）
library;

import 'dart:typed_data';

import '../config.dart';
import '../core/crypto_util.dart';
import '../core/http_client.dart';
import '../core/store.dart';

class DriveApi {
  DriveApi._();
  static final ApiClient _req = ApiClient.instance;

  /// 海外盘类型（对齐 Web HttpRequest.js outType，取自后端 CloudEnum，
  /// 注意不是图标文件名 google_drive）：命中则文件接口改走海外网关。
  static const List<String> _outType = ['google'];

  /// 按授权 id 选请求地址（对齐 Web addressOf）：从网盘列表缓存反查
  /// driveType，命中海外盘返回 [AppConfig.outBaseUrl]，缓存未命中回落默认。
  /// 仅用于「按 authId 的文件操作」；授权/管理/任务/搜索等仍走默认地址。
  static String _addrOf(dynamic authId) {
    final drives = Store.getDrives();
    if (drives != null && authId != null) {
      for (final d in drives) {
        if (d is Map && d['id'].toString() == authId.toString()) {
          final type = d['driveType']?.toString() ?? '';
          return _outType.contains(type)
              ? AppConfig.outBaseUrl
              : AppConfig.baseUrl;
        }
      }
    }
    return AppConfig.baseUrl;
  }

  // ==================== 云盘授权 ====================

  /// OAuth 跳转授权（百度/阿里/迅雷/OneDrive 等）
  /// 返回整包 result：229（达到添加上限）等业务拒绝码的提示语在 data，
  /// 由页面判断 code 后再决定是否进入授权流程
  static Future<ApiResult> authNewDrive(String type) {
    final id = CryptoUtil.generateUuid();
    // channel=mp：随 state 加密进授权链接，授权回调后落静态结果页提示回到应用
    return _req.postForm('/drives/auth/new', {'type': type, 'id': id, 'channel': 'mp'});
  }

  /// AppKey/AppSecret 授权（123云盘/360 等）
  static Future<ApiResult> authSecretDrive(String type, String appKey, String appSecret) {
    final id = CryptoUtil.generateUuid();
    return _req.postForm('/drives/auth/new_secret', {
      'type': type,
      'id': id,
      'appKey': appKey,
      'appSecret': appSecret,
    });
  }

  /// WebDAV 授权
  static Future<ApiResult> authWebdav(String type, String username, String password, String weburl) {
    return _req.postForm('/drives/auth/new_webdav', {
      'type': type,
      'username': username,
      'password': password,
      'weburl': weburl,
    });
  }

  /// Cookie 授权（夸克 等）
  static Future<ApiResult> authCookieDrive(String type, String cookie) {
    final id = CryptoUtil.generateUuid();
    return _req.postForm('/drives/auth/new_cookie', {'type': type, 'id': id, 'cookie': cookie});
  }

  /// PKCE 扫码授权（115/夸克/光鸭 等）
  /// code_verifier 由后端生成并封入加密 state，前端无需传递
  static Future<ApiResult> getPkceQrcode(String type) {
    return _req.postForm('/drives/auth/new_pkce', {'type': type});
  }

  /// 轮询 PKCE 扫码状态
  static Future<ApiResult> getPkceQrcodeStatus(String type, String state) {
    return _req.postForm('/drives/auth/get_qrcode_status', {
      'type': type,
      'state': state,
    }, showLoading: false, silent: true);
  }

  /// PKCE 回调（code_verifier 后端自持，仅回传 state）
  static Future<ApiResult> pkceCallback(String type, String state) {
    return _req.postForm('/drives/auth/pkce_callback', {'type': type, 'state': state});
  }

  /// FTP/SFTP 授权
  static Future<ApiResult> authFtpDrive(Map<String, dynamic> data) {
    return _req.postForm('/drives/auth/new_ftp', data);
  }

  // ==================== 云盘管理 ====================

  /// 获取云盘列表
  /// timeout 15s：首屏请求弱网下等待太久，比全局 30s 更早失败反馈
  static Future<List<dynamic>> getDriveList() async {
    final result = await _req.get('/drives/manager/clouds',
        timeout: const Duration(seconds: 15));
    return (result.data as List?)?.toList() ?? [];
  }

  /// 删除云盘
  static Future<ApiResult> deleteDrive(dynamic cloudId) {
    return _req.postForm('/drives/manager/del/$cloudId', {});
  }

  /// 重命名云盘
  static Future<ApiResult> renameDrive(dynamic cloudId, String newName) {
    return _req.postForm('/drives/manager/update/name', {
      'authId': cloudId,
      'newName': newName,
    });
  }

  /// 获取云盘账户信息（容量/会员）
  static Future<Map<String, dynamic>?> getDriveAccount(dynamic authId) async {
    final result =
        await _req.get('/drives/$authId/account', baseUrl: _addrOf(authId));
    return result.data is Map<String, dynamic> ? result.data : null;
  }

  // ==================== 文件操作 ====================

  /// 获取文件列表（isFirst 首次加载分页）
  static Future<ApiResult> getDriveItems(dynamic authId, String folderId,
      {bool isFirst = true,
      int num = 1,
      String folderPath = '',
      bool showLoading = true}) {
    if (isFirst) {
      return _req.postForm('/drives/$authId/items', {
        'isFirst': true,
        'num': num,
        'folderId': folderId,
        'uuid': CryptoUtil.generateUuid(),
      }, showLoading: showLoading, baseUrl: _addrOf(authId));
    }
    return _req.postForm('/drives/$authId/items/$folderId', {
      'isFirst': false,
      'num': num,
      'folderPath': folderPath,
    }, showLoading: showLoading, baseUrl: _addrOf(authId));
  }

  /// 获取文件夹列表（仅文件夹，创建任务时目录选择用）
  static Future<ApiResult> getDriveFolders(dynamic authId, String folderId) {
    return _req.postForm('/drives/items/folders', {
      'authId': authId,
      'folderId': folderId,
    }, baseUrl: _addrOf(authId));
  }

  // ==================== 全云搜索 ====================

  /// 全云搜索：对已授权的所有云盘按关键词搜索，返回按云盘分组的结果
  /// （对应 Web HttpRequest.cloudSearch）。
  /// 带 uuid 跳过网关幂等（同关键词 1 秒内重复搜索会被拒 code 100）；
  /// 加载态与失败提示由搜索页自行展示。
  static Future<List<dynamic>> searchAll(String keyword) async {
    final result = await _req.postForm('/drives/search', {
      'keyword': keyword,
      'uuid': CryptoUtil.generateUuid(),
    }, showLoading: false, silent: true);
    return (result.data as List?)?.toList() ?? [];
  }

  /// 全云搜索：单个搜索结果的详情（大小/更新时间/全路径）
  /// （对应 Web HttpRequest.cloudSearchDetails）
  static Future<Map<String, dynamic>?> searchDetails(dynamic authId, dynamic itemId) async {
    final result = await _req.postForm('/drives/search/details', {
      'authId': authId,
      'itemId': itemId,
      'uuid': CryptoUtil.generateUuid(),
    }, showLoading: false, silent: true);
    return result.data is Map<String, dynamic> ? result.data : null;
  }

  // ==================== 缓存层 ====================

  /// 获取文件列表（带缓存：优先读缓存，无缓存则请求并写入缓存）
  ///
  /// [showLoading] 为 false 时不弹全屏遮罩，由页面自行展示加载态。
  static Future<ApiResult> getDriveItemsCached(dynamic authId, String folderId,
      {bool showLoading = true}) async {
    final cached = Store.getFileItems(authId, folderId);
    if (cached is Map && cached.containsKey('data')) {
      return ApiResult(code: 200, data: cached['data']);
    }
    final result = await getDriveItems(authId, folderId, showLoading: showLoading);
    _safeCacheItems(authId, folderId, result.data);
    return result;
  }

  /// 强制刷新文件列表（清缓存后重新请求）
  static Future<ApiResult> getDriveItemsRefresh(dynamic authId, String folderId,
      {bool showLoading = true}) async {
    Store.clearFileItems(authId, folderId);
    final result = await getDriveItems(authId, folderId, showLoading: showLoading);
    _safeCacheItems(authId, folderId, result.data);
    return result;
  }

  /// 缓存写入容错：失败仅放弃缓存，不影响本次返回
  static void _safeCacheItems(dynamic authId, String folderId, dynamic data) {
    try {
      if (data != null) {
        Store.setFileItems(authId, folderId, {'data': data});
      }
    } catch (_) {}
  }

  /// 新建文件夹后更新缓存
  static void updateCacheOnMkdir(dynamic authId, String folderId, Map<String, dynamic> newFolder) {
    _mutateCache(authId, folderId, (items) => items.insert(0, newFolder));
  }

  /// 删除文件后更新缓存
  static void updateCacheOnDelete(dynamic authId, String folderId, dynamic itemId) {
    _mutateCache(authId, folderId, (items) => items.removeWhere((it) => it['id'] == itemId));
  }

  static void _mutateCache(dynamic authId, String folderId, void Function(List) fn) {
    final cached = Store.getFileItems(authId, folderId);
    if (cached is Map && cached['data'] is Map && cached['data']['items'] is List) {
      final items = cached['data']['items'] as List;
      fn(items);
      Store.setFileItems(authId, folderId, cached);
    }
  }

  /// 创建文件夹
  static Future<ApiResult> mkdir(dynamic authId, String folderId, String name) {
    return _req.postForm('/drives/mkdir', {'authId': authId, 'folderId': folderId, 'name': name},
        baseUrl: _addrOf(authId));
  }

  /// 重命名
  static Future<ApiResult> rename(dynamic authId, dynamic itemId, String name) {
    return _req.postForm('/drives/rename', {'authId': authId, 'itemId': itemId, 'name': name},
        baseUrl: _addrOf(authId));
  }

  /// 删除
  static Future<ApiResult> delete(dynamic authId, dynamic itemId) {
    return _req.postForm('/drives/delete', {'authId': authId, 'itemId': itemId},
        baseUrl: _addrOf(authId));
  }

  /// 下载文件（二进制流）
  /// 海外盘走海外网关直连（对齐 Web driveDownloadUrl：海外重试目标与首次
  /// 相同，不做换址容灾）
  static Future<(Uint8List, String)> downloadItem(dynamic authId, dynamic itemId, dynamic parentId) {
    return _req.postFormBuffer('/drives/download', {
      'authId': authId,
      'itemId': itemId,
      'parentId': parentId,
    }, baseUrl: _addrOf(authId));
  }
}
