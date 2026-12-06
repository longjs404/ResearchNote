import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// 扫描电脑上显示的连接码二维码。返回扫到的文字。
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('扫描连接码')),
        body: Stack(children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              if (_done) return;
              for (final b in capture.barcodes) {
                final v = b.rawValue;
                if (v != null && v.startsWith('RN1.')) {
                  _done = true;
                  Navigator.pop(context, v);
                  return;
                }
              }
            },
          ),
          const Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                '对准电脑上 设置 › 同步 › 显示连接码 的二维码，或 Hub 窗口里的二维码',
                style: TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)]),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ]),
      );
}
