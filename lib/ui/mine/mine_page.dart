/// 我的（对应 MP pages/mine/mine，Tab4）
///
/// 蓝底用户卡（头像/昵称/VIP 皇冠/账号/配额条）+ 功能菜单
/// （套餐订阅/我的订单/意见反馈或工单/账户设置）。
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../api/user_api.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';

class MinePage extends StatefulWidget {
  const MinePage({super.key});

  @override
  State<MinePage> createState() => _MinePageState();
}

class _MinePageState extends State<MinePage> with WidgetsBindingObserver {
  Map<String, dynamic>? _userInfo;
  bool _isLoggedIn = false;
  bool _isVip = false;
  int _trafficPercent = 0;
  String _usedTraffic = '';
  String _totalTraffic = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadUserInfo();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 对应 MP onShow：切回前台刷新（登录/退出可能在别处完成）
    if (state == AppLifecycleState.resumed) {
      _loadUserInfo();
    }
  }

  Future<void> _loadUserInfo() async {
    final cached = Store.getUserInfo();
    if (cached != null) {
      _applyUserInfo(cached);
    }
    if (Store.getToken().isEmpty) {
      if (mounted) {
        setState(() => _isLoggedIn = false);
      }
      return;
    }
    try {
      final info = await UserApi.getUserInfo();
      if (info != null && mounted) {
        _applyUserInfo(info);
      }
    } catch (_) {}
  }

  /// 应用用户信息（并写缓存，编辑资料页等同源）
  void _applyUserInfo(Map<String, dynamic> info) {
    Store.saveUserInfo(info);
    final isUnlimited = info['totalTraffic'] == -1;
    final percent = Formatters.computeTrafficPercent(
      info['usedTraffic'] ?? 0,
      info['totalTraffic'] ?? 0,
    );
    // 与 Web MineHome 一致：isVip 嵌套在 mainGift
    final mainGift = info['mainGift'];
    final gift = mainGift is Map ? mainGift : <String, dynamic>{};
    final isLifetime = Formatters.isLifetimeEndTime(gift['giftEndTime']?.toString());

    setState(() {
      _userInfo = info;
      _isLoggedIn = true;
      _isVip = gift['isVip'] == true;
      _trafficPercent = percent;
      _usedTraffic = Formatters.formatFileSize(info['usedTraffic'], 1);
      _totalTraffic = isUnlimited
          ? (isLifetime ? '终身无限' : '无限')
          : Formatters.formatFileSize(info['totalTraffic'], 1);
    });
  }

  /// 头像地址解析：http 链接直显；base64（可带 data: 前缀）解码为内存图；
  /// 解析失败返回 null 回退默认头像
  ImageProvider? _avatarProvider(String? headImage) {
    final s = headImage?.trim() ?? '';
    if (s.isEmpty) return null;
    if (s.startsWith('http://') || s.startsWith('https://')) return NetworkImage(s);
    var b64 = s;
    if (s.startsWith('data:')) {
      final comma = s.indexOf(',');
      if (comma != -1) b64 = s.substring(comma + 1);
    }
    try {
      return MemoryImage(base64Decode(b64));
    } catch (_) {
      return null;
    }
  }

  // ==================== 交互 ====================

  Future<void> _goLogin() async {
    await Navigator.pushNamed(context, '/login');
    _loadUserInfo();
  }

  Future<void> _openEditProfile() async {
    if (!_isLoggedIn) return;
    await Navigator.pushNamed(context, '/mine/edit');
    _loadUserInfo();
  }

  Future<void> _goGifts() async {
    await Navigator.pushNamed(context, '/gift/list');
    _loadUserInfo();
  }

  Future<void> _goOrders() async {
    await Navigator.pushNamed(context, '/order/list');
  }

  Future<void> _goAccount() async {
    await Navigator.pushNamed(context, '/mine/account');
    _loadUserInfo();
  }

  /// 意见反馈（免费用户）/ 提交工单（VIP，接口与 Web HelpDialog 一致）
  Future<void> _handleFeedback() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_isVip ? '提交工单' : '意见反馈',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 4,
          maxLength: _isVip ? 500 : null,
          decoration: InputDecoration(
            hintText: _isVip ? '请描述您遇到的问题...' : '请输入您的反馈...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: AppColors.textWeak)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('提交', style: TextStyle(color: AppColors.primary)),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    final content = controller.text.trim();
    if (content.isEmpty) return;
    try {
      if (_isVip) {
        // 工单 contact 必填：绑定手机号 → 账号 → App 用户
        final info = _userInfo ?? <String, dynamic>{};
        final contact = (info['phone'] ?? info['account'] ?? 'App用户').toString();
        await UserApi.submitTicket(content, contact);
      } else {
        await UserApi.saveMessage(content);
      }
      if (mounted) Toast.show('提交成功');
    } catch (e) {
      if (mounted) Toast.show(e is ApiException ? e.message : '提交失败');
    }
  }

  // ==================== 视图 ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 顶部页头，与「云存储 / 传输 / 同步」保持一致的大标题风格；
            // 右侧仅保留功能性「账户设置」入口，未登录态为「登录」
            PageHeader(
              title: '我的',
              actions: _isLoggedIn
                  ? [
                      RoundIconButton(
                        icon: Icons.settings_outlined,
                        tooltip: '账户设置',
                        filled: true,
                        onTap: _goAccount,
                      ),
                    ]
                  : [
                      RoundIconButton(
                        icon: Icons.login_rounded,
                        tooltip: '登录',
                        filled: true,
                        onTap: _goLogin,
                      ),
                    ],
            ),
            _buildUserCard(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  _buildMenuSection([
                    _MenuItem(Icons.card_giftcard, AppColors.primary, '套餐订阅', _goGifts),
                    if (_isLoggedIn)
                      _MenuItem(Icons.receipt_long, AppColors.success, '我的订单', _goOrders),
                    _MenuItem(Icons.feedback, AppColors.warning,
                        _isVip ? '提交工单' : '意见反馈', _handleFeedback),
                  ]),
                  if (_isLoggedIn) ...[
                    const SizedBox(height: 12),
                    _buildMenuSection([
                      _MenuItem(Icons.manage_accounts, const Color(0xFF7C4DFF),
                          '账户设置', _goAccount),
                    ]),
                  ],
                  const SizedBox(height: 24),
                  const Center(
                    child: Text('QianClouds v1.0.0',
                        style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 顶部用户 hero（品牌渐变 + 光斑/高光，方形平铺无圆角）：
  /// 高度刻意做到约 165~170px，与「云存储」页顶部的「已用空间」概览卡齐平，
  /// 两页视觉节奏一致；内部含头像 / 名称 + VIP 徽标 / 账号 / 流量配额区。
  Widget _buildUserCard() {
    return Container(
      clipBehavior: Clip.hardEdge,
      decoration: const BoxDecoration(
        // 品牌渐变与「云存储」概览卡同源（_brandGradient）；整块方形背景，无圆角/投影
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF6C96FF), Color(0xFF3F63F0)],
        ),
      ),
      child: Stack(
        children: [
          // 右上柔光斑
          Positioned(right: -46, top: -64, child: _glow(180, 0.10)),
          // 左下柔光斑
          Positioned(right: 48, bottom: -96, child: _glow(160, 0.06)),
          // 斜向高光
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Colors.white.withValues(alpha: 0.10), Colors.transparent],
                  stops: const [0.0, 0.6],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
            child: _isLoggedIn && _userInfo != null
                ? _buildUserCardBody()
                : _buildGuestCardBody(),
          ),
        ],
      ),
    );
  }

  /// 登录态 hero 内容：头像行 + 配额区
  Widget _buildUserCardBody() {
    final nickname = (_userInfo?['nickname']?.toString() ?? '').isNotEmpty
        ? _userInfo!['nickname'].toString()
        : '未设置昵称';
    final account = _userInfo?['account']?.toString() ?? '';
    // 头像：有图则只显示图；无图才回退人形占位（避免人形盖在头像图上）
    final avatar = _avatarProvider(_userInfo?['headImage']?.toString());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            GestureDetector(
              onTap: _openEditProfile,
              child: Stack(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: Colors.white.withValues(alpha: 0.24),
                    backgroundImage: avatar,
                    onBackgroundImageError: (_, __) {},
                    child: avatar == null
                        ? const Icon(Icons.person, size: 32, color: Colors.white70)
                        : null,
                  ),
                  // 相机角标（编辑头像）
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.primary, width: 1),
                      ),
                      child: const Icon(Icons.photo_camera,
                          size: 12, color: AppColors.primary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: GestureDetector(
                onTap: _openEditProfile,
                behavior: HitTestBehavior.opaque,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: Colors.white),
                          ),
                        ),
                        if (_isVip) ...[
                          const SizedBox(width: 8),
                          _buildVipPill(),
                        ],
                      ],
                    ),
                    if (account.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        account,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12, color: Colors.white.withValues(alpha: 0.72)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _openEditProfile,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.edit_outlined,
                    size: 17, color: Colors.white.withValues(alpha: 0.82)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _buildQuotaBlock(),
      ],
    );
  }

  /// 未登录 hero 内容：结构与登录态对齐，保持相同高度不跳动
  Widget _buildGuestCardBody() {
    return GestureDetector(
      onTap: _goLogin,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 28,
                backgroundColor: Colors.white24,
                child: Icon(Icons.person, size: 32, color: Colors.white70),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text('点击登录',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: Colors.white)),
                    SizedBox(height: 5),
                    Text('登录后可管理云存储与流量',
                        style: TextStyle(fontSize: 12, color: Colors.white70)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right,
                  size: 20, color: Colors.white.withValues(alpha: 0.82)),
            ],
          ),
          const SizedBox(height: 16),
          // 占位配额区（中性态）：仅保留进度条 + 提示行，高度与登录态一致
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 8,
              child: LinearProgressIndicator(
                value: 0,
                minHeight: 8,
                backgroundColor: Colors.white.withValues(alpha: 0.22),
                valueColor: AlwaysStoppedAnimation(Colors.white.withValues(alpha: 0.5)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('登录后查看',
              style: TextStyle(
                  fontSize: 12, color: Colors.white.withValues(alpha: 0.72))),
        ],
      ),
    );
  }

  /// 流量配额区：进度条 + 已用与总量（去掉「流量配额 / 已用%」文字标签）
  Widget _buildQuotaBlock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 8,
            child: LinearProgressIndicator(
              value: (_trafficPercent / 100).clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: Colors.white.withValues(alpha: 0.22),
              valueColor: const AlwaysStoppedAnimation(Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '$_usedTraffic / $_totalTraffic',
          style: TextStyle(
              fontSize: 12, color: Colors.white.withValues(alpha: 0.82)),
        ),
      ],
    );
  }

  /// VIP 金色徽标
  Widget _buildVipPill() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFFFFE08A), Color(0xFFFFC740)]),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Icon(Icons.workspace_premium, size: 12, color: Color(0xFF7A4E00)),
          SizedBox(width: 3),
          Text('VIP',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF7A4E00),
                  letterSpacing: 0.3)),
        ],
      ),
    );
  }

  /// 背景柔光斑
  Widget _glow(double size, double alpha) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: alpha),
      ),
    );
  }

  Widget _buildMenuSection(List<_MenuItem> items) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        // 与顶部 hero 呼应：统一的柔和投影，卡片层次一致
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1F3A8A).withValues(alpha: 0.05),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 62, color: AppColors.border.withValues(alpha:0.6)),
            _buildMenuRow(items[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildMenuRow(_MenuItem item) {
    return InkWell(
      onTap: item.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: item.color.withValues(alpha:0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(item.icon, size: 17, color: item.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(item.title,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textMain)),
            ),
            const Icon(Icons.chevron_right, size: 18, color: AppColors.textWeak),
          ],
        ),
      ),
    );
  }
}

class _MenuItem {
  const _MenuItem(this.icon, this.color, this.title, this.onTap);

  final IconData icon;
  final Color color;
  final String title;
  final VoidCallback onTap;
}
