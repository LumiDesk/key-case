import '../platform/native_bridge.dart';

/// WebDAV 连接凭据的 Keystore 存储端口。Dart 侧只传不透明密文载荷，
/// 明文不会进入 SharedPreferences；测试通过替换本接口避免真实平台调用。
class WebDavCredentialStore {
  WebDavCredentialStore({NativeBridge? bridge})
    : _bridge = bridge ?? NativeBridge();

  final NativeBridge _bridge;

  Future<bool> write(String payload) => _bridge.storeWebDavCredentials(payload);

  Future<String?> read() => _bridge.readWebDavCredentials();

  Future<bool> clear() => _bridge.clearWebDavCredentials();
}
