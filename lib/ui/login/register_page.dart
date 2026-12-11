/// 注册页（对应 Web qianclouds pages/login.js 的 signup 注册视图）
///
/// 流程与 Web 端一致：邮箱 → 点选文字人机验证 → 邮箱验证码 →
/// 设置密码（8~20 位，两次一致）→ 注册成功即自动登录进入应用壳。
/// Web 端发码走滑块 auth，App 端走 AJ-Captcha 点选 captchaToken（后端双通道）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/user_api.dart';
import '../../core/app_state.dart';
import '../../core/events.dart';
import '../../core/http_client.dart';
import '../../theme.dart';
import '../../widgets/click_captcha_sheet.dart';
import '../shell.dart';
import 'login_page.dart';

class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key});

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _rePasswordCtrl = TextEditingController();

  bool _pwdVisible = false;
  bool _rePwdVisible = false;
  bool _submitting = false;
  int _countdown = 0;
  bool _agreed = false;

  static final _emailRe =
      RegExp(r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$');

  @override
  void dispose() {
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    _passwordCtrl.dispose();
    _rePasswordCtrl.dispose();
    super.dispose();
  }

  // ============ 协议 ============

  void _toggleAgree() => setState(() => _agreed = !_agreed);

  /// 与登录页同款：未勾选时首次点击自动勾选（本次不提交）
  bool _ensureAgreed() {
    if (_agreed) return true;
    setState(() => _agreed = true);
    Toast.show('已同意协议，请再次点击注册');
    return false;
  }

  Future<void> _viewAgreement() async {
    final agreed = await Navigator.pushNamed(context, '/agreement',
        arguments: {'showAgree': true});
    if (agreed == true && mounted) {
      setState(() => _agreed = true);
    }
  }

  // ============ 发送邮箱验证码 ============

  /// 先弹点选验证码面板，点对后携 captchaToken 发送邮箱验证码
  Future<void> _sendEmailCode() async {
    if (_countdown > 0) return;
    final email = _emailCtrl.text.trim();
    if (!_emailRe.hasMatch(email)) {
      Toast.show('无效的邮箱');
      return;
    }
    FocusScope.of(context).unfocus();
    final captchaToken = await showClickCaptchaSheet(context);
    if (captchaToken == null || !mounted) return;
    try {
      await UserApi.sendSignUpEmailCode(email, captchaToken);
      if (!mounted) return;
      Toast.show('验证码已发送，请查收邮箱');
      _startCountdown();
    } catch (_) {
      // 发码失败（http_client 已 toast），下次需重新点选
    }
  }

  void _startCountdown() {
    setState(() => _countdown = 59);
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted) return false;
      setState(() => _countdown -= 1);
      return _countdown > 0;
    });
  }

  // ============ 提交注册 ============

  Future<void> _confirmSignUp() async {
    if (_submitting) return;
    if (!_ensureAgreed()) return;
    final email = _emailCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final password = _passwordCtrl.text;
    final rePassword = _rePasswordCtrl.text;
    if (!_emailRe.hasMatch(email)) {
      Toast.show('无效的邮箱');
      return;
    }
    if (code.isEmpty) {
      Toast.show('请输入邮箱验证码');
      return;
    }
    if (password.length < 8 || password.length > 20) {
      Toast.show('密码为 8 到 20 位');
      return;
    }
    if (password != rePassword) {
      Toast.show('两次密码不一致');
      return;
    }

    setState(() => _submitting = true);
    try {
      await UserApi.signUp(email, code, password);
      if (!mounted) return;
      try {
        await context.read<AppState>().onLoginSuccess();
      } catch (_) {}
      if (!mounted) return;
      Toast.show('注册成功');
      // 注册即登录：清空路由栈进入应用壳（云存储 Tab）
      UiEvents.switchTab(0);
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ShellPage()),
        (route) => false,
      );
    } catch (_) {
      if (mounted) setState(() => _submitting = false);
    }
  }

  // ============ 布局 ============

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          Positioned.fill(child: LoginBackdrop.buildBackground()),
          SafeArea(
            // 顶部留白由 LoginBackdrop.buildTopBar 负责（轨道装饰需延伸进状态栏区域）
            top: false,
            child: LayoutBuilder(
              builder: (ctx, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LoginBackdrop.buildTopBar(context),
                        Expanded(child: LoginBackdrop.buildBrandZone(compact: true)),
                        _buildFormZone(),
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

  Widget _buildFormZone() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 22),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF4C7DFF).withValues(alpha: 0.12),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('快速注册',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMain)),
              const SizedBox(height: 20),
              _field(
                controller: _emailCtrl,
                hint: '请输入邮箱',
                icon: Icons.mail_outline,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      controller: _codeCtrl,
                      hint: '邮箱验证码',
                      icon: Icons.mark_email_read_outlined,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      formatters: [FilteringTextInputFormatter.digitsOnly],
                    ),
                  ),
                  const SizedBox(width: 12),
                  _sendCodeButton(),
                ],
              ),
              const SizedBox(height: 14),
              _field(
                controller: _passwordCtrl,
                hint: '密码（8 到 20 位）',
                icon: Icons.lock_outline,
                obscure: !_pwdVisible,
                suffix: IconButton(
                  icon: Icon(
                    _pwdVisible
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: AppColors.textWeak,
                  ),
                  onPressed: () => setState(() => _pwdVisible = !_pwdVisible),
                ),
              ),
              const SizedBox(height: 14),
              _field(
                controller: _rePasswordCtrl,
                hint: '确认密码',
                icon: Icons.lock_outline,
                obscure: !_rePwdVisible,
                suffix: IconButton(
                  icon: Icon(
                    _rePwdVisible
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: AppColors.textWeak,
                  ),
                  onPressed: () =>
                      setState(() => _rePwdVisible = !_rePwdVisible),
                ),
              ),
              const SizedBox(height: 14),
              _buildAgreement(),
              const SizedBox(height: 20),
              GradientButton(
                text: '注 册',
                enabled: !_submitting,
                onTap: _confirmSignUp,
              ),
              const SizedBox(height: 14),
              Center(
                child: GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: const Text(
                    '已有账号？返回登录',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.primary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sendCodeButton() {
    final busy = _countdown > 0;
    return GestureDetector(
      onTap: busy ? null : _sendEmailCode,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: busy ? const Color(0xFFF0F2F8) : AppColors.primaryLight,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: Text(
            _countdown > 0 ? '${_countdown}s后重发' : '获取验证码',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: busy ? AppColors.textWeak : AppColors.primary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAgreement() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          GestureDetector(
            onTap: _toggleAgree,
            child: Icon(
              _agreed ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 16,
              color: _agreed ? AppColors.primary : AppColors.textWeak,
            ),
          ),
          const SizedBox(width: 5),
          const Text('我已阅读并同意', style: TextStyle(fontSize: 11, color: AppColors.textWeak)),
          GestureDetector(
            onTap: _viewAgreement,
            child: const Text(
              '《用户协议》',
              style: TextStyle(fontSize: 11, color: AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    IconData? icon,
    Widget? suffix,
    TextInputType? keyboardType,
    int? maxLength,
    List<TextInputFormatter>? formatters,
    bool obscure = false,
  }) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c, width: w),
        );
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      maxLength: maxLength,
      inputFormatters: formatters,
      style: const TextStyle(fontSize: 15, color: AppColors.textMain),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 14, color: AppColors.textWeak),
        filled: true,
        fillColor: Colors.white,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
        prefixIcon:
            icon == null ? null : Icon(icon, size: 20, color: AppColors.textWeak),
        prefixIconConstraints:
            const BoxConstraints(minWidth: 44, minHeight: 20),
        suffixIcon: suffix,
        counterText: '',
        enabledBorder: border(const Color(0xFFE4E9F4)),
        focusedBorder: border(AppColors.primary, 1.2),
      ),
    );
  }
}
