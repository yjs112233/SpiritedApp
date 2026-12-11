/// 登录页 v4（2026-12-10 视觉重做，登录逻辑未变）
///
/// 布局：整页淡蓝氛围渐变 + 顶部居中柔光；品牌区居中对称（无底座悬浮 logo → QianClouds 大字标
/// → slogan），表单为白色大圆角悬浮卡片沉底。
/// 品牌区背景为「多云轨道」：以 logo 为圆心的三道渐隐细弧 + 轨道上的语义节点（云/文件夹/同步/安全）
/// + 沿弧线流动的数据光点，见 [_BrandOrbit]。
/// 卡内顺序：模式标题/说明 → 输入框 → 协议 → 主按钮 → 其他登录方式（胶囊入口）。
/// 输入框为浅灰填充无描边（聚焦主色描边），「获取验证码」内嵌在验证码输入框尾部。
/// 空间不足时品牌区 FittedBox 先等比缩小（常规屏不出现滚动），仍放不下（如键盘弹起）才整页可滚动。
///
/// - 默认手机号验证码登录（新号自动创建账户），底部「其他登录方式」切换 密码/微信
/// - 人机验证为 AJ-Captcha 点选文字：点「获取验证码」弹底部「安全验证」面板，
///   按序点对图中汉字即发码（通过后网关下发一次性 captchaToken）
/// - 密码登录：连续失败达阈值后要求点选验证（reason=maxAuthenticatedFail），
///   表单内嵌「点击完成安全验证」触发块
/// - 微信登录留桩（需微信开放平台 AppID + fluwx，待用户提供资质后接入）
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/user_api.dart';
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

class _LoginPageState extends State<LoginPage> {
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
  }

  @override
  void dispose() {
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

  // ============ 微信登录（留桩） ============

  void _handleWxLogin() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('提示'),
        content: const Text('微信登录接入中（需微信开放平台资质），请先使用短信验证码或账号密码登录'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了', style: TextStyle(color: AppColors.primary)),
          ),
        ],
      ),
    );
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
          // 顶部安全区不交给 SafeArea（由 buildTopBar 内部留白）：滚动视口从屏幕顶开始，
          // 品牌区的轨道装饰才能延伸进状态栏区域，而不被视口裁出一条硬边
          SafeArea(
            top: false,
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
                              compact: constraints.maxHeight -
                                      MediaQuery.paddingOf(ctx).top <
                                  720),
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
          hint: '密码（至少 8 位）',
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
        // 注册入口（与 Web 端密码登录视图一致）
        Center(
          child: GestureDetector(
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
              '《用户协议》',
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
  ///
  /// 页面的 SafeArea 需设 `top: false`，状态栏留白由这里补（原因见 [_BrandOrbit]）。
  static Widget buildTopBar(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).top;
    if (!Navigator.of(context).canPop()) return SizedBox(height: inset + 46);
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, inset + 6, 16, 0),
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
      constraints: const BoxConstraints(maxHeight: 96),
      child: Align(
        alignment: const Alignment(0, -0.1),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 4, 24, compact ? 12 : 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // logo + 「多云轨道」装饰层（柔光底 + 轨道/节点/流动光点）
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

  /// logo 及「多云轨道」装饰层：居中柔光圆晕打底，[_BrandOrbit] 以 logo 为圆心铺在其后。
  /// 轨道层用 Positioned 溢出本区域绘制（不参与布局），随 FittedBox 与 logo 同步缩放。
  static Widget _buildLogo({required bool compact}) {
    final w = compact ? 148.0 : 176.0;
    final h = compact ? 104.0 : 124.0;
    final glow = (compact ? 112.0 : 132.0);
    final orbit = _BrandOrbit.extent * (compact ? 0.84 : 1.0);
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: w / 2 - orbit,
            top: h / 2 - orbit,
            width: orbit * 2,
            height: orbit * 2,
            child: const FittedBox(child: _BrandOrbit()),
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

// ============ 品牌区背景：多云轨道 ============

/// 轨道上的语义节点：[ring] 轨道序号，[deg] 方位角（正上方为 0°，顺时针为正）
class _OrbitNode {
  const _OrbitNode(this.ring, this.deg, this.size, this.icon);

  final int ring;
  final double deg;
  final double size;
  final IconData icon;
}

/// 「多云轨道」装饰：把产品定位画成一张图 —— logo 是枢纽，多家网盘（节点）绕它运转，
/// 数据（光点）沿轨道在节点之间流动。
///
/// 构成（克制到三样，全部品牌蓝单色）：
/// 1. 三道同心细弧：顶部最实，向两侧渐隐，到 logo 下方完全消失，不干扰字标与表单；
/// 2. 四枚白色圆角节点：文件夹 / 云存储 / 安全 / 同步，左右错落、对角呼应；
/// 3. 两颗带拖尾的光点：外圈「文件夹 → 云」顺时针、内圈「安全 → 同步」逆时针交替滑行，
///    一去一回对应传输与同步。系统开启「减弱动态效果」时静止不画光点。
///
/// 画布固定 [extent]×2 见方，圆心即 logo 中心；由 [LoginBackdrop._buildLogo] 定位。
/// 装饰会画进状态栏区域，因此登录/注册页的 SafeArea 需 `top: false`，
/// 否则会被滚动视口在状态栏下沿裁出硬边。
class _BrandOrbit extends StatefulWidget {
  const _BrandOrbit();

  /// 画布半边长（略大于最外圈半径，两侧由屏幕边缘自然裁切）
  static const double extent = 216;

  /// 三道轨道半径（由内到外）
  static const List<double> radii = [96, 142, 206];

  // 节点方位（正上方为 0°，顺时针为正）：呈风车状错落 —— 左侧内高外低、右侧外高内低，
  // 并避开左上角返回按钮与正上方状态栏。光点的起止角与之共用。
  static const double _folderDeg = -97; // 外圈左下
  static const double _cloudDeg = 48; // 外圈右上
  static const double _shieldDeg = 100; // 内圈右下
  static const double _syncDeg = -55; // 内圈左上

  static const List<_OrbitNode> nodes = [
    _OrbitNode(1, _folderDeg, 34, Icons.folder_outlined),
    _OrbitNode(1, _cloudDeg, 34, Icons.cloud_outlined),
    _OrbitNode(0, _shieldDeg, 30, Icons.verified_user_outlined),
    _OrbitNode(0, _syncDeg, 28, Icons.sync_rounded),
  ];

  /// 方位角 → 画布坐标
  static Offset pointOn(double radius, double deg) {
    final a = deg * math.pi / 180;
    return Offset(
      extent + radius * math.sin(a),
      extent - radius * math.cos(a),
    );
  }

  @override
  State<_BrandOrbit> createState() => _BrandOrbitState();
}

class _BrandOrbitState extends State<_BrandOrbit>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(vsync: this, duration: const Duration(seconds: 8));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 跟随系统「减弱动态效果」：关闭时循环播放，开启时停住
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
    const side = _BrandOrbit.extent * 2;
    final still = MediaQuery.disableAnimationsOf(context);
    return IgnorePointer(
      child: SizedBox(
        width: side,
        height: side,
        child: Stack(
          children: [
            // 静态轨道与流动光点分层：光点每帧重绘时不连带重画轨道
            const Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(painter: _OrbitRingPainter()),
              ),
            ),
            if (!still)
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(painter: _OrbitFlowPainter(_controller)),
                ),
              ),
            for (final n in _BrandOrbit.nodes) _buildNode(n),
          ],
        ),
      ),
    );
  }

  /// 节点：白色圆角小方块（呼应 App 内的网盘图标底座）+ 品牌蓝线性图标
  Widget _buildNode(_OrbitNode n) {
    final c = _BrandOrbit.pointOn(_BrandOrbit.radii[n.ring], n.deg);
    return Positioned(
      left: c.dx - n.size / 2,
      top: c.dy - n.size / 2,
      width: n.size,
      height: n.size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(n.size * 0.34),
          boxShadow: [
            BoxShadow(
              color: _gradStart.withValues(alpha: 0.14),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Icon(
          n.icon,
          size: n.size * 0.54,
          color: AppColors.primary.withValues(alpha: 0.78),
        ),
      ),
    );
  }
}

/// 静态层：三道渐隐细弧 + 几颗远处的小星点
class _OrbitRingPainter extends CustomPainter {
  const _OrbitRingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const center = Offset(_BrandOrbit.extent, _BrandOrbit.extent);

    // 扫描渐变控制弧线显隐（0 = 三点钟方向，顺时针）：
    // 正上方最实，过水平线后迅速淡出，正下方约 120° 范围完全不画
    SweepGradient fade(double peak) => SweepGradient(
          colors: [
            AppColors.primary.withValues(alpha: peak * 0.5),
            AppColors.primary.withValues(alpha: 0),
            AppColors.primary.withValues(alpha: 0),
            AppColors.primary.withValues(alpha: peak * 0.5),
            AppColors.primary.withValues(alpha: peak),
            AppColors.primary.withValues(alpha: peak * 0.5),
          ],
          stops: const [0, 0.09, 0.41, 0.5, 0.75, 1],
        );

    // 由内到外逐圈变淡，拉开空间层次
    const peaks = [0.26, 0.20, 0.13];
    for (var i = 0; i < _BrandOrbit.radii.length; i++) {
      final rect = Rect.fromCircle(center: center, radius: _BrandOrbit.radii[i]);
      canvas.drawCircle(
        center,
        _BrandOrbit.radii[i],
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = fade(peaks[i]).createShader(rect),
      );
    }

    // 星点：轨道上尚未点亮的「更多网盘」，一实两空，位置随意不对称
    final solid = Paint()..color = AppColors.primary.withValues(alpha: 0.30);
    final hollowFill = Paint()..color = _bgTop;
    final hollow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = AppColors.primary.withValues(alpha: 0.34);
    canvas.drawCircle(_BrandOrbit.pointOn(_BrandOrbit.radii[0], 22), 2.6, solid);
    for (final p in [
      _BrandOrbit.pointOn(_BrandOrbit.radii[1], -30),
      _BrandOrbit.pointOn(_BrandOrbit.radii[2], 58),
    ]) {
      canvas.drawCircle(p, 3, hollowFill);
      canvas.drawCircle(p, 3, hollow);
    }
  }

  @override
  bool shouldRepaint(_OrbitRingPainter oldDelegate) => false;
}

/// 动态层：两颗带拖尾的数据光点，分别在外圈、内圈的两个节点之间滑行
class _OrbitFlowPainter extends CustomPainter {
  _OrbitFlowPainter(this.progress) : super(repaint: progress);

  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    // 外圈：文件夹 → 云（顺时针越过顶部，占周期前半）
    _comet(canvas,
        ring: 1, from: _BrandOrbit._folderDeg, to: _BrandOrbit._cloudDeg, p: t / 0.5);
    // 内圈：安全 → 同步（逆时针越过顶部，占周期后半），与外圈首尾相接
    _comet(canvas,
        ring: 0, from: _BrandOrbit._shieldDeg, to: _BrandOrbit._syncDeg, p: (t - 0.5) / 0.5);
  }

  /// 光点从 [from] 滑到 [to]（方位角），[p] 为 0~1 的行程，区间外不画。
  /// 起止都藏在节点背后，观感是「从一个节点出发、被另一个节点接收」。
  void _comet(
    Canvas canvas, {
    required int ring,
    required double from,
    required double to,
    required double p,
  }) {
    if (p <= 0 || p >= 1) return;
    final radius = _BrandOrbit.radii[ring];
    final dir = to > from ? 1.0 : -1.0;
    final head = from + (to - from) * Curves.easeInOut.transform(p);
    // 两端各 12% 行程淡入淡出
    final env = (math.min(p, 1 - p) / 0.12).clamp(0.0, 1.0);

    // 拖尾：18° 弧长切成小段，越靠近头部越实
    const tail = 18.0;
    const steps = 12;
    final rect = Rect.fromCircle(
      center: const Offset(_BrandOrbit.extent, _BrandOrbit.extent),
      radius: radius,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < steps; i++) {
      final k = (i + 1) / steps; // 0→尾 1→头
      final segEnd = head - dir * tail * (1 - k);
      final segStart = segEnd - dir * tail / steps;
      // 不画到起点节点之前
      if ((segStart - from) * dir < 0) continue;
      paint.color = AppColors.primary.withValues(alpha: 0.55 * k * k * env);
      canvas.drawArc(
        rect,
        (segStart - 90) * math.pi / 180,
        (segEnd - segStart) * math.pi / 180,
        false,
        paint,
      );
    }
    canvas.drawCircle(
      _BrandOrbit.pointOn(radius, head),
      2.4,
      Paint()..color = AppColors.primary.withValues(alpha: 0.85 * env),
    );
  }

  @override
  bool shouldRepaint(_OrbitFlowPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
