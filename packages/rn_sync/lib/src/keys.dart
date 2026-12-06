/// 远端的键布局（相对于远端根目录）：
///
/// - `keycheck.json`：是否加密，以及用来核对口令的密文。
/// - `devices/<设备>.json`：设备名称、平台、最近同步时间（加密）。
/// - `ops/<设备>/<起>-<止>.seg`：某台设备第 起～止 条改动（不可变；压缩后可能合并成大段）。
/// - `blobs/<sha256>`：附件内容（按内容寻址，加密）。
library;

const keycheckKey = 'keycheck.json';
const opsPrefix = 'ops/';
const devicesPrefix = 'devices/';
const blobsPrefix = 'blobs/';

String pad12(int n) => n.toString().padLeft(12, '0');

String segmentKey(String device, int from, int to) => '$opsPrefix$device/${pad12(from)}-${pad12(to)}.seg';

String deviceKey(String device) => '$devicesPrefix$device.json';

String blobKey(String sha) => '$blobsPrefix$sha';

/// 远端上的一个改动段。
class SegmentRef {
  const SegmentRef(this.key, this.device, this.from, this.to, {this.size = 0});

  final String key;
  final String device;
  final int from;
  final int to;
  final int size;

  bool contains(SegmentRef o) => o.device == device && from <= o.from && to >= o.to;

  @override
  String toString() => '$device[$from-$to]';
}

final _segRe = RegExp(r'^ops/([A-Za-z0-9_\-]+)/(\d{12})-(\d{12})\.seg$');

SegmentRef? parseSegmentKey(String key, {int size = 0}) {
  final m = _segRe.firstMatch(key);
  if (m == null) return null;
  final from = int.parse(m.group(2)!);
  final to = int.parse(m.group(3)!);
  if (from < 1 || to < from) return null;
  return SegmentRef(key, m.group(1)!, from, to, size: size);
}

/// 按设备分组，组内按起点排序。
Map<String, List<SegmentRef>> groupSegments(Iterable<SegmentRef> segs) {
  final out = <String, List<SegmentRef>>{};
  for (final s in segs) {
    out.putIfAbsent(s.device, () => []).add(s);
  }
  for (final l in out.values) {
    l.sort((a, b) => a.from != b.from ? a.from.compareTo(b.from) : b.to.compareTo(a.to));
  }
  return out;
}

/// 从第 1 条起连续覆盖到第几条（没有缺口）。
int contiguousEnd(Iterable<SegmentRef> segs, {int start = 0}) {
  final list = segs.toList()..sort((a, b) => a.from.compareTo(b.from));
  var end = start;
  for (final s in list) {
    if (s.from > end + 1) break;
    if (s.to > end) end = s.to;
  }
  return end;
}

final _blobRe = RegExp(r'^blobs/([0-9a-f]{64})$');

String? parseBlobKey(String key) => _blobRe.firstMatch(key)?.group(1);
