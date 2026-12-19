import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'webdav_models.dart';

/// 可取消标记。取消时通知在途 HttpClient 强制关闭连接，读取循环检查标记。
class WebDavCancelToken {
  bool _cancelled = false;
  final Set<void Function()> _listeners = <void Function()>{};

  bool get isCancelled => _cancelled;

  void throwIfCancelled() {
    if (_cancelled) {
      throw const WebDavException(WebDavErrorCode.cancelled);
    }
  }

  void addListener(void Function() listener) {
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }
}

class WebDavTimeouts {
  const WebDavTimeouts({
    this.connect = const Duration(seconds: 15),
    this.response = const Duration(seconds: 30),
    this.idle = const Duration(seconds: 30),
    this.total = const Duration(minutes: 10),
  });

  final Duration connect;
  final Duration response;
  final Duration idle;
  final Duration total;
}

/// PROPFIND 中单个 DAV:response 所需的最小信息。
class WebDavResource {
  const WebDavResource({
    required this.href,
    this.isCollection = false,
    this.sizeBytes,
    this.modifiedAt,
  });

  final String href;
  final bool isCollection;
  final int? sizeBytes;
  final DateTime? modifiedAt;
}

const String _propfindBody =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<d:propfind xmlns:d="DAV:"><d:prop>'
    '<d:getlastmodified/><d:getcontentlength/><d:resourcetype/>'
    '</d:prop></d:propfind>';

const int webDavMaxListingBytes = 4 * 1024 * 1024;
const int webDavMaxListingResponses = 1000;

/// 轻量 WebDAV 协议客户端（Basic 认证）。只接受已经过策略校验的连接。
///
/// 它不跟随重定向、不解析或信任 href 目标、不把服务器错误正文交给上层；
/// 所有请求都在有界超时/大小和可取消标记内完成。
class WebDavClient {
  WebDavClient({this.timeouts = const WebDavTimeouts()});

  final WebDavTimeouts timeouts;

  Future<T> _withClient<T>(
    WebDavCancelToken? token,
    Future<T> Function(HttpClient client) action,
  ) async {
    final client = HttpClient()..connectionTimeout = timeouts.connect;
    void onCancel() => client.close(force: true);
    token?.addListener(onCancel);
    try {
      token?.throwIfCancelled();
      return await action(client).timeout(timeouts.total);
    } catch (error) {
      if (token?.isCancelled ?? false) {
        throw const WebDavException(WebDavErrorCode.cancelled);
      }
      if (error is WebDavException) rethrow;
      if (error is TimeoutException) {
        throw const WebDavException(WebDavErrorCode.timeout);
      }
      if (error is HandshakeException || error is TlsException) {
        throw const WebDavException(WebDavErrorCode.tlsFailed);
      }
      if (error is FormatException) {
        throw const WebDavException(WebDavErrorCode.invalidResponse);
      }
      if (error is SocketException || error is HttpException) {
        throw const WebDavException(WebDavErrorCode.networkUnavailable);
      }
      throw const WebDavException(WebDavErrorCode.networkUnavailable);
    } finally {
      token?.removeListener(onCancel);
      client.close(force: true);
    }
  }

  Future<HttpClientRequest> _open(
    HttpClient client,
    String method,
    Uri uri,
    WebDavConnection connection,
  ) async {
    WebDavEndpoint.validateTransport(
      connection.baseUri,
      allowInsecureHttp: connection.allowInsecureHttp,
    );
    final request = await client.openUrl(method, uri);
    request.followRedirects = false;
    final credentials = base64Encode(
      utf8.encode('${connection.username}:${connection.password}'),
    );
    request.headers.set(HttpHeaders.authorizationHeader, 'Basic $credentials');
    request.headers.set(HttpHeaders.userAgentHeader, 'KeyCase');
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    return request;
  }

  Future<HttpClientResponse> _close(
    HttpClientRequest request,
    WebDavCancelToken? token,
  ) async {
    token?.throwIfCancelled();
    final response = await request.close().timeout(timeouts.response);
    if (response.statusCode >= 300 && response.statusCode < 400) {
      await _drain(response, token);
      throw const WebDavException(WebDavErrorCode.redirected);
    }
    return response;
  }

  Future<void> _drain(
    HttpClientResponse response,
    WebDavCancelToken? token,
  ) async {
    await for (final _ in response.timeout(timeouts.idle)) {
      token?.throwIfCancelled();
    }
  }

  WebDavException _statusError(int status) {
    return switch (status) {
      401 => const WebDavException(WebDavErrorCode.unauthorized),
      403 => const WebDavException(WebDavErrorCode.forbidden),
      404 => const WebDavException(WebDavErrorCode.notFound),
      405 => const WebDavException(WebDavErrorCode.methodNotAllowed),
      409 => const WebDavException(WebDavErrorCode.conflict),
      412 => const WebDavException(WebDavErrorCode.preconditionFailed),
      429 => const WebDavException(WebDavErrorCode.rateLimited),
      >= 500 => const WebDavException(WebDavErrorCode.serverError),
      _ => const WebDavException(WebDavErrorCode.invalidResponse),
    };
  }

  Future<void> ensureFolder(
    WebDavConnection connection,
    WebDavCancelToken? token,
  ) {
    return _withClient<void>(token, (client) async {
      final request = await _open(
        client,
        'MKCOL',
        WebDavEndpoint.folderUri(connection.baseUri),
        connection,
      );
      final response = await _close(request, token);
      final status = response.statusCode;
      if (status == 200 || status == 201 || status == 204 || status == 405) {
        await _drain(response, token);
        return;
      }
      await _drain(response, token);
      if (status == 409) {
        throw const WebDavException(WebDavErrorCode.notFound);
      }
      throw _statusError(status);
    });
  }

  Future<List<WebDavResource>> propfind(
    WebDavConnection connection,
    Uri uri, {
    required int depth,
    WebDavCancelToken? token,
  }) {
    return _withClient<List<WebDavResource>>(token, (client) async {
      final request = await _open(client, 'PROPFIND', uri, connection);
      request.headers.set('Depth', '$depth');
      request.headers.contentType = ContentType(
        'application',
        'xml',
        charset: 'utf-8',
      );
      request.headers.contentLength = utf8.encode(_propfindBody).length;
      request.write(_propfindBody);
      final response = await _close(request, token);
      final status = response.statusCode;
      final bytes = await _readLimited(
        response,
        maxBytes: webDavMaxListingBytes,
        token: token,
      );
      if (status != 207 && status != 200) {
        throw _statusError(status);
      }
      final xml = utf8.decode(bytes);
      return parseWebDavPropfind(xml);
    });
  }

  Future<void> putBytes(
    WebDavConnection connection,
    Uri uri,
    Uint8List bytes, {
    bool ifNoneMatch = false,
    WebDavCancelToken? token,
  }) {
    return _withClient<void>(token, (client) async {
      final request = await _open(client, 'PUT', uri, connection);
      request.headers.contentType = ContentType('application', 'octet-stream');
      request.headers.contentLength = bytes.length;
      if (ifNoneMatch) request.headers.set('If-None-Match', '*');
      const chunkSize = 64 * 1024;
      for (var offset = 0; offset < bytes.length; offset += chunkSize) {
        token?.throwIfCancelled();
        final end = (offset + chunkSize).clamp(0, bytes.length);
        request.add(bytes.sublist(offset, end));
        await request.flush();
      }
      final response = await _close(request, token);
      final status = response.statusCode;
      await _drain(response, token);
      if (status != 200 && status != 201 && status != 204) {
        throw _statusError(status);
      }
    });
  }

  Future<Uint8List> getBytes(
    WebDavConnection connection,
    Uri uri, {
    required int maxBytes,
    WebDavCancelToken? token,
    void Function(int received, int? total)? onProgress,
  }) {
    return _withClient<Uint8List>(token, (client) async {
      final request = await _open(client, 'GET', uri, connection);
      final response = await _close(request, token);
      if (response.statusCode != 200) {
        await _drain(response, token);
        throw _statusError(response.statusCode);
      }
      final declared = response.contentLength;
      if (declared > maxBytes) {
        throw const WebDavException(WebDavErrorCode.responseTooLarge);
      }
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in response.timeout(timeouts.idle)) {
        token?.throwIfCancelled();
        total += chunk.length;
        if (total > maxBytes) {
          throw const WebDavException(WebDavErrorCode.responseTooLarge);
        }
        builder.add(chunk);
        onProgress?.call(total, declared >= 0 ? declared : null);
      }
      return builder.takeBytes();
    });
  }

  Future<void> deleteResource(
    WebDavConnection connection,
    Uri uri, {
    WebDavCancelToken? token,
  }) {
    return _withClient<void>(token, (client) async {
      final request = await _open(client, 'DELETE', uri, connection);
      final response = await _close(request, token);
      final status = response.statusCode;
      await _drain(response, token);
      if ((status >= 200 && status < 300) || status == 404) return;
      throw _statusError(status);
    });
  }

  Future<Uint8List> _readLimited(
    HttpClientResponse response, {
    required int maxBytes,
    WebDavCancelToken? token,
  }) async {
    final declared = response.contentLength;
    if (declared > maxBytes) {
      throw const WebDavException(WebDavErrorCode.responseTooLarge);
    }
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in response.timeout(timeouts.idle)) {
      token?.throwIfCancelled();
      total += chunk.length;
      if (total > maxBytes) {
        throw const WebDavException(WebDavErrorCode.responseTooLarge);
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}

bool _isSuccessfulStatus(String raw) {
  final match = RegExp(r'(?:^|\s)(\d{3})(?:\s|$)').firstMatch(raw.trim());
  if (match == null) return false;
  final status = int.parse(match.group(1)!);
  return status >= 200 && status < 300;
}

/// 解析 PROPFIND multistatus。命名空间前缀不限，只合并成功 propstat 的属性。
List<WebDavResource> parseWebDavPropfind(String xml) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xml);
  } on XmlParserException {
    throw const WebDavException(WebDavErrorCode.invalidResponse);
  } on XmlException {
    throw const WebDavException(WebDavErrorCode.invalidResponse);
  }
  final root = document.rootElement;
  if (root.name.local.toLowerCase() != 'multistatus') {
    throw const WebDavException(WebDavErrorCode.invalidResponse);
  }
  final responses = root.childElements
      .where((element) => element.name.local.toLowerCase() == 'response')
      .toList(growable: false);
  if (responses.length > webDavMaxListingResponses) {
    throw const WebDavException(WebDavErrorCode.responseTooLarge);
  }
  final resources = <WebDavResource>[];
  for (final response in responses) {
    var href = '';
    var collection = false;
    int? sizeBytes;
    DateTime? modifiedAt;
    for (final child in response.childElements) {
      final local = child.name.local.toLowerCase();
      if (local == 'href') {
        href = child.innerText.trim();
        continue;
      }
      if (local != 'propstat') continue;
      var statusText = '';
      for (final status in child.childElements) {
        if (status.name.local.toLowerCase() == 'status') {
          statusText = status.innerText;
          break;
        }
      }
      if (!_isSuccessfulStatus(statusText)) continue;
      for (final prop in child.childElements.where(
        (element) => element.name.local.toLowerCase() == 'prop',
      )) {
        for (final value in prop.childElements) {
          switch (value.name.local.toLowerCase()) {
            case 'resourcetype':
              if (value.childElements.any(
                (element) => element.name.local.toLowerCase() == 'collection',
              )) {
                collection = true;
              }
            case 'getcontentlength':
              final parsed = int.tryParse(value.innerText.trim());
              if (parsed != null && parsed >= 0) sizeBytes = parsed;
            case 'getlastmodified':
              try {
                modifiedAt = HttpDate.parse(value.innerText.trim());
              } on FormatException {
                // 服务器可能返回非标准时间；保留文件但使用可选时间为空。
              } on HttpException {
                // 同上，时间只是展示辅助信息。
              }
          }
        }
      }
    }
    if (href.isEmpty) continue;
    resources.add(
      WebDavResource(
        href: href,
        isCollection: collection,
        sizeBytes: sizeBytes,
        modifiedAt: modifiedAt,
      ),
    );
  }
  return resources;
}
