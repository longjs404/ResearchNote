import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:cryptography/cryptography.dart';

/// 口令不对、数据损坏等。
class CipherException implements Exception {
  CipherException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// keycheck.json 的核对结果。
enum KeycheckStatus { ok, needPassphrase, wrongPassphrase, remoteIsPlain }

/// 端到端加密：设备上用口令派生 AES-256-GCM 密钥，远端（OSS、Hub）只保存密文。
///
/// 所有对象先 gzip 压缩。加密格式：`RN1E` + 12 字节随机数 + 密文 + 16 字节校验；
/// 不加密时：`RN1P` + gzip 数据。附加数据（AAD）是对象的键，防止密文被挪到别的键下。
class SyncCipher {
  SyncCipher._(this._key, this.keyBytes);

  final SecretKey? _key;

  /// 派生出的密钥（缓存到安全存储，避免每次启动都重新派生）。
  final List<int>? keyBytes;

  static final _aes = AesGcm.with256bits();
  static final _rand = Random.secure();
  static final _plainMagic = ascii.encode('RN1P');
  static final _encMagic = ascii.encode('RN1E');

  /// 口令派生的迭代次数。改了就和老设备对不上，所以写死。
  static const iterations = 120000;

  static SyncCipher plain() => SyncCipher._(null, null);

  static SyncCipher fromKeyBytes(List<int> bytes) {
    if (bytes.length != 32) throw CipherException('密钥长度不对');
    return SyncCipher._(SecretKey(List<int>.unmodifiable(bytes)), List<int>.unmodifiable(bytes));
  }

  /// 由口令派生密钥。盐由口令和固定前缀决定，这样每台设备、每个远端得到同一把钥匙。
  static Future<SyncCipher> fromPassphrase(String passphrase) async =>
      fromKeyBytes(await deriveKeyBytes(passphrase));

  static Future<List<int>> deriveKeyBytes(String passphrase) async {
    final salt = c.sha256.convert(utf8.encode('ResearchNote/v1/salt/$passphrase')).bytes;
    final kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256);
    final key = await kdf.deriveKeyFromPassword(password: passphrase, nonce: salt);
    return key.extractBytes();
  }

  /// 口令的指纹（用于判断缓存的密钥是否还对应当前口令；不可反推口令）。
  static String passphraseTag(String passphrase) =>
      c.sha256.convert(utf8.encode('ResearchNote/v1/tag/$passphrase')).toString().substring(0, 16);

  bool get encrypted => _key != null;

  Future<Uint8List> seal(List<int> data, String aad) async {
    final z = gzip.encode(data);
    final key = _key;
    if (key == null) return Uint8List.fromList([..._plainMagic, ...z]);
    final nonce = List<int>.generate(12, (_) => _rand.nextInt(256));
    final box = await _aes.encrypt(z, secretKey: key, nonce: nonce, aad: utf8.encode(aad));
    return Uint8List.fromList([..._encMagic, ...nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  Future<Uint8List> open(List<int> data, String aad) async {
    if (data.length < 4) throw CipherException('数据损坏（太短）');
    final magic = ascii.decode(data.sublist(0, 4), allowInvalid: true);
    if (magic == 'RN1P') {
      try {
        return Uint8List.fromList(gzip.decode(data.sublist(4)));
      } on FormatException {
        throw CipherException('数据损坏（无法解压）');
      }
    }
    if (magic != 'RN1E') throw CipherException('不认识的数据格式');
    final key = _key;
    if (key == null) throw CipherException('数据已加密：请在设置里填写加密口令');
    if (data.length < 4 + 12 + 16) throw CipherException('数据损坏（太短）');
    final nonce = data.sublist(4, 16);
    final body = data.sublist(16, data.length - 16);
    final mac = data.sublist(data.length - 16);
    try {
      final z = await _aes.decrypt(SecretBox(body, nonce: nonce, mac: Mac(mac)), secretKey: key, aad: utf8.encode(aad));
      return Uint8List.fromList(gzip.decode(z));
    } on SecretBoxAuthenticationError {
      throw CipherException('解密失败：加密口令与其他设备不一致，或数据被改动');
    }
  }

  static const _checkText = 'researchnote-keycheck';

  /// 生成 keycheck.json。
  Future<Uint8List> keycheckObject() async {
    final m = <String, dynamic>{'v': 1, 'app': 'researchnote', 'enc': encrypted};
    if (encrypted) m['check'] = base64.encode(await seal(utf8.encode(_checkText), 'keycheck'));
    return Uint8List.fromList(utf8.encode(jsonEncode(m)));
  }

  Future<KeycheckStatus> verifyKeycheck(List<int> obj) async {
    final Map<String, dynamic> m;
    try {
      m = (jsonDecode(utf8.decode(obj)) as Map).cast<String, dynamic>();
    } catch (_) {
      throw CipherException('keycheck.json 损坏');
    }
    final enc = m['enc'] == true;
    if (!enc) return encrypted ? KeycheckStatus.remoteIsPlain : KeycheckStatus.ok;
    if (!encrypted) return KeycheckStatus.needPassphrase;
    try {
      final text = utf8.decode(await open(base64.decode('${m['check']}'), 'keycheck'));
      return text == _checkText ? KeycheckStatus.ok : KeycheckStatus.wrongPassphrase;
    } on CipherException {
      return KeycheckStatus.wrongPassphrase;
    } on FormatException {
      return KeycheckStatus.wrongPassphrase;
    }
  }
}

/// 随机令牌（Hub 用）。
String randomToken([int bytes = 18]) {
  final r = Random.secure();
  return base64Url.encode(List<int>.generate(bytes, (_) => r.nextInt(256))).replaceAll('=', '');
}

/// 随机设备号：12 位小写字母和数字。
String randomDeviceId() {
  const chars = 'abcdefghijkmnpqrstuvwxyz23456789';
  final r = Random.secure();
  return List.generate(12, (_) => chars[r.nextInt(chars.length)]).join();
}
