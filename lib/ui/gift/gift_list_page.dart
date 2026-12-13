/// 套餐订阅（对应 Web MineGift.vue，后端 client_gift 配置化商城）
///
/// 卡片出现/顺序/角标/主题色/划线价/上下架窗口/价格/升级抵扣预览全部由
/// `/user/client/gift/list`（ClientGiftDTO）驱动；本页只保留行为判定所需的
/// seq（PLAN_NUMBERS 静态清单）与当前订阅匹配，与 Web 端隔离方案 v1 一致。
///
/// 页面结构：套餐卡片横滑单选（PageView）→ 选中套餐权益 → 吸底订购按钮 + 协议勾选。
/// 支付：点「立即订阅」→ 建单 → 跳转订单详情页（OrderPayPage，选支付方式 + 确认支付）
/// → 支付宝 SDK 唤起 → 回查交付。微信 App 支付待开放平台资质后接入。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/order_api.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../core/track.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/tab_kit.dart';
import '../../utils/formatters.dart';
import '../order/order_pay_page.dart';

/// 在售套餐 seq → gift_number 静态号码表（对齐 Web GiftUtils.PLAN_NUMBERS）
///
/// 商城展示已由后端 client_gift 驱动，此表仅服务行为判定（当前订阅/升级目标/多份/叠加）。
/// **后端上下架/换号时须同步维护此表**；未命中的新卡 seq=''，仍可正常展示与下单。
const Map<String, String> _kPlanNumbers = {
  'a': '2312Free',
  'b': '1TB-M-2610',
  'c': '100GB-D-26102',
  'p': 'Unlimit-Forever-2609',
  'h': 'Unlimit40-Y-2610',
  'j': 'Unlimit-3M-2510',
  'k': '10-Unlimit-3M-2609',
};

/// 已下架但存量用户仍在订阅期的旧套餐（对齐 Web LEGACY_NUMBERS）
const List<String> _kLegacyNumbers = [
  '4TB-90D-Y2608', 'Unlimit-HY-2602', 'Discount-Unlimit-Y2508',
  '5TB-M-2608', '500G-31D-Y2601', 'C-Personal-5TB-Y-2607', '3000G-30D-Y2601',
  '3TB-Q-Y26072', 'Personal-Y-2607', '500GB-M-26072', '3000G-M-Y26072',
  '100GB-D-2608', 'Lite-Unlimit-3M-2608', '6000G-90D-Y2601', '6000G-M-Y26072',
  '1TB-M-2608', '1TB-M-26082', 'Unlimit-Y-2608', '10TB-Y-2607', '50TB-Y-2607', '5TB-Y-2608',
  '50GB-D-2607', 'Unlimit-Q-Y26072', '2TB-Y-2607', '6TB-Y-Y26072',
  'Unlimit-R-Y26072', 'Unlimit-Y-Y26072', 'C-Ultra-10TB-Y-2607',
  'Fast-Unlimit/3Y'
];

/// 按量购买份数上限（对齐 Web 后端 MULTI_BUY_MAX）
const int _kMultiBuyMax = 5;

/// 免费卡默认主题色（后端未配置 color 时）
const Color _kDefaultCardColor = Color(0xFF4F7FB0);

class GiftListPage extends StatefulWidget {
  const GiftListPage({super.key});

  @override
  State<GiftListPage> createState() => _GiftListPageState();
}

class _GiftListPageState extends State<GiftListPage> with WidgetsBindingObserver {
  bool _isLoggedIn = true;
  bool _loading = true;
  List<Map<String, dynamic>> _cards = [];
  int _activeIndex = 0;
  bool _isVip = false;
  String _currentGiftNumber = '';
  bool _hasCurrentPlanMatch = false;
  double _currentPlanPrice = 0;
  int _multiNum = 1;

  // 倒计时统一时间基准：新客窗口（注册 3 天）与活动卡 endTimeTs 共用
  int _nowMs = DateTime.now().millisecondsSinceEpoch;
  int? _newUserDeadline;
  Timer? _ticker;

  final PageController _pageController = PageController(viewportFraction: 0.8);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPage();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _initPage();
    }
  }

  void _initPage() {
    if (Store.getToken().isEmpty) {
      setState(() {
        _isLoggedIn = false;
        _loading = false;
      });
      return;
    }
    setState(() => _isLoggedIn = true);
    // VIP 态与当前订阅套餐取缓存用户信息（mainGift，与 mine 页同源）
    final mainGift = Store.getUserInfo()?['mainGift'];
    final gift = mainGift is Map ? mainGift : <String, dynamic>{};
    final createTimeTs = Store.getUserInfo()?['createTimeTs'];
    setState(() {
      _isVip = gift['isVip'] == true;
      _currentGiftNumber = gift['giftNumber']?.toString() ?? '';
      _newUserDeadline = createTimeTs is num
          ? createTimeTs.toInt() + 3 * 24 * 3600 * 1000
          : null;
    });
    _loadGifts();
  }

  Future<void> _loadGifts() async {
    setState(() => _loading = true);
    try {
      final list = await OrderApi.clientGiftList();
      if (!mounted) return;
      _applyGifts(list);
    } catch (_) {
      if (!mounted) return;
      // 接口失败/未就绪：商城为空（与 Web loadClientGifts 一致）
      setState(() {
        _cards = [];
        _loading = false;
      });
    }
  }

  void _applyGifts(List<dynamic> list) {
    final cards = <Map<String, dynamic>>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final card = Map<String, dynamic>.from(raw);
      // app_sort 为负值：该卡不在 App 上架，不参与排序与展示（Web 端仍按 sort 正常展示）
      final appSort = _num(card['appSort']);
      if (appSort != null && appSort < 0) continue;
      cards.add(card);
    }
    // App 端套餐排序：优先 app_sort（client_gift.appSort），缺失/全 0（旧缓存或未配置）回落 Web sort
    cards.sort((a, b) {
      final byApp = _appSortOf(a).compareTo(_appSortOf(b));
      if (byApp != 0) return byApp;
      final bySort = (_num(a['sort']) ?? 0).compareTo(_num(b['sort']) ?? 0);
      if (bySort != 0) return bySort;
      return _str(a['giftId']).compareTo(_str(b['giftId']));
    });
    // 当前套餐匹配：在售清单命中或存量旧套餐（对齐 Web hasCurrentPlanMatch）
    final hasCurrentPlanMatch = _kLegacyNumbers.contains(_currentGiftNumber) ||
        _kPlanNumbers.values.contains(_currentGiftNumber);
    // 当前卡标价（salePrice，与后端 sourcePrice 口径一致；未识别存量旧套餐按 0）
    double currentPlanPrice = 0;
    for (final c in cards) {
      if (_numberOf(c) == _currentGiftNumber && _currentGiftNumber.isNotEmpty) {
        currentPlanPrice = _parsePrice(c['salePrice']);
        break;
      }
    }
    final activeIndex = _activeIndex.clamp(0, cards.isEmpty ? 0 : cards.length - 1);
    setState(() {
      _cards = cards;
      _activeIndex = activeIndex;
      _hasCurrentPlanMatch = hasCurrentPlanMatch;
      _currentPlanPrice = currentPlanPrice;
      _loading = false;
    });
    _startTickerIfNeeded();
  }

  // ==================== 倒计时 ticker ====================

  bool get _newUserWindowActive =>
      _newUserDeadline != null && _nowMs < _newUserDeadline!;

  void _startTickerIfNeeded() {
    final hasEndCountdown = _cards.any((c) => _endRemainMs(c) > 0);
    final hasB = _cards.any((c) => _seqOf(c) == 'b');
    final need = hasEndCountdown || (_newUserWindowActive && hasB);
    if (need) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _nowMs = DateTime.now().millisecondsSinceEpoch);
        _startTickerIfNeeded();
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  int _endRemainMs(Map<String, dynamic> c) {
    final end = _num(c['endTimeTs']);
    if (end == null) return 0;
    final remain = end.toInt() - _nowMs;
    return remain < 0 ? 0 : remain;
  }

  /// 倒计时格式化：天/时/分/秒四段（对齐 Web formatRemain）
  String _fmtRemain(int ms) {
    final t = ms < 0 ? 0 : ms;
    final d = t ~/ 86400000;
    final h = (t % 86400000) ~/ 3600000;
    final m = (t % 3600000) ~/ 60000;
    final s = (t % 60000) ~/ 1000;
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${p2(d)}天${p2(h)}时${p2(m)}分${p2(s)}秒';
  }

  // ==================== client_gift 卡片字段访问器 ====================

  String _str(dynamic v) => (v ?? '').toString();

  num? _num(dynamic v) {
    if (v == null || v == '') return null;
    if (v is num) return v;
    return num.tryParse(v.toString());
  }

  /// App 端排序键：优先 appSort（client_gift.app_sort），旧缓存无该字段时回落 Web sort
  int _appSortOf(Map<String, dynamic> c) {
    final a = _num(c['appSort']);
    if (a != null) return a.toInt();
    return (_num(c['sort']) ?? 0).toInt();
  }

  double _parsePrice(dynamic v) {
    if (v is num) return v.toDouble();
    final s = _str(v).replaceAll(RegExp(r'[^\d.]'), '');
    return double.tryParse(s) ?? 0;
  }

  /// 元数值去尾零（59.00 → '59'，24.80 → '24.8'）
  String _fmtYuan(double v) {
    var s = v.toStringAsFixed(2);
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return s;
  }

  /// giftNumber 反查 seq（PLAN_NUMBERS）；未命中返回 ''
  String _seqOf(Map<String, dynamic> c) {
    final number = _numberOf(c);
    for (final entry in _kPlanNumbers.entries) {
      if (entry.value == number) return entry.key;
    }
    return '';
  }

  String _numberOf(Map<String, dynamic> c) => _str(c['giftNumber']);

  bool _isCurrent(Map<String, dynamic> c) =>
      _isVip && _currentGiftNumber.isNotEmpty && _numberOf(c) == _currentGiftNumber;

  /// 主题色（client_gift.color #RRGGBB，未配置回落默认色）
  Color _cardColor(Map<String, dynamic> c) {
    var hex = _str(c['color']).trim();
    if (hex.startsWith('#')) hex = hex.substring(1);
    if (hex.length == 6) hex = 'FF$hex';
    final v = int.tryParse(hex, radix: 16);
    return v == null ? _kDefaultCardColor : Color(v);
  }

  /// 配额展示（giftAddSize 字节：-1=无限；对齐 Web fmtSize：≥1TB 用 TB，否则 GB）
  ///
  /// [times] 为购买份数：按量卡在权益栏展示「单份配额 × 份数」的总配额。
  String _sizeOf(Map<String, dynamic> c, {int times = 1}) {
    final unit = _num(c['giftAddSize']);
    if (unit == null) return '';
    if (unit == -1) return '无限';
    if (unit <= 0) return '';
    final size = unit * times;
    final tb = size / 1024 / 1024 / 1024 / 1024;
    if (tb >= 1) return '${_fmtYuan(double.parse(tb.toStringAsFixed(2)))}TB';
    return '${(size / 1024 / 1024 / 1024).round()}GB';
  }

  /// 选中卡当前生效的购买份数（仅展示份数步进的按量卡取 _multiNum，其余恒为 1）
  int _activeTimes(Map<String, dynamic> c) =>
      _multiStepperVisible(c) ? _multiNum : 1;

  /// 有效期文案（免费卡固定「每月」；超 10 年视为终身；整年按年显示）
  String _timeOf(Map<String, dynamic> c) {
    if (_seqOf(c) == 'a') return '每月';
    final days = _num(c['giftAddTime']);
    if (days == null) return '';
    final d = days.toInt();
    if (Formatters.isLifetimeDays(d)) return '终身';
    if (d > 0 && d % 365 == 0) return '${d ~/ 365}年';
    if (d > 0 && d % 30 == 0) return '${d ~/ 30}个月';
    return '$d天';
  }

  /// 配额周期短称（卡内配额大字「配额/周期」形式用）：月/季/半年/年/终身/天，
  /// 有限与无限卡统一（如 1TB/月、无限/年、无限/季、100GB/天）。
  String _periodUnitOf(Map<String, dynamic> c) {
    if (_seqOf(c) == 'a') return '月';
    final days = _num(c['giftAddTime']);
    if (days == null) return '';
    final d = days.toInt();
    if (Formatters.isLifetimeDays(d)) return '终身';
    if (d > 0 && d % 365 == 0) {
      final y = d ~/ 365;
      return y == 1 ? '年' : '$y年';
    }
    if (d > 0 && d % 30 == 0) {
      final m = d ~/ 30;
      if (m == 12) return '年';
      if (m == 6) return '半年';
      if (m == 3) return '季';
      if (m == 1) return '月';
      return '$m个月';
    }
    return '天';
  }

  /// 最高速度（client_gift.speed 原样透传，未配置回落 bandWidth MB）
  String _speedOf(Map<String, dynamic> c) {
    final speed = _str(c['speed']).trim();
    if (speed.isNotEmpty) return speed;
    final bw = _num(c['bandWidth']);
    return bw == null ? '' : '${bw.toInt()}MB';
  }

  /// 实售价（新客窗口内 deep，否则 sale）
  String _priceText(Map<String, dynamic> c) {
    final newUser = c['newUserPrice'] == true;
    final deep = _str(c['deepSalePrice']);
    final sale = _str(c['salePrice']);
    return '¥${newUser && deep.isNotEmpty ? deep : sale}';
  }

  /// 划线价展示判定（对齐 Web showOriginalPrice）
  bool _showOriginal(Map<String, dynamic> c) {
    if (c['newUserPrice'] == true && _str(c['deepSalePrice']).isNotEmpty) {
      return _str(c['salePrice']).isNotEmpty;
    }
    final original = _str(c['originalPrice']);
    if (original.isEmpty) return false;
    return _parsePrice(original) != _parsePrice(c['salePrice']);
  }

  String _originalText(Map<String, dynamic> c) {
    if (c['newUserPrice'] == true && _str(c['deepSalePrice']).isNotEmpty) {
      return '¥${_str(c['salePrice'])}';
    }
    return '¥${_str(c['originalPrice'])}';
  }

  /// 卡实售价（数值）：新客窗口内 deep，否则 sale
  double _planPrice(Map<String, dynamic> c) {
    final newUser = c['newUserPrice'] == true;
    final deep = _str(c['deepSalePrice']);
    return _parsePrice(newUser && deep.isNotEmpty ? deep : c['salePrice']);
  }

  bool _isUpgradeTarget(Map<String, dynamic> c) =>
      _planPrice(c) > _currentPlanPrice;

  /// 补差价展示（对齐 Web upgradeEntry）：VIP + 当前套餐可识别 + 目标价更高 + 后端已下发 credit/diff
  Map<String, String>? _upgradeEntry(Map<String, dynamic> c) {
    if (!(_isVip && _hasCurrentPlanMatch && _isUpgradeTarget(c))) return null;
    final credit = _str(c['credit']);
    final diff = _str(c['diff']);
    if (credit.isEmpty || diff.isEmpty) return null;
    return {'credit': credit, 'diff': diff};
  }

  /// 按量直购入口（仅 b 卡）：b 在期订阅者（叠加购买）或未命中当前套餐的用户
  bool _multiBuyVisible(Map<String, dynamic> c) {
    if (_seqOf(c) != 'b') return false;
    return _isCurrent(c) || !(_isVip && _hasCurrentPlanMatch);
  }

  /// 份数控件展示（b 卡直购/叠加人群或升级目标）
  bool _multiStepperVisible(Map<String, dynamic> c) =>
      _seqOf(c) == 'b' && (_multiBuyVisible(c) || _upgradeEntry(c) != null);

  double _multiUnitPrice(Map<String, dynamic> c) => _planPrice(c);

  double _multiOriginalUnit(Map<String, dynamic> c) {
    final newUser = c['newUserPrice'] == true;
    final original = _str(c['originalPrice']);
    final unit = newUser ? _str(c['salePrice']) : (original.isNotEmpty ? original : _str(c['salePrice']));
    return _parsePrice(unit);
  }

  String _multiPriceText(Map<String, dynamic> c) =>
      _fmtYuan(_multiNum * _multiUnitPrice(c));

  String _multiOriginalText(Map<String, dynamic> c) =>
      _fmtYuan(_multiNum * _multiOriginalUnit(c));

  /// 升级模式 N 份实时差价：diff(N) = 单份diff + (N-1)×单份目标价(credit+diff)
  String _multiUpgradeDiffText(Map<String, dynamic> c) {
    final entry = _upgradeEntry(c);
    if (entry == null) return '';
    final unitDiff = double.tryParse(entry['diff']!) ?? 0;
    if (_multiNum <= 1) return entry['diff']!;
    final unitTarget = unitDiff + (double.tryParse(entry['credit']!) ?? 0);
    return _fmtYuan(unitDiff + (_multiNum - 1) * unitTarget);
  }

  void _multiStep(int delta) {
    final next = _multiNum + delta;
    if (next < 1 || next > _kMultiBuyMax) return;
    setState(() => _multiNum = next);
  }

  // ==================== 订购态（对齐 Web 按钮分支） ====================

  ({String text, bool enabled, String kind}) _orderMode(Map<String, dynamic>? c) {
    if (c == null) return (text: '立即订阅', enabled: false, kind: 'none');
    final seq = _seqOf(c);
    if (_isCurrent(c)) {
      // b 卡在期订阅：开放叠加购买（复用按量链路）
      if (seq == 'b') return (text: '叠加购买', enabled: true, kind: 'multi');
      return (text: '当前订阅', enabled: false, kind: 'current');
    }
    // 免费卡免费用户即当前订阅；付费用户无需订购（￥0 不提供下单）
    if (seq == 'a') return (text: '无需订购', enabled: false, kind: 'free');
    if (_isVip && _hasCurrentPlanMatch && _isUpgradeTarget(c)) {
      return (text: '升级订阅', enabled: true, kind: 'upgrade');
    }
    if (_isVip && _hasCurrentPlanMatch) {
      return (text: '无需订购', enabled: false, kind: 'free');
    }
    if (_multiBuyVisible(c)) return (text: '立即订阅', enabled: true, kind: 'multi');
    return (text: '立即订阅', enabled: true, kind: 'normal');
  }

  /// 建单 → 进入订单详情页（选支付方式 + 勾选协议 + 确认支付）→ 回查交付 → 刷新
  /// （对齐 Web MineOrderV2 流程；协议勾选已迁至订单详情页底部）
  Future<void> _handleOrder() async {
    if (Store.getToken().isEmpty) {
      await Navigator.pushNamed(context, '/login');
      _initPage();
      return;
    }
    if (_cards.isEmpty) return;
    final card = _cards[_activeIndex];
    final mode = _orderMode(card);
    if (!mode.enabled) return;

    final giftId = _str(card['giftId']);
    final giftNumber = _numberOf(card);
    final giftName = _str(card['giftName']);
    if (giftId.isEmpty) {
      Toast.show('套餐信息异常，请稍后重试');
      return;
    }

    // 1) 服务端建单（金额/权益以服务端 order 为准，客户端不可篡改）
    dynamic orderData;
    try {
      if (mode.kind == 'upgrade') {
        final res = await OrderApi.mpUpgradeOrder(
          giftId,
          multiNum: _seqOf(card) == 'b' ? _multiNum : 1,
        );
        orderData = res.data;
      } else {
        final isMulti = mode.kind == 'multi';
        orderData = await OrderApi.createOrder(
          giftId,
          giftName,
          giftNumber,
          multiNum: isMulti ? _multiNum : 0,
          multiPrice: 0,
        );
      }
    } catch (_) {
      return; // ApiClient 已 toast
    }
    if (!mounted) return;
    if (orderData is! Map) {
      Toast.show('下单失败，请稍后重试');
      return;
    }
    final orderId = _str(orderData['id']);
    if (orderId.isEmpty) {
      Toast.show('下单失败，请稍后重试');
      return;
    }

    // 2) 零元升级单：后端建单即 SUCCESS 并同步交付权益，无支付环节
    final payMoney = double.tryParse(_str(orderData['payMoney'])) ?? 0;
    final isUpgradeOrder = orderData['creditPrice'] != null;
    if (isUpgradeOrder && payMoney <= 0) {
      Track.event('订单-零元升级确认', {
        'giftId': giftId,
        'credit': orderData['creditPrice'],
      });
      Toast.show('升级成功');
      _initPage();
      return;
    }

    // 3) 进入订单详情页：选择支付方式 → 点击「确认支付」才真正拉起支付 SDK
    final success = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => OrderPayPage(
          order: Map<String, dynamic>.from(orderData as Map),
          isUpgrade: isUpgradeOrder,
        ),
      ),
    );
    if (!mounted) return;
    if (success == true) {
      Toast.show('支付成功');
      _initPage();
    }
  }

  // ==================== 视图 ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(title: const Text('套餐订阅')),
      body: !_isLoggedIn ? _buildLoginCard() : _buildBody(),
      bottomNavigationBar: _isLoggedIn && _cards.isNotEmpty ? _buildOrderBar() : null,
    );
  }

  Widget _buildLoginCard() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.card_membership, size: 56, color: AppColors.border),
          const SizedBox(height: 12),
          const Text('登录后即可查看套餐并订阅',
              style: TextStyle(fontSize: 14, color: AppColors.textWeak)),
          const SizedBox(height: 16),
          SizedBox(
            width: 160,
            child: PrimaryButton(
              text: '去登录',
              height: 38,
              onTap: () async {
                await Navigator.pushNamed(context, '/login');
                _initPage();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _cards.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    if (_cards.isEmpty) {
      return const Center(
        child: Text('暂无可订阅套餐', style: TextStyle(fontSize: 14, color: AppColors.textWeak)),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _buildCards(),
        const SizedBox(height: 14),
        _buildBenefitCard(),
        const SizedBox(height: 12),
        _buildSupplementCard(),
        const SizedBox(height: 12),
      ],
    );
  }

  /// 套餐补充说明（固定文案，小字弱色）：配额口径与传输通道说明
  Widget _buildSupplementCard() {
    const items = [
      '1. 所有套餐提供的配额均用于传输、同步等功能的云端离线传输，消耗比例为1：1文件大小，即成功传输1GB文件消耗1GB配额',
      '2. 本产品是先下载后上传，无法为云盘普通用户提供高速下载，提供的云端传输通道均受限于云盘账号自身的下载权益',
    ];
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(kTabCardRadius),
        boxShadow: kTabSoftShadow,
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('套餐补充说明',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kTabInk)),
          const SizedBox(height: 10),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                item,
                style: const TextStyle(
                    fontSize: 11.5, height: 1.6, color: AppColors.textWeak),
              ),
            ),
        ],
      ),
    );
  }

  /// 套餐卡片横滑（client_gift 顺序即后端 sort；b 卡头部为份数步进控件）
  Widget _buildCards() {
    return Column(
      children: [
        // 紧凑卡高随选中卡自适应：带限时促销条的卡多一行，切换时高度平滑过渡，
        // 无促销的卡不会因为同排有促销卡而留白
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: _cardHeight(_cards[_activeIndex]),
          child: PageView.builder(
            controller: _pageController,
            itemCount: _cards.length,
            onPageChanged: (i) => setState(() => _activeIndex = i),
            itemBuilder: (_, i) {
              final card = _cards[i];
              return GestureDetector(
                onTap: () {
                  if (i == _activeIndex) return;
                  _pageController.animateToPage(
                    i,
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.ease,
                  );
                },
                // 每张卡按自身高度布局（两侧露出的邻卡若更高，超出部分由 PageView 裁掉）
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: _cardHeight(card),
                  maxHeight: _cardHeight(card),
                  child: _buildCard(card, active: i == _activeIndex),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < _cards.length; i++)
              Container(
                width: i == _activeIndex ? 14 : 5,
                height: 5,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: i == _activeIndex ? AppColors.primary : AppColors.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// 促销倒计时剩余毫秒：b 卡新客窗口优先，其次活动卡 endTimeTs；无促销为 0
  int _promoRemainMs(Map<String, dynamic> card) {
    if (_seqOf(card) == 'b' && _newUserWindowActive && _newUserDeadline != null) {
      return _newUserDeadline! - _nowMs;
    }
    return _endRemainMs(card);
  }

  /// 卡片高度（含外边距）：统一取「含限时促销条」档位，保证同排各卡高度一致；
  /// 无促销条的卡多余高度由 Spacer 吸收（促销条到期消失时高度不变、不留白跳变）
  double _cardHeight(Map<String, dynamic> card) => 186;

  /// 套餐卡片（紧凑版，对齐 Tab 页设计语言）：
  /// 头部图标 + 名称/副标题 + 角标 →（弹性留白）→ 配额大字（按量卡右侧带份数步进）
  /// →（弹性留白）→ 价格 → 限时促销条。配额大字垂直居中于头部与价格之间，
  /// 留白上下均分，避免堆在中部。
  /// 选中态：主题色描边 + 彩色投影；非选中：轻微缩小，突出当前卡。
  Widget _buildCard(Map<String, dynamic> card, {required bool active}) {
    final color = _cardColor(card);
    final current = _isCurrent(card);
    final badge = current ? '当前订阅' : _str(card['badge']);
    final name = _str(card['giftName']);
    final subtitle = _str(card['subtitle']);
    final stepperVisible = _multiStepperVisible(card);
    final upgrade = _upgradeEntry(card);
    final multiBuy = _multiBuyVisible(card);
    final promoRemain = _promoRemainMs(card);

    return AnimatedScale(
      scale: active ? 1 : 0.94,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        margin: const EdgeInsets.fromLTRB(6, 4, 6, 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? color.withValues(alpha: 0.55) : AppColors.border,
            width: active ? 1.5 : 1,
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: color.withValues(alpha: 0.18),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ]
              : kTabSoftShadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // 右上角主题色弱光斑，只做点缀
            Positioned(
              right: -34,
              top: -46,
              child: Container(
                width: 116,
                height: 116,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.10),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 头部：图标底座 + 名称 + 角标
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(Icons.workspace_premium_rounded, size: 18, color: color),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15.5,
                                height: 1.25,
                                fontWeight: FontWeight.w800,
                                color: kTabInk,
                              ),
                            ),
                            if (subtitle.isNotEmpty)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11, height: 1.3, color: AppColors.textWeak),
                              ),
                          ],
                        ),
                      ),
                      if (badge.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        _buildBadge(badge, color, solid: current),
                      ],
                    ],
                  ),
                  const Spacer(),
                  _buildSizeRow(card, color, stepper: stepperVisible),
                  const Spacer(),
                  _buildPriceLine(card, multiBuy: multiBuy, upgrade: upgrade),
                  if (promoRemain > 0) ...[
                    const SizedBox(height: 6),
                    _buildPromoBar(promoRemain),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 角标：主题色渐变实心胶囊 + 白色加粗文案 + 前置图标 + 同色投影，醒目突出；
  /// 当前订阅带对勾徽章，营销角标带火焰图标
  Widget _buildBadge(String text, Color color, {required bool solid}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, Color.lerp(color, Colors.black, 0.22)!],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.35),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            solid ? Icons.verified_rounded : Icons.local_fire_department_rounded,
            size: 12,
            color: Colors.white,
          ),
          const SizedBox(width: 3),
          Text(
            text,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  /// 配额行：前缀小字「云端配额」+「数值/周期」大字（1TB/月、无限/年、100GB/天…，
  /// 按量卡随份数步进联动）；按量卡右侧为胶囊月数步进（− N +），N 同时联动
  /// 卡内配额大字、价格与下方权益栏的总配额。
  Widget _buildSizeRow(Map<String, dynamic> card, Color color, {required bool stepper}) {
    final unit = _periodUnitOf(card);
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          // 窄屏下大字等比缩小而不截断
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  const Text(
                    '云端配额',
                    style: TextStyle(fontSize: 11.5, color: AppColors.textWeak),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    // 配额大字随步进联动：1 月 → 1TB，2 月 → 2TB…
                    _sizeOf(card, times: stepper ? _multiNum : 1),
                    style: TextStyle(
                      fontSize: 28,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: color,
                    ),
                  ),
                  if (unit.isNotEmpty) ...[
                    Text(
                      '/$unit',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (stepper) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _stepBtn(Icons.remove_rounded, color,
                      _multiNum > 1 ? () => _multiStep(-1) : null),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 36),
                    child: Text(
                      '$_multiNum',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: kTabInk,
                      ),
                    ),
                  ),
                  _stepBtn(Icons.add_rounded, color,
                      _multiNum < _kMultiBuyMax ? () => _multiStep(1) : null),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 步进按钮：28 白底圆形；到达上下限（onTap 为 null）时置灰
  Widget _stepBtn(IconData icon, Color color, VoidCallback? onTap) {
    return Material(
      color: onTap == null ? Colors.white.withValues(alpha: 0.55) : Colors.white,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 28,
          height: 28,
          child: Icon(icon, size: 16, color: onTap == null ? AppColors.btnDisabled : color),
        ),
      ),
    );
  }

  /// 最高通过速度说明（文案对齐 Web MineGift speedDesc tooltip，逐字一致）
  Future<void> _showSpeedDesc() async {
    await showConfirm(
      context,
      title: '最高通过速度',
      content: '最高通过速度：指的是在传输过程中,本平台提供的传输峰值带宽，'
          '实际速度由源云盘官方账号是否具备高速下载权益、当前传输队列中的实际文件大小、'
          '源端和目标云存储厂商服务器稳定性、网络波动影响等多种因素决定，'
          '不提供任何绕过官方权益加速的方式。',
    );
  }

  /// 价格区：按量/升级/普通三种展示（对齐 Web plan-price 三分支）
  Widget _buildPriceLine(Map<String, dynamic> card,
      {required bool multiBuy, required Map<String, String>? upgrade}) {
    String? original;
    String main;
    if (multiBuy) {
      original = _showOriginal(card) ? '¥${_multiOriginalText(card)}' : null;
      main = '¥${_multiPriceText(card)}';
    } else if (upgrade != null) {
      final multi = _multiStepperVisible(card) && _multiNum > 1;
      original = multi ? '¥${_multiOriginalText(card)}' : _priceText(card);
      main = '¥${multi ? _multiUpgradeDiffText(card) : upgrade['diff']}';
    } else {
      original = _showOriginal(card) ? _originalText(card) : null;
      main = _priceText(card);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        if (original != null) ...[
          Text(
            original,
            style: const TextStyle(
                fontSize: 11, color: AppColors.textWeak, decoration: TextDecoration.lineThrough),
          ),
          const SizedBox(width: 6),
        ],
        Text(
          main,
          style: const TextStyle(
              fontSize: 20, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.danger),
        ),
        if (upgrade != null || multiBuy) ...[
          const SizedBox(width: 4),
          Text(
            upgrade != null ? '升级补差' : '按量',
            style: const TextStyle(fontSize: 10, color: AppColors.textWeak),
          ),
        ],
      ],
    );
  }

  /// 限时促销条：红色浅底胶囊，左对齐（与价格同一视线）
  Widget _buildPromoBar(int remainMs) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.timer_outlined, size: 12, color: AppColors.danger),
            const SizedBox(width: 4),
            // 窄屏/大字号下等比缩小，不溢出
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '限时优惠 剩余 ${_fmtRemain(remainMs)}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 选中套餐权益（后端 ext 即该套餐完整权益清单）。
  /// 首行为三项指标：配额 / 最高通过速度（带说明弹窗）/ 有效期，下方为 ext 权益清单。
  Widget _buildBenefitCard() {
    final selected = _cards[_activeIndex];
    final benefits = _extOf(selected);
    // 按量卡份数联动：总配额 = 单份配额 × 份数
    final times = _activeTimes(selected);
    final speed = _speedOf(selected);
    final color = _cardColor(selected);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(kTabCardRadius),
        boxShadow: kTabSoftShadow,
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  // 随选中卡联动，如「无限年卡套餐权益」
                  '${_str(selected['giftName'])}套餐权益',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700, color: kTabInk),
                ),
              ),
              if (times > 1)
                Text(
                  // 单月配额 × 购买月数，如「1TB × 3 /月」
                  '${_sizeOf(selected)} × $times /月',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _buildValueItem(
                _sizeOf(selected, times: times),
                times > 1 ? '总配额' : '配额',
                highlight: times > 1 ? color : null,
              ),
              const SizedBox(width: 8),
              _buildValueItem(
                speed.isEmpty ? '-' : '$speed/s',
                '最高通过速度',
                onInfo: _showSpeedDesc,
              ),
              const SizedBox(width: 8),
              _buildValueItem(_timeOf(selected), '有效期'),
            ],
          ),
          const SizedBox(height: 14),
          if (benefits.isEmpty)
            const Text('暂无权益说明',
                style: TextStyle(fontSize: 12, color: AppColors.textWeak))
          else
            _buildBenefitList(benefits),
        ],
      ),
    );
  }

  List<String> _extOf(Map<String, dynamic>? c) {
    if (c == null) return const [];
    final ext = c['ext'];
    if (ext is! List) return const [];
    return ext.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
  }

  Widget _buildBenefitList(List<String> items) {
    // 单列排版：每条权益独占一行，文案过长时自动换行；
    // 条目间以细分隔线分隔，形成清单结构（不加底层面板，保持权益卡本身的白底）
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          _buildBenefitItem(items[i]),
          if (i != items.length - 1)
            const Divider(height: 1, thickness: 0.6, color: AppColors.border),
        ],
      ],
    );
  }

  /// 单条权益：主色浅底圆形对勾徽标 + 文案（整行宽度，自然换行）
  Widget _buildBenefitItem(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 18,
            height: 18,
            margin: const EdgeInsets.only(top: 1),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.10),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_rounded, size: 12, color: AppColors.primary),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSub),
            ),
          ),
        ],
      ),
    );
  }

  /// 权益数值格；[highlight] 非空时（按量多份）用主题色浅底强调，数值变化带淡入过渡；
  /// [onInfo] 非空时数值后跟 info 小图标（点击弹说明）
  Widget _buildValueItem(String num, String label, {Color? highlight, VoidCallback? onInfo}) {
    return Expanded(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: highlight == null ? AppColors.fill : highlight.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Text(num,
                        key: ValueKey(num),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: highlight ?? kTabInk)),
                  ),
                ),
                if (onInfo != null) ...[
                  const SizedBox(width: 2),
                  // 扩大点按热区
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onInfo,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: const Icon(
                        Icons.info_outline_rounded,
                        size: 13,
                        color: AppColors.textWeak,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 3),
            Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textWeak)),
          ],
        ),
      ),
    );
  }

  /// 吸底订购栏：按钮文案/可用态由选中卡订购态决定 + 协议勾选
  Widget _buildOrderBar() {
    final card = _cards.isNotEmpty ? _cards[_activeIndex] : null;
    final mode = _orderMode(card);
    return Container(
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: SizedBox(
            width: double.infinity,
            child: PrimaryButton(
              text: mode.text,
              // 无需订购/当前订阅/免费卡：置灰且不可点击
              enabled: mode.enabled,
              onTap: mode.enabled ? _handleOrder : null,
            ),
          ),
        ),
      ),
    );
  }

}
