/// 订单与支付 API（对应 MP api/order.js）
///
/// 支付留桩说明：小程序虚拟支付（mpCreateOrder/mpPayParams + wx.requestVirtualPayment）
/// 与 App 端微信支付（需微信开放平台 AppID + 商户号 App 支付权限）链路不同，
/// 待用户提供开放平台资质后接入；订单创建/查询/列表接口可正常使用。
library;

import '../core/http_client.dart';

class OrderApi {
  OrderApi._();
  static final ApiClient _req = ApiClient.instance;

  /// 创建订单（Web 同款）
  /// giftNumber 为字符串套餐号（如 1TB-M-2610），与后端 create 的 String 参数一致
  static Future<dynamic> createOrder(dynamic giftId, String giftName, String giftNumber,
      {int multiNum = 0, int multiPrice = 0}) async {
    final result = await _req.postForm('/user/order/create', {
      'giftId': giftId,
      'giftNumber': giftNumber,
      'giftName': giftName,
      'multiNum': multiNum,
      'multiPrice': multiPrice,
    });
    return result.data;
  }

  /// 检查订单支付状态
  static Future<dynamic> checkOrder(String orderId) async {
    final result = await _req.postForm('/user/order/check', {'orderId': orderId});
    return result.data;
  }

  /// 获取订单列表
  static Future<List<dynamic>> getOrderList() async {
    final result = await _req.get('/user/order/list');
    return (result.data as List?)?.toList() ?? [];
  }

  // ==================== 套餐 ====================

  /// 套餐商城配置卡（Web/App 共用 client_gift 渠道视图）：
  /// 出现/顺序/角标/主题色/划线价/上下架窗口/价格元字符串/升级抵扣预览全部后端配置驱动
  static Future<List<dynamic>> clientGiftList() async {
    final result = await _req.get('/user/client/gift/list');
    if (result.data is List) return (result.data as List).toList();
    return [];
  }

  /// 套餐列表（按用户身份计算新客价，MP 小程序通道，Web/App 商城已改用 clientGiftList）
  static Future<ApiResult> mpGiftList() {
    return _req.get('/user/mp/gift/list');
  }

  /// 下单（按分列价格建单）
  static Future<ApiResult> mpCreateOrder(dynamic giftId) {
    return _req.postForm('/user/mp/order/create', {'giftId': giftId});
  }

  /// 升级订阅（已有 VIP 按差价建单，复用 Web 同款接口）
  /// multiNum：b 卡升级份数（后端按份叠加差价/配额；未传默认 1，须放在 giftId 之后保持 X-IDE 签名顺序）
  static Future<ApiResult> mpUpgradeOrder(dynamic giftId, {int multiNum = 1}) {
    return _req.postForm('/user/order/upgrade', {'giftId': giftId, 'multiNum': multiNum});
  }

  /// 升级抵扣预览（只读不建单）：ids=逗号分隔 giftId
  static Future<ApiResult> upgradeCredit(String ids) {
    return _req.get('/user/order/upgrade/credit?ids=$ids');
  }

  /// 支付结果核查（已支付则补发权益）
  static Future<ApiResult> mpCheckOrder(String orderId) {
    return _req.postForm('/user/mp/order/check', {'orderId': orderId});
  }

  // ==================== 支付 ====================

  /// App 支付宝支付：后端返回 orderStr（data.orderStr），交由客户端支付宝 SDK 唤起
  /// 支付结果以异步回调 + 主动回查（checkOrder）为准
  static Future<ApiResult> alipayApp(String orderId, String giftName) {
    return _req.postForm('/user/order/alipay/app', {
      'orderId': orderId,
      'giftName': giftName,
    });
  }

  // App 端微信支付待接入：
  //  1. 微信开放平台（open.weixin.qq.com）移动应用审核通过，拿到 AppID
  //  2. 微信支付商户号开通 APP 支付权限
  //  3. 后端返回 App 支付签名参数（partnerId/prepayId/nonceStr/sign）
  //  4. fluwx SDK 唤起支付
  // 注：release 仍用 debug keystore 签名，微信开放平台注册前须换正式签名。
}
