/// 订单详情 / 支付方式选择页（参考 Web MineOrderV2.vue 订单详情页）
///
/// 流程：套餐页「立即订阅」建单成功后跳入本页 → 展示订单详情 → 底部选择支付方式
/// （支付宝 / 微信）→ 点击「确认支付」才真正拉起支付 SDK。
///
/// 当前仅支付宝 App 支付可用：后端 `user/order/alipay/app` 返回 orderStr 交 tobias 唤起。
/// 微信 App 支付暂无后端 payApp 接口（仅有 Native/JSAPI/H5），选项展示但确认时提示暂未开放。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tobias/tobias.dart';

import '../../api/order_api.dart';
import '../../core/http_client.dart';
import '../../theme.dart';
import '../../utils/formatters.dart';
import '../../widgets/service_notes.dart';
import '../../widgets/tab_kit.dart';

class OrderPayPage extends StatefulWidget {
  const OrderPayPage({
    super.key,
    required this.order,
    required this.isUpgrade,
  });

  /// 后端返回的订单 DTO（OrderDTO）
  final Map<String, dynamic> order;

  /// 是否升级单（决定价格区是否展示抵扣明细）
  final bool isUpgrade;

  @override
  State<OrderPayPage> createState() => _OrderPayPageState();
}

class _OrderPayPageState extends State<OrderPayPage> {
  /// 支付方式：alipay | wechat
  String _payMethod = 'alipay';
  bool _paying = false;

  /// 是否已勾选同意《QianClouds服务说明》（勾选后才允许支付）
  bool _agreed = false;

  Map<String, dynamic> get _o => widget.order;

  String _s(dynamic v) => (v ?? '').toString();

  String get _orderId => _s(_o['id']);
  String get _giftName {
    final n = _s(_o['giftName']);
    return n.isEmpty ? '订单' : n;
  }

  double get _payNum => double.tryParse(_s(_o['payMoney'])) ?? 0;
  double get _creditNum => double.tryParse(_s(_o['creditPrice'])) ?? 0;
  double get _sourceNum => double.tryParse(_s(_o['sourcePrice'])) ?? 0;

  // ==================== 字段格式化 ====================

  /// 元数值去尾零（59.00 → '59'，24.80 → '24.8'）
  String _yuan(dynamic v) {
    final d = double.tryParse(_s(v));
    if (d == null) return _s(v);
    var s = d.toStringAsFixed(2);
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return s;
  }

  String _sizeText() {
    final raw = _o['giftAddSize'];
    final n = raw is num ? raw.toInt() : int.tryParse(_s(raw));
    if (n == null) return '-';
    if (n == -1) return '无限';
    if (n <= 0) return '-';
    return Formatters.formatFileSize(n);
  }

  String _timeText() {
    final raw = _o['giftAddTime'];
    final d = raw is num ? raw.toInt() : int.tryParse(_s(raw));
    if (d == null) return '-';
    if (Formatters.isLifetimeDays(d)) return '终身';
    if (d > 0 && d % 30 == 0) return '${d ~/ 30}个月';
    return '$d天';
  }

  /// 升级抵扣方式：抵扣额=源套餐标价 → 全额抵扣；否则按剩余折算
  String get _creditMode {
    if (_sourceNum > 0 && (_creditNum - _sourceNum).abs() < 0.01) return '全额抵扣';
    return '按剩余折算';
  }

  // ==================== 支付 ====================

  Future<void> _confirmPay() async {
    if (_paying) return;
    if (_payMethod == 'wechat') {
      Toast.show('微信支付暂未开放，请选择支付宝支付');
      return;
    }
    // 未勾选协议：弹出便捷确认弹窗，可「确认并支付」直接继续
    if (!_agreed) {
      final agreed = await _showAgreeDialog();
      if (agreed != true || !mounted) return;
      setState(() => _agreed = true);
    }
    if (_orderId.isEmpty) {
      Toast.show('订单异常，请重试');
      return;
    }
    setState(() => _paying = true);
    try {
      // 1) 后端本地签名 orderStr
      String orderStr = '';
      try {
        final payload = await OrderApi.alipayApp(_orderId, _giftName);
        final data = payload.data;
        if (data is Map) orderStr = _s(data['orderStr']);
      } catch (_) {
        return; // ApiClient 已 toast
      }
      if (orderStr.isEmpty) {
        Toast.show('发起支付失败，请稍后重试');
        return;
      }

      // 2) 唤起支付宝 SDK
      final resp = await _payWithAlipay(orderStr);
      if (resp == null) {
        Toast.show('支付未完成');
        return;
      }
      final status = _s(resp['resultStatus']);
      if (status == '6001') {
        Toast.show('已取消支付');
        return;
      }
      if (status != '9000') {
        Toast.show('支付未完成（$status）');
        return;
      }

      // 3) 主动回查：触发后端向支付宝核验并补发权益（异步回调之外的双保险）
      try {
        await OrderApi.checkOrder(_orderId);
      } catch (_) {}
      if (!mounted) return;
      Toast.show('支付成功');
      Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Future<Map?> _payWithAlipay(String orderStr) async {
    try {
      return await Tobias().pay(
        orderStr,
        showPayLoading: true,
        // iOS 支付宝 SDK 需 Universal Link（Android 忽略此项）
        universalLink: 'https://www.qianclouds.com/app/',
      );
    } catch (_) {
      return null;
    }
  }

  /// 未勾选协议时的便捷确认弹窗：确认返回 true 并直接继续支付
  Future<bool?> _showAgreeDialog() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('阅读并同意服务说明'),
        content: const Text(
          '为保障您的权益，请阅读并同意《QianClouds服务说明》后再进行支付。',
          style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.textSub),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: AppColors.textWeak)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认并支付',
                style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  // ==================== 视图 ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(title: const Text('订单详情')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _buildGiftCard(),
          const SizedBox(height: 12),
          // 订单金额紧跟支付方式，阅读顺序更顺
          _buildMethodCard(),
          const SizedBox(height: 12),
          _buildPriceCard(),
          const SizedBox(height: 12),
          _buildMetaCard(),
          const SizedBox(height: 16),
          // 协议勾选：订单信息下方的独立区块
          _buildAgreement(),
        ],
      ),
      bottomNavigationBar: _buildPayBar(),
    );
  }

  /// 卡片内小节标题
  Widget _cardTitle(String text) {
    return Text(
      text,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kTabInk),
    );
  }

  Future<void> _copyOrderId() async {
    if (_orderId.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _orderId));
    Toast.show('订单编号已复制');
  }

  /// 订单信息：编号（可复制）+ 创建时间
  Widget _buildMetaCard() {
    final createTime = _s(_o['createTime']);
    return TabCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle('订单信息'),
          const SizedBox(height: 12),
          _kvRow(
            '订单编号',
            _orderId.isEmpty ? '-' : _orderId,
            trailing: _orderId.isEmpty
                ? null
                : InkWell(
                    onTap: _copyOrderId,
                    borderRadius: BorderRadius.circular(8),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text('复制',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary)),
                    ),
                  ),
          ),
          const SizedBox(height: 10),
          _kvRow('创建时间', createTime.isEmpty ? '-' : createTime),
        ],
      ),
    );
  }

  Widget _kvRow(String label, String value, {Widget? trailing}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textWeak)),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSub),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 6),
          trailing,
        ],
      ],
    );
  }

  /// 套餐卡：图标底座 + 名称 + 待支付状态；下方两枚信息格
  Widget _buildGiftCard() {
    return TabCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(Icons.workspace_premium_rounded,
                    size: 21, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _giftName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700, color: kTabInk),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.isUpgrade ? '套餐升级' : '套餐订阅',
                      style: const TextStyle(fontSize: 12, color: AppColors.textWeak),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.warningSoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text('待支付',
                    style: TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.warning)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _infoItem('有效期', _timeText())),
              const SizedBox(width: 8),
              Expanded(child: _infoItem('包含配额', _sizeText())),
            ],
          ),
        ],
      ),
    );
  }

  /// 信息格：浅灰底，标签在上、数值在下（与套餐页卡片一致）
  Widget _infoItem(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textWeak)),
          const SizedBox(height: 2),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w700, color: kTabInk)),
        ],
      ),
    );
  }

  /// 金额：「¥」小、数字大，统一数字字体
  Widget _amountText(double value, {double size = 24, Color color = AppColors.danger}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text('¥', style: AppText.num(size * 0.6, color: color, weight: FontWeight.w700)),
        const SizedBox(width: 1),
        Text(_yuan(value), style: AppText.num(size, color: color, weight: FontWeight.w700)),
      ],
    );
  }

  Widget _buildPriceCard() {
    return TabCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle('费用明细'),
          const SizedBox(height: 12),
          if (widget.isUpgrade) ...[
            _priceRow('升级目标套餐', _giftName, amount: '¥${_yuan(_payNum + _creditNum)}'),
            const SizedBox(height: 10),
            _priceRow('剩余价值抵扣', _creditMode,
                amount: '-¥${_yuan(_creditNum)}', color: AppColors.success),
          ] else
            // 订单金额行不再重复展示金额（下一行「应付金额」已展示）
            _priceRow('订单金额', _giftName),
          const Divider(height: 25, color: AppColors.border),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('应付金额',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTabInk)),
              const Spacer(),
              _amountText(_payNum),
            ],
          ),
        ],
      ),
    );
  }

  Widget _priceRow(String label, String value, {String? amount, Color? color}) {
    return Row(
      children: [
        Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textWeak)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: amount == null ? TextAlign.right : TextAlign.left,
            style: TextStyle(fontSize: 13, color: color ?? AppColors.textSub),
          ),
        ),
        if (amount != null && amount.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(amount, style: AppText.num(15, color: color ?? kTabInk)),
        ],
      ],
    );
  }

  Widget _buildMethodCard() {
    return TabCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cardTitle('支付方式'),
          const SizedBox(height: 12),
          _buildMethodTile(
            key: 'alipay',
            icon: Icons.account_balance_wallet_rounded,
            color: const Color(0xFF1677FF),
            title: '支付宝',
            tag: '推荐',
          ),
          const SizedBox(height: 10),
          // 微信 App 支付后端暂未接入：置灰展示，点击只提示、不可选中
          _buildMethodTile(
            key: 'wechat',
            icon: Icons.chat_rounded,
            color: AppColors.wechat,
            title: '微信支付',
            tag: '暂未开放',
            available: false,
          ),
        ],
      ),
    );
  }

  /// 支付方式行：图标底座 + 名称 + 标签 + 单选标记
  Widget _buildMethodTile({
    required String key,
    required IconData icon,
    required Color color,
    required String title,
    required String tag,
    bool available = true,
  }) {
    final selected = available && _payMethod == key;
    final radius = BorderRadius.circular(AppDims.radiusTile);
    return Opacity(
      opacity: available ? 1 : 0.55,
      child: Material(
        color: selected ? color.withValues(alpha: 0.06) : AppColors.fill,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? color : Colors.transparent,
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _paying
              ? null
              : () {
                  if (!available) {
                    Toast.show('$title暂未开放，请使用支付宝支付');
                    return;
                  }
                  setState(() => _payMethod = key);
                },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 20, color: color),
                ),
                const SizedBox(width: 12),
                Text(title,
                    style: const TextStyle(
                        fontSize: 14.5, fontWeight: FontWeight.w600, color: kTabInk)),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: available ? color.withValues(alpha: 0.12) : Colors.white,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(tag,
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: available ? color : AppColors.textWeak)),
                ),
                const Spacer(),
                if (available)
                  Icon(
                    selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                    size: 20,
                    color: selected ? color : AppColors.btnDisabled,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 协议勾选（订单信息下的独立区块；未勾选点支付时弹便捷确认弹窗）
  Widget _buildAgreement() {
    return GestureDetector(
      onTap: _paying ? null : () => setState(() => _agreed = !_agreed),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        // 上下留白扩大点击区域（整行高度 ≥ 44）
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _agreed ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              size: 20,
              color: _agreed ? AppColors.primary : AppColors.textWeak,
            ),
            const SizedBox(width: 6),
            const Text('阅读并同意', style: TextStyle(fontSize: 13, color: AppColors.textSub)),
            GestureDetector(
              onTap: () => showServiceNotes(context),
              child: const Text('《QianClouds服务说明》',
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary)),
            ),
          ],
        ),
      ),
    );
  }

  /// 吸底支付栏：左侧应付金额，右侧确认按钮
  Widget _buildPayBar() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
          child: Row(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('应付', style: TextStyle(fontSize: 11, color: AppColors.textWeak)),
                  _amountText(_payNum, size: 22),
                ],
              ),
              const SizedBox(width: 20),
              Expanded(
                child: PrimaryButton(
                  text: _paying ? '支付中...' : '确认支付',
                  loading: _paying,
                  onTap: _confirmPay,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
