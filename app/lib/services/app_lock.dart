import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/util.dart';
import 'settings.dart';

/// 应用锁：打开应用、或在后台超过几分钟后回来，要输入 PIN。PIN 只存加盐的哈希，在本机。
class AppLock extends ChangeNotifier {
  AppLock(this.settings) {
    locked = enabled;
  }

  final LocalSettings settings;
  bool locked = false;
  DateTime? _backgroundAt;
  int _fails = 0;
  DateTime? _blockedUntil;

  Map<String, dynamic> get _cfg => settings.section('lock');

  bool get enabled => _cfg['enabled'] == true && asStr(_cfg['hash']).isNotEmpty;
  int get timeoutMinutes => asInt(_cfg['timeout'], 5);

  /// 安卓：最近任务里遮住内容、禁止截屏。
  bool get secure => _cfg['secure'] == true;

  static String hashPin(String pin, String salt) {
    List<int> h = utf8.encode('$salt:$pin');
    for (var i = 0; i < 20000; i++) {
      h = sha256.convert([...h, ...utf8.encode(salt)]).bytes;
    }
    return base64Encode(h);
  }

  void setPin(String pin) {
    final r = Random.secure();
    final salt = base64Encode(List<int>.generate(16, (_) => r.nextInt(256)));
    settings.setSection('lock', {..._cfg, 'enabled': true, 'salt': salt, 'hash': hashPin(pin, salt)});
    locked = false;
    notifyListeners();
  }

  void disable() {
    settings.setSection('lock', {..._cfg, 'enabled': false, 'hash': '', 'salt': ''});
    locked = false;
    notifyListeners();
  }

  void setOptions({int? timeout, bool? secure}) {
    settings.setSection('lock', {..._cfg, 'timeout': ?timeout, 'secure': ?secure});
    notifyListeners();
  }

  /// 连续输错 5 次后要等 30 秒。
  Duration get waitLeft {
    final b = _blockedUntil;
    if (b == null) return Duration.zero;
    final d = b.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  bool check(String pin) {
    if (waitLeft > Duration.zero) return false;
    final ok = hashPin(pin, asStr(_cfg['salt'])) == asStr(_cfg['hash']);
    if (ok) {
      _fails = 0;
      locked = false;
      notifyListeners();
    } else if (++_fails >= 5) {
      _fails = 0;
      _blockedUntil = DateTime.now().add(const Duration(seconds: 30));
    }
    return ok;
  }

  void onBackground() => _backgroundAt = DateTime.now();

  void onForeground() {
    final b = _backgroundAt;
    _backgroundAt = null;
    if (!enabled || b == null) return;
    if (DateTime.now().difference(b).inMinutes >= timeoutMinutes) {
      locked = true;
      notifyListeners();
    }
  }

  void lockNow() {
    if (!enabled) return;
    locked = true;
    notifyListeners();
  }
}
