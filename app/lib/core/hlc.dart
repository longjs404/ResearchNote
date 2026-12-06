import 'util.dart';

/// 混合逻辑时钟（HLC）：物理毫秒 + 计数 + 设备号，打包成可按字典序比较的字符串。
///
/// 每次本地改动都比这台设备见过的所有改动“更晚”，所以即使手机时钟慢了几分钟，
/// 看过对方的修改后再改，也一定以新改的为准。
class HlcClock {
  HlcClock(this.node, {this.clock = const Clock(), String? last}) {
    if (last != null && last.isNotEmpty) observe(last, cap: false);
  }

  final String node;
  final Clock clock;
  int _ms = 0;
  int _c = 0;

  /// 对方设备的时间比本机快很多（超过一天）时为真，界面上可以提示“某台设备时间不准”。
  bool skewWarning = false;

  static String pack(int ms, int c, String node) =>
      '${ms.toString().padLeft(13, '0')}-${c.toString().padLeft(4, '0')}-$node';

  static (int, int) unpack(String hlc) {
    final p = hlc.split('-');
    return (int.tryParse(p.isNotEmpty ? p[0] : '') ?? 0, int.tryParse(p.length > 1 ? p[1] : '') ?? 0);
  }

  static int msOf(String hlc) => unpack(hlc).$1;

  String now() {
    final p = clock.nowMs();
    if (p > _ms) {
      _ms = p;
      _c = 0;
    } else {
      _c++;
      if (_c > 9999) {
        _ms++;
        _c = 0;
      }
    }
    return pack(_ms, _c, node);
  }

  /// 收到别的设备的改动后调用，保证之后的本地改动排在它后面。
  void observe(String remote, {bool cap = true}) {
    var (ms, c) = unpack(remote);
    final limit = clock.nowMs() + const Duration(days: 1).inMilliseconds;
    if (cap && ms > limit) {
      skewWarning = true;
      ms = limit;
      c = 0;
    }
    if (ms > _ms || (ms == _ms && c > _c)) {
      _ms = ms;
      _c = c;
    }
  }

  String get last => pack(_ms, _c, node);
}
