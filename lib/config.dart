/// 全局配置（对应 MP config.js）
///
/// baseURL 与小程序端一致，指向 qianclouds 网关。
/// AES 配置与 Web/MP 端保持一致（响应 data v2 解密）。
class AppConfig {
  AppConfig._();

  /// 调试：本地网关 spirited-gateaway（电脑端口 88）。
  /// 直连网关**不带 /api**——生产地址的 `/api` 由 nginx 反代剥掉，网关路由是 `/user/**`、`/drives/**` 等。
  ///
  /// 真机 USB 调试（当前）：网关 88 是特权端口（<1024），Android 端 adb 无法直接绑定 88，
  /// 故映射到设备高端口 8080：电脑执行 `adb reverse tcp:8080 tcp:88`，
  /// App 侧走 `http://127.0.0.1:8080`（用 127.0.0.1 而非 localhost，避开 Android 的 IPv6 ::1 解析）。
  /// 注意：每次重插 USB / 重连设备后 adb reverse 会失效，需重新执行该命令。
  ///
  /// 其他环境：
  /// - 桌面 / Chrome（flutter run -d windows/chrome）：`http://localhost:88`。
  /// - Android 模拟器：`http://10.0.2.2:88`（10.0.2.2 = 宿主机）。
  /// - 真机同 Wi-Fi（不走 USB）：改电脑局域网 IP，如 `http://192.168.31.114:88` 并放行防火墙 88 端口。
  /// 需要本地同时启动：Nacos(8848) + Redis(6379) + 网关 + user-center（注册到 Nacos）。
  static const String baseUrl = 'http://127.0.0.1:8080';

  /// 生产环境网关（调试完切回这一行、注释上面那行）
  // static const String baseUrl = 'https://ext.qianclouds.com/api';

  /// 海外站网关（对齐 Web HttpRequest.js outAddress）：google 等海外盘
  /// 国内网关无法直连其 API，这类授权的文件接口改走海外域名。
  /// 分流规则见 DriveApi._addrOf（按 authId 反查 driveType）。
  static const String outBaseUrl = 'https://ext.qianclouds.io/api';

  /// AES-128-CBC 密钥（与 Web HttpRequest.js / MP utils/crypto.js 一致）
  static const String aesKey = 's56!@3SD3%2~wdsa';

  /// 旧格式固定 IV（v2 格式随机 IV 随密文传输）
  static const String aesIV = '33AB00C0B0Q00F12';

  static const String appVersion = '1.0.0';

  /// 微信开放平台「移动应用」AppID（与网页扫码/小程序的 appId 相互独立）
  static const String wxAppId = 'wx759be36e37b17ed7';

  /// iOS Universal Link（微信回调拉起 App 用，需与开放平台登记一致；
  /// 前提是 https://www.qianclouds.com/.well-known/apple-app-site-association 的 paths 覆盖 /app/*）
  static const String wxUniversalLink = 'https://www.qianclouds.com/app/';
}
