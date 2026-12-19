---
name: release
description: Use when the user asks to publish a new KeyCase version (patch, minor, or major) — merges the feature branch into main with a real merge commit, deletes merged branches, prepares docs and release notes, runs scripts/publish.dart, watches CI to green, fixes trivial failures without asking, and reports the pre-release with its assets.
---

# 发版

把「合并 → 清理 → 准备发版材料 → 发版 → 等 CI → 验收 → 汇报」固化成一条可复现的路径。
这是**用户可见的对外动作**：没有明确授权时，只做到“准备完毕”就停。

规则与检查清单见 `docs/dev/release.md`；本文件只写执行步骤。

## 前提

- 用户明确说了要发版，并给了 `patch` / `minor` / `major`。
- 工作区干净，`main` 与 `origin/main` 同步；先 `git fetch origin && git status` 核对。
- `gh auth status` 正常；`signing/` 里的签名材料在库内，不需要额外配 Secret。

## 1. 合并到 main（非快进）

```bash
git push -u origin <branch>
gh pr create --fill --base main
gh pr checks --watch
gh pr view --json mergeStateStatus,mergeable
gh pr merge --merge --delete-branch        # 只有 CLEAN + MERGEABLE 才合并
git checkout main && git pull --ff-only
```

`main` 受保护，必须走 PR；不存在直接推送 main 的 fallback。不要 squash 或 rebase。

## 2. 清理已合并的分支

```bash
git branch --merged main | grep -v '^\*' | xargs -r git branch -d
git fetch --prune
```

只删**已合并**的分支。

## 3. 在分支上写齐三份材料

三份文件缺一不可，写完后先在分支提交并开 PR，经检查通过、合并进 main，再回到干净的 `main`：

| 文件 | 要求 |
|---|---|
| `CHANGELOG.md` | 新增 `## [X.Y.Z] - YYYY-MM-DD` 段，英文，只写用户可见变化，段不能为空 |
| `docs/release-notes/vX.Y.Z.md` | Release 正文，英文，模板见 `docs/dev/release.md`，文件不能为空 |
| `README.md` | `Project status` 的 `Current release` 改为新版本 |

提交信息用 `docs: prepare vX.Y.Z release`。设计取舍、被否决的方案写进 `.agents/notes/`，不要塞进 `docs/`。

## 4. 跑发版脚本

```bash
dart run scripts/publish.dart patch        # 或 minor / major
```

脚本会先检查工作区干净、gh 已登录、显式版本严格大于当前版本、tag 未占用、三份材料有效；
随后才切出 `release/vX.Y.Z`，改版本、格式化、analyze、test、提交、推送分支、开 PR、
等 PR 检查变绿并确认 `CLEAN + MERGEABLE`，最后 merge commit、回到 main、在发版提交上打 tag 并推送。

本地检查/提交失败时，脚本会恢复 `pubspec.yaml` 与 `lib/app/app_version.dart`、回到 main
并删除未提交的发版分支；PR 已创建或已合并后失败则保留分支与 PR，先查看失败步骤，不要直接
重跑 `publish`（版本号已经写入）；修正后按 release.md 的失败处置继续或改发下一个 patch。

`--dry-run` 只做版本递增校验与发版材料检查，不写文件、不访问网络。

## 5. 盯着 CI 到绿

```bash
gh run list --limit 3
gh run watch <run-id> --exit-status
```

`release.yml` 先构建签名 arm64 APK、校验 APK 仅含 `arm64-v8a` 原生库并生成 sha256，
再在独立发布作业中创建**预发布**。失败处置：

| 情况 | 处置 |
|---|---|
| 格式、lint、测试期望过期 | 直接修，重跑，不用汇报 |
| 依赖下载 5xx、runner 抖动 | 重跑同一 job；连续两次同因失败才升级 |
| 缺发布说明或版本/tag 不一致 | 不移动旧 tag；修正后发下一个 patch 版本 |
| 需要改产品行为、容器格式或签名 | **停下来汇报** |
| 同一个错误修了两次还在 | **停下来汇报**，给日志和已试过的方案 |

## 6. 验收预发布

```bash
gh release view vX.Y.Z --json isPrerelease,assets,body
```

确认预发布、APK 与 `.sha256` 都在、正文来自发布说明文件。**不要**在这一步提升 Latest。
发布候选的模拟器与真机验收按 `docs/dev/testing.md` 执行；真机验收通过后才由用户确认提升。

## 7. 汇报

1. 版本与 tag，分支合并方式。
2. Release 链接、资产名、sha256。
3. CI 结论；修过什么。
4. 验收结果与清单（`docs/dev/testing.md`），未做的项明确说明。
5. 遗留风险 / 需要用户决定的事。
6. 提升命令：`gh release edit vX.Y.Z --prerelease=false --latest`。

## Never

- Never 未经授权打 tag 或发 release。
- Never 直接推送 `main` 绕过 PR；Never `git push --force` 到 `main`。
- Never 移动、删除、复用已推送的 tag；Never squash 或 rebase 合并到 `main`。
- Never 替换已上传的 APK；验收不通过就用下一个 `patch` 重发。
- Never 替换或扩散 `signing/` 里的签名材料。
