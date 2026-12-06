/// ResearchNote 同步层。
///
/// 远端只是一个“傻”对象存储（阿里云 OSS，或经 Tailscale 访问的 Hub），
/// 所有合并逻辑都在各设备本地完成；数据可选端到端加密，远端只见密文。
library;

export 'src/cipher.dart';
export 'src/connection.dart';
export 'src/folder_remote.dart';
export 'src/hub_client.dart';
export 'src/hub_server.dart';
export 'src/keys.dart';
export 'src/memory_remote.dart';
export 'src/mirror.dart';
export 'src/oss.dart';
export 'src/remote.dart';
