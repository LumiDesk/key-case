// 发版脚本：dart run scripts/publish.dart patch|minor|major|X.Y.Z [--dry-run]
//
// 脚本执行：版本预检 → 本地检查与提交 → 推送分支 → 开 PR → 等待检查 →
// merge commit 合并 → 回到 main → 打 tag → 推送 tag。
// 签名构建与预发布由 .github/workflows/release.yml 完成。
// 打标签会触发远端 CI，因此必须由用户明确要求后才能执行。
// 这是命令行脚本，输出就是产品本身，因此豁免 avoid_print。
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  try {
    await _publish(args);
  } on _PublishException catch (error) {
    stderr.writeln(error.message);
    exitCode = error.code;
  } catch (error) {
    stderr.writeln('发版失败：$error');
    exitCode = 1;
  }
}

class _PublishException implements Exception {
  const _PublishException(this.message, [this.code = 1]);

  final String message;
  final int code;
}

Future<void> _publish(List<String> args) async {
  final dryRun = args.contains('--dry-run');
  final positional = args.where((arg) => !arg.startsWith('--')).toList();
  if (positional.isEmpty) {
    throw const _PublishException(
      '用法: dart run scripts/publish.dart patch|minor|major|X.Y.Z [--dry-run]',
      64,
    );
  }

  final pubspec = File('pubspec.yaml');
  final content = await pubspec.readAsString();
  final match = RegExp(
    r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$',
    multiLine: true,
  ).firstMatch(content);
  if (match == null) {
    throw const _PublishException('pubspec.yaml 里找不到 version: X.Y.Z+N');
  }
  final current = (
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  );
  final build = int.parse(match.group(4)!);

  final (int, int, int) next;
  switch (positional.first) {
    case 'major':
      next = (current.$1 + 1, 0, 0);
    case 'minor':
      next = (current.$1, current.$2 + 1, 0);
    case 'patch':
      next = (current.$1, current.$2, current.$3 + 1);
    default:
      next = _parseExplicitVersion(positional.first);
      if (!_isGreater(next, current)) {
        throw const _PublishException('目标版本必须严格大于当前版本。', 64);
      }
  }

  final version = '${next.$1}.${next.$2}.${next.$3}';
  final nextBuild = build + 1;
  print(
    '版本: ${match.group(0)!.replaceFirst('version: ', '')} -> $version+$nextBuild',
  );

  _checkReleaseNotes(version);

  if (dryRun) {
    print('--dry-run：版本与发版材料检查通过，跳过写入与提交');
    return;
  }

  await _requireCleanTree();
  await _requireGhAuth();
  await _ensureTagUnused(version);
  await _ensureBranchUnused('release/v$version');

  final branch = 'release/v$version';
  await _run(<String>['git', 'checkout', '-b', branch]);
  var committed = false;
  try {
    await pubspec.writeAsString(
      content.replaceFirst(match.group(0)!, 'version: $version+$nextBuild'),
    );
    await File('lib/app/app_version.dart').writeAsString(
      "const String kAppVersion = '$version';\n"
      'const int kAppBuildNumber = $nextBuild;\n',
    );
    await _run(<String>['dart', 'format', '.']);
    await _run(<String>['flutter', 'analyze']);
    await _run(<String>['flutter', 'test']);
    await _run(<String>[
      'git',
      'add',
      'pubspec.yaml',
      'lib/app/app_version.dart',
    ]);
    await _run(<String>['git', 'commit', '-m', 'chore: release v$version']);
    committed = true;
  } catch (_) {
    if (!committed) {
      stderr.writeln('本地检查失败，清理尚未提交的发版分支…');
      await _tryRun(<String>[
        'git',
        'restore',
        '--source=HEAD',
        '--staged',
        '--worktree',
        'pubspec.yaml',
        'lib/app/app_version.dart',
      ]);
      await _tryRun(<String>['git', 'checkout', 'main']);
      await _tryRun(<String>['git', 'branch', '-D', branch]);
    }
    rethrow;
  }

  final releaseSha = (await _capture(<String>['git', 'rev-parse', 'HEAD']))
      .trim();
  await _run(<String>['git', 'push', '-u', 'origin', branch]);
  await _run(<String>['gh', 'pr', 'create', '--fill', '--base', 'main']);
  print('等待 PR 检查通过（格式、analyze、测试都在 PR 上跑）…');
  await _waitForChecks();
  await _run(<String>['gh', 'pr', 'checks', '--watch', '--interval', '20']);
  await _waitForMergeable();

  await _run(<String>['gh', 'pr', 'merge', '--merge', '--delete-branch']);
  await _run(<String>['git', 'checkout', 'main']);
  await _run(<String>['git', 'pull', '--ff-only']);
  await _tryRun(<String>['git', 'branch', '-D', branch]);
  await _run(<String>['git', 'tag', 'v$version', releaseSha]);
  await _run(<String>['git', 'push', 'origin', 'v$version']);
  print('已合并 PR 并推送 tag v$version，CI 会构建签名 APK 并创建预发布。');
  print('真机验收通过后提升为 Latest：');
  print('  gh release edit v$version --prerelease=false --latest');
}

(int, int, int) _parseExplicitVersion(String value) {
  final parts = value.split('.');
  if (parts.length != 3) {
    throw const _PublishException('版本号必须是 patch / minor / major 或 X.Y.Z', 64);
  }
  final parsed = <int>[];
  for (final part in parts) {
    final number = int.tryParse(part);
    if (number == null || number < 0) {
      throw const _PublishException('版本号每一段都必须是非负整数。', 64);
    }
    parsed.add(number);
  }
  return (parsed[0], parsed[1], parsed[2]);
}

bool _isGreater((int, int, int) a, (int, int, int) b) {
  if (a.$1 != b.$1) return a.$1 > b.$1;
  if (a.$2 != b.$2) return a.$2 > b.$2;
  return a.$3 > b.$3;
}

Future<void> _requireCleanTree() async {
  final status = await _capture(<String>['git', 'status', '--porcelain']);
  if (status.trim().isNotEmpty) {
    throw const _PublishException('工作区不干净，先提交或清理再发版。');
  }
}

Future<void> _requireGhAuth() async {
  final result = await Process.run('gh', <String>[
    'auth',
    'status',
  ], runInShell: true);
  if (result.exitCode != 0) {
    throw const _PublishException('gh CLI 未登录或不可用，无法创建/合并发布 PR。');
  }
}

Future<void> _ensureTagUnused(String version) async {
  final local = await Process.run('git', <String>[
    'rev-parse',
    '--verify',
    '--quiet',
    'refs/tags/v$version',
  ], runInShell: true);
  if (local.exitCode == 0) {
    throw _PublishException('本地 tag v$version 已存在，不能复用。');
  }
  final remote = await _capture(<String>[
    'git',
    'ls-remote',
    '--tags',
    'origin',
    'refs/tags/v$version',
  ]);
  if (remote.trim().isNotEmpty) {
    throw _PublishException('远端 tag v$version 已存在，不能复用。');
  }
}

Future<void> _ensureBranchUnused(String branch) async {
  final result = await Process.run('git', <String>[
    'show-ref',
    '--verify',
    '--quiet',
    'refs/heads/$branch',
  ], runInShell: true);
  if (result.exitCode == 0) {
    throw _PublishException('本地分支 $branch 已存在，先处理或删除它。');
  }
}

Future<void> _waitForChecks() async {
  for (var attempt = 0; attempt < 12; attempt++) {
    final result = await Process.run('gh', <String>[
      'pr',
      'checks',
      '--json',
      'name,state',
    ], runInShell: true);
    final output = result.stdout.toString().trim();
    if (output.startsWith('[') && output != '[]') {
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 5));
  }
  throw const _PublishException('PR 检查在等待后仍未注册，停止合并。');
}

Future<void> _waitForMergeable() async {
  for (var attempt = 0; attempt < 6; attempt++) {
    final raw = await _capture(<String>[
      'gh',
      'pr',
      'view',
      '--json',
      'mergeStateStatus,mergeable',
    ]);
    final state = jsonDecode(raw) as Map<String, Object?>;
    if (state['mergeStateStatus'] == 'CLEAN' &&
        state['mergeable'] == 'MERGEABLE') {
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 5));
  }
  throw const _PublishException('PR 未达到 CLEAN/MERGEABLE，停止合并。');
}

/// 发版前的必填项检查：CHANGELOG 段与发布说明文件，规则见 docs/dev/release.md。
void _checkReleaseNotes(String version) {
  final notes = File('docs/release-notes/v$version.md');
  if (!notes.existsSync() || notes.readAsStringSync().trim().isEmpty) {
    throw _PublishException(
      '缺少发布说明：docs/release-notes/v$version.md\n'
      '先按 docs/dev/release.md 的模板写好，再执行发版。',
    );
  }
  final changelog = File('CHANGELOG.md').readAsStringSync();
  final header = RegExp(
    '^## \\[$version\\].*\$',
    multiLine: true,
  ).firstMatch(changelog);
  if (header == null) {
    throw _PublishException('CHANGELOG.md 缺少 ## [$version] 段，先记录用户可见变更。');
  }
  final rest = changelog.substring(header.end);
  final next = RegExp(r'^## ', multiLine: true).firstMatch(rest);
  final body = (next == null ? rest : rest.substring(0, next.start)).trim();
  if (body.isEmpty) {
    throw _PublishException('CHANGELOG.md 的 ## [$version] 段不能为空。');
  }
}

Future<String> _run(List<String> command) async {
  final result = await Process.run(
    command.first,
    command.sublist(1),
    runInShell: true,
  );
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  if (result.exitCode != 0) {
    throw _PublishException('命令失败: ${command.join(' ')}', result.exitCode);
  }
  return result.stdout.toString();
}

Future<String> _capture(List<String> command) async {
  final result = await Process.run(
    command.first,
    command.sublist(1),
    runInShell: true,
  );
  if (result.exitCode != 0) {
    stderr.write(result.stderr);
    throw _PublishException('命令失败: ${command.join(' ')}', result.exitCode);
  }
  return result.stdout.toString();
}

Future<void> _tryRun(List<String> command) async {
  try {
    await Process.run(command.first, command.sublist(1), runInShell: true);
  } on ProcessException {
    // 清理失败不覆盖最初的错误，留给人工检查分支状态。
  }
}
