/// 站内行为采集器（对应 Web SpiritedWeb/src/utils/track.js）
///
/// 数据流向：本文件批量缓冲 → POST /user/track/batch → user_analysize 表
/// （后端 source=app、device=android/ios；Web 端 source=web）。
///
/// 与 Web 端口径一致：
///   - page_path 用路由名（App 无 :param 模板，路由本身即模板）
///   - 停留时长双指标：duration=墙钟，visible=前台可见（主指标）
///   - 会话 sid 为冷启动级（进程内存），30 分钟无事件自动换新
///   - 登录成功自动上报 identify，匿名期事件按 anon_id 归因
///
/// 上报不走 ApiClient（其 X-IDE 是参数值拼接签名，本接口按 Web 规则
/// 用 md5(随机uuid)，网关幂等按 ip+X-IDE 1 秒去重）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';

import '../config.dart';
import 'crypto_util.dart';
import 'events.dart';
import 'store.dart';

class Track {
  Track._();

  static const Duration _flushInterval = Duration(seconds: 10);
  static const Duration _flushMinGap = Duration(milliseconds: 1100);
  static const Duration _sessionTimeout = Duration(minutes: 30);
  static const Duration _dedupWindow = Duration(seconds: 2);
  static const int _maxDuration = 4 * 3600 * 1000;
  static const int _batchLimit = 50;
  static const int _queueCap = 500;

  /// device 上报值：后端白名单 ^(pc|mobile|mini|android|ios)$，App 按系统细分
  static String get _device => Platform.isAndroid ? 'android' : 'ios';

  static final List<Map<String, dynamic>> _queue = [];
  static String _sid = '';
  static int _seq = 0;
  static int _lastTs = 0;
  static bool _flushing = false;
  static int _lastFlushAt = 0;
  static final Map<String, int> _lastAction = {};
  static String? _lastToken;

  // 当前页面段 {path, enterAt, visibleAt, visibleMs}
  static String? _curPath;
  static int? _enterAt;
  static int? _visibleAt;
  static int _visibleMs = 0;
  static String _lastPath = '';

  static final Dio _dio = Dio(BaseOptions(
    baseUrl: AppConfig.baseUrl,
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 15),
    validateStatus: (status) => true,
  ));

  /// 路由观察器：挂在 MaterialApp.navigatorObservers，记 page_view/page_leave
  static final TrackNavigatorObserver observer = TrackNavigatorObserver();

  /// Shell 四个 Tab 的伪路由（IndexedStack 内切换不是路由，按版本号广播感知）
  static const List<String> _shellPaths = ['/', '/transfer', '/sync', '/mine'];

  // ==================== 初始化 ====================

  /// 在 Store.init() 之后、runApp 之前调用一次
  static void init() {
    _safe(() {
      _sid = CryptoUtil.generateUuid();
      _seq = 0;
      // 已登录用户：会话开头立即归因（identify 先于首个 page_view 入队）
      _watchToken();
      WidgetsBinding.instance.addObserver(_lifecycle);
      UiEvents.shellTab.addListener(_onTabSwitch);
      // 心跳：定时批量上报 + 登录识别（App 生命周期级，无需取消）
      Timer.periodic(_flushInterval, (_) {
        _flush();
        _watchToken();
      });
    });
  }

  /// 采集永不抛错（对齐 Web track.js 原则）：所有入口同步兜底，
  /// 任何异常吞掉，绝不沿调用栈传回业务代码/路由回调/生命周期回调
  static void _safe(void Function() fn) {
    try {
      fn();
    } catch (_) {}
  }

  /// App 进后台：结算当前页段并强制上报；回前台：重开一段 page_view
  /// （对应 Web visibilitychange，双指标里的 visible 由此保证）
  static final WidgetsBindingObserver _lifecycle = _LifecycleObserver();

  static void onAppPaused() {
    _safe(() {
      _leaveCurrent();
      _flush(force: true);
    });
  }

  static void onAppResumed() {
    _safe(() {
      if (_curPath == null && _lastPath.isNotEmpty) {
        _pageView(_lastPath);
      }
    });
  }

  static void _onTabSwitch() {
    _safe(() {
      final i = UiEvents.shellTab.value;
      if (i >= 0 && i < _shellPaths.length) {
        _pageView(_shellPaths[i]);
      }
    });
  }

  // ==================== 事件入队 ====================

  static void _pushEvent(String name, [Map<String, dynamic>? extra]) {
    final now = DateTime.now().millisecondsSinceEpoch;
    // 30 分钟无事件视为新会话（对应 Web sid 超时换新）
    if (_lastTs > 0 && now - _lastTs > _sessionTimeout.inMilliseconds) {
      _sid = CryptoUtil.generateUuid();
      _seq = 0;
    }
    final ev = <String, dynamic>{
      'ts': now,
      'sid': _sid,
      'no': ++_seq,
      'name': name.length > 64 ? name.substring(0, 64) : name,
      'path': _lastPath,
    };
    if (extra != null) ev.addAll(extra);
    _lastTs = now;
    if (_queue.length >= _queueCap) _queue.removeAt(0);
    _queue.add(ev);
  }

  // ==================== 页面浏览与停留 ====================

  static void _leaveCurrent() {
    if (_curPath == null || _enterAt == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _pushEvent('page_leave', {
      'path': _curPath,
      'duration': (now - _enterAt!).clamp(0, _maxDuration),
      'visible': (_visibleMs + (now - (_visibleAt ?? now))).clamp(0, _maxDuration),
    });
    _curPath = null;
    _enterAt = null;
    _visibleAt = null;
    _visibleMs = 0;
  }

  static void _pageView(String path) {
    _leaveCurrent();
    final referrer = (_lastPath.isNotEmpty && _lastPath != path) ? _lastPath : '';
    _curPath = path;
    final now = DateTime.now().millisecondsSinceEpoch;
    _enterAt = now;
    _visibleAt = now;
    _visibleMs = 0;
    _lastPath = path;
    _pushEvent('page_view', {'path': path, 'referrer': referrer});
  }

  /// 路由/Tab 切换入口（路由名或 shell 伪路径）
  static void routeView(String? name) {
    _safe(() {
      final path = (name == null || name.isEmpty || name == '/')
          ? _shellPathOf(UiEvents.shellTab.value)
          : name;
      if (path.isNotEmpty) _pageView(path);
    });
  }

  static String _shellPathOf(int i) =>
      (i >= 0 && i < _shellPaths.length) ? _shellPaths[i] : '';

  // ==================== 对外动作事件 ====================

  /// 自定义动作埋点（对应 Web this.$track / data-track）
  /// 同名动作 2 秒内去重（防连点）；同步入队仅内存操作，异常兜底不影响业务
  static void event(String name, [Map<String, dynamic>? props]) {
    _safe(() {
      if (name.isEmpty) return;
      final key = '$name|$_lastPath';
      final now = DateTime.now().millisecondsSinceEpoch;
      final last = _lastAction[key];
      if (last != null && now - last < _dedupWindow.inMilliseconds) return;
      _lastAction[key] = now;
      _pushEvent(name, (props != null) ? {'props': props} : null);
    });
  }

  /// 登录识别：token 从无到有即上报 identify
  /// （服务端按 token 归因到 user_id，匿名历史按 anon_id 关联）
  static void _watchToken() {
    _safe(() {
      final token = Store.getToken();
      if (token != _lastToken) {
        _lastToken = token;
        if (token.isNotEmpty) _pushEvent('identify');
      }
    });
  }

  // ==================== 上报 ====================

  static String _anonId() {
    var v = Store.getTrackAnonId();
    if (v == null || v.isEmpty) {
      v = CryptoUtil.generateUuid();
      Store.saveTrackAnonId(v);
    }
    return v;
  }

  static void _flush({bool force = false}) {
    _safe(() => _doFlush(force: force));
  }

  static void _doFlush({bool force = false}) {
    if (_flushing || _queue.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastFlushAt < _flushMinGap.inMilliseconds) return;
    _flushing = true;
    _lastFlushAt = now;
    final take = _queue.length < _batchLimit ? _queue.length : _batchLimit;
    final batch = _queue.sublist(0, take);
    _queue.removeRange(0, take);
    try {
      // X-IDE = md5(随机uuid)：每次批量唯一，配合网关 ip+X-IDE 幂等去重
      final headers = <String, dynamic>{
        'Content-Type': 'application/json',
        'X-APPL': CryptoUtil.generateSalt(),
        'X-IDE': CryptoUtil.md5Hash(CryptoUtil.generateUuid()),
      };
      final token = Store.getToken();
      if (token.isNotEmpty) headers['Authorization'] = token;
      final body = jsonEncode({
        'device': _device,
        'source': 'app',
        'anonId': _anonId(),
        'events': batch,
      });
      _send(body, headers, batch);
    } catch (_) {
      // 构造阶段失败（序列化/盐值等）：整批回队首并立即释放发送锁，下轮心跳重试
      _queue.insertAll(0, batch);
      _releaseFlush();
    }
  }

  /// 异步发送：失败回队首，3 秒后放下轮重试（埋点失败不影响业务）
  static Future<void> _send(
      String body, Map<String, dynamic> headers, List<Map<String, dynamic>> batch) async {
    try {
      await _dio.post('/user/track/batch',
          data: body, options: Options(headers: headers));
      _flushing = false;
    } catch (_) {
      _queue.insertAll(0, batch);
      Timer(const Duration(seconds: 3), _releaseFlush);
    }
  }

  static void _releaseFlush() => _flushing = false;
}

/// 路由观察器：didPush 看新页、didPop 回看上一页（对应 Web afterEach）
class TrackNavigatorObserver extends RouteObserver<PageRoute<dynamic>> {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (route is PageRoute) Track.routeView(route.settings.name);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (previousRoute is PageRoute) {
      Track.routeView(previousRoute.settings.name);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute is PageRoute) Track.routeView(newRoute.settings.name);
  }
}

class _LifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // hidden/paused 都视为切后台（inactive 是系统遮罩如权限弹窗，不结算）
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      Track.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      Track.onAppResumed();
    }
  }
}
