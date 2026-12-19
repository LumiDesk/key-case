# 架构导览

执行规则以 [AGENTS.md](../../AGENTS.md) 为准；本文件只做源码导航。

KeyCase 只交付 Android，权威数据是应用私有目录里的单个加密容器 `vault.kcv`。
`main.dart` 创建 `KeyCaseController` 并等待 `bootstrap()`，随后把
`KeyCaseScope` 注入组件树；页面从 Controller 读状态、调方法，不接触文件与 Keystore。

| 领域 | 源码 |
|---|---|
| 容器格式与编解码 | `lib/app/vault/vault_container.dart`、`vault_migrations.dart` |
| 文件仓库与会话 | `lib/app/vault/vault_repository.dart`（原子写、写互斥、isolate KDF） |
| 备份 | `lib/app/vault/backup_service.dart`（快照轮转、SAF 导出/导入） |
| 查询与排序 | `lib/app/vault/vault_query.dart` |
| 加密原语 | `lib/app/crypto/`（Argon2id、AES-GCM、Base32、安全随机） |
| 令牌计算 | `lib/app/otp/otp.dart`、`otp_clock.dart`（全应用唯一 ticker） |
| 第三方导入 | `lib/app/import/`（otpauth、Aegis、Google 迁移、合并去重） |
| 模型 | `lib/app/models/`，`models.dart` 是稳定 barrel；v2 用互斥的 `LoginData` / `TokenData` |
| 状态 | `keycase_controller.dart` + `keycase_controller_ops.dart`（extension）、`keycase_state.dart`、`keycase_scope.dart`；Controller 内串行写队列 |
| 偏好 | `lib/app/data/preferences_store.dart`（SharedPreferences 单键 JSON） |
| 安全审计 | `lib/app/security/security_audit.dart` |
| 原生能力 | `lib/app/platform/native_bridge.dart` ↔ `android/.../MainActivity.kt` + `VaultKeyStore.kt`（FLAG_SECURE、Keystore、SAF 目录、流式导入与导出文档） |
| 生物识别 | `lib/app/platform/biometric_auth.dart`（local_auth） |
| 图标 | `lib/app/icons/`（`icon_packs.dart` 多包注册表、SVG 文本缓存、品牌匹配、许可证登记） |
| 更新检查 | `lib/app/update/update_checker.dart` |
| 页面 | `lib/pages/`；共用弹层入口在 `pages/sheets.dart`；设置首页与二级页分别在 `settings_page.dart`、`settings_sections.dart` |
| 设计令牌与字体 | `lib/app/app_theme.dart`、`lib/app/app_typography.dart`（系统界面字体、验证码专用 JetBrains Mono 子集与许可证登记） |
| 轻反馈 | `lib/app/feedback.dart` |
| 日志 | `lib/app/logging/app_logger.dart` |
| 工具函数 | `lib/app/util/`（日期、网址、密码生成） |

## 数据流

1. 启动：`bootstrap()` 读偏好 → 判断 `vault.kcv` 是否存在 → `missing` / `locked`。
2. 解锁：`VaultRepository.unlock` 在 isolate 里跑 Argon2id + AES-GCM，返回 `UnlockedVault`
   （header + vault key + `VaultData`）。
3. 修改：页面调用 Controller 的写方法 → 操作队列串行执行 → 基于执行时的最新 `VaultData`
   构造新状态 → `VaultRepository.save`（会话 epoch 校验、临时文件写完后在无 await 的提交点
   复核 epoch 并 rename）→ 更新内存状态 → 可选自动快照（内容型修改与 HOTP 计数递增）。
4. 锁定：Repository 递增 epoch、清零 vault key；Controller 清空内存数据，并用全屏解锁路由
   盖住当前页面；在途写操作发现 epoch 变化后丢弃，不会复活会话。解锁后回到锁定前的页面。
   后台/超时由 `handleAppPaused` / `handleAppResumed` 驱动。
5. 换会话：解锁、恢复备份和改密都在 Repository 串行提交点复核并递增 epoch；Controller 也维护
   会话代数，跨 `await` 的收尾发现代数变化就丢弃。页面只能移除自己的路由，不能在锁屏
   路由位于栈顶时调用顶层 `pop/push`。系统选择器通过 `runExternalActivity` 成对登记。

## 分层边界

- **UI** 只依赖 `KeyCaseController` 与 `KeyCaseScope`，不 import 文件、Keystore 或容器实现。
- **Controller** 持有 `KeyCaseState` 与 `AppPreferences`，把 `KeyCaseError` / `KeyCaseNotice`
  交给 `messages.dart` 翻译；不直接拼用户文案。
- **Repository** 独占解锁会话、vault key 与写队列；所有落盘都经过它。
- **Container** 只负责 `KCV1` 编解码与密码学参数，不感知页面与偏好。
