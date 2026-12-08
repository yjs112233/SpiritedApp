/// 点选文字验证码面板（AJ-Captcha clickWord，App 端 2026-11-26 接入）
///
/// 后端由网关包装 AJ-Captcha（anji-plus）Starter：
/// - `/user/captcha/get` 返回 {img, words, token, secretKey}
/// - 用户按 words 顺序点击图中汉字，集满后坐标（原图像素系）经
///   AES-128-ECB/PKCS7（key=secretKey）加密提交 `/user/captcha/check`
/// - 通过后网关下发一次性 captchaToken，随业务接口二次校验
///
/// 交互：点空白落点（带序号标记），点已有标记撤销该点；点错自动换一张。
library;

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/user_api.dart';
import '../core/http_client.dart';
import '../theme.dart';

/// 弹出点选验证码底部面板：成功返回一次性 captchaToken，取消返回 null
Future<String?> showClickCaptchaSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => const _ClickCaptchaSheet(),
  );
}

class _ClickCaptchaSheet extends StatefulWidget {
  const _ClickCaptchaSheet();

  @override
  State<_ClickCaptchaSheet> createState() => _ClickCaptchaSheetState();
}

class _ClickCaptchaSheetState extends State<_ClickCaptchaSheet> {
  Uint8List _imgBytes = Uint8List(0);
  ui.Size _naturalSize = ui.Size.zero; // 原图像素尺寸（坐标换算基准）
  List<String> _words = [];
  String _token = '';
  String _secretKey = '';

  bool _loading = false;
  bool _checking = false;
  final List<Offset> _points = []; // 显示坐标系下的点击点（按序）

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_loading || _checking) return;
    setState(() => _loading = true);
    try {
      final result = await UserApi.getCaptcha();
      final data = result.data;
      final img = data is Map ? (data['img'] ?? '') : '';
      final words = data is Map ? (data['words'] ?? []) : [];
      _token = data is Map ? (data['token'] ?? '').toString() : '';
      _secretKey = data is Map ? (data['secretKey'] ?? '').toString() : '';
      final bytes = _decodeImg(img.toString());
      final natural = await _naturalSizeOf(bytes);
      if (!mounted) return;
      setState(() {
        _imgBytes = bytes;
        _naturalSize = natural;
        _words = words is List ? words.map((w) => w.toString()).toList() : [];
        _points.clear();
        _loading = false;
      });
    } catch (_) {
      // http_client 已 toast 错误信息
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// 落点 / 撤点：点在已有标记上撤销该点，否则按序追加；集满自动提交
  void _onTapUp(TapUpDetails details) {
    if (_checking || _words.isEmpty || _naturalSize == ui.Size.zero) return;
    final pos = details.localPosition;
    const markRadius = 16.0;
    for (var i = 0; i < _points.length; i++) {
      if ((pos - _points[i]).distance <= markRadius) {
        setState(() => _points.removeAt(i));
        return;
      }
    }
    if (_points.length >= _words.length) return;
    setState(() => _points.add(pos));
    if (_points.length == _words.length) {
      _submit();
    }
  }

  Future<void> _submit() async {
    if (_checking || _token.isEmpty || _naturalSize == ui.Size.zero) return;
    setState(() => _checking = true);

    // 显示坐标 → 原图像素坐标
    final box = _imageKey.currentContext?.findRenderObject() as RenderBox?;
    final displayW = box?.size.width ?? 0;
    final scale = displayW > 0 ? _naturalSize.width / displayW : 1.0;
    final originPoints =
        _points.map((p) => Offset(p.dx * scale, p.dy * scale)).toList();

    try {
      final result = await UserApi.checkCaptcha(_token, _secretKey, originPoints);
      final data = result.data;
      final captchaToken =
          data is Map ? (data['captchaToken'] ?? '').toString() : '';
      if (captchaToken.isEmpty) {
        throw ApiException('验证失败，请重试');
      }
      if (!mounted) return;
      Navigator.pop(context, captchaToken);
    } catch (_) {
      // 验证失败/过期（http_client 已 toast）：清点并换一张
      if (!mounted) return;
      setState(() => _checking = false);
      _points.clear();
      _refresh();
    }
  }

  final GlobalKey _imageKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.symmetric(horizontal: 160),
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '安全验证',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textMain,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.pop(context, null),
                      child: const Icon(Icons.close, size: 20, color: AppColors.textWeak),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _words.isEmpty
                      ? '请按顺序点击图中文字'
                      : '请按顺序点击：${_words.join(' ')}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textWeak),
                ),
                const SizedBox(height: 16),
                _buildImage(),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: GestureDetector(
                    onTap: _checking ? null : _refresh,
                    behavior: HitTestBehavior.opaque,
                    child: Text('看不清？换一张',
                        style: TextStyle(
                            fontSize: 11,
                            color: _checking
                                ? AppColors.textWeak.withValues(alpha: 0.5)
                                : AppColors.primary)),
                  ),
                ),
                const SizedBox(height: 12),
                _buildHint(),
                SizedBox(
                    height:
                        MediaQuery.of(context).padding.bottom > 0 ? 8 : 4),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 验证码图片 + 点击落点标记（标记画在显示坐标系，提交时换算回原图坐标）
  Widget _buildImage() {
    final displayW = MediaQuery.of(context).size.width - 48;
    final hasImg = _imgBytes.isNotEmpty && _naturalSize != ui.Size.zero;
    final displayH = hasImg
        ? displayW * _naturalSize.height / _naturalSize.width
        : 155.0;

    Widget body;
    if (_loading) {
      body = const Text('加载中…',
          style: TextStyle(fontSize: 13, color: AppColors.textWeak));
    } else if (hasImg) {
      body = Stack(
        clipBehavior: Clip.none,
        children: [
          Image.memory(
            _imgBytes,
            key: _imageKey,
            width: displayW,
            height: displayH,
            fit: BoxFit.fill,
            errorBuilder: (_, __, ___) => const Text('图片加载失败，点击重试',
                style: TextStyle(fontSize: 12, color: AppColors.textWeak)),
          ),
          for (var i = 0; i < _points.length; i++)
            Positioned(
              left: _points[i].dx - 16,
              top: _points[i].dy - 16,
              child: _PointMark(index: i + 1),
            ),
        ],
      );
    } else {
      body = const Text('点击重新获取',
          style: TextStyle(fontSize: 13, color: AppColors.textWeak));
    }

    return GestureDetector(
      onTapUp: _checking ? null : _onTapUp,
      onTap: (_loading || hasImg) ? null : _refresh,
      child: Container(
        height: displayH + 2,
        decoration: BoxDecoration(
          color: AppColors.pageBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        alignment: Alignment.center,
        child: body,
      ),
    );
  }

  /// 底部提示行：验证中/点击进度
  Widget _buildHint() {
    final String text;
    if (_checking) {
      text = '正在校验…';
    } else if (_words.isNotEmpty) {
      text = '已点 ${_points.length}/${_words.length}（点错了可点击标记撤销）';
    } else {
      text = '完成点击后自动验证';
    }
    return Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 11, color: AppColors.textWeak),
    );
  }

  static Uint8List _decodeImg(String img) {
    final idx = img.indexOf('base64,');
    final b64 = idx >= 0 ? img.substring(idx + 7) : img;
    return base64.decode(b64.replaceAll(RegExp(r'\s'), ''));
  }

  static Future<ui.Size> _naturalSizeOf(Uint8List bytes) async {
    if (bytes.isEmpty) return ui.Size.zero;
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final size = ui.Size(
        frame.image.width.toDouble(), frame.image.height.toDouble());
    frame.image.dispose();
    codec.dispose();
    return size;
  }
}

/// 落点标记：品牌渐变圆 + 白色序号
class _PointMark extends StatelessWidget {
  const _PointMark({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF6D9AFF), Color(0xFF3D6BF0)],
        ),
        boxShadow: [
          BoxShadow(color: Color(0x553D6BF0), blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      alignment: Alignment.center,
      child: Text(
        '$index',
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}
