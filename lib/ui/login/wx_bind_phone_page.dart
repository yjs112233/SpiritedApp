/// 微信登录强制绑定手机号页（全屏，不可返回、无跳过）
///
/// 微信渠道账户（unionid 建户）没有手机号：不满足账号实名/找回要求，
/// 首次登录（userInfo.isFirstLogin 且 phone 为空）时强制进入本页，绑定完成才放行进壳。
/// 接口复用换绑链路：发码 POST /user/sms/bind、绑定 POST /user/info/reset/phone
/// （绑定到已有手机号账户时后端走微信合并、回发新 token，UserApi.resetPhone 已落盘）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/user_api.dart';
import '../../core/http_client.dart';
import '../../core/track.dart';
import '../../theme.dart';

class WxBindPhonePage extends StatefulWidget {
  const WxBindPhonePage({super.key});

  @override
  State<WxBindPhonePage> createState() => _WxBindPhonePageState();
}

class _WxBindPhonePageState extends State<WxBindPhonePage> {
  final _phoneCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _phoneFocus = FocusNode();
  final _codeFocus = FocusNode();

  int _countdown = 0;
  bool _sending = false;
  bool _submitting = false;

  /// 对齐 Web BindPhone 正则与后端 SMSSender 校验
  static final _phoneRe = RegExp(r'^1[3-9]\d{9}$');

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    _phoneFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_countdown > 0 || _sending) return;
    final phone = _phoneCtrl.text.trim();
    if (!_phoneRe.hasMatch(phone)) {
      Toast.show('无效的手机号码');
      return;
    }
    _phoneFocus.unfocus();
    setState(() => _sending = true);
    try {
      await UserApi.sendSmsCode(phone, showLoading: false);
      if (!mounted) return;
      Toast.show('验证码已发送');
      _startCountdown();
      _codeFocus.requestFocus();
    } catch (_) {
      // http_client 已 toast（号码被占用/网关错误）
    } finally {
      if (mounted) setState(() => _sending = false);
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

  Future<void> _submit() async {
    if (_submitting) return;
    final phone = _phoneCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    if (!_phoneRe.hasMatch(phone)) {
      Toast.show('无效的手机号码');
      return;
    }
    if (code.length != 6) {
      Toast.show('无效的验证码');
      return;
    }
    _codeFocus.unfocus();
    setState(() => _submitting = true);
    try {
      await UserApi.resetPhone(phone, code, showLoading: false);
      if (!mounted) return;
      Track.event('账户-绑定手机成功', {'from': 'wxLogin'});
      Toast.show('手机号绑定成功');
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final counting = _countdown > 0;
    return PopScope(
      // 强制绑定：不可返回、无跳过（点系统返回仅提示）
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) Toast.show('请先绑定手机号后继续使用');
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 64),
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Icon(Icons.phone_iphone_rounded,
                      size: 28, color: AppColors.primary),
                ),
                const SizedBox(height: 22),
                const Text(
                  '绑定手机号',
                  style: TextStyle(
                      fontSize: 24, height: 1.2, fontWeight: FontWeight.w700, color: AppColors.ink),
                ),
                const SizedBox(height: 10),
                const Text(
                  '为保障账号安全与找回，首次使用微信登录需绑定手机号',
                  style: TextStyle(fontSize: 13.5, height: 1.6, color: AppColors.textSub),
                ),
                const SizedBox(height: 34),
                _field(
                  controller: _phoneCtrl,
                  focusNode: _phoneFocus,
                  hint: '请输入手机号',
                  icon: Icons.phone_iphone_outlined,
                  keyboardType: TextInputType.phone,
                  maxLength: 11,
                  formatters: [FilteringTextInputFormatter.digitsOnly],
                  autofocus: true,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _field(
                        controller: _codeCtrl,
                        focusNode: _codeFocus,
                        hint: '请输入短信验证码',
                        icon: Icons.sms_outlined,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        formatters: [FilteringTextInputFormatter.digitsOnly],
                      ),
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: _sendCode,
                      child: Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: (counting || _sending)
                              ? AppColors.pageBg
                              : AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _sending
                              ? '发送中'
                              : (counting ? '$_countdown s' : '获取验证码'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: (counting || _sending)
                                ? AppColors.textWeak
                                : AppColors.primary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 30),
                PrimaryButton(
                  text: '确认绑定',
                  loading: _submitting,
                  onTap: _submit,
                ),
                const SizedBox(height: 16),
                const Text(
                  '绑定的手机号已注册过 QianClouds 时，将自动合并为同一账户',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, height: 1.5, color: AppColors.textWeak),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 输入框：浅灰填充无描边（聚焦主色描边），与登录页表单同风格
  Widget _field({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
    int? maxLength,
    List<TextInputFormatter>? formatters,
    bool autofocus = false,
  }) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      keyboardType: keyboardType,
      maxLength: maxLength,
      inputFormatters: formatters,
      style: const TextStyle(fontSize: 15, color: AppColors.ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 14, color: AppColors.textWeak),
        counterText: '',
        prefixIcon: Icon(icon, size: 20, color: AppColors.textWeak),
        filled: true,
        fillColor: AppColors.pageBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 13),
        focusedBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: AppColors.primary, width: 1.2),
          borderRadius: BorderRadius.circular(12),
        ),
        enabledBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: Colors.transparent),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }
}
