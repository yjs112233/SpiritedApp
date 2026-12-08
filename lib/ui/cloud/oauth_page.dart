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
  bool _pageLoading = true;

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
            onPageFinished: (_) {
              if (mounted) setState(() => _pageLoading = false);
            },
            onWebResourceError: (_) {
              if (mounted) setState(() => _pageLoading = false);
            },
            onNavigationRequest: (request) {
              _maybeFinishOnResultPage(request.url);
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
          if (_pageLoading && _controller != null)
            const Positioned.fill(
              child: Center(
                  child: CircularProgressIndicator(color: AppColors.primary)),
            ),
        ],
      ),
    );
  }
}
