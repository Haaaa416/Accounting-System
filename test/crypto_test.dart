import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/data/crypto.dart';

void main() {
  // 測試用較少的次數，正式使用是 600,000 次
  const iterations = 1000;

  test('加密後可以用同一個密碼解開', () async {
    const plain = '{"app":"ledger","entries":[1,2,3]}';
    final encrypted =
        await BackupCrypto.encrypt(plain, 'correct horse', iterations: iterations);
    final json = jsonDecode(encrypted) as Map<String, dynamic>;

    expect(BackupCrypto.isEncrypted(json), isTrue);
    expect(encrypted.contains('entries'), isFalse); // 明文不能出現在檔案裡
    expect(await BackupCrypto.decrypt(json, 'correct horse'), plain);
  });

  test('密碼錯誤會丟出 BackupPasswordWrong', () async {
    final encrypted =
        await BackupCrypto.encrypt('secret', 'right password', iterations: iterations);
    final json = jsonDecode(encrypted) as Map<String, dynamic>;
    expect(
      () => BackupCrypto.decrypt(json, 'wrong password'),
      throwsA(isA<BackupPasswordWrong>()),
    );
  });

  test('檔案被竄改會解不開', () async {
    final encrypted =
        await BackupCrypto.encrypt('secret data', 'pw12345678', iterations: iterations);
    final json = jsonDecode(encrypted) as Map<String, dynamic>;
    final bytes = base64Decode(json['ciphertext'] as String);
    bytes[0] ^= 0xFF;
    json['ciphertext'] = base64Encode(bytes);
    expect(
      () => BackupCrypto.decrypt(json, 'pw12345678'),
      throwsA(isA<BackupPasswordWrong>()),
    );
  });

  test('每次加密的 salt 和 nonce 都不同', () async {
    final a = jsonDecode(await BackupCrypto.encrypt('x', 'pw', iterations: iterations));
    final b = jsonDecode(await BackupCrypto.encrypt('x', 'pw', iterations: iterations));
    expect(a['salt'], isNot(b['salt']));
    expect(a['nonce'], isNot(b['nonce']));
  });

  test('拒絕不合理的迭代次數（避免被竄改的檔案讓 App 卡死）', () async {
    final encrypted = await BackupCrypto.encrypt('x', 'pw', iterations: iterations);
    final json = jsonDecode(encrypted) as Map<String, dynamic>;
    json['iterations'] = 999999999;
    expect(() => BackupCrypto.decrypt(json, 'pw'), throwsFormatException);
  });
}
