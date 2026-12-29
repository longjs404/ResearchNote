import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/util.dart';

/// 存放密钥（OSS Secret、Hub 令牌、加密口令、大模型 API Key）。
abstract class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String? value);
}

class MemorySecretStore implements SecretStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }
}

/// 应用私有目录里的密钥文件（系统安全存储不可用时的后备，内容做了简单混淆）。
class FileSecretStore implements SecretStore {
  FileSecretStore(this.path);

  final String path;
  Map<String, String>? _cache;

  List<int> get _pad => utf8.encode('ResearchNote-local-secrets-v1');

  Map<String, String> _load() {
    if (_cache != null) return _cache!;
    final f = File(path);
    if (!f.existsSync()) return _cache = {};
    try {
      final raw = base64.decode(f.readAsStringSync());
      final plain = [for (var i = 0; i < raw.length; i++) raw[i] ^ _pad[i % _pad.length]];
      return _cache = asMap(jsonDecode(utf8.decode(plain))).map((k, v) => MapEntry(k, asStr(v)));
    } catch (_) {
      return _cache = {};
    }
  }

  void _save() {
    final plain = utf8.encode(jsonEncode(_cache ?? {}));
    final enc = [for (var i = 0; i < plain.length; i++) plain[i] ^ _pad[i % _pad.length]];
    File(path).writeAsStringSync(base64.encode(enc));
  }

  @override
  Future<String?> read(String key) async => _load()[key];

  @override
  Future<void> write(String key, String? value) async {
    final m = _load();
    if (value == null || value.isEmpty) {
      m.remove(key);
    } else {
      m[key] = value;
    }
    _save();
  }
}

/// 优先用系统安全存储（安卓 Keystore、Windows 凭据加密），出错时退回本地文件。
class SecureSecretStore implements SecretStore {
  SecureSecretStore(this.fallback);

  final FileSecretStore fallback;
  final _s = const FlutterSecureStorage();
  bool _broken = false;

  @override
  Future<String?> read(String key) async {
    if (!_broken) {
      try {
        final v = await _s.read(key: key);
        if (v != null) return v;
      } catch (_) {
        _broken = true;
      }
    }
    return fallback.read(key);
  }

  @override
  Future<void> write(String key, String? value) async {
    if (!_broken) {
      try {
        if (value == null || value.isEmpty) {
          await _s.delete(key: key);
        } else {
          await _s.write(key: key, value: value);
        }
        await fallback.write(key, null);
        return;
      } catch (_) {
        _broken = true;
      }
    }
    await fallback.write(key, value);
  }
}

/// 本机设置（不同步）：同步方式、界面偏好、大模型设置（密钥另存）。
class LocalSettings {
  LocalSettings(this.path, [Map<String, dynamic>? data]) : data = data ?? _read(path);

  /// 测试用：不写文件。
  LocalSettings.memory([Map<String, dynamic>? data]) : path = '', data = data ?? {};

  final String path;
  final Map<String, dynamic> data;

  static Map<String, dynamic> _read(String path) {
    final f = File(path);
    if (!f.existsSync()) return {};
    try {
      return asMap(jsonDecode(f.readAsStringSync()));
    } catch (_) {
      return {};
    }
  }

  void save() {
    if (path.isEmpty) return;
    final tmp = File('$path.tmp');
    tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(data));
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
    tmp.renameSync(path);
  }

  T get<T>(String key, T fallback) {
    final v = data[key];
    if (v is T) return v;
    return fallback;
  }

  void set(String key, Object? value) {
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
    save();
  }

  Map<String, dynamic> section(String key) => asMap(data[key]);

  void setSection(String key, Map<String, dynamic> value) => set(key, value);

  // 常用项
  String get deviceName => get<String>('device_name', '');
  set deviceName(String v) => set('device_name', v);

  int get syncMinutes => get<int>('sync_delay_minutes', 30).clamp(1, 1440);
  set syncMinutes(int v) => set('sync_delay_minutes', v);

  bool get autoSync => get<bool>('auto_sync', true);
  set autoSync(bool v) => set('auto_sync', v);

  String get themeMode => get<String>('theme_mode', 'system');
  set themeMode(String v) => set('theme_mode', v);

  String get meetingView => get<String>('meeting_view', 'sections');
  set meetingView(String v) => set('meeting_view', v);

  /// 最近打开的（搜索页空着时列出来）：'entry:id' 'meeting:id' 'person:id' 'project:id'，新的在前。
  List<String> get recent => [for (final v in get<List<dynamic>>('recent', const [])) '$v'];

  void touchRecent(String key) {
    final list = recent;
    if (list.isNotEmpty && list.first == key) return;
    list.remove(key);
    list.insert(0, key);
    set('recent', list.take(24).toList());
  }
}

String newRandomToken() {
  final r = Random.secure();
  return base64Url.encode(List<int>.generate(18, (_) => r.nextInt(256))).replaceAll('=', '');
}
