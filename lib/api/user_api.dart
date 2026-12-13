/// 用户相关 API（对应 MP api/user.js）
library;

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui';

import '../core/crypto_util.dart';
import '../core/http_client.dart';
import '../core/store.dart';
import '../utils/formatters.dart';

class UserApi {
  UserApi._();
  static final ApiClient _req = ApiClient.instance;

  /// 登录会话设备类型（写入后端 login_session.device，按操作系统细分，
  /// 区别于 Web 端的 pc/mobile）。网关 header 的 device: mobile 与此无关，保持不动。
  static String get _deviceType => Platform.isAndroid ? 'Android' : 'iOS';

  /// ==================== 点选文字验证码（AJ-Captcha clickWord） ====================
  ///
  /// 后端集成 AJ-Captcha（anji-plus）Starter 并由网关包装：
  /// - get/check 走现有 ReturnT + AES data 协议
  /// - 点选坐标用下发的一次性 secretKey 做 AES-128-ECB/PKCS7 加密（官方前端同规则）
  /// - check 通过后网关下发一次性 captchaToken（约 2 分钟有效），
  ///   由 sms/login、signin 携带做二次校验

  /// 获取点选验证码（data 为 {img, words, token, secretKey}）
  static Future<ApiResult> getCaptcha() {
    return _req.postForm('/user/captcha/get', {
      'captchaType': 'clickWord',
    }, showLoading: false);
  }

  /// 校验点选坐标（[points] 为原图像素坐标，按点击顺序）
  /// 通过时 data 为 {captchaToken}
  static Future<ApiResult> checkCaptcha(
      String token, String secretKey, List<Offset> points) {
    final pointJson = jsonEncode(points
        .map((p) => <String, dynamic>{'x': p.dx, 'y': p.dy})
        .toList());
    final encrypted = CryptoUtil.encryptAesEcb(pointJson, secretKey);
    return _req.postForm('/user/captcha/check', {
      'captchaType': 'clickWord',
      'token': token,
      'pointJson': encrypted,
    });
  }

  /// 发送登录短信验证码（App 端 2026-11-26 起改点选文字人机验证，
  /// captchaToken 由 /user/captcha/check 通过后下发）
  static Future<ApiResult> sendSmsLoginCode(
      String phoneNumber, String captchaToken) {
    return _req.postForm('/user/sms/login', {
      'phoneNumber': phoneNumber,
      'captchaToken': captchaToken,
    });
  }

  /// ==================== 邮箱注册（对应 Web qianclouds login.js 注册视图） ====================

  /// 发送注册邮箱验证码（后端双通道：App 传 captchaToken，Web 传滑块 auth）
  static Future<ApiResult> sendSignUpEmailCode(
      String email, String captchaToken) {
    return _req.postForm('/user/signup/email', {
      'email': email,
      'captchaToken': captchaToken,
    }, showLoading: false);
  }

  /// 邮箱验证码注册（成功即自动登录，返回 data=token 并保存）
  static Future<ApiResult> signUp(String email, String code, String password,
      {String inviteCode = ''}) async {
    final data = <String, dynamic>{
      'email': email,
      'verifyCode': code,
      'password': password,
      'timezone': Formatters.getTimezone(),
      'device': _deviceType,
    };
    if (inviteCode.isNotEmpty) {
      data['inviteCode'] = inviteCode;
    }
    final result = await _req.postForm('/user/signup', data);
    if (result.data is String && (result.data as String).isNotEmpty) {
      Store.saveToken(result.data as String);
    }
    return result;
  }

  /// 手机号验证码登录（新手机号自动创建账户），成功后保存 token
  static Future<ApiResult> smsLogin(String phoneNumber, String code) async {
    final result = await _req.postForm('/user/smslogin', {
      'phoneNumber': phoneNumber,
      'code': code,
      'rememberMe': true,
      'timezone': Formatters.getTimezone(),
      'device': _deviceType,
    });
    if (result.data is String && (result.data as String).isNotEmpty) {
      Store.saveToken(result.data as String);
    }
    return result;
  }

  /// 账号密码登录（账号支持手机号或邮箱，与官网同一账户体系）
  /// 连续失败达阈值后端要求点选验证码（reason=maxAuthenticatedFail）
  static Future<ApiResult> signIn(String account, String password,
      {String captchaToken = ''}) async {
    final data = <String, dynamic>{
      'account': account,
      'password': password,
      'rememberMe': true,
      'timezone': Formatters.getTimezone(),
      'device': _deviceType,
    };
    if (captchaToken.isNotEmpty) {
      data['captchaToken'] = captchaToken;
    }
    final result = await _req.postForm('/user/signin', data);
    if (result.data is String && (result.data as String).isNotEmpty) {
      Store.saveToken(result.data as String);
    }
    return result;
  }

  /// 获取用户信息（成功后写入缓存）
  static Future<Map<String, dynamic>?> getUserInfo() async {
    final result = await _req.get('/user/info');
    if (result.data is Map<String, dynamic>) {
      Store.saveUserInfo(result.data as Map<String, dynamic>);
      return result.data;
    }
    return null;
  }

  /// 退出登录
  static Future<void> signOut() async {
    try {
      await _req.postForm('/user/logout', {});
    } finally {
      await Store.clear();
    }
  }

  /// 注销账号
  static Future<void> delUser(String reason) async {
    try {
      await _req.postForm('/user/del/user', {'reason': reason});
    } finally {
      await Store.clear();
    }
  }

  /// 上传头像
  static Future<ApiResult> resetHeadimg(String filePath) {
    return _req.uploadFile('/user/info/reset/headimg', filePath, 'file');
  }

  /// 修改昵称
  static Future<ApiResult> resetNickname(String nickname,
      {bool showLoading = true}) {
    return _req.postForm('/user/info/reset/nickname', {'nickname': nickname},
        showLoading: showLoading);
  }

  /// 发送绑定手机验证码（/user/sms/bind 与 sms/login 不同，无验证码参数）
  static Future<ApiResult> sendSmsCode(String phoneNumber,
      {bool showLoading = true}) {
    return _req.postForm('/user/sms/bind', {'phoneNumber': phoneNumber},
        showLoading: showLoading);
  }

  /// 绑定手机号。正常返回 data=null；微信→手机号账户合并场景 data=新签发 token，
  /// 需落盘保持登录态（镜像 smsLogin/signIn）
  static Future<ApiResult> resetPhone(String phoneNumber, String code,
      {bool showLoading = true}) async {
    final result = await _req.postForm('/user/info/reset/phone', {
      'phoneNumber': phoneNumber,
      'code': code,
    }, showLoading: showLoading);
    if (result.data is String && (result.data as String).isNotEmpty) {
      Store.saveToken(result.data as String);
    }
    return result;
  }

  /// 修改密码（明文提交，与 Web HttpRequest.js resetPassword 一致，勿做 md5）。
  /// 初始密码账户（isInitPwd）后端忽略 oldPassword，可传空串。
  /// 键顺序 oldPassword→newPassword 与 Web 完全一致（X-IDE 以插入序拼接）
  static Future<ApiResult> resetPassword(String oldPassword, String newPassword,
      {bool showLoading = true}) {
    return _req.postForm('/user/info/reset/password', {
      'oldPassword': oldPassword,
      'newPassword': newPassword,
    }, showLoading: showLoading);
  }

  /// 留言反馈
  static Future<ApiResult> saveMessage(String message) {
    return _req.postForm('/user/message/write', {'message': message});
  }

  /// 提交工单（与 Web 端 HelpDialog 同一接口）
  static Future<ApiResult> submitTicket(String description, String contact) {
    return _req.postForm('/user/message/ticket', {
      'description': description,
      'contact': contact,
    });
  }

  /// ==================== 找回密码（仅邮箱，对应 Web login.js forgot 视图） ====================
  ///
  /// 后端 /user/password/* 三端点契约：
  /// - forgot_send / forgot_verify 入参名 account（语义=库里 email 字段），
  ///   reset 入参名 email（同 account 语义）；verifiedKey UUID 5 分钟有效
  /// - 账号不存在时 send 静默 ok（防枚举），前端统一模糊提示
  /// - Web 端此流程无人机验证参数，App 保持一致；邮箱验证码为 4 位
  /// - 键顺序与 Web 完全一致（X-IDE 以插入序拼接参数值）

  /// 发送找回密码邮箱验证码（账号不存在也静默成功，防枚举）
  static Future<ApiResult> forgotSendCode(String email) {
    return _req.postForm('/user/password/forgot_send', {
      'account': email,
    }, showLoading: false);
  }

  /// 校验验证码换取 verifiedKey（data 为 UUID，5 分钟有效）
  static Future<ApiResult> forgotVerify(String email, String code) {
    return _req.postForm('/user/password/forgot_verify', {
      'account': email,
      'code': code,
    });
  }

  /// 用 verifiedKey 重置密码（明文提交，与 Web 一致）
  static Future<ApiResult> forgotReset(
      String email, String password, String verifiedKey) {
    return _req.postForm('/user/password/reset', {
      'email': email,
      'password': password,
      'verifiedKey': verifiedKey,
    });
  }

  /// ==================== 微信登录 ====================
  ///
  /// 小程序端走 /user/wechat/miniappLogin（code 由 wx.login 获取）。
  /// App 端：fluwx sendAuth 授权回调拿一次性 code → 本接口换 7 天长效 token
  /// （后端用开放平台「移动应用」凭证调 sns/oauth2/access_token，以 unionid 对户）。
  /// 参数 Map 键序（code→timezone→device）定死勿改：X-IDE 签名依赖插入顺序。
  static Future<ApiResult> wechatLogin(String code) async {
    final result = await _req.postForm('/user/wechat/appLogin', {
      'code': code,
      'timezone': Formatters.getTimezone(),
      'device': _deviceType,
    });
    if (result.data is String && (result.data as String).isNotEmpty) {
      Store.saveToken(result.data as String);
    }
    return result;
  }
}
