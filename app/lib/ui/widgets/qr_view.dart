import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// 二维码（连接码给手机扫）。
class QrView extends StatelessWidget {
  const QrView(this.data, {super.key, this.size = 240});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final qr = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.low));
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(12),
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _QrPainter(qr)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.qr);

  final QrImage qr;

  @override
  void paint(Canvas canvas, Size size) {
    final n = qr.moduleCount;
    final cell = size.width / n;
    final paint = Paint()..color = Colors.black;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (qr.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + 0.5, cell + 0.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter old) => old.qr != qr;
}
