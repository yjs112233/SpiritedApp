// 基础单元测试：不 pump 整个 App（启动依赖 Store.init 等平台通道），
// 只验证纯工具函数。

import 'dart:convert';

import 'package:encrypt/encrypt.dart' as e;
import 'package:flutter_test/flutter_test.dart';

import 'package:spirited_app/core/crypto_util.dart';
import 'package:spirited_app/utils/formatters.dart';

void main() {
  test('Formatters.formatFileSize 输出人类可读字符串', () {
    expect(Formatters.formatFileSize(1024, 1), isNotEmpty);
    expect(Formatters.formatFileSize(0, 1), isNotEmpty);
  });

  test('Formatters.computeTrafficPercent 边界值', () {
    expect(Formatters.computeTrafficPercent(50, 100), 50);
    expect(Formatters.computeTrafficPercent(10, 0), 0);
    expect(Formatters.computeTrafficPercent(0, -1), 0);
  });

  group('CryptoUtil.encryptAesEcb（AJ-Captcha 点选坐标加密）', () {
    const key = 'Xk9mP2qL5nR8vT3w';

    test('PKCS7 补位：输出密文为 16 字节整数倍', () {
      final out1 = CryptoUtil.encryptAesEcb('abc', key); // 3 字节 → 1 块
      final out2 = CryptoUtil.encryptAesEcb('0123456789abcdef', key); // 16 字节 → 2 块
      expect(base64.decode(out1).length, 16);
      expect(base64.decode(out2).length, 32);
    });

    test('确定性：同 key 同明文密文一致，同明文不同 key 密文不同', () {
      final a = CryptoUtil.encryptAesEcb('[{"x":1.5,"y":2.0}]', key);
      final b = CryptoUtil.encryptAesEcb('[{"x":1.5,"y":2.0}]', key);
      final c = CryptoUtil.encryptAesEcb('[{"x":1.5,"y":2.0}]', 'AAAAAAAAAAAAAAAB');
      expect(a, b);
      expect(a, isNot(c));
    });

    test('与 ECB 解密 round-trip 一致（对齐官方 CryptoJS aes.js 规则）', () {
      final plain = '[{"x":120.0,"y":38.5},{"x":200.0,"y":90.0}]';
      final cipher = CryptoUtil.encryptAesEcb(plain, key);
      final decrypter = e.Encrypter(
          e.AES(e.Key.fromUtf8(key), mode: e.AESMode.ecb, padding: 'PKCS7'));
      expect(decrypter.decrypt64(cipher), plain);
    });
  });
}
