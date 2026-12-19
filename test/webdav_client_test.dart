import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/crypto/kdf.dart';
import 'package:keycase/app/models/models.dart';
import 'package:keycase/app/vault/vault_container.dart';
import 'package:keycase/app/webdav/webdav_backup_service.dart';
import 'package:keycase/app/webdav/webdav_client.dart';
import 'package:keycase/app/webdav/webdav_models.dart';

const _kdf = KdfParams(memoryKib: 64, iterations: 1, parallelism: 1);
const _user = 'alice';
const _pass = 'app-password';
final _expectedAuth = 'Basic ${base64Encode(utf8.encode('$_user:$_pass'))}';

Future<Uint8List> makeVaultBytes() async {
  final created = await VaultContainer.create(
    password: 'correct horse battery staple',
    data: VaultData(vaultId: '', createdAt: DateTime.utc(2026, 1, 1)),
    kdfParams: _kdf,
  );
  created.session.close();
  return created.bytes;
}

/// 只实现本应用用到的 WebDAV 子集的内存服务器，使用 loopback HTTP 测试真实
/// dart:io 请求；连接显式带 allowInsecureHttp=true。
class MemoryDavServer {
  late HttpServer server;
  final Map<String, Uint8List> files = <String, Uint8List>{};
  final Set<String> directories = <String>{'/dav/'};
  final List<String> requests = <String>[];
  int? failStatus;
  String? failMethod;
  String? redirectMethod;
  bool requireAuth = true;
  bool addAuthToRedirect = false;

  String get folderPath => '/dav/KeyCase/';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  String baseUrl() => 'http://127.0.0.1:${server.port}/dav/';

  WebDavConnection connection({bool allowInsecureHttp = true}) =>
      WebDavConnection(
        baseUri: WebDavEndpoint.normalize(baseUrl()),
        username: _user,
        password: _pass,
        allowInsecureHttp: allowInsecureHttp,
      );

  Future<void> close() => server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final method = request.method;
    final path = request.uri.path;
    requests.add('$method $path');
    try {
      if (failMethod == method && failStatus != null) {
        await request.drain<void>();
        request.response.statusCode = failStatus!;
        await request.response.close();
        return;
      }
      if (redirectMethod == method) {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, '/other/');
        await request.response.close();
        return;
      }
      if (requireAuth &&
          request.headers.value(HttpHeaders.authorizationHeader) !=
              _expectedAuth) {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.unauthorized;
        await request.response.close();
        return;
      }
      switch (method) {
        case 'MKCOL':
          await request.drain<void>();
          if (path != folderPath) {
            request.response.statusCode = HttpStatus.conflict;
          } else if (directories.contains(path)) {
            request.response.statusCode = HttpStatus.methodNotAllowed;
          } else {
            directories.add(path);
            request.response.statusCode = HttpStatus.created;
          }
        case 'PUT':
          final bytes = await _readBody(request);
          if (files.containsKey(path) &&
              request.headers.value('if-none-match') == '*') {
            request.response.statusCode = HttpStatus.preconditionFailed;
          } else if (!directories.contains(_parentOf(path))) {
            request.response.statusCode = HttpStatus.notFound;
          } else {
            files[path] = bytes;
            request.response.statusCode = HttpStatus.created;
          }
        case 'GET':
          await request.drain<void>();
          final bytes = files[path];
          if (bytes == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else {
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.contentLength = bytes.length;
            request.response.add(bytes);
          }
        case 'DELETE':
          await request.drain<void>();
          final removed = files.remove(path) != null;
          request.response.statusCode = removed
              ? HttpStatus.noContent
              : HttpStatus.notFound;
        case 'PROPFIND':
          await request.drain<void>();
          await _handlePropfind(request, path);
          return;
        default:
          await request.drain<void>();
          request.response.statusCode = HttpStatus.methodNotAllowed;
      }
      await request.response.close();
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {
        // 客户端取消/超时会主动断开，测试只负责收尾。
      }
    }
  }

  Future<void> _handlePropfind(HttpRequest request, String path) async {
    final depth = int.tryParse(request.headers.value('depth') ?? '1') ?? 1;
    if (!directories.contains(path) && !files.containsKey(path)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final builders = StringBuffer()
      ..write('<?xml version="1.0" encoding="utf-8"?>')
      ..write('<D:multistatus xmlns:D="DAV:">');
    if (directories.contains(path)) {
      builders.write(_entry(path, collection: true));
      if (depth == 1) {
        for (final file in files.entries) {
          if (_parentOf(file.key) == path) {
            builders.write(
              _entry(file.key, collection: false, size: file.value.length),
            );
          }
        }
      }
    } else {
      builders.write(
        _entry(path, collection: false, size: files[path]!.length),
      );
    }
    builders.write('</D:multistatus>');
    request.response.statusCode = 207;
    request.response.headers.contentType = ContentType(
      'application',
      'xml',
      charset: 'utf-8',
    );
    request.response.write(builders.toString());
    await request.response.close();
  }

  String _entry(String path, {required bool collection, int? size}) {
    return '<D:response><D:href>$path</D:href><D:propstat><D:prop>'
        '<D:resourcetype>${collection ? '<D:collection/>' : ''}</D:resourcetype>'
        '${size == null || collection ? '' : '<D:getcontentlength>$size</D:getcontentlength>'}'
        '</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>';
  }

  Future<Uint8List> _readBody(HttpRequest request) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _parentOf(String path) {
    final slash = path.lastIndexOf('/', path.length - 2);
    return slash < 0 ? '/' : path.substring(0, slash + 1);
  }
}

void main() {
  late MemoryDavServer server;
  late WebDavClient client;
  late WebDavBackupService service;
  var suffixCounter = 0;

  setUp(() async {
    server = MemoryDavServer();
    await server.start();
    client = WebDavClient(
      timeouts: const WebDavTimeouts(
        connect: Duration(seconds: 2),
        response: Duration(seconds: 2),
        idle: Duration(seconds: 2),
        total: Duration(seconds: 5),
      ),
    );
    suffixCounter = 0;
    service = WebDavBackupService(
      client: client,
      now: () => DateTime.utc(2026, 12, 19, 12, 34, 56, 789),
      suffix: () {
        suffixCounter++;
        return suffixCounter.toRadixString(16).padLeft(8, '0');
      },
    );
  });

  tearDown(() => server.close());

  test('测试连接：建目录、PROPFIND、写入并删除探针，Basic 头正确', () async {
    await service.testConnection(server.connection());

    expect(server.requests, <String>[
      'MKCOL /dav/KeyCase/',
      'PROPFIND /dav/KeyCase/',
      'PUT /dav/KeyCase/.keycase-write-test-00000001.tmp',
      'DELETE /dav/KeyCase/.keycase-write-test-00000001.tmp',
    ]);
    expect(server.directories, contains('/dav/KeyCase/'));
    expect(server.files, isEmpty);
  });

  test('上传后列目录、下载与轮转只动同 scope 自动备份', () async {
    final bytes = await makeVaultBytes();
    server.directories.add(server.folderPath);
    for (var day = 1; day <= 11; day++) {
      final name = buildAutomaticWebDavBackupName(
        'aaaaaaaa',
        DateTime.utc(2026, 1, day),
        day.toRadixString(16).padLeft(8, '0'),
      );
      server.files['${server.folderPath}$name'] = Uint8List.fromList(<int>[
        day,
      ]);
    }
    final manual = buildManualWebDavBackupName(
      DateTime.utc(2026, 1, 2),
      'deadbeef',
    );
    final otherScope = buildAutomaticWebDavBackupName(
      'bbbbbbbb',
      DateTime.utc(2026, 1, 2),
      'cafebabe',
    );
    server.files['${server.folderPath}$manual'] = Uint8List.fromList(<int>[1]);
    server.files['${server.folderPath}$otherScope'] = Uint8List.fromList(<int>[
      2,
    ]);

    final result = await service.upload(
      server.connection(),
      bytes,
      kind: WebDavUploadKind.automatic,
      scope: 'aaaaaaaa',
    );
    expect(
      result.fileName,
      'keycase-auto-aaaaaaaa-20261219-123456-789-00000001.kcbak',
    );
    expect(result.cleanupWarning, isFalse);
    expect(
      server.files,
      hasLength(11 + 1 + 1 + 1 - 2),
      reason: '新增 1 份，清理 2 份超出 10 份的旧自动备份',
    );
    final listed = await service.listBackups(server.connection());
    expect(listed.first.name, result.fileName);
    expect(listed.first.automatic, isTrue);
    expect(listed.first.scope, 'aaaaaaaa');
    expect(listed.any((backup) => backup.name == manual), isTrue);
    expect(listed.any((backup) => backup.name == otherScope), isTrue);
    expect(
      listed.where((backup) => backup.scope == 'aaaaaaaa'),
      hasLength(WebDavBackupService.keepAutomaticBackups),
    );

    final downloaded = await service.download(
      server.connection(),
      listed.first,
    );
    expect(downloaded, bytes);
    expect(
      server.requests,
      contains(
        'DELETE ${server.folderPath}'
        'keycase-auto-aaaaaaaa-20260101-000000-000-00000001.kcbak',
      ),
    );
    expect(
      server.requests,
      contains(
        'DELETE ${server.folderPath}'
        'keycase-auto-aaaaaaaa-20260102-000000-000-00000002.kcbak',
      ),
    );
  });

  test('手动上传不清理已有备份，且重复文件名不覆盖', () async {
    final bytes = await makeVaultBytes();
    server.directories.add(server.folderPath);
    final manualName = buildManualWebDavBackupName(
      DateTime.utc(2026, 1, 1),
      'deadbeef',
    );
    server.files['${server.folderPath}$manualName'] = Uint8List.fromList(<int>[
      9,
    ]);
    final result = await service.upload(
      server.connection(),
      bytes,
      kind: WebDavUploadKind.manual,
      scope: 'unused',
    );
    expect(result.fileName, startsWith('keycase-manual-'));
    expect(server.files, hasLength(2));

    // 文件名重复时返回 preconditionFailed，不覆盖服务器上的原文件。
    server.files.clear();
    final collided = buildManualWebDavBackupName(
      DateTime.utc(2026, 12, 19, 12, 34, 56, 789),
      '00000002',
    );
    server.files['${server.folderPath}$collided'] = Uint8List.fromList(<int>[
      7,
    ]);
    await expectLater(
      service.upload(
        server.connection(),
        bytes,
        kind: WebDavUploadKind.manual,
        scope: 'unused',
      ),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.preconditionFailed,
        ),
      ),
    );
    expect(server.files['${server.folderPath}$collided'], <int>[7]);
  });

  test('列表为空时返回空，下载非容器报 notABackup', () async {
    server.directories.add(server.folderPath);
    expect(await service.listBackups(server.connection()), isEmpty);
    final name = buildManualWebDavBackupName(
      DateTime.utc(2026, 1, 1),
      'deadbeef',
    );
    server.files['${server.folderPath}$name'] = Uint8List.fromList(
      utf8.encode('not a vault'),
    );
    final listed = await service.listBackups(server.connection());
    await expectLater(
      service.download(server.connection(), listed.single),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.notABackup,
        ),
      ),
    );
  });

  test('认证、目录不存在、重定向和服务器错误映射为稳定错误码', () async {
    final connection = server.connection();
    server.requireAuth = false;
    server.failMethod = 'MKCOL';
    server.failStatus = 401;
    await expectLater(
      service.testConnection(connection),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.unauthorized,
        ),
      ),
    );
    server.failStatus = 409;
    await expectLater(
      service.testConnection(connection),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.notFound,
        ),
      ),
    );
    server.failMethod = null;
    server.redirectMethod = 'MKCOL';
    final before = server.requests.length;
    await expectLater(
      service.testConnection(connection),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.redirected,
        ),
      ),
    );
    expect(server.requests.length, before + 1);
  });

  test('非私网 HTTP 与未确认的私网 HTTP 在发请求前被拒绝', () async {
    final public = WebDavConnection(
      baseUri: WebDavEndpoint.normalize('https://dav.example.com/dav/'),
      username: _user,
      password: _pass,
    ).copyWith(baseUri: Uri.parse('http://example.com/dav/'));
    await expectLater(
      client.ensureFolder(public, null),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.insecureUrlNotAllowed,
        ),
      ),
    );
    final unconfirmed = server.connection(allowInsecureHttp: false);
    await expectLater(
      client.ensureFolder(unconfirmed, null),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.insecureHttpNotConfirmed,
        ),
      ),
    );
    expect(server.requests, isEmpty);
  });

  test('下载超过上限在 Content-Length 阶段直接拒绝', () async {
    server.directories.add(server.folderPath);
    final name = buildManualWebDavBackupName(
      DateTime.utc(2026, 1, 1),
      'deadbeef',
    );
    final path = '${server.folderPath}$name';
    server.files[path] = Uint8List(16);
    await expectLater(
      client.getBytes(
        server.connection(),
        Uri.parse('${server.baseUrl()}KeyCase/$name'),
        maxBytes: 8,
      ),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.responseTooLarge,
        ),
      ),
    );
  });

  test('chunked 响应流式计数超限，取消和超时都映射为错误码', () async {
    final chunked = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => chunked.close(force: true));
    chunked.listen((request) async {
      request.response.statusCode = 200;
      request.response.add(Uint8List(12));
      await request.response.flush();
      await request.response.close();
    });
    final connection = WebDavConnection(
      baseUri: WebDavEndpoint.normalize(
        'http://127.0.0.1:${chunked.port}/dav/',
      ),
      username: _user,
      password: _pass,
      allowInsecureHttp: true,
    );
    await expectLater(
      client.getBytes(
        connection,
        Uri.parse('http://127.0.0.1:${chunked.port}/dav/file'),
        maxBytes: 8,
      ),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.responseTooLarge,
        ),
      ),
    );
    await chunked.close(force: true);

    final stalled = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => stalled.close(force: true));
    stalled.listen((request) async {
      request.response.statusCode = 200;
      request.response.add(Uint8List(1));
      await request.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      try {
        await request.response.close();
      } catch (_) {
        // 客户端关闭连接时忽略服务端写入异常。
      }
    });
    final stalledConnection = WebDavConnection(
      baseUri: WebDavEndpoint.normalize(
        'http://127.0.0.1:${stalled.port}/dav/',
      ),
      username: _user,
      password: _pass,
      allowInsecureHttp: true,
    );
    final token = WebDavCancelToken();
    final future = client.getBytes(
      stalledConnection,
      Uri.parse('http://127.0.0.1:${stalled.port}/dav/file'),
      maxBytes: 1024,
      token: token,
    );
    Timer(const Duration(milliseconds: 30), token.cancel);
    await expectLater(
      future,
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.cancelled,
        ),
      ),
    );
    await stalled.close(force: true);

    final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slow.close(force: true));
    slow.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      request.response.statusCode = 201;
      try {
        await request.response.close();
      } catch (_) {
        // 客户端超时后忽略服务端写入异常。
      }
    });
    final slowClient = WebDavClient(
      timeouts: const WebDavTimeouts(
        connect: Duration(milliseconds: 100),
        response: Duration(milliseconds: 30),
        idle: Duration(milliseconds: 30),
        total: Duration(milliseconds: 300),
      ),
    );
    final slowConnection = WebDavConnection(
      baseUri: WebDavEndpoint.normalize('http://127.0.0.1:${slow.port}/dav/'),
      username: _user,
      password: _pass,
      allowInsecureHttp: true,
    );
    await expectLater(
      slowClient.ensureFolder(slowConnection, null),
      throwsA(
        isA<WebDavException>().having(
          (error) => error.code,
          'code',
          WebDavErrorCode.timeout,
        ),
      ),
    );
    await slow.close(force: true);
  });
}
