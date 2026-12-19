# WebDAV 备份与统一弹窗组件开发文档

> 状态：proposed（2026-12-19，待确认后实施）
>
> 结论：为 KeyCase 增加可选的 WebDAV 加密备份（手动上传、解锁期间的自动上传、从设置页和锁屏/首次安装页恢复），继续只上传现有 `.kcbak` 加密容器；同时把全部 Material Dialog 和文本输入底部弹层迁移到 `lumidesk_flutter_ui` 仓库中的 `solid_dialog` 包。

## 1. 背景与目标

当前备份只写到用户选定的 SAF 目录：设备丢失、损坏、应用数据被清除，或者 SAF 授权失效时，备份和原库可能一起丢失；用户手工复制到其他位置也依赖额外操作。WebDAV 把同一份已加密容器送到用户自己的远端存储，补上异地副本这一环，同时不引入 LumiDesk 账号、云服务或同步协议。

本次目标：

1. 增加可选的 WebDAV 连接配置、连通性测试、手动上传、自动上传、远端备份列表和恢复。
2. 保留本地 SAF 备份，不改变 `.kcbak` 容器格式、口令派生和加密方式。
3. 远端只保存密文；WebDAV 账号凭据不明文落盘、不写日志。
4. 设置页可恢复；首次安装和本地库丢失时的认证页也可从 WebDAV 恢复。
5. 用 `solid_dialog` 替换应用内全部 Material Dialog；将目前用底部弹层承载的文本/密码输入统一改为 SolidDialog，底部弹层只承载动态选择类内容。

明确不做：

- 不做多设备实时同步、字段级合并或冲突合并。WebDAV 是备份副本，恢复是整库替换。
- 不做应用关闭或锁屏期间的定时后台上传；不引入 WorkManager、前台服务或常驻通知。
- 不支持 S3、Google Drive 等其它提供商，不做 WebDAV Digest/NTLM/OAuth、客户端证书或自签名证书绕过。
- 不提供远端任意文件浏览或完整文件管理器；只读取、下载和按保留规则清理本应用命名的 `.kcbak`。
- 不提升 `VaultData.currentSchemaVersion`，不把 WebDAV 配置写进保险库容器。
- 不修改或私有 fork `solid_dialog`；使用 pub.dev 上的正式包。
- 本轮不 push、不打标签、不发版；发布仍需单独明确授权。

## 2. 已与用户确认的决策

| 主题 | 已确认选择 | 设计后果 |
|---|---|---|
| 传输安全 | HTTPS + 局域网 HTTP | HTTPS 走系统证书校验；HTTP 只允许本机/内网目标，并在首次连接前要求显式确认；公网 HTTP 一律拒绝 |
| 自动上传时机 | 仅在应用运行且保险库已解锁时 | 数据变化后合并上传，解锁/回前台时重试未完成项；不承诺被杀进程后的后台执行 |
| 灾难恢复入口 | 首发就提供锁屏/首次安装页的 WebDAV 恢复 | 认证页允许临时输入连接信息，不依赖已解锁或已保存配置 |
| 弹窗迁移范围 | 所有 Dialog + 文本/密码输入 | `showKcConfirm`、`showKcInfo`、`showKcTextInput`、改密框、更新提示全部改用 SolidDialog；图标、取色等动态内容面板继续用底部弹层 |

## 3. 调研结论

### 3.1 KeyCase 当前备份链路

- 本地快照由 Controller 在成功保存后调用，写入用户选定的 SAF 目录下的 `KeyCase/`，保留最近 10 份；每进程会话最多每分钟一份。自动快照失败只记日志，不影响本地保存结果。
- `lastBackupAt` 目前只有一个时间戳，本地和未来 WebDAV 共享它会混淆“哪个目标成功了”。WebDAV 需要有独立的上次成功时间、待上传状态和失败状态。
- 容器有统一大小上限（`VaultContainer.maxContainerBytes`，约 65 MiB）。上传主体就是已封好的加密容器字节；下载也必须在同一上限内做有界读取。
- Controller 的 `_opTail` 串行化会修改保险库的操作。WebDAV 网络请求绝不能放进这条队列等待，否则离线或服务器超时会阻塞后续所有编辑。正确做法是：保存成功后把已封好的密文字节和 revision 交给独立的同步协调器。
- 锁定、恢复备份、改密已有 session generation / epoch 竞态保护。自动上传必须复用这套语义：锁定后取消在途传输，旧会话的完成回调不能更新新会话的状态或清除 pending。

### 3.2 可借鉴的 verifin 实现

参考同级的 `verifin` 项目。

值得借鉴：

- 单独的 WebDAV 客户端/配置/自动备份协调器，不由 UI 或 Repository 直接发请求。
- 连接测试不是只发一次请求：先建目录，再 `PROPFIND`，然后 `PUT` 一个写入探针并删除，证明“真的能在这里写备份”。
- `PROPFIND Depth: 1` 列目录，按应用文件名筛选远端备份；自动备份和手动备份用不同前缀，轮转只删自动备份。
- 单一运行标志避免自动上传重入；只有一个内容准备入口可复用；上传/下载可取消；列表响应和下载有大小上限。
- 主题里安装 `SolidDialogThemeData`；应用只保留本地化的薄封装和专用表单，页面直接用 `showSolidDialog` / `SolidDialog`。

不能照搬的地方：

- verifin 把 WebDAV 密码明文放在本机 KV。KeyCase 的“明文不落盘”边界不能接受，必须改为 Android Keystore 包裹的独立凭据存储。
- verifin 用正则解析 `PROPFIND` XML，并跟随重定向。这里改用 `xml` 包做命名空间解析，且不跟随任何重定向，避免解析歧义和凭据/方法被重定向利用。
- verifin 把备份下载到缓存文件。KeyCase 容器有 65 MiB 上限且本地导入本来就需要内存字节，所以改为有界内存下载，不产生额外文件。
- verifin 在远端所有目标间共享 `lastBackupAt`，清理失败常被静默吞掉。KeyCase 分开记录本地与 WebDAV 状态；上传成功但轮转失败会明确展示为非致命警告。
- verifin 的错误以用户可见字符串直接传播。KeyCase 继续遵守 `KeyCaseError` / `KeyCaseNotice` 枚举与 ARB 文案，HTTP 响应正文、URL、账号和服务器原始异常不进入 UI 或日志。

### 3.3 `lumidesk_flutter_ui` 的实际包结构

同级的 `lumidesk_flutter_ui` 是一个 pub workspace，不是单个名为 `lumidesk_flutter_ui` 的 Dart 包：当前有 `anchored_menu`（KeyCase 已在用 `^0.1.4`）和 `solid_dialog`。pub.dev 上 `solid_dialog` 最新版本为 **0.1.1**，要求 Flutter ≥ 3.47.2、Dart SDK `^3.13.2`，与 KeyCase 当前工具链匹配，运行时只依赖 Flutter。

因此依赖写成 `solid_dialog: ^0.1.1`，不引入本地路径依赖，也不改 KeyCase 的 `anchored_menu`。

`solid_dialog` 已具备本次需要的全部能力：不透明卡片；`neutral/info/warning/danger` 色调；`secondary/primary/destructive/destructiveText` 动作；滚动内容与键盘避让；两个按钮在大字号或三个以上按钮时纵向排列；按路由身份关闭的阻塞加载/进度框；遵守 `disableAnimations`；`SolidDialogThemeData` 扩展。缺口是内置文本输入只支持单行且会 trim、不能隐藏字符，也不适合多行，所以 KeyCase 用 `SolidDialog` 自建受控输入内容，而不是硬套内置 helper。

### 3.4 KeyCase 现有 Dialog 盘点

`lib/` 当前没有直接调用 `showDatePicker` 等其它弹窗。Material Dialog 的直接使用点是：

| 位置 | 用法 | 迁移方式 |
|---|---|---|
| `pages/sheets.dart` | `showKcInfo` 内 `AlertDialog` | `showSolidInfoDialog`，传应用本地化关闭文案 |
| `pages/sheets.dart` | `showKcConfirm` 内 `AlertDialog` | 自建 `SolidDialog` 薄封装，控制按钮文案与破坏性按钮对比度 |
| `pages/change_password_dialog.dart` | 改密表单 `AlertDialog` | 保留表单类，根组件改为 `SolidDialog`，由 `showSolidDialog<bool>` 打开 |
| `pages/settings_sections.dart` | 更新提示 `AlertDialog` | `showSolidDialog` + `SolidDialog`（info 色调），动作返回结果后打开 Release |
| `pages/sheets.dart` | `showKcTextInput` 是底部弹层 | 改为 `SolidDialog` 输入框，支持多行、隐藏字符、保留原始输入 |

使用这些入口的页面包括认证/恢复页、详情页、编辑页、回收站、数据与备份设置页等；函数签名保持兼容，调用方只改必要处。`showLicensePage` 是 Flutter 官方整页许可视图，不是 Dialog，保留。`showKcSheet`（图标选择器、图标库预览、取色器）继续保留，因为它们是动态选择/调参内容，不属于静态单选或确认。

## 4. WebDAV 产品设计

### 4.1 目录与连接模型

- 用户填写一个**已存在的 WebDAV 集合 URL**、用户名和应用密码。示例：`https://dav.example.com/remote.php/dav/files/alice/`。
- 应用实际使用其下的 `<填写的集合>/KeyCase/` 子目录；该目录不存在时首次测试/上传会尝试 `MKCOL`。填写的地址本身必须存在，父集合不存在（409）要给出“路径不存在”的明确错误，不递归替用户创建整条路径。
- URL 规范化只用 `Uri` 解析/构造：scheme 小写、主机小写、确保集合路径以 `/` 结尾；保留用户输入的路径层级和百分号编码语义；拒绝 `user:pass@host`、query、fragment。文件夹和文件名逐段编码，不用字符串硬拼路径。
- 账号密码用于预认证 Basic 认证，按 UTF-8 生成 `Authorization: Basic …`。建议使用提供商的应用专用密码；UI 明示。用户名不能包含冒号或控制字符；密码按原样保留，不 trim。空用户名的匿名访问不在本轮范围；新配置要求用户名和密码非空。
- 已有配置再次编辑时，URL 与用户名回填，**密码不回填**。密码框留空表示沿用已保存密码；填写新值才替换。这样已保存密码不必重新进入 Widget 树，也减少截屏/输入法暴露面。
- 远端文件只存在一个平铺的 `KeyCase/` 目录，不再按账号/设备建子目录，便于换机恢复时列出全部候选。

### 4.2 设置入口和页面

在“设置 → 数据与备份 → 备份”分组增加“WebDAV 备份”行，位于本地备份区之后、危险操作之前：

- 未配置：副标题“未配置”；点击打开“WebDAV 备份”页。
- 已配置：副标题显示连接/自动上传摘要，不显示密码；凭据不可用时显示“凭据不可用，请重新配置”。
- 独立二级页用 `KcSubHeader` 返回，内容分三组：
  1. **连接**：服务器与账号（点击打开配置 SolidDialog）；测试连接成功并保存后，显示已配置状态；配置可用时提供“断开 WebDAV”。
  2. **备份**：自动上传开关、立即上传、上次成功时间、上次失败原因（若有）、清理旧自动备份失败提示（非致命）。关闭/开启自动上传只写布尔偏好，不修改远端文件。
  3. **恢复**：从 WebDAV 恢复（进入远端备份列表页/流程）。
- 页面固定说明：只上传加密容器；自动上传仅在 KeyCase 运行且已解锁时执行；远端自动备份由本应用按保留规则清理，手动上传不自动清理；修改主密码后旧备份仍需要当时的主密码。
- “断开 WebDAV”用破坏性确认框：停止自动上传并清除本机凭据，**不删除服务器上的备份**。清除后保留本地 SAF 备份不受影响。
- “删除保险库”确认文案补充：同时清除 WebDAV 凭据和自动上传设置，但服务器上的加密备份仍保留。删除后重新配置才能再次上传；灾难恢复可走认证页。
- 本地 `backupNow` 与 WebDAV“立即上传”是两个独立动作，互不隐式触发；自动开关也独立。

### 4.3 配置对话框

用 `showSolidDialog<WebDavDraft>` + `SolidDialog`（云图标、info 色调）实现；内容是一个有状态表单，按钮根据状态启用：

1. 三个输入：服务器 URL（URL 键盘、提示 `https://…`）、账号、密码/应用密码（`obscureText`、关闭建议和自动纠错）。URL 下方写明最终写入 `KeyCase/` 子目录。
2. “测试连接”：
   - 本地校验 URL/字段后才发网络请求。
   - 连接测试在后台进行，对话框内显示“正在测试连接…”，取消/关闭后的异步结果不得 `setState` 或写回。
   - 成功显示“连接正常，可以保存”；失败显示对应本地化原因，不显示服务器原文。
   - 任一字段变化都会让上一次成功失效，必须重新测试。保存按钮只有在“当前字段与成功测试的字段完全一致”时可用。
3. HTTP 局域网地址：本地校验通过后、**发请求之前**弹出警告确认（SolidDialog warning）：说明会明文传输账号和应用密码、只适用于可信局域网，优先 HTTPS。用户确认后本次测试记录“该精确 URL 已确认”；URL 变化则确认失效。确认结果随凭据保存，后续该配置的自动上传不再重复询问。
4. 保存时 Controller 再次执行 URL/HTTP 策略校验和凭据持久化，不能只依赖按钮禁用。保存成功关闭对话框；取消/遮罩/返回返回 `null`，不修改旧配置。
5. 连接测试本身不写配置；“测试成功但未保存”不应让后续自动上传使用草稿。

密码输入框在编辑已有配置时为空，成功后保留原密码；草稿以 nullable 密码表达“沿用旧密码”还是“替换”。

### 4.4 备份命名与保留规则

- 容器文件扩展名和格式不变：`*.kcbak`，内容就是当前 `KCV1` 加密容器原样字节。
- 远端自动备份名：`keycase-auto-<scope>-<yyyyMMdd-HHmmss-SSS>-<8 hex>.kcbak`，时间为 UTC。`scope` 是绑定当前保险库和本次安装的 8 位随机十六进制作用域，保存在设备偏好中；保险库被替换/换 `vaultId` 时换新作用域。这样一台设备上的自动轮转不会删除另一台设备、另一个库或旧库的备份。
- 远端手动上传名：`keycase-manual-<yyyyMMdd-HHmmss-SSS>-<8 hex>.kcbak`。手动上传永不自动删除；用户可在自己的 WebDAV 客户端管理。
- 恢复/列目录只接受严格匹配上述两种格式的文件名；忽略目录、点文件、其它 `.kcbak` 和任何不符合字符集的名称。文件名解析出 UTC 时间用于倒序展示，不依赖各服务器不一致的 `getlastmodified`。
- 每次自动上传成功并校验后，`PROPFIND Depth: 1` 列出目录，只挑同 `scope` 的 `keycase-auto-*`，按文件名内时间倒序保留最近 **10** 份；上传的本次文件无论排序如何都保留。清理一对一 `DELETE`，404 视为已删除，其它失败作为非致命清理警告，不回滚已成功的上传。
- `PUT` 目标文件名唯一，附带 `If-None-Match: *`；服务器若返回 412 则报冲突，不覆盖已有文件。绝不因同名覆盖其它备份。

### 4.5 上传

**手动上传：**

- 仅已解锁且已配置时可用。Controller 取当前密文和 revision，弹出可取消的阻塞进度框（SolidDialog `runWithSolidProgressDialog` 的本地化薄封装）；点击取消只发取消信号，真正结束由传输层检查取消标记并关闭连接后完成。
- 上传成功并校验后更新 `webdavLastBackupAt`、清除对应 pending（只有上传的 revision 仍是当前 revision 时），给出成功反馈；如果上传期间又有更新的本地写入，不把新版本误标为已上传，自动上传开启时继续上传最新版本。
- 上传成功但轮转失败：仍算上传成功，展示“上传成功，部分旧自动备份未清理”；下次成功上传继续尝试清理。上传失败或取消不更新成功时间，不把 pending 误清除。

**自动上传：**

- 开关默认关。配置保存后不自动开启；没有配置/凭据不可用时开关不可开启或自动回到关闭状态。
- 触发点：成功落盘任何保险库变化（条目新增/编辑/删除/恢复/永久删除/清空回收站/收藏切换/HOTP 计数/导入合并），以及创建、导入恢复后的新状态。纯偏好修改不触发。
- 启用自动上传时立即标记 pending 并尝试一次；解锁成功、回前台且仍解锁时，如果 `webdavPending` 或存在未成功状态，再尝试。
- 每次触发把已封好的密文字节和 revision 交给独立协调器，不等待网络返回。只有一个 worker；上传中又有新版本时只保留最新版本，当前请求完成/取消后上传最新版（latest-wins 合并）。
- 开始网络请求前持久化 pending；只有经过远端确认且 revision 未被超越时才清除。失败保留 pending 与失败原因，后续触发重试。认证/权限/URL 策略类不可重试错误进入“自动上传已暂停”，不随每次编辑重复撞同一个失败；重新测试保存配置或手动“立即上传”可解除。网络/超时/5xx/429 属可重试错误，在下一次解锁、回前台或数据变化时重试，不建立紧循环定时器。
- WebDAV 不可用、超时、取消或返回错误绝不改变本地保存结果。自动上传失败不弹打断式轻反馈，但写入 WebDAV 状态并在设置页显示，用户能看出“上次自动上传失败”。
- 锁定时：协调器取消在途传输，清空待上传密文字节引用与内存凭据，销毁取消回调。锁定后旧请求的完成回调因 session generation 不匹配而丢弃，不能更新新会话的 `lastBackupAt`/pending。锁屏/进程被杀期间不会发起新上传。
- 应用被杀导致 pending 未清除时，下次解锁会重新上传，可能产生一份重复备份；这是可接受的 at-least-once 结果，不会漏掉已落盘的数据。删除/断开 WebDAV 会阻止旧协调器再写回状态。

### 4.6 远端恢复

设置页和认证页共用同一个恢复列表/下载/导入核心。恢复不是同步，整库替换语义与现有本地备份导入一致：先解密验证备份密码，再替换本地库，并把原库保留为 `vault.kcv.pre-import`（存在时）；成功后解除生物识别登记。

设置页入口（已解锁、已配置）：

1. 点击“从 WebDAV 恢复”，通过阻塞加载框/进度框关联的控制器方法读取远端列表（可取消或有时限，不暴露线程/HTTP 细节）。
2. 无备份显示空态；列表加载失败显示可操作原因和重试，不修改本地。
3. 列表项显示生成时间、大小、自动/手动类型（不显示服务器返回的任意 HTML/文本）。点击一项先确认“将替换本机保险库”。
4. 可取消进度框内下载，使用有界流式读取；下载完成得到密文字节后，用 SolidDialog 输入**该备份的主密码**（默认不保存、不写入任何位置）。
5. 调现有 `importBackup(bytes, password)`；口令错误/损坏/版本不兼容沿用现有错误映射，本地库不变；成功后回到主界面。

认证页入口（首次安装或已存在但锁定的库）：

- 在“从加密备份恢复”附近增加“从 WebDAV 恢复”。进入恢复页/流程时使用**临时连接**：输入 URL/账号/密码并测试，凭据只在 Controller 内存中保留于本次流程，不保存到 Keystore/偏好。
- 同样可以列出、下载并验证备份主密码后调用 `importBackup`；成功即进入已解锁主界面。退出/取消即清除临时凭据。首次上传仍要求先创建或恢复出一个本地库并解锁，不绕开主密码。
- 新装设备没有旧 Keystore 凭据是预期情况，因此认证页不读取已保存 WEBDAV 配置，也不要求先创建空库。

恢复过程同样受 session generation 和锁定保护：网络期间锁定则取消；下载完成后若会话已变化，不打开密码框、不替换新会话；下载失败/取消不保留临时文件（本设计不写临时文件）。恢复成功后保留已保存的 WebDAV 连接（设置页场景），按新 vaultId 重设备份 scope，清理旧 scope 状态；若自动上传开启，将新库标为 pending 并安排上传。

### 4.7 错误分类与用户反馈

Controller / 领域层只暴露可翻译的错误码，不把 `SocketException`、`FormatException` 或 HTTP body 给 UI。至少覆盖：

- 配置与策略：地址无效、公网 HTTP 不允许、HTTP 尚未确认、未配置、凭据不可用、配置保存失败。
- 认证与目录：认证失败（401）、无权限（403）、路径不存在（404/409）、服务器不支持该方法（405）、冲突/文件已存在（412）、限流（429）、服务器错误（5xx）、重定向被拒绝（3xx）。
- 传输与内容：无法连接、连接/响应超时、TLS 握手/证书失败、响应过大、XML/列表格式无效、不是合法备份文件。
- 操作：上传失败、取消、列表为空、下载失败、旧备份清理失败（警告）、自动上传已暂停。

手动操作在页面内联错误或轻反馈中显示；自动上传失败只更新状态区。401/403 不泄露服务器原文。日志只记事件名与错误码，例如 `webdav upload failed: authFailed`，不记 URL、用户名、密码、请求头、响应正文或可能带 query 的异常字符串。

## 5. 安全设计

### 5.1 数据边界

- 上传内容始终是完整 `KCV1` 密文 `.kcbak`，和本地容器副本字节一致；不导出明文，不添加明文 manifest。远端文件名/大小/时间对服务器可见，这是云备份不可避免的元数据。
- 主密码、vault key、派生密钥、条目明文仍不落盘。下载的密文字节只驻留内存，有统一 65 MiB 上限；不写缓存、临时文件或偏好。
- 恢复时先走现有 `VaultContainer` 解锁/校验（Argon2id、AES-GCM、版本/大小限制），失败不替换本地；`schemaVersion`/容器格式不变。
- 修改主密码后旧远端备份仍只由旧主密码解密，这是现有容器语义。页面说明该点，不自动删除旧备份，避免把用户仍需要的恢复点删掉。
- WebDAV 地址、账号、密码、HTTP 确认标记整体作为“连接凭据”保护；偏好中只放配置存在/自动上传/pending/作用域/上次成功时间/最后错误码等非秘密状态。

### 5.2 WebDAV 凭据存储

新增独立原生 `WebDavCredentialStore`（Kotlin）和 Dart 侧 `WebDavCredentialStore` 适配器，通过现有单个 `MethodChannel` 增加三个方法：

- `storeWebDavCredentials(payloadJson)`：用 Android Keystore 中独立别名 `keycase.webdav.credentials.v1` 的 AES-256-GCM 密钥加密整个 UTF-8 JSON，只把 IV 与密文 Base64 写入独立应用私有 SharedPreferences；GCM 绑定固定 AAD（如 `keycase.webdav.credentials.v1`）。失败返回 false/错误码，不落明文。
- `readWebDavCredentials()`：解密并返回 JSON。记录损坏、密钥被系统清理、认证标签失败时返回 null，由 Controller 标记“凭据不可用”并暂停自动上传，不崩溃、不把空串当未配置。
- `clearWebDavCredentials()`：删除密文、IV 与 Keystore 别名。

该别名与生物识别用的 vault key 别名分开：改主密码轮换 vault key 时不会误删 WebDAV 凭据；恢复备份也不会因 vaultId 变化解密失败。Keystore 密钥不设置 `setUserAuthenticationRequired`，与现有 vault key 的机型兼容取舍一致；访问门槛是：应用未解锁时 Controller 不读取/不使用连接，锁定时清内存引用。拥有应用 UID 的执行环境或 root 仍可滥用 Keystore，这与现有威胁模型同级。

生命周期：

- 解锁成功后才从原生存储读入内存；锁定/断开/删除库时清空内存引用并取消自动上传。
- 断开 WebDAV、删除保险库、Keystore 解密失败后重新配置：按上述顺序清除/替换；配置保存失败要回滚到旧凭据，不能留下“偏好说已配置、密文还是旧/没有”的撕裂状态。
- 删除保险库确认框说明本地连接信息被清除；不删除远端文件。应用卸载/清数据后 Keystore 凭据消失，恢复页要求重新输入，这是预期灾难恢复路径。
- 原生和 Dart 测试替换点均通过接口注入；没有可用的 Keystore/平台通道时返回不可用/失败，绝不降级存明文。

### 5.3 传输安全与 HTTP 边界

- **HTTPS**：使用 `dart:io HttpClient` 默认的系统信任链、主机名校验和 SNI。不设置 `badCertificateCallback`，不支持用户忽略证书错误。握手/证书失败归为独立错误并给可操作提示。
- **HTTP**：只允许“本机/局域网”目标，且只在显式确认后使用。允许的 host：
  - `localhost`、`.localhost`、`.local`、`.home.arpa`（大小写不敏感，去掉末尾点）；
  - IPv4 回环 127/8、RFC1918 10/8、172.16/12、192.168/16、链路本地 169.254/16、CGNAT/Tailscale 100.64/10；
  - IPv6 回环 `::1`、唯一本地 `fc00::/7`、链路本地 `fe80::/10`，以及 IPv4-mapped 地址按其 IPv4 规则判断。
  - 普通公网域名和公网 IP 的 HTTP 一律拒绝；不能只按“解析到私网 IP”放行任意域名，避免 DNS 重绑定/策略漂移。单标签主机名不自动放行，要求用私网 IP 或 `.local`。
- 第一次针对某个私有 HTTP URL 执行测试/保存前弹出 warning 确认；确认状态与凭据一起保存。后续自动上传只对同一规范化 URL 生效，URL 变化重新确认。仅在 UI 禁用按钮不够：客户端入口也要求 `allowInsecureHttp=true`，否则在发任何字节前返回策略错误。
- 所有请求禁用自动重定向（`followRedirects = false`）；任何 3xx 都作为错误提示用户填写最终地址，不把 Authorization 转发到别处，也不让方法/协议降级。`PROPFIND` 返回的 href 不作为请求目标；下载/删除只使用通过严格文件名校验后由 base URI 自行构造的同源 URL。
- Android Manifest：当前显式 `usesCleartextTraffic="false"` 无法让 Dart 只对私网 HTTP 放行，而 Android 的 network security config 不能按动态 IP 段设白名单。因此增加 `network_security_config.xml` 允许 cleartext，并在应用内用唯一网络策略入口约束 HTTP；其它网络调用（更新检查）仍是 HTTPS。这个平台级放宽是已知代价，用集中校验、禁止重定向、确认流程、策略测试与代码审查补偿。
- 所有网络请求只在用户触发（测试、上传、下载、列目录）或用户明确开启的自动上传触发下发出。README/隐私说明更新为“联网仅用于手动更新检查与用户配置的 WebDAV 备份”，不把凭据或库内容发给任何第三方分析服务。

### 5.4 远端响应与资源上限

- `PROPFIND` 响应正文上限 4 MiB，最多解析 1,000 个 response；用 `xml` 包严格解析 XML 并忽略命名空间前缀，只读 `DAV:` 元素的 `href`、`propstat/status` 中成功项、`getlastmodified`、`getcontentlength`。畸形 XML、非 207/200、越界内容报 `invalidResponse`。
- 下载前检查声明的 `Content-Length`；流式读取时逐块累计，超过 `VaultContainer.maxContainerBytes` 立即停止并关闭连接。无 `Content-Length` 的 chunked 响应同样受此上限约束。未读完的无效响应不进入导入流程。
- 上传字节数已有容器上限约束，设置正确的 `Content-Length`；`PUT` 返回 2xx 后用目标文件的 `PROPFIND Depth: 0` 核验存在且（服务器提供大小时）大小等于上传字节数。核验不通过不得更新成功时间/清 pending。
- 所有请求有关闭客户端的 `finally`；连接超时约 15 秒，响应头约 30 秒，正文空闲超时约 30 秒，整次传输设宽上限（如 10 分钟）并支持显式取消。取消会关闭强制连接，读取循环检查取消标记。测试可注入更短超时。
- `PROPFIND` 和切换页面的网络任务不阻塞主 isolate 的渲染；大块读写是异步流，XML 解析上限 4 MiB。保存密文本来就是现有加密流程。

### 5.5 剩余风险

- WebDAV 服务端可见密文、文件名、大小、上传时间和账号（服务端本来就知道账号）。弱主密码仍可被离线猜测；应用继续依赖用户主密码强度，不声称服务端完全看不到备份存在。
- 私有网段 HTTP 会向同一网络中的被动攻击者暴露 Basic 凭据，因此必须警告并让用户确认；优先 HTTPS。
- 应用被 root/调试器攻破、同 UID 恶意代码运行、用户设备被解锁控制时，无法仅靠本设计保证内存或已解锁应用中的凭据安全。
- 自动上传不是后台任务：应用未运行、被系统冻结、锁屏或网络断开时不会保证即时上传；UI 不承诺“实时云端备份”。

## 6. 技术架构与接口

### 6.1 模块划分

| 模块 | 位置（新增/调整） | 职责 |
|---|---|---|
| 连接模型与策略 | `lib/app/webdav/webdav_models.dart`、`webdav_endpoint.dart`（新增） | `WebDavConnection`、`WebDavDraft`、`WebDavRemoteBackup`、错误码、URL/私网 HTTP 校验、路径与文件名规则 |
| WebDAV 协议客户端 | `lib/app/webdav/webdav_client.dart`（新增） | `dart:io HttpClient` + `xml`：PROPFIND/MKCOL/PUT/GET/DELETE、Basic auth、超时、取消、有界响应、禁用重定向、状态码映射；不依赖 Flutter/文件/偏好 |
| 备份领域服务 | `lib/app/webdav/webdav_backup_service.dart`（新增） | 测试连接（目录+探针）、列远端备份、上传+大小核验+轮转、下载；组合客户端和命名策略 |
| 凭据存储 | `lib/app/webdav/webdav_credential_store.dart`（新增）+ `NativeBridge` + Kotlin `WebDavCredentialStore.kt` | Keystore AES-GCM 包裹连接 JSON，读取/清除；Dart 侧接口可被 fake 注入 |
| 同步协调器 | `lib/app/webdav/webdav_sync_coordinator.dart`（新增，Controller 持有） | 单 worker、latest-wins 合并、pending/revision/session generation、取消、解锁/回前台重试、与手动操作互斥 |
| Controller 操作 | `lib/app/keycase_webdav_ops.dart`（新增 part）及 `keycase_controller.dart` | 配置测试/保存/断开、自动开关、手动上传、远端列表/下载、认证页临时连接、锁定/解锁/删除钩子 |
| 状态/偏好 | `keycase_state.dart`、`models/preferences.dart`、`messages.dart`、l10n | 新错误/提示码、非秘密 WebDAV 状态、本地/远端独立时间戳、中英文案 |
| UI | 新 `pages/webdav_settings_page.dart`、`pages/webdav_restore_page.dart`，改 `settings_sections.dart`、`auth_pages.dart`、`sheets.dart`、`change_password_dialog.dart`、`app_theme.dart` | 配置 SolidDialog、设置二级页、恢复列表/进度/密码输入；认证页入口；SolidDialog 主题和薄封装 |
| Android | `android/.../MainActivity.kt`、新 `WebDavCredentialStore.kt`、`AndroidManifest.xml`、新 `res/xml/network_security_config.xml` | 新 MethodChannel 方法、独立 Keystore 别名、明文网络配置 |

UI 仍然只调用 Controller，不 import WebDAV 客户端/Keystore/HttpClient。Repository 不感知网络；网络层不 import Flutter UI、偏好或 vault 文件。

### 6.2 模型与状态

建议的最小模型边界（字段名实施时可微调，语义不可变）：

```text
WebDavDraft { url, username, password?, allowInsecureHttp }
WebDavConnection { baseUri, username, password, allowInsecureHttp }
WebDavRemoteBackup { name, createdAtUtc, sizeBytes, automatic }
WebDavSyncSnapshot { pending, uploading, lastSuccessAt, lastError, paused, cleanupWarning }
```

- `WebDavDraft.password == null`：编辑已有配置时沿用已保存密码；新配置仍要求显式非空密码。
- `WebDavConnection` 只在内存与 Keystore 密文中存在，不进入 `AppPreferences.toJson()`。
- `WebDavSyncSnapshot` 暴露给 UI/测试的是非秘密状态，不携带 URL、账号或密文。
- `AppPreferences` 新增（全部有默认值，旧 JSON 缺字段安全回落，不改存储 key 版本）：
  - `webdavConfigured`（bool，默认 false）：凭据是否存在/保存过的非秘密标志；
  - `webdavAutoUpload`（bool，默认 false）；
  - `webdavPending`（bool，默认 false）；
  - `webdavBackupScope`（String，默认空）与 `webdavScopeVaultId`（String，默认空，用于检测库替换后重置作用域）；
  - `webdavLastBackupAt`（int 毫秒，默认 0）；现有 `lastBackupAt` 继续只表示本地快照时间；
  - `webdavLastError`（非秘密错误码名字符串，默认空）。
- `KeyCaseError` 追加 WebDAV 分类错误；`KeyCaseNotice` 追加成功/警告提示，与文案映射、ARB 在 WebDAV UI 阶段一并落地。

### 6.3 凭据与配置提交顺序

配置保存是异步多点写入，必须定义提交点：

1. 先在内存中验证规范化 URL、HTTP 确认和字段；生成/保留当前 `backupScope`。
2. 把完整连接 JSON 交给原生 Keystore 加密存储，失败则中止且不改偏好。
3. 用 `_updatePreferencesWith` 写 `webdavConfigured=true` 等非秘密标志；若失败，尝试恢复旧密文/清除新密文，内存恢复旧连接，并显示保存失败。
4. 提交成功后才让协调器使用新连接；断开配置先取消/等待在途上传并清内存，再清 Keystore 和偏好状态；失败要让用户知道，不能假装已断开。

解锁/导入/证书恢复后读取凭据失败（null）时保留 `webdavConfigured` 但运行时 `credentialUnavailable=true`、自动上传暂停，设置页提供“重新配置”。成功重新保存才清除该标志。

### 6.4 协议细节

- 公共 `request` 层只接受已通过 `WebDavEndpoint` 校验的连接；每个请求设置 `Authorization`、User-Agent（不携带用户/设备标识）、内容类型和请求体大小；无 cookies 持久化。
- `MKCOL KeyCase/`：201 创建成功，405 常见于已存在，继续用 PROPFIND 校验；409 父路径不存在；其它 4xx/5xx 精确定位。
- `PROPFIND`：Depth 0 验证目录/单文件元数据，Depth 1 列子项。请求体使用标准 DAV 属性；响应解析用局部名和 `DAV:` 命名空间，合并同一 response 里状态 2xx 的 propstat；仅取直接位于目标集合下的合法普通文件，集合与失败 propstat 忽略。
- 测试连接顺序：`MKCOL KeyCase/` → `PROPFIND KeyCase/ (Depth:0)` → `PUT .keycase-write-test-<random>.tmp`（小固定内容，`If-None-Match:*`）→ `DELETE` 探针。探针删除失败只记清理警告，不让已确认可写的测试失败；探针名不符合备份命名，恢复列表不会看到。测试失败不能留下被当作备份的文件。
- 上传顺序：`MKCOL`（如需）→ `PUT keycase-auto|manual-…kcbak`（`Content-Type: application/octet-stream`，`Content-Length`）→ `PROPFIND` 目标 Depth 0 校验大小 →（自动）`PROPFIND` 目录 Depth 1 + 清理。任何一步失败按错误分类，不更新成功状态。
- 下载：仅用列表里严格校验通过的文件名构造目标 URI；GET 流式累计上限、可取消，返回 `Uint8List`；不解析服务器给出的 href 目标。
- 列表排序按文件名中的 UTC 时间倒序，名称作为次级排序，保证稳定可测。

### 6.5 自动上传状态机与并发

协调器状态：`idle -> waiting/uploading -> idle(成功) | error(pending/paused)`，同一时刻最多一个上传请求。

1. `onVaultChanged(bytes, revision, sessionGeneration)`：记录最新 bytes/revision；如果已有 worker，只替换 waiting 槽位；否则启动 worker。调用方不 await 网络。
2. worker 取当前连接（已解锁且配置可用）、取槽位中的最新快照，持久化 pending，发起上传。上传前/关键 await 后检查是否锁定/generation 是否变化/是否已断开。
3. 成功：仅当本次 revision 等于当前 revision 且仍是同一 session 才清 pending、记 `webdavLastBackupAt`、清错误/暂停；否则保留 pending 自动继续上传最新版。
4. 失败：记录非秘密错误码与时间，保留 pending；不可重试类暂停自动，可重试类等待下次触发。worker 结束；不自动创建无限重试定时器。
5. `onUnlocked`：加载凭据，若自动开启且（pending 或从未成功/失败暂停未清除）从当前已存容器字节请求同步；`onResumed` 同样只在仍解锁时检查 pending。
6. `onLocked`：取消当前 token、关闭连接、清空 waiting 槽位/连接内存引用并递增 session；旧回调只做无操作返回。
7. 手动操作：开始前请求取消自动上传并等待 worker 退出（最多等待短时间）；手动操作期间 worker 不启动新自动上传。手动上传成功后按 revision 规则清 pending；手动下载/列目录不改变 pending。UI 在手动流程期间禁用重复入口。

必须有的测试：上传中连续修改只发最新；上传中锁定时不写状态且不复活；解锁新会话不收到旧完成；preferences 写失败/上传失败不阻塞本地保存；取消/超时不更新上次成功；清理失败不回滚上传；同一 `scope` 外文件不被删除。

### 6.6 设置/配置/恢复的调用边界

Controller 对外方法（实现时按现有风格落在 extension）：

- `testWebDavConnection(WebDavDraft draft, {bool allowInsecureHttp = false})`：返回成功/错误码；不改偏好；允许使用已保存密码合并草稿。
- `saveWebDavConnection(WebDavDraft draft, {bool allowInsecureHttp = false})`、`setWebDavAutoUpload(bool)`、`disconnectWebDav()`。
- `uploadToWebDavNow()`：手动上传；进度/取消通过 UI 层包装，结果用现有 `state.busy/error/notice` 或专用状态通知，不阻塞 `_opTail` 网络等待。
- `listWebDavBackups({WebDavDraft? transient})`、`downloadWebDavBackup(backup, {WebDavDraft? transient, onProgress, cancelToken})`：设置页用已保存连接；认证页传临时连接（只在 Controller 内存）；返回领域模型/密文字节或错误码，不返回 HTTP 对象。
- `clearWebDavTransient()`：取消认证页临时流程并清内存凭据。

UI 使用 `runWithSolidLoadingDialog` / `runWithSolidProgressDialog` 的 KeyCase 本地化封装来展示列表/上传/下载，取消只设置回调，任务检查标记并关闭连接，不能直接 `Navigator.pop` 阻塞框。密码输入仍使用统一的 SolidDialog 输入封装，不能在网络层或 Controller 持久化备份密码。

### 6.7 Android 改动

- `WebDavCredentialStore.kt` 使用 AES/GCM/NoPadding、256-bit、128-bit tag、随机 IV、固定 AAD，记录存于独立 SharedPreferences 文件；异常不打印密文/明文，只返回失败。
- `MainActivity` 的 MethodChannel 增加三个方法并调用上述对象；参数缺失返回明确错误。现有 vault key/SAF 方法完全不动。
- `android/app/src/main/res/xml/network_security_config.xml`：系统信任锚 + cleartext 允许（因私网 HTTP 由 Dart 策略动态放行）；Manifest 关联该配置，并在附近注释说明允许明文的范围由 `WebDavEndpoint` 唯一入口约束。保留现有 `allowBackup=false`、`FLAG_SECURE` 等设置。
- 不添加存储权限：Keystore/SharedPreferences 都是应用私有；不把凭据交给其它应用。

## 7. 弹窗迁移设计

### 7.1 依赖与主题桥接

- `pubspec.yaml` 增加 `solid_dialog: ^0.1.1`；让 Flutter 生成/更新 lock，不手改 lock。
- 在 `buildKeyCaseTheme` 的 `ThemeData.extensions` 增加 `SolidDialogThemeData`，与 `AnchoredMenuThemeData` 并列。字段只取 KeyCase 令牌（`app_theme.dart`）：

| SolidDialog 字段 | KeyCase 取值 |
|---|---|
| `surfaceColor` | `kcElevatedSurfaceColor(brightness)`（与现有浮动表面一致） |
| `borderColor` | 深色 `white @ 12%`，浅色 `kcLine` |
| `infoColor` | `colorScheme.primary` |
| `warningColor` / `dangerColor` | `kcSemanticFor(brightness, kcWarning / kcDanger)` |
| `inputFillColor` | 浅色 `kcCanvasLight`，深色 `kcCanvasDark`（与 Dialog 表面可区分） |
| `inputBorderColor` | 深色 `white @ 12%`，浅色 `kcLine` |
| `barrierColor` | 黑色 42% 透明度，与 `showKcSheet` 对齐 |
| `panelBorderRadius` | `kcRadiusXl` |
| `actionBorderRadius` / `inputBorderRadius` | `kcRadiusMd` |
| `maxWidth` / `maxHeightFactor` | 360dp / 0.82（保留包默认适配窄屏与大字号） |
| `titleStyle` | 系统字体，`titleMedium` 18sp + `kcFontWeightStyle(w800)` |
| `messageStyle` | `bodyMedium` 行高 1.5，使用 `kcSecondaryTextColor` 同等的对比度令牌 |
| `actionTextStyle` | `labelLarge` 15sp + `kcFontWeightStyle(w700)` |
| 过渡时长 | 保留包默认 170ms / 140ms，减少动画时由包置零 |

**对比度注意点**：`SolidDialogActionKind.destructive` 使用主题 danger 作为填充背景，但包内没有为它单独计算前景色；KeyCase 的全局 `FilledButtonTheme` 前景取主色的 `onPrimary`，在部分自定义亮主色下可能不适合 danger 背景。因此 `showKcConfirm(destructive:true)` 不直接套包内 helper，而是在 `SolidDialog` 外层局部 Theme 把填充按钮前景设为 `kcOnColor(dangerColor)`，并保留 danger 图标/色调；这必须纳入主题对比度测试（所有预设、自定义亮/暗、系统模式，前景/背景至少 4.5:1）。普通 primary 按钮继续使用主题 `onPrimary`。

### 7.2 现有入口的迁移行为

保持函数名和主要返回语义，避免页面大改：

- `showKcInfo`：委托 `showSolidInfoDialog`，使用 `l10n.actionClose` 作为关闭文案；仍是单确认，返回 `Future<void>`。
- `showKcConfirm`：自建 `SolidDialog`（title/message，可无图标；破坏性时 warning 图标+danger tone+局部前景主题），按钮取消/确认分别 `secondary`/`primary|destructive`，返回 `true` 仅当确认；遮罩/返回/取消均 `false`。继续接受 `confirmLabel`、`destructive`，可选补全本地化默认值。
- `showKcTextInput`：改为 `showSolidDialog<String>` + 有状态 `SolidDialog` 内容。支持既有参数 `initialValue`、`hint`、`maxLines`、`obscure`、`keyboardType`；取消/遮罩/返回 `null`；点击保存返回**原始文本**（不 trim，密码可含首尾空格；需要 trim 的调用方自己处理，保持现有调用契约）。密码框关闭建议/纠错，字段使用统一的 dialog 输入主题；单行可按键盘提交（`onSubmitted`），多行用按钮保存。输入焦点/尺寸/大字号按包能力与 KeyCase 测试验证。
- `ChangePasswordDialog`：根组件由 `AlertDialog` 改为 `SolidDialog`，保留 `PopScope(canPop: !_busy)`、字段/强度条/内联错误；设置页通过 `showSolidDialog<bool>` 打开。保存中禁用按钮，动作标签显示处理中或等价的非交互态；成功后按原逻辑关闭自己的路由，失败保持对话框与错误。三字段与按钮不得溢出（360dp×2x）。
- 更新提示：`showSolidDialog<void>` + `SolidDialog`，message 为当前/最新版本文本，取消/关闭与“打开 Release”两个动作。动作回调先按 dialogContext pop，再在外部页检查 `mounted` 后用 `url_launcher`，失败在页面反馈，避免用已销毁的 dialog context。
- 保留的 `showKcSheet`：图标选择器、图标库预览、颜色选择器，以及将来真正的动态列表选择（例如若采用弹层展示远端备份列表）仍走统一底部弹层。静态 2–8 项单选继续 `KcMenuRow`/`AnchoredMenuChoice`，不变化。
- 新增 WebDAV 的测试/列表/传输进度使用 SolidDialog 本地化封装，不新增第二套 Dialog 壳。

### 7.3 策略护栏与文档

- 扩展 `test/component_policy_test.dart`：扫描 `lib/**/*.dart`，禁止 `AlertDialog`、`SimpleDialog`、`showDialog`、`showAdaptiveDialog`（以及未封装的 Material `Dialog` 构造）出现；`showModalBottomSheet` 仍只能在 `sheets.dart`。允许 `showSolidDialog`/`SolidDialog`，但通用确认/信息/输入必须经 `sheets.dart` 的统一封装。
- 真实文件更新：`docs/design/components.md`（helper 映射、SolidDialog 主题、`showKcSheet` 边界）、`docs/design/design-system.md`（弹窗视觉/对比度/大字号/减少动画）、`docs/dev/architecture.md`（WebDAV 模块）、`docs/dev/tech-decisions.md`（WebDAV 协议/凭据/HTTP 策略/自动上传/SolidDialog 取舍）、`docs/dev/testing.md`（新测试与模拟器清单）、`README.md`（功能、依赖、安全模型网络口径）、`SECURITY.md`、`AGENTS.md`（规则和目录）、`CHANGELOG.md` 顶部 Unreleased 的用户可见条目。设计落地后把本笔记移入 `.agents/notes/implemented/` 并只补事实。

## 8. 预计改动清单

新增：

- `lib/app/webdav/webdav_models.dart`、`webdav_endpoint.dart`、`webdav_client.dart`、`webdav_backup_service.dart`、`webdav_credential_store.dart`、`webdav_sync_coordinator.dart`
- `lib/app/keycase_webdav_ops.dart`
- `lib/pages/webdav_settings_page.dart`、`webdav_restore_page.dart`
- `android/app/src/main/kotlin/top/talyra42/keycase/WebDavCredentialStore.kt`
- `android/app/src/main/res/xml/network_security_config.xml`
- `test/webdav_endpoint_test.dart`、`webdav_client_test.dart`、`webdav_backup_service_test.dart`、`webdav_credentials_test.dart`、`webdav_sync_test.dart`、`webdav_ui_test.dart`、`solid_dialog_theme_test.dart`（名称可按现有测试组织合并）

修改：

- [pubspec.yaml](../../../pubspec.yaml)（依赖）、生成的本地化产物、`lib/app/app_theme.dart`、`lib/app/keycase_state.dart`、`lib/app/models/preferences.dart`、`lib/app/messages.dart`、`lib/app/keycase_controller.dart`、`lib/app/keycase_controller_ops.dart`（备份相关钩子）、`lib/app/platform/native_bridge.dart`、[AndroidManifest.xml](../../../android/app/src/main/AndroidManifest.xml)
- [sheets.dart](../../../lib/pages/sheets.dart)、[change_password_dialog.dart](../../../lib/pages/change_password_dialog.dart)、[settings_sections.dart](../../../lib/pages/settings_sections.dart)、[auth_pages.dart](../../../lib/pages/auth_pages.dart) 及受影响的测试断言/文案调用点
- 测试支撑 fake（ControllerFactory/FakeNativeBridge/FakeBackupService/FakePreferences）、`component_policy_test.dart`、`theme_contrast_test.dart`、`layout_test.dart`、`lock_navigation_test.dart`、设置/编辑/详情/回收站相关 widget 测试
- 文档：上述 docs、README、SECURITY、AGENTS、CHANGELOG；`.agents/notes` 生命周期移动

## 9. 实施分期

每个阶段都保持可编译、可测试；按仓库规范用 `type: summary` 提交，代码与对应文档同一提交，不 push/发版。

**阶段 1：SolidDialog 基线。** 加依赖与主题扩展；重写 `sheets.dart` 的确认/信息/输入封装；迁移改密框和更新提示；扩展策略测试与全量 widget/layout/theme 测试。先独立验证弹窗迁移不改变业务行为，并把文档相关组件口径更新。

**阶段 2：WebDAV 核心纯 Dart 与原生凭据。** 实现模型/端点策略/文件名与轮转选择、`xml` 解析、HttpClient 客户端（超时、取消、上限、无重定向）、高保真假 WebDAV 本地 HttpServer 测试；实现 Keystore 凭据存储与 MethodChannel fake/原生冒烟。此时无页面网络调用。

**阶段 3：Controller 与同步协调器。** 加偏好/状态/错误码、配置保存/断开事务、手动上传/列表/下载、自动上传协调器、锁定/解锁/前后台/库替换钩子；做并发、失败、取消、pending、作用域与无明文落盘测试；更新架构与安全测试。

**阶段 4：设置页与灾难恢复 UI。** 完成 WebDAV 设置二级页、配置 SolidDialog、自动开关、进度/取消、远端列表与恢复流程；接入认证页临时连接与恢复；补齐中英文 ARB、360dp/大字号/明暗/键盘布局与 widget 测试；同步 README/SECURITY/CHANGELOG/docs。最后按验收清单做模拟器/真机/真实 WebDAV 服务联调，运行 `dart format --output=none --set-exit-if-changed .`、`flutter analyze`、`flutter test`、`flutter build apk --debug`，并在发布候选前检查 release APK/R8。

如果实现中发现 `solid_dialog` 0.1.1 的真实缺陷（例如对比度/大字号），优先用 KeyCase 外层 Theme/封装规避并加回归测试；需要改共享包时单独提出，不在本仓库内复制其源码。

## 10. 验证与验收

### 10.1 自动化

- **端点/命名策略**：https、私网 HTTP 各类地址与 IPv4-mapped/非法主机、公网 HTTP 拒绝、用户信息/query/fragment 拒绝、尾部斜杠/百分号路径/中文目录、文件名正则与保留最近 10 份（只清同 scope 自动文件、同时间戳稳定排序、手动不参与）。
- **协议客户端**（测试内启动 loopback `HttpServer`）：测试连接各方法与探针；Basic header 正确且 URL 编码不泄漏；PROPFIND 多命名空间/多 propstat/百分号 href/畸形 XML；401/403/404/409/412/429/5xx 映射；重定向不跟随；认证只到目标主机；Content-Length 超大提前拒绝、chunked 流式超限中止；取消/超时/关闭连接；上传后大小核验；不信任 href；下载字节完整且不写任何文件。
- **凭据**：Dart store 往返/失效/清除；MethodChannel 参数与失败传播；不把凭据写入 `PreferencesStore` JSON/日志。原生 Keystore 的加密/解密/清除在 Android 模拟器验证（JVM 单测无法覆盖真实 Keystore）。
- **Controller/协调器**：保存配置测试成功但未保存不生效；保存/断开失败回滚；自动开启立即 pending；连续写入合并最新；手动上传/自动上传互斥；取消/超时不更新成功时间；清理失败仅警告；锁定取消且旧回调无效；解锁 pending 重试；认证失败暂停不紧循环；库替换重置 scope；配置断开/删除库清凭据；假备份服务不访问网络。
- **弹窗**：所有现有确认/输入调用点的取消、成功、失败、遮罩/返回、空输入/纯空格、密码隐藏与不 trim、多行、键盘提交、重复点击、锁屏/异步后不 `setState`；360dp×2.0 字号、明暗主题、所有预设/自定义色、系统移除动画下无溢出且对比度达标；改密忙碌时不可被遮罩/返回关闭。
- **策略**：`component_policy_test` 无 Material Dialog、裸底部弹层；没有新硬编码颜色/圆角/中文文案（新文案 zh/en ARB 成对）；新增可复用 helper/主题同步 docs registry。
- **回归**：`dart format`、`flutter analyze`、`flutter test` 全绿；覆盖 `flutter test --coverage` 后排除生成 l10n 作为诊断参考。

### 10.2 模拟器/真机验收

1. 弹窗：逐一打开删除库、删除条目、丢弃编辑、清空回收站等确认；检查 SolidDialog 明暗/主题色、取消/返回/遮罩语义、危险按钮文字对比度；输入备份密码、Aegis 密码、多行迁移链接、HOTP 计数器、改密错误；系统键盘与大字号无遮挡。
2. 连接：用真实 WebDAV（用户提供的测试账号或可信局域网服务）测错误用户名、错误路径、只读目录、正确配置；测试必须真的创建/删除探针；退出重启后配置仍在，服务器凭据仍有效。
3. HTTP：只对私网地址允许；首次测试前出现警告确认；公网 HTTP 在本地即被拒绝且无网络请求；HTTPS 自签名/证书错误被拒绝、不显示绕过选项。
4. 备份：手动上传成功，能在服务器看到 `.kcbak`；用另一客户端下载并用该备份主密码恢复；自动上传在改写数据/收藏/HOTP 后出现新文件；断网/超时失败在设置页可见，恢复网络/解锁/回前台后重试；锁定或切后台期间没有新上传，重新解锁才继续 pending。
5. 保留与多点：连续触发自动上传后只保留同 scope 最近 10 份，手动上传和另一 scope/库的文件不被删；上传成功但模拟清理失败仍显示成功并保留清理警告。
6. 恢复：设置页列表/空态/错误/选择/确认/取消下载/错误密码/成功恢复；恢复期间锁屏不弹掉锁屏也不替换新会话；成功后生物识别关闭，WebDAV 连接可用、scope 重置；认证页在全新安装/无库/锁定时能临时输入、恢复并进入主界面。
7. 安全：检查 SharedPreferences/应用私有文件不出现 WebDAV 密码或完整连接明文；logcat 不出现凭据、URL 查询、请求头、密文或备份密码；断开/删除库清除凭据和别名；卸载/清数据后需重新配置。现有截屏保护、剪贴板、本地 SAF 备份与 `allowBackup=false` 回归通过。
8. 构建：`flutter build apk --debug` 通过；按项目发版规范在候选阶段验证签名 release APK（R8 保留新 Kotlin 类/方法，MethodChannel 实机调用正常）。

真实 WebDAV 服务的最终联调需要一个可用测试账号/服务；在此之前用 loopback 上的假 WebDAV 服务器覆盖协议与异常路径，不把任何真实账号或密码写入仓库、测试固件或截图。

## 11. 风险与退出条件

- 若真实 WebDAV 服务器普遍不支持 `If-None-Match` 或 `PROPFIND Depth: 0` 的大小核验，保留“错误不能被当作成功”的底线，按服务器能力降级为文件名唯一性 + PUT 2xx + 目录存在核验，并在文档/测试记录兼容差异；不得静默宣称已核验大小。
- 若 Android 设备上 `networkSecurityConfig` 下 Dart `HttpClient` 对私网 HTTP 的实际行为与策略测试不一致，必须先修正网络配置并在模拟器验证，不能通过去掉 HTTPS 校验或允许公网明文绕过。
- 若 Keystore 独立别名在目标 API 26+ 模拟器/真机上无法稳定读写，停止并回到方案评审，不得退化为偏好明文存储。
- 若 `solid_dialog` 适配暴露阻断性缺陷，先以 KeyCase 封装/主题解决并保测试；需要发包改动时另开任务，不将源码复制进 KeyCase。
- 完成标准：第 10 节自动化全绿、模拟器主链路与真实 WebDAV 联调通过、文档同步完成；在此之前不进入发版流程。
