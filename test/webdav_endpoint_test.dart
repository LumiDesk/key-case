import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keycase/app/webdav/webdav_client.dart';
import 'package:keycase/app/webdav/webdav_models.dart';

void main() {
  group('WebDavEndpoint', () {
    test('规范化集合地址并保留路径编码与层级', () {
      expect(
        WebDavEndpoint.normalize(' https://Example.COM/dav/files/a%20b/ ')
            .toString(),
        'https://example.com/dav/files/a%20b/',
      );
      expect(
        WebDavEndpoint.normalize('https://example.com').toString(),
        'https://example.com/',
      );
      expect(
        WebDavEndpoint.normalize('https://example.com/a//b').toString(),
        'https://example.com/a//b/',
      );
      final child = WebDavEndpoint.childUri(
        WebDavEndpoint.folderUri(
          WebDavEndpoint.normalize(
            'https://example.com/%E6%88%91%E7%9A%84%20%E5%A4%87%E4%BB%BD',
          ),
        ),
        'keycase-auto-0123abcd-20260101-010203-004-12345678.kcbak',
      );
      expect(
        child.toString(),
        contains('/%E6%88%91%E7%9A%84%20%E5%A4%87%E4%BB%BD/KeyCase/'),
      );
      expect(
        WebDavEndpoint.childUri(
          WebDavEndpoint.folderUri(
            WebDavEndpoint.normalize('https://example.com/dav/'),
          ),
          'a b.kcbak',
        ).toString(),
        'https://example.com/dav/KeyCase/a%20b.kcbak',
      );
    });

    test('拒绝 userinfo、query、fragment、空白与非法 scheme', () {
      for (final raw in <String>[
        '',
        'ftp://example.com/dav/',
        'https://user:pass@example.com/dav/',
        'https://example.com/dav/?token=1',
        'https://example.com/dav/#x',
        'https://example.com/a b/',
        'https:///no-host',
      ]) {
        expect(
          () => WebDavEndpoint.normalize(raw),
          throwsA(isA<WebDavException>()),
          reason: raw,
        );
      }
    });

    test('HTTP 只放行本机、私网、链路本地与 Tailscale/CGNAT', () {
      for (final raw in <String>[
        'http://localhost:8080/dav/',
        'http://nas.local/dav/',
        'http://disk.home.arpa/dav/',
        'http://127.0.0.1/dav/',
        'http://10.1.2.3/dav/',
        'http://172.16.0.1/dav/',
        'http://172.31.255.254/dav/',
        'http://192.168.1.2/dav/',
        'http://169.254.2.3/dav/',
        'http://100.64.0.2/dav/',
        'http://[::1]/dav/',
        'http://[fd00::1]/dav/',
        'http://[fe80::1]/dav/',
        'http://[::ffff:192.168.1.2]/dav/',
      ]) {
        expect(WebDavEndpoint.normalize(raw).scheme, 'http', reason: raw);
      }
      for (final raw in <String>[
        'http://example.com/dav/',
        'http://8.8.8.8/dav/',
        'http://172.32.0.1/dav/',
        'http://100.128.0.1/dav/',
        'http://localhost.evil.example/dav/',
        'http://[2001:db8::1]/dav/',
        'http://nas/dav/',
      ]) {
        expect(
          () => WebDavEndpoint.normalize(raw),
          throwsA(
            isA<WebDavException>().having(
              (error) => error.code,
              'code',
              WebDavErrorCode.insecureUrlNotAllowed,
            ),
          ),
          reason: raw,
        );
      }
    });

    test('http 需要显式确认，https 不需要', () {
      final http = WebDavEndpoint.normalize('http://192.168.1.20:5005/dav/');
      final https = WebDavEndpoint.normalize('https://example.com/dav/');
      expect(
        () => WebDavEndpoint.validateTransport(http, allowInsecureHttp: false),
        throwsA(
          isA<WebDavException>().having(
            (error) => error.code,
            'code',
            WebDavErrorCode.insecureHttpNotConfirmed,
          ),
        ),
      );
      WebDavEndpoint.validateTransport(http, allowInsecureHttp: true);
      WebDavEndpoint.validateTransport(https, allowInsecureHttp: false);
    });
  });

  group('WebDavConnection', () {
    final base = WebDavEndpoint.normalize('https://dav.example.com/dav/');

    test('连接 JSON 往返且 toString 不泄漏账号密码', () {
      final connection = WebDavConnection(
        baseUri: base,
        username: 'alice',
        password: 'app password: with spaces',
      );
      final restored = WebDavConnection.decodeSecret(connection.encodeSecret());
      expect(restored.baseUri, base);
      expect(restored.username, 'alice');
      expect(restored.password, 'app password: with spaces');
      expect(restored.allowInsecureHttp, isFalse);
      expect(restored.toString(), isNot(contains('alice')));
      expect(restored.toString(), isNot(contains('app password')));
    });

    test('非法凭据与损坏密文载荷被拒绝', () {
      for (final (user, pass) in <(String, String)>[
        ('', 'x'),
        ('a:b', 'x'),
        ('a\nb', 'x'),
        ('alice', ''),
        ('alice', 'a\u0000b'),
      ]) {
        expect(
          () => WebDavConnection.validateCredentials(user, pass),
          throwsA(isA<WebDavException>()),
        );
      }
      expect(
        () => WebDavConnection.decodeSecret('not json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WebDavConnection.decodeSecret('{"version":1}'),
        throwsA(isA<FormatException>()),
      );
      final publicHttp = jsonEncode(<String, Object?>{
        'version': 1,
        'url': 'http://example.com/dav/',
        'username': 'u',
        'password': 'p',
        'allowInsecureHttp': true,
      });
      expect(
        () => WebDavConnection.decodeSecret(publicHttp),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('备份命名与清理策略', () {
    final time = DateTime.utc(2026, 12, 19, 12, 34, 56, 789);

    test('自动/手动名称严格往返，大小写和路径式名称被拒绝', () {
      final scope = '0123abcd';
      final auto = buildAutomaticWebDavBackupName(scope, time, 'deadbeef');
      expect(auto, 'keycase-auto-0123abcd-20261219-123456-789-deadbeef.kcbak');
      final autoBackup = parseWebDavRemoteBackupName(auto, sizeBytes: 123)!;
      expect(autoBackup.automatic, isTrue);
      expect(autoBackup.scope, scope);
      expect(autoBackup.createdAt, time);
      expect(autoBackup.sizeBytes, 123);

      final manual = buildManualWebDavBackupName(time, 'cafebabe');
      expect(manual, 'keycase-manual-20261219-123456-789-cafebabe.kcbak');
      final manualBackup = parseWebDavRemoteBackupName(manual)!;
      expect(manualBackup.automatic, isFalse);
      expect(manualBackup.scope, isNull);
      expect(manualBackup.createdAt, time);

      for (final invalid in <String>[
        '../keycase-manual-20261219-123456-789-cafebabe.kcbak',
        'KeyCase-manual-20261219-123456-789-cafebabe.kcbak',
        'keycase-manual-20261319-123456-789-cafebabe.kcbak',
        'keycase-manual-20261219-123456-789-CAFEBABE.kcbak',
        'keycase-auto-0123ABCD-20261219-123456-789-deadbeef.kcbak',
        'keycase-auto-0123abcd-20261219-123456-789-deadbee.kcbak',
        'keycase-20261219-123456-789-deadbeef.kcbak',
        'notes.txt',
      ]) {
        expect(parseWebDavRemoteBackupName(invalid), isNull, reason: invalid);
      }
    });

    test('清理只处理同 scope 自动备份，保留最新 10 份且保护本次文件', () {
      WebDavRemoteBackup auto(String scope, int minute, {String? name}) {
        final suffix = minute.toString().padLeft(2, '0');
        return parseWebDavRemoteBackupName(
          name ??
              buildAutomaticWebDavBackupName(
                scope,
                DateTime.utc(2026, 1, 1, 0, minute),
                '$suffix$suffix$suffix$suffix',
              ),
        )!;
      }

      final backups = <WebDavRemoteBackup>[
        for (var minute = 0; minute < 12; minute++) auto('aaaaaaaa', minute),
        auto('bbbbbbbb', 13),
        parseWebDavRemoteBackupName(
          'keycase-manual-20260101-000000-000-deadbeef.kcbak',
        )!,
      ];
      // 故意让本次文件的时间最早，验证 protectName 不会被排到 10 份之外后删掉。
      final prune = webDavBackupsToPrune(
        backups,
        scope: 'aaaaaaaa',
        keep: 10,
        protectName: backups.first.name,
      );
      expect(prune.map((item) => item.createdAt.minute).toSet(), <int>{1});
      final withoutProtect = webDavBackupsToPrune(
        backups,
        scope: 'aaaaaaaa',
        keep: 10,
      );
      expect(withoutProtect.map((item) => item.createdAt.minute).toSet(), <int>{
        0,
        1,
      });
    });
  });

  group('PROPFIND XML 解析', () {
    test('合并成功 propstat，跳过目录与失败属性，兼容前缀和百分号 href', () {
      const xml = '''
<?xml version="1.0"?>
<D:multistatus xmlns:D="DAV:" xmlns:x="urn:other">
  <D:response><D:href>/dav/KeyCase/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop>
      <D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
  <D:response><D:href>/dav/KeyCase/keycase-manual-20260101-000000-000-deadbeef.kcbak</D:href>
    <D:propstat><D:prop><D:resourcetype/><D:getcontentlength>2048</D:getcontentlength></D:prop>
      <D:status>HTTP/1.1 200 OK</D:status></D:propstat>
    <D:propstat><D:prop><D:getcontentlength>9999</D:getcontentlength></D:prop>
      <D:status>HTTP/1.1 404 Not Found</D:status></D:propstat>
  </D:response>
  <D:response><D:href>/dav/KeyCase/%E5%A4%87%E4%BB%BD.kcbak</D:href>
    <x:propstat><x:status>HTTP/1.1 200 OK</x:status><x:prop>
      <x:getcontentlength>3</x:getcontentlength>
      <x:getlastmodified>Mon, 05 Jan 2026 09:08:07 GMT</x:getlastmodified>
      <x:resourcetype/></x:prop></x:propstat>
  </D:response>
  <D:response><D:href>/dav/KeyCase/broken</D:href>
    <D:propstat><D:prop><D:getcontentlength>10</D:getcontentlength></D:prop>
      <D:status>HTTP/1.1 500 Oops</D:status></D:propstat>
  </D:response>
</D:multistatus>''';
      final resources = parseWebDavPropfind(xml);
      expect(resources, hasLength(4));
      expect(resources[0].isCollection, isTrue);
      expect(resources[1].isCollection, isFalse);
      expect(resources[1].sizeBytes, 2048);
      expect(resources[1].modifiedAt, isNull);
      expect(Uri.parse(resources[2].href).pathSegments.last, '备份.kcbak');
      expect(resources[2].sizeBytes, 3);
      expect(resources[2].modifiedAt, DateTime.utc(2026, 1, 5, 9, 8, 7));
      expect(resources[3].sizeBytes, isNull);
    });

    test('畸形 XML 与非 multistatus 根元素映射为 invalidResponse', () {
      for (final xml in <String>[
        '<not-closed>',
        '<root><response/></root>',
        '',
      ]) {
        expect(
          () => parseWebDavPropfind(xml),
          throwsA(
            isA<WebDavException>().having(
              (error) => error.code,
              'code',
              WebDavErrorCode.invalidResponse,
            ),
          ),
        );
      }
    });
  });
}
