/// 登录页 v4（2026-12-10 视觉重做，登录逻辑未变）
///
/// 布局：整页淡蓝氛围渐变 + 顶部居中柔光；品牌区居中对称（无底座悬浮 logo → QianClouds 大字标
/// → slogan），表单为白色大圆角悬浮卡片沉底。
/// 品牌区背景为淡化的扁平几何插画：logo 两侧散落文件夹、文档（带已同步角标）、图片、云朵，
/// 低透明度、若隐若现，见 [_BrandScene]。
/// 卡内顺序：模式标题/说明 → 输入框 → 协议 → 主按钮 → 其他登录方式（胶囊入口）。
/// 输入框为浅灰填充无描边（聚焦主色描边），「获取验证码」内嵌在验证码输入框尾部。
/// 空间不足时品牌区 FittedBox 先等比缩小（常规屏不出现滚动），仍放不下（如键盘弹起）才整页可滚动。
///
/// - 默认手机号验证码登录（新号自动创建账户），底部「其他登录方式」切换 密码/微信
/// - 人机验证为 AJ-Captcha 点选文字：点「获取验证码」弹底部「安全验证」面板，
///   按序点对图中汉字即发码（通过后网关下发一次性 captchaToken）
/// - 密码登录：连续失败达阈值后要求点选验证（reason=maxAuthenticatedFail），
///   表单内嵌「点击完成安全验证」触发块
/// - 微信登录：fluwx 唤起微信授权拿一次性 code → 后端 /user/wechat/appLogin 换 token
///   （AppID 在 config.dart wxAppId 配置，留空时入口提示未配置）
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluwx/fluwx.dart';
import 'package:provider/provider.dart';

import '../../api/user_api.dart';
import '../../config.dart';
import '../../core/app_state.dart';
import '../../core/events.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../theme.dart';
import '../../widgets/click_captcha_sheet.dart';
import '../shell.dart';

enum _LoginMode { sms, password }

// ---- 设计令牌（本页专用） ----
const Color _inkBorder = Color(0xFFE4E9F4); // 描边（返回按钮/胶囊入口/验证块）
const Color _fieldFill = Color(0xFFF4F6FB); // 输入框填充
const Color _titleInk = Color(0xFF1D2233); // 标题墨色（与 Tab 页 kTabInk 同值）
const Color _gradStart = Color(0xFF3D6BF0); // 品牌渐变起点（深）
const Color _gradEnd = Color(0xFF6D9AFF); // 品牌渐变终点（浅）
const Color _bgTop = Color(0xFFDDE7FF); // 背景渐变顶部
const Color _bgBottom = Color(0xFFF5F7FC); // 背景渐变底部

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> with WidgetsBindingObserver {
  _LoginMode _mode = _LoginMode.sms;

  final _phoneCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _accountCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _phoneFocus = FocusNode();

  bool _pwdVisible = false;
  bool _loging = false;
  int _countdown = 0;
  bool _agreed = false;

  // 密码模式连续失败达阈值后的点选验证：要求重新点选并持有一次性 captchaToken
  bool _captchaNeed = false;
  String _captchaToken = '';

  @override
  void initState() {
    super.initState();
    // 清除可能残留的过期 token，确保每次都从登录页手动进入
    Store.clearToken();
    WidgetsBinding.instance.addObserver(this);
  }

  /// 从微信侧回到前台时的兜底：授权「取消」微信可能不回传回调（成功路径会带数据
  /// 拉起 WXEntryActivity，取消经常没有），挂起的等待会让按钮静默禁用到 60s 超时。
  /// 留 1.5s 缓冲（成功回调与 resume 同一条 intent 链、必先到达）后仍无回调则按取消结算
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final pending = _wxAuthCompleter;
    if (pending == null || pending.isCompleted) return;
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (!pending.isCompleted) pending.complete(null);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    _accountCtrl.dispose();
    _passwordCtrl.dispose();
    _phoneFocus.dispose();
    super.dispose();
  }

  // ============ 协议 ============

  void _toggleAgree() => setState(() => _agreed = !_agreed);

  /// 登录提交的协议检查：未勾选时首次点击自动勾选（本次不提交），再次点击才真正提交
  bool _ensureAgreed() {
    if (_agreed) return true;
    setState(() => _agreed = true);
    Toast.show('已同意协议，请再次点击登录');
    return false;
  }

  Future<void> _viewAgreement() async {
    // 协议页点「同意」回传 true，回写本页勾选状态
    final agreed = await Navigator.pushNamed(context, '/agreement',
        arguments: {'showAgree': true});
    if (agreed == true && mounted) {
      setState(() => _agreed = true);
    }
  }

  // ============ 模式切换 ============

  void _switchMode(_LoginMode mode) {
    if (_mode == mode) return;
    _phoneFocus.unfocus();
    setState(() {
      _mode = mode;
      _captchaNeed = false;
      _captchaToken = '';
    });
  }

  // ============ 验证码登录 ============

  /// 点「获取验证码」：先校验手机号，再弹点选验证码面板，点对即发码
  Future<void> _sendLoginCode() async {
    if (_countdown > 0) return;
    final phone = _phoneCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      Toast.show('请输入正确的手机号');
      return;
    }
    FocusScope.of(context).unfocus();
    final captchaToken = await showClickCaptchaSheet(context);
    if (captchaToken == null || !mounted) return;
    try {
      await UserApi.sendSmsLoginCode(phone, captchaToken);
      if (!mounted) return;
      Toast.show('验证码已发送');
      _startCountdown();
    } catch (_) {
      // 发码失败（http_client 已 toast），下次需重新点选
    }
  }

  void _startCountdown() {
    setState(() => _countdown = 60);
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted) return false;
      setState(() => _countdown -= 1);
      return _countdown > 0;
    });
  }

  Future<void> _confirmSmsLogin() async {
    if (_loging) return;
    if (!_ensureAgreed()) return;
    final phone = _phoneCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      Toast.show('请输入正确的手机号');
      return;
    }
    if (code.isEmpty) {
      Toast.show('请输入验证码');
      return;
    }

    setState(() => _loging = true);
    try {
      await UserApi.smsLogin(phone, code);
      await _loginDone();
    } catch (_) {
      if (mounted) setState(() => _loging = false);
    }
  }

  // ============ 密码登录 ============

  Future<void> _confirmAccountLogin() async {
    if (_loging) return;
    if (!_ensureAgreed()) return;
    final account = _accountCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (account.isEmpty) {
      Toast.show('请输入手机号或邮箱');
      return;
    }
    if (password.length < 8 || password.length > 20) {
      Toast.show('密码为 8 到 20 位');
      return;
    }
    if (_captchaNeed && _captchaToken.isEmpty) {
      Toast.show('请先完成点选验证');
      return;
    }

    setState(() => _loging = true);
    try {
      // 密码明文提交（与 Web 端 login.js 一致；后端 @Size(8,30)，勿做 md5——32 位超长会被参数校验拦截）
      await UserApi.signIn(
        account,
        password,
        captchaToken: _captchaNeed ? _captchaToken : '',
      );
      setState(() {
        _captchaNeed = false;
        _captchaToken = '';
      });
      await _loginDone();
    } on ApiException catch (err) {
      if (err.reason == 'maxAuthenticatedFail') {
        // 要求点选验证；token 已被网关核销，需重新点选
        setState(() {
          _captchaNeed = true;
          _captchaToken = '';
        });
      }
      if (mounted) setState(() => _loging = false);
    } catch (_) {
      if (mounted) setState(() => _loging = false);
    }
  }

  /// 弹点选验证码面板，通过后持有一次性 captchaToken
  Future<void> _verifyCaptcha() async {
    final captchaToken = await showClickCaptchaSheet(context);
    if (captchaToken == null || !mounted) return;
    setState(() => _captchaToken = captchaToken);
  }

  // ============ 微信登录（fluwx sendAuth → code → 后端换 token） ============

  bool _wxLoging = false;

  /// 挂起中的微信授权等待（生命周期 resumed 兜底结算用，见 didChangeAppLifecycleState）
  Completer<String?>? _wxAuthCompleter;

  Future<void> _handleWxLogin() async {
    // AppID 未配置（lib/config.dart wxAppId 留空）时直接提示
    if (AppConfig.wxAppId.trim().isEmpty) {
      Toast.show('微信登录暂未配置，请先使用短信验证码或账号密码登录');
      return;
    }
    if (!_ensureAgreed()) return;
    if (_wxLoging) return;
    final fluwx = Fluwx();
    if (!await fluwx.isWeChatInstalled) {
      Toast.show('未检测到微信，请先安装微信或使用其他方式登录');
      return;
    }
    if (!mounted) return;
    setState(() => _wxLoging = true);
    try {
      final code = await _sendWxAuth(fluwx);
      if (!mounted) return;
      if (code == null || code.isEmpty) {
        Toast.show('已取消微信登录');
        return;
      }
      await UserApi.wechatLogin(code);
      // 微信新用户（首次登录且账户无手机号）→ 强制绑定后再进壳。
      // isFirstLogin=后端按登录会话数==1 判定（本次即首登）；
      // userInfo 拉取失败（网络抖动）时不拦截，交由下次登录再查
      final info = await UserApi.getUserInfo();
      final needBind = info != null &&
          (info['phone'] == null || info['phone'].toString().trim().isEmpty) &&
          info['isFirstLogin'] == true;
      if (needBind) {
        if (!mounted) return;
        final bound = await Navigator.of(context).pushNamed('/wx/bind-phone');
        if (bound != true) return; // 理论不可达（绑定页不可返回），防御性处理
      }
      await _loginDone();
    } on ApiException catch (err) {
      Toast.show(err.message);
    } catch (_) {
      Toast.show('微信登录失败，请重试');
    } finally {
      if (mounted) setState(() => _wxLoging = false);
    }
  }

  /// 唤起微信授权，等待 WXEntryActivity 回传一次性 code；
  /// 返回 null = 用户取消/超时（60s 兜底 + resumed 1.5s 兜底，防止停在微信侧导致按钮静默禁用）
  Future<String?> _sendWxAuth(Fluwx fluwx) {
    final completer = Completer<String?>();
    _wxAuthCompleter = completer;
    FluwxCancelable? sub;
    void finish() {
      sub?.cancel();
      if (identical(_wxAuthCompleter, completer)) _wxAuthCompleter = null;
    }
    sub = fluwx.addSubscriber((resp) {
      if (resp is WeChatAuthResponse && !completer.isCompleted) {
        completer.complete(resp.errCode == 0 ? resp.code : null);
        finish();
      }
    });
    fluwx
        .authBy(
          which: NormalAuth(
            scope: 'snsapi_userinfo',
            state: 'qianclouds_login',
          ),
        )
        .then((ok) {
      if (!ok && !completer.isCompleted) {
        completer.completeError(ApiException('唤起微信失败'));
        finish();
      }
    });
    return completer.future.timeout(const Duration(minutes: 1), onTimeout: () => null);
  }

  // ============ 登录成功 ============

  Future<void> _loginDone() async {
    try {
      await context.read<AppState>().onLoginSuccess();
    } catch (_) {}
    if (!mounted) return;
    Toast.show('登录成功');
    // 登录成功落地云存储 Tab（从「我的」等入口进登录页时，壳仍停留在原 Tab）
    UiEvents.switchTab(0);
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop(true);
    } else {
      // 退出登录/401 清空路由栈进入本页时，栈底无页面：直接重建应用壳
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ShellPage()),
        (route) => false,
      );
    }
  }

  // ============ 布局：品牌区弹性撑开，表单卡片沉底 ============

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgBottom,
      body: Stack(
        children: [
          Positioned.fill(child: LoginBackdrop.buildBackground()),
          SafeArea(
            // 官方推荐模式：Scroll + ConstrainedBox(minHeight) + IntrinsicHeight + Expanded，
            // 表单整体贴底、空间不足时可滚动（docs: Expanding content to fit the viewport）
            child: LayoutBuilder(
              builder: (ctx, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LoginBackdrop.buildTopBar(context),
                        // 矮屏用紧凑品牌区，保证表单卡片尽量首屏可见
                        Expanded(
                          child: LoginBackdrop.buildBrandZone(
                              compact: constraints.maxHeight < 720),
                        ),
                        _buildBottomZone(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 底部区：白色悬浮卡片承载 标题 → 输入 → 协议 → 主按钮 → 其他方式
  Widget _buildBottomZone() {
    final isSms = _mode == _LoginMode.sms;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF1F3A8A).withValues(alpha: 0.10),
              blurRadius: 32,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 模式标题 + 说明（切换模式时淡入）
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topLeft,
                children: [...previous, if (current != null) current],
              ),
              child: Column(
                key: ValueKey(_mode),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isSms ? '手机号登录' : '密码登录',
                    style: const TextStyle(
                      fontSize: 21,
                      height: 1.25,
                      fontWeight: FontWeight.w800,
                      color: _titleInk,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isSms ? '未注册的手机号验证后将自动创建账户' : '使用手机号或邮箱与密码登录',
                    style: const TextStyle(fontSize: 12.5, height: 1.3, color: AppColors.textWeak),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: isSms ? _buildSmsForm() : _buildPasswordForm(),
            ),
            const SizedBox(height: 22),
            _buildOtherMethods(),
          ],
        ),
      ),
    );
  }

  // ============ 手机验证码表单（默认） ============

  Widget _buildSmsForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _textField(
          controller: _phoneCtrl,
          focusNode: _phoneFocus,
          hint: '请输入手机号',
          icon: Icons.phone_iphone_rounded,
          keyboardType: TextInputType.phone,
          maxLength: 11,
          formatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        const SizedBox(height: 12),
        _textField(
          controller: _codeCtrl,
          hint: '请输入验证码',
          icon: Icons.shield_outlined,
          keyboardType: TextInputType.number,
          maxLength: 6,
          formatters: [FilteringTextInputFormatter.digitsOnly],
          suffix: _sendCodeButton(),
        ),
        const SizedBox(height: 10),
        _buildAgreement(),
        const SizedBox(height: 14),
        GradientButton(
          text: '登录 / 注册',
          loading: _loging,
          onTap: _confirmSmsLogin,
        ),
      ],
    );
  }

  /// 「获取验证码」：内嵌在验证码输入框尾部（竖线分隔 + 文字按钮），倒计时中置灰
  Widget _sendCodeButton() {
    final busy = _countdown > 0;
    return GestureDetector(
      onTap: busy ? null : _sendLoginCode,
      behavior: HitTestBehavior.opaque,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 1, height: 16, color: const Color(0xFFDCE1EC)),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 16, 0),
            child: Text(
              busy ? '${_countdown}s 后重发' : '获取验证码',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: busy ? AppColors.textWeak : AppColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============ 密码表单 ============

  Widget _buildPasswordForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _textField(
          controller: _accountCtrl,
          hint: '手机号或邮箱',
          icon: Icons.person_outline_rounded,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 12),
        _textField(
          controller: _passwordCtrl,
          hint: '密码',
          icon: Icons.lock_outline_rounded,
          obscure: !_pwdVisible,
          suffix: IconButton(
            icon: Icon(
              _pwdVisible ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              size: 19,
              color: AppColors.textWeak,
            ),
            onPressed: () => setState(() => _pwdVisible = !_pwdVisible),
          ),
        ),
        if (_captchaNeed) ...[
          const SizedBox(height: 12),
          _buildCaptchaRow(),
        ],
        const SizedBox(height: 10),
        _buildAgreement(),
        const SizedBox(height: 14),
        GradientButton(
          text: '登录',
          loading: _loging,
          onTap: _confirmAccountLogin,
        ),
        const SizedBox(height: 14),
        // 注册 / 找回密码入口（找回仅邮箱账号，对应 Web forgot 视图）
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            GestureDetector(
              onTap: () => Navigator.pushNamed(context, '/register'),
              behavior: HitTestBehavior.opaque,
              child: const Text.rich(
                TextSpan(
                  text: '还没有账号？',
                  style: TextStyle(fontSize: 13, color: AppColors.textWeak),
                  children: [
                    TextSpan(
                      text: '立即注册',
                      style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
            GestureDetector(
              onTap: () => Navigator.pushNamed(context, '/forgot-password'),
              behavior: HitTestBehavior.opaque,
              child: const Text(
                '忘记密码？',
                style: TextStyle(fontSize: 13, color: AppColors.primary, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 密码表单内嵌的点选验证触发块：未验证提示点击，通过后显示已验证（可重新验证）
  Widget _buildCaptchaRow() {
    final verified = _captchaToken.isNotEmpty;
    return GestureDetector(
      onTap: _verifyCaptcha,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: verified ? AppColors.successSoft : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: verified ? AppColors.success : _inkBorder),
        ),
        child: Row(
          children: [
            Icon(
              verified ? Icons.check_circle : Icons.touch_app_outlined,
              size: 20,
              color: verified ? AppColors.success : AppColors.textWeak,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                verified ? '已完成安全验证，点击可重新验证' : '点击完成安全验证',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: verified ? AppColors.success : AppColors.textSub,
                ),
              ),
            ),
            if (!verified)
              const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textWeak),
          ],
        ),
      ),
    );
  }

  // ============ 其他登录方式 ============

  Widget _buildOtherMethods() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Divider(color: _inkBorder)),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Text('其他登录方式',
                  style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
            ),
            const Expanded(child: Divider(color: _inkBorder)),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            if (_mode != _LoginMode.sms)
              Expanded(
                child: _methodEntry(
                  icon: Icons.sms_outlined,
                  label: '短信登录',
                  onTap: () => _switchMode(_LoginMode.sms),
                ),
              ),
            if (_mode != _LoginMode.password)
              Expanded(
                child: _methodEntry(
                  icon: Icons.lock_outline_rounded,
                  label: '密码登录',
                  onTap: () => _switchMode(_LoginMode.password),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: _methodEntry(
                asset: 'assets/images/wechatLogo.png',
                label: '微信登录',
                onTap: _handleWxLogin,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 入口胶囊：白底细描边，图标 + 文案横排（微信用原色 logo，自带辨识度）
  Widget _methodEntry({
    IconData? icon,
    String? asset,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: _inkBorder),
      ),
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (asset != null)
                Image.asset(asset, width: 20, height: 20, fit: BoxFit.contain)
              else
                Icon(icon, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: _titleInk,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============ 协议 ============

  /// 协议行：勾选图标与「我已阅读并同意」整体可点（扩大命中区），协议名单独跳转
  Widget _buildAgreement() {
    return Row(
      children: [
        GestureDetector(
          onTap: _toggleAgree,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _agreed ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: _agreed ? AppColors.primary : AppColors.btnDisabled,
                ),
                const SizedBox(width: 6),
                const Text('我已阅读并同意',
                    style: TextStyle(fontSize: 12.5, color: AppColors.textSub)),
              ],
            ),
          ),
        ),
        GestureDetector(
          onTap: _viewAgreement,
          behavior: HitTestBehavior.opaque,
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '《用户隐私协议与使用条款》',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ============ 通用输入 ============

  /// 输入框：浅灰填充、无描边，聚焦时主色描边
  Widget _textField({
    required TextEditingController controller,
    required String hint,
    IconData? icon,
    Widget? suffix,
    TextInputType? keyboardType,
    int? maxLength,
    List<TextInputFormatter>? formatters,
    bool obscure = false,
    FocusNode? focusNode,
  }) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c, width: w),
        );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      obscureText: obscure,
      keyboardType: keyboardType,
      maxLength: maxLength,
      inputFormatters: formatters,
      style: const TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w500,
        color: AppColors.textMain,
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w400,
          color: AppColors.textWeak,
        ),
        filled: true,
        fillColor: _fieldFill,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 17),
        prefixIcon: icon == null ? null : Icon(icon, size: 20, color: AppColors.textWeak),
        prefixIconConstraints: const BoxConstraints(minWidth: 46, minHeight: 20),
        suffixIcon: suffix,
        counterText: '',
        border: border(Colors.transparent),
        enabledBorder: border(Colors.transparent),
        focusedBorder: border(AppColors.primary, 1.4),
      ),
    );
  }
}

/// 品牌渐变主按钮（高 52、圆角 16、柔光投影）
///
/// [loading] 为 true 时保留渐变并显示转圈、屏蔽点击；[enabled] 为 false 时置灰。
class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.text,
    required this.onTap,
    this.enabled = true,
    this.loading = false,
  });

  final String text;
  final VoidCallback onTap;
  final bool enabled;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Container(
      height: 52,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: enabled
            ? const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [_gradStart, _gradEnd],
              )
            : null,
        color: enabled ? null : AppColors.btnDisabled,
        boxShadow: enabled
            ? [
                BoxShadow(
                  color: _gradStart.withValues(alpha: 0.30),
                  blurRadius: 16,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: enabled && !loading ? onTap : null,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (loading) ...[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                ),
                const SizedBox(width: 10),
              ],
              Text(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 登录/注册页共用的品牌层背景（顶部返回栏 + 品牌区 + 氛围渐变柔光）
class LoginBackdrop {
  LoginBackdrop._();

  /// 整页背景：自上而下的淡蓝氛围渐变 + 两处径向柔光（固定不随滚动）
  static Widget buildBackground() {
    Widget glow(double size, Color color) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      );
    }

    return Stack(
      children: [
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.62],
                colors: [_bgTop, _bgBottom],
              ),
            ),
          ),
        ),
        // 顶部居中柔光（与居中品牌区呼应）+ 左右对称的弱光点缀
        Align(
          alignment: const Alignment(0, -1.25),
          child: glow(460, const Color(0xFF6D9AFF).withValues(alpha: 0.34)),
        ),
        Positioned(
          top: 210,
          left: -170,
          child: glow(300, Colors.white.withValues(alpha: 0.8)),
        ),
        Positioned(
          top: 210,
          right: -170,
          child: glow(300, Colors.white.withValues(alpha: 0.8)),
        ),
      ],
    );
  }

  /// 顶部返回按钮：清空路由栈进入（退出登录/401）时无上级页面则不显示
  static Widget buildTopBar(BuildContext context) {
    if (!Navigator.of(context).canPop()) return const SizedBox(height: 46);
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
        child: Material(
          color: Colors.white.withValues(alpha: 0.9),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.pop(context),
            child: const SizedBox(
              width: 40,
              height: 40,
              child: Icon(Icons.arrow_back_ios_new_rounded, size: 16, color: _titleInk),
            ),
          ),
        ),
      ),
    );
  }

  /// 品牌区：居中对称 —— 无底座悬浮 logo → QianClouds 字标 → slogan。
  /// [compact]（矮屏/注册页长表单）时缩小 logo 与字标；空间不足时再等比缩小防重叠。
  static Widget buildBrandZone({bool compact = false}) {
    // maxHeight 仅用于压低「固有高度」：外层 IntrinsicHeight 量到的品牌区最小高度不再是
    // 内容自然高度，页面内容略超一屏时由 FittedBox 等比缩小品牌区，而不是整页出现滚动。
    // 实际布局时 Expanded 给的紧约束优先，品牌区仍会撑满剩余空间。
    return ConstrainedBox(
      // 高度帽：品牌区最多占多高（Expanded 空间富余时按此渲染，不足时 FittedBox 再等比缩小）。
      // 原 96 会把整块（logo+字标+slogan，自然高度约 220）压到 0.44 倍，logo 显得过小、留白过多
      constraints: BoxConstraints(maxHeight: compact ? 122 : 170),
      child: Align(
        alignment: const Alignment(0, -0.1),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 4, 24, compact ? 12 : 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // logo + 扁平插画装饰层（文件夹 / 文档 / 图片 / 云，见 _BrandScene）
                _buildLogo(compact: compact),
                SizedBox(height: compact ? 8 : 10),
                // 字标：Qian 墨色 + Clouds 品牌蓝（数字/拉丁专用字体）
                Text.rich(
                  TextSpan(
                    text: 'Qian',
                    children: const [
                      TextSpan(text: 'Clouds', style: TextStyle(color: AppColors.primary)),
                    ],
                    style: AppText.num(
                      compact ? 28 : 32,
                      color: _titleInk,
                      weight: FontWeight.w700,
                      height: 1.15,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                SizedBox(height: compact ? 6 : 8),
                Text(
                  '让多云数据更安全、更自由',
                  style: TextStyle(
                    fontSize: compact ? 13 : 13.5,
                    height: 1.3,
                    color: AppColors.textSub,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// logo 及扁平插画装饰层：居中柔光圆晕打底，[_BrandScene] 以 logo 为中心铺在其后。
  /// 插画层用 Positioned 溢出本区域绘制（不参与布局），随 FittedBox 与 logo 同步缩放。
  static Widget _buildLogo({required bool compact}) {
    final w = compact ? 148.0 : 176.0;
    final h = compact ? 104.0 : 124.0;
    final glow = (compact ? 112.0 : 132.0);
    final k = compact ? 0.84 : 1.0;
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: w / 2 - _BrandScene.origin.dx * k,
            top: h / 2 - _BrandScene.origin.dy * k,
            width: _BrandScene.canvas.width * k,
            height: _BrandScene.canvas.height * k,
            child: const FittedBox(child: _BrandScene()),
          ),
          // 柔光圆晕：与顶部氛围光同色系，把 logo 托起来
          Container(
            width: glow,
            height: glow,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppColors.primary.withValues(alpha: 0.07),
                  AppColors.primary.withValues(alpha: 0),
                ],
              ),
            ),
          ),
          // 半透明 logo：色彩融入浅蓝氛围底，避免色块过重显得生硬
          Opacity(
            opacity: 0.82,
            child: Image.asset(
              'assets/images/logo0.png',
              width: compact ? 84 : 104,
              fit: BoxFit.contain,
            ),
          ),
        ],
      ),
    );
  }
}

// ============ 品牌区背景：扁平几何插画 ============

/// 品牌区背景插画：用几件「网盘里的东西」交代产品是做什么的，风格取扁平几何 ——
/// 纯色色块、圆角、微倾斜，不用描边线条和光效。
///
/// 构成（logo 左右各一组，大小错落）：
/// - 左：文件夹（双层蓝色块）+ 左上一张图片卡（白底，山形与一颗柠绿色太阳）
/// - 右：文档（白底折角 + 三行文字条），右下角挂「已同步」对勾角标；右上一朵白色小云
/// - 一颗柠绿圆点提亮
///
/// 整层是 logo 的陪衬：插画色块整体降到 [_artOpacity] 透明度、尺寸收到 [_artScale]，
/// 保证任何元素的面积与浓度都明显低于主体 logo。
/// 各元素以不同相位缓慢上下浮动（±2.5px，7 秒一周期）；系统开启「减弱动态效果」时静止。
/// 所有元素都落在 logo 中心上方 100px 以内、左右 160px 以内，不会进入状态栏，
/// 也避开了左上角返回按钮。
class _BrandScene extends StatefulWidget {
  const _BrandScene();

  /// 画布尺寸与 logo 中心在画布内的位置
  static const Size canvas = Size(340, 220);
  static const Offset origin = Offset(170, 112);

  /// 插画色块：整体透明度与单件缩放
  static const double _artOpacity = 0.58;
  // 仅作用于插画元素（文件夹/图片/文档/云/绿点）
  static const double _artScale = 0.6;

  /// 浮动幅度（px）
  static const double _floatAmp = 2.5;

  /// 元素在动画进度 [t]、相位 [phase] 下的纵向浮动偏移
  static double floatDy(double t, double phase) =>
      _floatAmp * math.sin((t + phase) * 2 * math.pi);

  @override
  State<_BrandScene> createState() => _BrandSceneState();
}

class _BrandSceneState extends State<_BrandScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(vsync: this, duration: const Duration(seconds: 7));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 跟随系统「减弱动态效果」：关闭时循环浮动，开启时停在初始位置
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox.fromSize(
          size: _BrandScene.canvas,
          child: Opacity(
            opacity: _BrandScene._artOpacity,
            child: CustomPaint(painter: _BrandScenePainter(_controller)),
          ),
        ),
      ),
    );
  }
}

class _BrandScenePainter extends CustomPainter {
  _BrandScenePainter(this.progress) : super(repaint: progress);

  final Animation<double> progress;

  // 色板：品牌蓝的三档浅色 + 白，柠绿只做一两处提亮
  static const Color _mid = Color(0xFF8FAEFF);
  static const Color _light = Color(0xFFB4C9FF);
  static const Color _pale = Color(0xFFD3DFFF);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(_BrandScene.origin.dx, _BrandScene.origin.dy);

    _place(canvas, const Offset(-112, -2), -10, 0.00, _folder);
    _place(canvas, const Offset(-70, -66), 8, 0.35, _picture);
    _place(canvas, const Offset(110, -26), 9, 0.55, _document);
    _place(canvas, const Offset(58, -84), 0, 0.80, _cloud);

    // 一颗柠绿圆点提亮
    _place(canvas, const Offset(-150, 42), 0, 0.20, (c) {
      c.drawCircle(Offset.zero, 4, Paint()..color = AppColors.lime);
    });
  }

  /// 在 [at]（相对 logo 中心）处以 [deg] 倾斜绘制一个元素；[phase] 错开各自的浮动节奏
  void _place(Canvas canvas, Offset at, double deg, double phase,
      void Function(Canvas) draw) {
    canvas.save();
    canvas.translate(at.dx, at.dy + _BrandScene.floatDy(progress.value, phase));
    canvas.rotate(deg * math.pi / 180);
    canvas.scale(_BrandScene._artScale);
    draw(canvas);
    canvas.restore();
  }

  /// 白色卡片下方的一层极淡投影，只为在浅底上托出边缘（仍是扁平观感）
  void _lift(Canvas canvas, RRect shape) {
    canvas.drawRRect(
      shape.shift(const Offset(0, 3)),
      Paint()
        ..color = _gradStart.withValues(alpha: 0.10)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
  }

  /// 文件夹 64×50：后片带页签（深一档），前片略矮（浅一档）
  void _folder(Canvas canvas) {
    const w = 64.0, h = 50.0;
    canvas.translate(-w / 2, -h / 2);
    final back = Path()
      ..addRRect(RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, 30, 20), const Radius.circular(7)))
      ..addRRect(RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 8, w, h - 8), const Radius.circular(9)));
    canvas.drawPath(back, Paint()..color = _mid);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 17, w, h - 17), const Radius.circular(9)),
      Paint()..color = _light,
    );
  }

  /// 文档 44×56：白底、右上折角、三行文字条，右下角「已同步」对勾角标
  void _document(Canvas canvas) {
    const w = 44.0, h = 56.0, fold = 13.0;
    canvas.translate(-w / 2, -h / 2);
    final sheet = RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, w, h), const Radius.circular(8));
    _lift(canvas, sheet);
    canvas.save();
    canvas.clipRRect(sheet);
    canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = Colors.white);
    // 折角：右上角切出一个浅蓝三角
    canvas.drawPath(
      Path()
        ..moveTo(w - fold, 0)
        ..lineTo(w, 0)
        ..lineTo(w, fold)
        ..close(),
      Paint()..color = _pale,
    );
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        const Rect.fromLTWH(w - fold, 0, fold, fold),
        bottomLeft: const Radius.circular(4),
      ),
      Paint()..color = _light,
    );
    canvas.restore();
    // 文字条：首行用深一档充当标题
    void bar(double y, double width, Color color) => canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(8, y, width, 4.5), const Radius.circular(2.25)),
          Paint()..color = color,
        );
    bar(20, 18, _mid);
    bar(30, 28, _pale);
    bar(40, 22, _pale);

    // 已同步角标：品牌蓝实心圆 + 白色对勾，白色描边把它从纸面上分离出来
    const badge = Offset(w - 1, h - 2);
    canvas.drawCircle(badge, 12.5, Paint()..color = Colors.white);
    canvas.drawCircle(badge, 10, Paint()..color = AppColors.primary);
    canvas.drawPath(
      Path()
        ..moveTo(badge.dx - 4.4, badge.dy + 0.4)
        ..lineTo(badge.dx - 1.2, badge.dy + 3.4)
        ..lineTo(badge.dx + 4.6, badge.dy - 3.2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white,
    );
  }

  /// 图片卡 40×40：白底圆角，两座山 + 一颗柠绿色太阳
  void _picture(Canvas canvas) {
    const s = 40.0;
    canvas.translate(-s / 2, -s / 2);
    final card = RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, s, s), const Radius.circular(10));
    _lift(canvas, card);
    canvas.save();
    canvas.clipRRect(card);
    canvas.drawRect(const Rect.fromLTWH(0, 0, s, s), Paint()..color = Colors.white);
    canvas.drawCircle(const Offset(28, 12), 4.5, Paint()..color = AppColors.lime);
    canvas.drawPath(
      Path()
        ..moveTo(-2, s)
        ..lineTo(13, 17)
        ..lineTo(28, s)
        ..close(),
      Paint()..color = _mid,
    );
    canvas.drawPath(
      Path()
        ..moveTo(14, s)
        ..lineTo(28, 24)
        ..lineTo(s + 2, s)
        ..close(),
      Paint()..color = _light,
    );
    canvas.restore();
  }

  /// 小云 40×24：圆角底座 + 两个圆顶，纯白色块
  void _cloud(Canvas canvas) {
    canvas.translate(-20, -12);
    final p = Paint()..color = Colors.white.withValues(alpha: 0.9);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 10, 40, 14), const Radius.circular(7)))
      ..addOval(Rect.fromCircle(center: const Offset(15, 10), radius: 9.5))
      ..addOval(Rect.fromCircle(center: const Offset(27, 12.5), radius: 7));
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_BrandScenePainter oldDelegate) =>
      oldDelegate.progress != progress;
}
