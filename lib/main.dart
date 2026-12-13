import 'package:flutter/material.dart';
import 'package:fluwx/fluwx.dart';
import 'package:provider/provider.dart';

import 'config.dart';
import 'core/app_state.dart';
import 'core/http_client.dart';
import 'core/store.dart';
import 'core/track.dart';
import 'ui/shell.dart';
import 'ui/login/login_page.dart';
import 'ui/login/register_page.dart';
import 'ui/login/forgot_password_page.dart';
import 'ui/login/wx_bind_phone_page.dart';
import 'ui/cloud/cloud_add_page.dart';
import 'ui/cloud/cloud_files_page.dart';
import 'ui/cloud/cloud_search_page.dart';
import 'ui/transfer/transfer_create_page.dart';
import 'ui/transfer/transfer_detail_page.dart';
import 'ui/sync/sync_create_page.dart';
import 'ui/mine/profile_edit_page.dart';
import 'ui/mine/account_page.dart';
import 'ui/mine/version_page.dart';
import 'ui/order/order_list_page.dart';
import 'ui/gift/gift_list_page.dart';
import 'ui/cloud/oauth_page.dart';
import 'ui/agreement/agreement_page.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AppBootstrap());
}

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({super.key});

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  final Future<bool> _init = () async {
    await Store.init();
    Track.init(); // 埋点：会话/心跳/生命周期/登录识别
    // 微信 SDK 注册（AppID 留空时跳过，微信登录入口会提示未配置）
    if (AppConfig.wxAppId.trim().isNotEmpty) {
      try {
        await Fluwx().registerApi(
          appId: AppConfig.wxAppId.trim(),
          universalLink: AppConfig.wxUniversalLink,
        );
      } catch (e) {
        // 注册失败不阻断启动，仅微信登录不可用
        debugPrint('fluwx registerApi failed: $e');
      }
    }
    return true;
  }();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _init,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const MaterialApp(
            debugShowCheckedModeBanner: false,
            home: Scaffold(body: Center(child: CircularProgressIndicator())),
          );
        }
        return const SpiritedApp();
      },
    );
  }
}

class SpiritedApp extends StatelessWidget {
  const SpiritedApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppState(),
      child: MaterialApp(
        title: 'QianClouds',
        debugShowCheckedModeBanner: false,
        navigatorKey: ApiClient.navigatorKey,
        navigatorObservers: [Track.observer],
        theme: AppTheme.light,
        home: const ShellPage(),
        routes: {
          '/login': (_) => const LoginPage(),
          '/register': (_) => const RegisterPage(),
          '/forgot-password': (_) => const ForgotPasswordPage(),
          '/wx/bind-phone': (_) => const WxBindPhonePage(),
          '/cloud/add': (_) => const CloudAddPage(),
          '/cloud/files': (_) => const CloudFilesPage(),
          '/cloud/search': (_) => const CloudSearchPage(),
          '/transfer/create': (_) => const TransferCreatePage(),
          '/transfer/detail': (_) => const TransferDetailPage(),
          '/sync/create': (_) => const SyncCreatePage(),
          '/mine/edit': (_) => const ProfileEditPage(),
          '/mine/account': (_) => const AccountPage(),
          '/mine/version': (_) => const VersionPage(),
          '/order/list': (_) => const OrderListPage(),
          '/gift/list': (_) => const GiftListPage(),
          '/oauth': (_) => const OauthPage(),
          '/agreement': (_) => const AgreementPage(),
        },
      ),
    );
  }
}
