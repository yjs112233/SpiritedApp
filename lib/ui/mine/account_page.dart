/// 账户设置（对应 MP pages/mine/account，Web MineHome.vue + BindPhone/UpdatePassword）
///
/// 昵称/手机号展示与修改（底部弹层）+ 修改密码 + 注销账号（需填原因）+ 退出登录。
/// 换绑手机号只验证新号码短信码（对齐 Web/后端，无旧号验证、无图形验证码）；
/// 修改密码仅旧密码方式（初始密码账户 isInitPwd 时隐藏旧密码框）。
/// 退出/注销成功后清缓存返回，「我的」页刷新即切未登录视图。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/user_api.dart';
import '../../core/app_state.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../core/track.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  String _nickname = '';
  String _phone = '';

  /// 是否系统初始密码账户（true 时修改密码隐藏旧密码框，后端忽略 oldPassword）
  bool _isInitPwd = false;

  @override
  void initState() {
    super.initState();
    final info = Store.getUserInfo();
    if (info != null) {
      _nickname = info['nickname']?.toString() ?? '';
      _phone = info['phone']?.toString() ?? '';
      _isInitPwd = info['isInitPwd'] == true;
    } else if (Store.getToken().isNotEmpty) {
      // 缓存缺失时兜底拉取
      UserApi.getUserInfo().then((fresh) {
        if (!mounted || fresh == null) return;
        setState(() {
          _nickname = fresh['nickname']?.toString() ?? '';
          _phone = fresh['phone']?.toString() ?? '';
          _isInitPwd = fresh['isInitPwd'] == true;
        });
      }).catchError((_) {});
    }
  }

  /// 弹层修改成功后：刷新用户信息（缓存优先 + /user/info 覆盖），再回读缓存更新本页
  Future<void> _refreshAfterChange() async {
    try {
      await context.read<AppState>().refresh();
    } catch (_) {}
    if (!mounted) return;
    final info = Store.getUserInfo();
    if (info == null) return;
    setState(() {
      _nickname = info['nickname']?.toString() ?? _nickname;
      _phone = info['phone']?.toString() ?? _phone;
      _isInitPwd = info['isInitPwd'] == true;
    });
  }

  Future<void> _handleLogout() async {
    final ok = await showConfirm(
      context,
      title: '退出登录',
      content: '确定要退出登录吗？',
      confirmText: '退出',
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await UserApi.signOut();
    } catch (_) {
      // 忽略退出接口错误（signOut 内部已清缓存）
    }
    if (!mounted) return;
    // 复位全局登录态（清 userInfo 并广播，「我的」等页立即切未登录视图）
    context.read<AppState>().onLoggedOut();
    // 清空路由栈直接回登录页（与网关 401 跳转同款语义）
    Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
    Toast.show('已退出');
  }

  Future<void> _openDelUserDialog() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('注销账号', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '注销后账户数据将被删除且无法恢复，请谨慎操作',
              style: TextStyle(fontSize: 13, color: AppColors.textSub),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: '请填写注销原因',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: AppColors.textWeak)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认注销', style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    final reason = controller.text.trim();
    if (reason.isEmpty) {
      Toast.show('请填写注销原因');
      return;
    }
    try {
      await UserApi.delUser(reason);
      if (!mounted) return;
      Track.event('账户-注销账户');
      Toast.show('感谢支持！Bye');
      Navigator.pop(context);
    } catch (_) {
      if (mounted) Toast.show('注销失败');
    }
  }

  // ==================== 修改昵称 / 换绑手机号 / 修改密码 ====================

  Future<void> _openNicknameSheet() async {
    final ok = await showAppSheet<bool>(
      context,
      title: '修改昵称',
      builder: (_) => _NicknameSheet(initial: _nickname),
    );
    if (ok == true) await _refreshAfterChange();
  }

  Future<void> _openPhoneSheet() async {
    final ok = await showAppSheet<bool>(
      context,
      title: _phone.isEmpty ? '绑定手机号' : '换绑手机号',
      builder: (_) => _PhoneSheet(currentPhone: _phone),
    );
    if (ok == true) await _refreshAfterChange();
  }

  Future<void> _openPasswordSheet() async {
    // 缓存缺 isInitPwd 时兜底拉取，保证「初始密码账户隐藏旧密码框」判断准确
    var initPwd = _isInitPwd;
    final cached = Store.getUserInfo();
    if ((cached == null || !cached.containsKey('isInitPwd')) &&
        Store.getToken().isNotEmpty) {
      try {
        final fresh = await UserApi.getUserInfo();
        if (fresh != null) initPwd = fresh['isInitPwd'] == true;
      } catch (_) {}
      if (!mounted) return;
    }
    final ok = await showAppSheet<bool>(
      context,
      title: '修改密码',
      builder: (_) => _PasswordSheet(isInitPwd: initPwd),
    );
    if (ok == true) await _refreshAfterChange();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(title: const Text('账户设置')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        _buildInfoRow('昵称', _nickname, onTap: _openNicknameSheet),
                        Divider(height: 1, indent: 16, color: AppColors.border.withValues(alpha:0.6)),
                        _buildInfoRow('电话', _phone.isNotEmpty ? _phone : '未绑定',
                            onTap: _openPhoneSheet),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // 修改密码
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _openPasswordSheet,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text('修改密码',
                                  style: TextStyle(fontSize: 15, color: AppColors.textMain)),
                            ),
                            Icon(Icons.chevron_right, size: 18, color: AppColors.textWeak),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // 版本信息（当前版本 + 检查更新 + 历史版本日志）
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.pushNamed(context, '/mine/version'),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text('版本信息',
                                  style: TextStyle(fontSize: 15, color: AppColors.textMain)),
                            ),
                            Icon(Icons.chevron_right, size: 18, color: AppColors.textWeak),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  // 注销账号
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _openDelUserDialog,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        child: Row(
                          children: [
                            Icon(Icons.person_remove_outlined, size: 18, color: AppColors.textMain),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text('注销账号',
                                  style: TextStyle(fontSize: 15, color: AppColors.textMain)),
                            ),
                            Icon(Icons.chevron_right, size: 18, color: AppColors.textWeak),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 退出登录固定屏幕底部（居中带图标）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _handleLogout,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.logout_rounded, size: 18, color: AppColors.textSub),
                          SizedBox(width: 6),
                          Text('退出登录',
                              style: TextStyle(fontSize: 15, color: AppColors.textMain)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, {VoidCallback? onTap}) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 15, color: AppColors.textMain)),
          // Expanded 让值占满剩余宽度（右对齐），chevron 固定贴右，
          // 与下方「修改密码/注销账户」行的图标严格对齐
          Expanded(
            child: Text(
              value.isNotEmpty ? value : '-',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 14, color: AppColors.textSub),
            ),
          ),
          if (onTap != null)
            const Icon(Icons.chevron_right, size: 18, color: AppColors.textWeak),
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

// ==================== 底部弹层表单 ====================

/// 弹层内文本框（样式对齐 login_page._textField：圆角 12、灰底、prefixIcon）
Widget _sheetField({
  required TextEditingController controller,
  required String hint,
  IconData? icon,
  Widget? suffix,
  bool obscure = false,
  TextInputType? keyboardType,
  int? maxLength,
  List<TextInputFormatter>? formatters,
  bool autofocus = false,
}) {
  return TextField(
    controller: controller,
    autofocus: autofocus,
    obscureText: obscure,
    keyboardType: keyboardType,
    maxLength: maxLength,
    inputFormatters: formatters,
    style: const TextStyle(fontSize: 15, color: AppColors.ink),
    decoration: InputDecoration(
      hintText: hint,
      counterText: '',
      filled: true,
      fillColor: AppColors.pageBg,
      prefixIcon: icon == null ? null : Icon(icon, size: 20, color: AppColors.textWeak),
      suffixIcon: suffix,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

/// 修改昵称弹层
class _NicknameSheet extends StatefulWidget {
  const _NicknameSheet({required this.initial});

  final String initial;

  @override
  State<_NicknameSheet> createState() => _NicknameSheetState();
}

class _NicknameSheetState extends State<_NicknameSheet> {
  late final _ctrl = TextEditingController(text: widget.initial);
  bool _submitting = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final name = _ctrl.text.trim();
    if (name.isEmpty) {
      Toast.show('昵称不能为空');
      return;
    }
    setState(() => _submitting = true);
    try {
      await UserApi.resetNickname(name, showLoading: false);
      if (!mounted) return;
      Toast.show('昵称修改成功');
      Navigator.of(context).pop(true);
    } catch (_) {
      // http_client 已 toast，保持弹层打开仅复位按钮
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetField(
            controller: _ctrl,
            hint: '请输入昵称',
            icon: Icons.person_outline,
            autofocus: true,
          ),
          const SizedBox(height: 20),
          PrimaryButton(text: '保存', loading: _submitting, onTap: _submit),
        ],
      ),
    );
  }
}

/// 换绑手机号弹层：仅验证新号码短信码（对齐 Web BindPhone，无旧号验证/图形验证码）
class _PhoneSheet extends StatefulWidget {
  const _PhoneSheet({required this.currentPhone});

  /// 当前手机号（后端已脱敏，如 138****1234；空串表示未绑定）
  final String currentPhone;

  @override
  State<_PhoneSheet> createState() => _PhoneSheetState();
}

class _PhoneSheetState extends State<_PhoneSheet> {
  final _phoneCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  int _countdown = 0;
  bool _sending = false;
  bool _submitting = false;

  /// 对齐 Web BindPhone 正则与后端 SMSSender 校验
  static final _phoneRe = RegExp(r'^1[3-9]\d{9}$');

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_countdown > 0 || _sending) return;
    final phone = _phoneCtrl.text.trim();
    if (!_phoneRe.hasMatch(phone)) {
      Toast.show('无效的手机号码');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      await UserApi.sendSmsCode(phone, showLoading: false);
      if (!mounted) return;
      Toast.show('验证码已发送');
      _startCountdown();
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
    setState(() => _submitting = true);
    try {
      await UserApi.resetPhone(phone, code, showLoading: false);
      if (!mounted) return;
      Track.event('账户-绑定手机成功');
      Toast.show('手机号绑定成功');
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final counting = _countdown > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.currentPhone.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text('当前号码：${widget.currentPhone}',
                  style: const TextStyle(fontSize: 13, color: AppColors.textSub)),
            ),
          _sheetField(
            controller: _phoneCtrl,
            hint: '请输入新手机号',
            icon: Icons.phone_iphone_outlined,
            keyboardType: TextInputType.phone,
            maxLength: 11,
            formatters: [FilteringTextInputFormatter.digitsOnly],
            autofocus: true,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _sheetField(
                  controller: _codeCtrl,
                  hint: '验证码',
                  icon: Icons.sms_outlined,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  formatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 118,
                height: 48,
                child: Material(
                  color: counting ? const Color(0xFFF0F2F8) : AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: (counting || _sending) ? null : _sendCode,
                    child: Center(
                      child: _sending
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: AppColors.primary),
                            )
                          : Text(
                              counting ? '$_countdown' 's后重发' : '获取验证码',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: counting ? AppColors.textWeak : AppColors.primary,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          PrimaryButton(text: '确认绑定', loading: _submitting, onTap: _submit),
        ],
      ),
    );
  }
}

/// 修改密码弹层（对齐 Web UpdatePassword：仅旧密码方式，明文提交）
class _PasswordSheet extends StatefulWidget {
  const _PasswordSheet({required this.isInitPwd});

  /// 初始密码账户隐藏旧密码框（后端忽略 oldPassword）
  final bool isInitPwd;

  @override
  State<_PasswordSheet> createState() => _PasswordSheetState();
}

class _PasswordSheetState extends State<_PasswordSheet> {
  final _oldCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _reCtrl = TextEditingController();
  bool _show = false;
  bool _submitting = false;

  @override
  void dispose() {
    _oldCtrl.dispose();
    _newCtrl.dispose();
    _reCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!widget.isInitPwd && _oldCtrl.text.isEmpty) {
      Toast.show('请输入旧密码');
      return;
    }
    final np = _newCtrl.text;
    if (np.length < 8 || np.length > 20) {
      Toast.show('密码长度限制在8-20位');
      return;
    }
    if (np != _reCtrl.text) {
      Toast.show('两次密码不一致');
      return;
    }
    setState(() => _submitting = true);
    try {
      await UserApi.resetPassword(
        widget.isInitPwd ? '' : _oldCtrl.text,
        np,
        showLoading: false,
      );
      if (!mounted) return;
      Track.event('账户-修改密码成功');
      Toast.show('密码修改成功');
      Navigator.of(context).pop(true);
    } catch (_) {
      // 旧密码错误等由 http_client toast（message=初始密码不正确）
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _pwdField(TextEditingController controller, String hint) => _sheetField(
        controller: controller,
        hint: hint,
        icon: Icons.lock_outline,
        obscure: !_show,
        suffix: IconButton(
          icon: Icon(
            _show ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            size: 18,
            color: AppColors.textWeak,
          ),
          onPressed: () => setState(() => _show = !_show),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.isInitPwd) ...[
            _pwdField(_oldCtrl, '输入你的旧密码'),
            const SizedBox(height: 12),
          ],
          _pwdField(_newCtrl, '输入你的新密码（8-20位）'),
          const SizedBox(height: 12),
          _pwdField(_reCtrl, '重复你的新密码'),
          const SizedBox(height: 20),
          PrimaryButton(text: '确认修改', loading: _submitting, onTap: _submit),
        ],
      ),
    );
  }
}
