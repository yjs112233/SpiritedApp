/// OAuth 授权页（对应 MP pages/oauth/webview）
///
/// App 内 WebView 直接打开授权链接完成授权。第三方授权完成后，后端
/// /drives/auth/callback 会 302 到结果静态页（channel=mp → /mpAuthSuccess，
/// 失败带 ?400）。本页监听 WebView 跳转 URL，命中结果页即自动返回
/// 云存储列表并广播刷新（对齐 Web 端 SuccessCloud.vue 的自动回跳语义），
/// 无需用户手动点击「我已完成授权」。
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/events.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../theme.dart';

class OauthPage extends StatefulWidget {
  const OauthPage({super.key});

  @override
  State<OauthPage> createState() => _OauthPageState();
}

class _OauthPageState extends State<OauthPage> {
  String _url = '';
  String _driveName = '';
  WebViewController? _controller;
  bool _pageLoading = false;

  /// 已命中结果页（防 302/刷新重复触发）
  bool _finished = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_url.isEmpty) {
      final args =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      _url = args?['url']?.toString() ?? '';
      _driveName = args?['name']?.toString() ?? '';
      if (_url.isEmpty) {
        Navigator.pop(context);
        return;
      }
      // 防御：上游误传非 URL 内容（如业务提示语）时 toast 退出，不闪灰屏
      Uri parsedUrl;
      try {
        parsedUrl = Uri.parse(_url);
      } catch (_) {
        Toast.show('授权链接无效');
        Navigator.pop(context);
        return;
      }
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            // 只在「真正在授权」时才弹处理中浮层：判断跳转 URL 是否已进入
            // OAuth 回调链（后端 /drives/auth/callback 或结果页）。登录、输入
            // 账号密码、手机验证码等前置步骤都是第三方域名且不带这些特征，
            // 不会误弹（初始授权链接里的 redirect_uri 已被 URL 编码为
            // %2Fdrives%2Fauth%2Fcallback，且是 response_type=code，均不命中）。
            onPageStarted: (url) {
              _setLoading(_isAuthProcessingUrl(url));
            },
            onPageFinished: (_) {
              // 结果页需要露脸（成功/失败图示），其余页面加载完也收起
              _setLoading(false);
            },
            onWebResourceError: (error) {
              // 仅主框架加载失败才收起，避免回调等待期间某个子资源 404 误关
              if (error.isForMainFrame ?? true) _setLoading(false);
            },
            onNavigationRequest: (request) {
              _maybeFinishOnResultPage(request.url);
              if (!_finished && _isAuthProcessingUrl(request.url)) {
                _setLoading(true);
              }
              return NavigationDecision.navigate;
            },
          ),
        )
        ..loadRequest(parsedUrl);
      _controller = controller;
    }
  }

  /// Android 端走 hybrid composition：默认纹理（TLHC）模式在部分设备的
  /// release 包下 WebView 内容不渲染（整块灰屏），混合渲染为可靠回退
  Widget _buildWebView(WebViewController controller) {
    var params = PlatformWebViewWidgetCreationParams(
      controller: controller.platform,
    );
    if (Platform.isAndroid) {
      params = AndroidWebViewWidgetCreationParams
          .fromPlatformWebViewWidgetCreationParams(
        params,
        displayWithHybridComposition: true,
      );
    }
    return WebViewWidget.fromPlatformCreationParams(params: params);
  }

  /// 屏幕正中的授权进度浮层（Hybrid composition 会把绘制在平台视图上方的
  /// Flutter 内容放进独立 overlay 图层，可正常盖在 WebView 上）。
  /// 用轻遮罩 + 白色浮卡突出「处理中」，IgnorePointer 保证不会吞掉触摸。
  Widget _buildLoadingOverlay() {
    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.10),
          child: Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 34, vertical: 28),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.14),
                    blurRadius: 26,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 42,
                    height: 42,
                    child: CircularProgressIndicator(
                        strokeWidth: 3, color: AppColors.primary),
                  ),
                  SizedBox(height: 18),
                  Text(
                    '授权处理中…',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF333333),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 命中后端回调 302 的结果页（成功 /mpAuthSuccess|/driveSuccess，失败带 ?400）
  /// 即认为授权流程已结束（服务端已落库），自动回云存储并刷新
  void _maybeFinishOnResultPage(String url) {
    if (_finished) return;
    final isResultPage = url.contains('mpAuthSuccess') || url.contains('driveSuccess');
    if (!isResultPage) return;
    _finished = true;
    final ok = !url.contains('?400');
    // 让结果页短暂可见（结果页含成功/失败图示）后再返回
    Future.delayed(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      _finish(ok);
    });
  }

  void _copyLink() {
    Clipboard.setData(ClipboardData(text: _url));
    Toast.show('已复制授权链接');
  }

  /// 是否为「授权进行中」的跳转：已进入后端回调链或结果页。
  /// 第三方登录 / 账号密码 / 验证码等前置页面都在第三方域名、且不带这些特征，
  /// 因此只会在用户点击「授权并同意」触发回调跳转后才弹处理中浮层。
  bool _isAuthProcessingUrl(String url) {
    return url.contains('/drives/auth/callback') ||
        url.contains('mpAuthSuccess') ||
        url.contains('driveSuccess');
  }

  void _setLoading(bool value) {
    if (!mounted || _pageLoading == value) return;
    setState(() => _pageLoading = value);
  }

  /// 授权完成：清缓存标记 + 广播刷新，一路退回云存储列表（跨过添加云盘页）
  void _finish(bool ok) {
    Store.clearDrives();
    UiEvents.bumpDrives();
    Navigator.of(context).popUntil((route) =>
        route.settings.name != '/oauth' && route.settings.name != '/cloud/add');
    Toast.show(ok ? '授权成功' : '授权失败，请重试');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text('$_driveName授权', style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy, size: 20),
            tooltip: '复制链接',
            onPressed: _copyLink,
          ),
        ],
      ),
      body: Stack(
        children: [
          // Positioned.fill 明确约束：Stack 松散约束下 WebView 尺寸计算
          // 在 release 模式异常曾致灰屏（flutter/flutter#113108）
          if (_controller != null)
            Positioned.fill(child: _buildWebView(_controller!)),
          if (_pageLoading && _controller != null) _buildLoadingOverlay(),
        ],
      ),
    );
  }
}
