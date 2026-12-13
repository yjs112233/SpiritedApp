/// 找回密码页（对应 Web qianclouds pages/login.js 的 forgot 视图，仅邮箱账号）
///
/// 验证与设置新密码同页一步完成：邮箱 → 邮箱验证码（4 位）→
/// 新密码（8~20 位，两次一致）→ 提交后先 forgot_verify 换 verifiedKey（5 分钟有效），
/// 再 forgot_reset 落库，成功返回登录页。
/// 发码无无人机验证（与 Web 一致）；账号不存在时后端静默 ok（防枚举），
/// 前端统一提示「验证码已发送至目标邮箱」。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/user_api.dart';
import '../../core/http_client.dart';
import '../../core/track.dart';
import '../../theme.dart';
import 'login_page.dart';

class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _rePasswordCtrl = TextEditingController();

  bool _pwdVisible = false;
  bool _rePwdVisible = false;
  bool _submitting = false;
  int _countdown = 0;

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

  // ============ 发送邮箱验证码 ============

  Future<void> _sendEmailCode() async {
    if (_countdown > 0) return;
    final email = _emailCtrl.text.trim();
    if (!_emailRe.hasMatch(email)) {
      Toast.show('无效的邮箱');
      return;
    }
    FocusScope.of(context).unfocus();
    try {
      await UserApi.forgotSendCode(email);
      if (!mounted) return;
      // 账号不存在时后端静默 ok（防枚举），统一模糊提示
      Toast.show('验证码已发送至目标邮箱');
      _startCountdown();
    } catch (_) {
      // http_client 已 toast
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

  // ============ 提交重置 ============

  Future<void> _confirmReset() async {
    if (_submitting) return;
    final email = _emailCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final password = _passwordCtrl.text;
    final rePassword = _rePasswordCtrl.text;
    if (!_emailRe.hasMatch(email)) {
      Toast.show('无效的邮箱');
      return;
    }
    // 后端邮箱验证码为 4 位
    if (code.length != 4) {
      Toast.show('验证码不正确');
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
      // 第一步：校验验证码换取 verifiedKey（5 分钟有效）
      final verify = await UserApi.forgotVerify(email, code);
      final verifiedKey = verify.data;
      if (verifiedKey is! String || verifiedKey.isEmpty || verifiedKey == 'null') {
        Toast.show('验证失败，请重试');
        setState(() => _submitting = false);
        return;
      }
      // 第二步：verifiedKey 重置密码
      await UserApi.forgotReset(email, password, verifiedKey);
      if (!mounted) return;
      Track.event('账户-重置密码成功');
      Toast.show('密码重置成功，请使用新密码登录');
      Navigator.pop(context);
    } catch (_) {
      // 验证码错误/verifiedKey 过期等由 http_client toast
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
                        Expanded(
                            child: LoginBackdrop.buildBrandZone(compact: true)),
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
              const Text('找回密码',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMain)),
              const SizedBox(height: 6),
              const Text('仅支持邮箱账号通过邮箱验证码找回',
                  style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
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
                      maxLength: 4,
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
                hint: '新密码（8 到 20 位）',
                icon: Icons.lock_outline,
                obscure: !_pwdVisible,
                suffix: _eyeButton(_pwdVisible,
                    () => setState(() => _pwdVisible = !_pwdVisible)),
              ),
              const SizedBox(height: 14),
              _field(
                controller: _rePasswordCtrl,
                hint: '确认新密码',
                icon: Icons.lock_outline,
                obscure: !_rePwdVisible,
                suffix: _eyeButton(_rePwdVisible,
                    () => setState(() => _rePwdVisible = !_rePwdVisible)),
              ),
              const SizedBox(height: 20),
              GradientButton(
                text: '重置密码',
                enabled: !_submitting,
                onTap: _confirmReset,
              ),
              const SizedBox(height: 14),
              Center(
                child: GestureDetector(
                  onTap: () => Navigator.pop(context),
                  behavior: HitTestBehavior.opaque,
                  child: const Text(
                    '返回登录',
                    style: TextStyle(fontSize: 13, color: AppColors.primary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _eyeButton(bool visible, VoidCallback onTap) {
    return IconButton(
      icon: Icon(
        visible ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        size: 18,
        color: AppColors.textWeak,
      ),
      onPressed: onTap,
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
