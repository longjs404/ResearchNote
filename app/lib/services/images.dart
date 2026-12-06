import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// 发给看图模型前把照片缩小（长边不超过 [maxSide]，转成 JPEG），省流量也不超接口上限。解码失败就原样返回。
Future<(Uint8List, String)> shrinkImage(Uint8List bytes, String mime, {int maxSide = 2000}) async {
  if (bytes.length < 600 * 1024 && (mime == 'image/jpeg' || mime == 'image/png')) return (bytes, mime);
  try {
    final out = await compute(_shrink, (bytes, maxSide));
    return out == null ? (bytes, mime) : (out, 'image/jpeg');
  } catch (_) {
    return (bytes, mime);
  }
}

Uint8List? _shrink((Uint8List, int) args) {
  final (bytes, maxSide) = args;
  final im = img.decodeImage(bytes);
  if (im == null) return null;
  final oriented = img.bakeOrientation(im);
  final big = oriented.width > oriented.height ? oriented.width : oriented.height;
  final resized = big > maxSide
      ? img.copyResize(
          oriented,
          width: oriented.width >= oriented.height ? maxSide : null,
          height: oriented.height > oriented.width ? maxSide : null,
          interpolation: img.Interpolation.average,
        )
      : oriented;
  return Uint8List.fromList(img.encodeJpg(resized, quality: 85));
}
