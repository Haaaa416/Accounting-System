import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// 備份檔需要密碼才能打開
class BackupPasswordRequired implements Exception {
  const BackupPasswordRequired();
  @override
  String toString() => '這個備份檔有加密，需要輸入密碼';
}

/// 密碼錯誤，或檔案被改過
class BackupPasswordWrong implements Exception {
  const BackupPasswordWrong();
  @override
  String toString() => '密碼錯誤，或備份檔已損毀';
}

/// 備份檔加密：PBKDF2-HMAC-SHA256 由密碼推導金鑰，再用 AES-256-GCM 加密。
/// GCM 同時驗證完整性：密碼錯或檔案被竄改都會解不開。
class BackupCrypto {
  static const format = 'ledger-encrypted-v1';

  /// OWASP 建議 PBKDF2-HMAC-SHA256 至少 600,000 次
  static const defaultIterations = 600000;

  static bool isEncrypted(Map<String, dynamic> json) =>
      json['format'] == format;

  static List<int> _randomBytes(int n) {
    final rnd = Random.secure();
    return List<int>.generate(n, (_) => rnd.nextInt(256));
  }

  static Future<SecretKey> _deriveKey(
      String password, List<int> salt, int iterations) {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKeyFromPassword(password: password, nonce: salt);
  }

  /// 加密，回傳可以直接存檔的 JSON 文字
  static Future<String> encrypt(
    String plaintext,
    String password, {
    int iterations = defaultIterations,
  }) async {
    final salt = _randomBytes(16);
    final key = await _deriveKey(password, salt, iterations);
    final aes = AesGcm.with256bits();
    final box = await aes.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
      nonce: aes.newNonce(),
    );
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'ledger',
      'format': format,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': iterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'ciphertext': base64Encode(box.cipherText),
    });
  }

  /// 解密 [encrypt] 產生的內容
  static Future<String> decrypt(
      Map<String, dynamic> json, String password) async {
    final List<int> salt;
    final List<int> nonce;
    final List<int> mac;
    final List<int> cipherText;
    final int iterations;
    try {
      salt = base64Decode(json['salt'] as String);
      nonce = base64Decode(json['nonce'] as String);
      mac = base64Decode(json['mac'] as String);
      cipherText = base64Decode(json['ciphertext'] as String);
      iterations = json['iterations'] as int;
    } catch (_) {
      throw const FormatException('加密備份檔格式不正確');
    }
    // 防止被竄改的檔案用極大的次數讓 App 卡死
    if (iterations < 1000 || iterations > 5000000) {
      throw const FormatException('加密備份檔參數不正確');
    }

    final key = await _deriveKey(password, salt, iterations);
    try {
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
      );
      return utf8.decode(clear);
    } on SecretBoxAuthenticationError {
      throw const BackupPasswordWrong();
    }
  }
}
