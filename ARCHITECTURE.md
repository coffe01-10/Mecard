# Mecard 技术架构说明

[← 返回首页](README.md) · [English README](README.en.md) · [卡片语法与导入](docs/IMPORT.md) · [学习操作与排期](docs/STUDY.md) · [WebDAV 同步](docs/WEBDAV.md) · [自托管更新](docs/self_hosted_updates.md)

Mecard 是一款离线优先的跨平台开源记忆卡应用，基于 Flutter 与 Drift/SQLite 构建，围绕本地资料存储、结构化卡片语法、FSRS-6 间隔重复调度、双轨液态玻璃界面与多端无中心协同设计。

---

## 1. 分层与模块结构

```text
lib/
├── main.dart            # 应用入口、许可证注册、着色器预热与桌面小组件防抖联动
├── storage_names.dart   # 本地库、多档案数据库命名、恢复备份文件名及应用版本常量
├── domain/              # 核心领域模型（牌组、卡片、笔记来源、学习计划、统计指标）
├── algorithms/          # FSRS-6 调度模型（fsrs6.dart）、模拟预测（fsrs6_simulator.dart）与离线评估/参数拟合引擎（fsrs6_optimizer.dart）
├── content/             # 卡片语法解析、图片遮挡、Markdown/Obsidian 解析与批量同步、表格/分享包导入、LaTeX/MathML 转换
├── data/                # Drift/SQLite 持久化、FTS5 检索、多档案管理、Backup v2、孤立媒体 GC、系统密钥库、E2EE、WebDAV 增量同步与自托管更新器
└── ui/                  # 页面、实时/源码编辑器、悬浮草稿板、图片遮挡编辑器、内容渲染器及液态玻璃组件库（lib/ui/glass/）
```

配套工具与平台宿主：

| 目录 / 文件 | 职责说明 |
| --- | --- |
| `android/` | Android 原生壳层：本地定时学习提醒（`StudyReminders.kt`）、桌面小组件（`StudyAppWidgetProvider.kt`）、AndroidKeyStore 凭据加密存储（`SecureCredentialStore.kt`）与自托管 APK 安装通道（`MainActivity.kt`）。 |
| `web/` | 浏览器宿主配置、SQLite Wasm 与 Drift Worker 启动支撑。 |
| `windows/`、`linux/` | Windows / Linux 桌面原生壳层（CMake 工程、窗口托管与系统密钥库集成）。 |
| `shaders/liquid_glass.frag` | 经典液态玻璃折射与高光片段着色器。 |
| `tool/` | 本地开发与发布工具：`preview.mjs`（构建后本地预览与 `/phone` 手机预览）、`build_android.ps1`、`package_release.ps1`（生成分架构 APK 与 `latest.json`）、图标与图表脚本。 |

---

## 2. 本地存储架构（Drift / SQLite）

应用数据以单机本地为权威来源，使用 `AppDatabase`（`lib/data/database.dart`）直接管理 SQLite 表结构（当前 `schemaVersion = 11`），并通过 `lib/data/profile_manager*.dart` 支持多个相互隔离的资料库档案（默认档案 `default` 与自定义档案分别对应独立 SQLite 文件）。

### 核心业务表

- **`decks`**：牌组配置、可选目标保留率（`targetRetention`）、绑定笔记目录（`noteFolder`）、更新时间与 FSRS-6 算法参数 JSON 载荷。
- **`cards`**：卡片源码、检索文本、章节、标签、学习计划状态（`library` / `active` / `paused`）、到期时间戳（`due_at`）、入队与首学时间戳、外部笔记来源（`noteSource`）、更新时间及完整记忆状态载荷。
- **`card_decks`**：卡片与牌组的多对多关联表，支持跨牌组共享同一张卡片而不复制进度。
- **`reviews`**：正式复习（`kind='formal'`）、巩固重学（`kind='practice'`）与 Anki 导入历史（`kind='import'`）评分记录及作答耗时；新学与正式复习由统一 SQL 口径识别，避免导入记录或时钟回拨干扰统计与额度。
- **`practice_activity`**：专项练习独立作答记录与用时统计，与长期排期严格隔离。
- **`media`**：卡片内嵌图片与音频二进制资源，按内容哈希去重存储；删卡、编辑删图、删牌组及清除缓存均复用统一孤立媒体回收（`pruneOrphanMedia`），并保护草稿与撤销快照引用的媒体。
- **`deleted_entities`**：牌组与卡片删除墓碑表（`entity_type`, `entity_id`, `deleted_at`），用于无中心多端 WebDAV 增量合并时准确传播删除操作。
- **`settings`**：应用偏好、当前学习会话（`session`）、时间预算与积压分期恢复计划（`learningPlan` / `recoveryDay`）、考试计划（`examPlan:*`）、多步撤销快照、同步历史及不含明文密钥的 WebDAV 公开连接配置。

### 全文检索与物化加速表

- **`cards_fts`**：基于 SQLite FTS5 `trigram` 分词器的外部内容虚拟表（覆盖 `search_text` 与 `chapter`），通过触发器自动与 `cards` 保持同步；3 字符及以上的中英文子串搜索直接走倒排索引，1–2 字符短词及不支持 FTS5 的环境自动回退 `instr(lower(...))`。
- **`card_index` / `review_index`**：v11 引入的紧凑标量物化索引表，将卡片状态、难度、稳定性、标记、待复习状态及复习阶段字段物化为标量列，减少大资料库筛选、统计与排期查询时的重复 `json_extract` 开销。
- **`card_shared_decks` / `card_links`**：跨牌组共享边索引（使海量新卡队列可沿 `cards_new` 索引精确 `LIMIT` 早停）与卡片双向引用反链索引。

> [!NOTE]
> 平台连接层分别由 `lib/data/connection_native.dart`（桌面与移动端使用后台 Isolate `NativeDatabase`）与 `lib/data/connection_web.dart`（浏览器端基于 SQLite Wasm 与 Drift Worker）提供一致的事务语义；原生端恢复前快照经 `lib/data/recovery_storage_native.dart` 原子写入本地独立 `.zip` 文件，避免在 SQLite 内二次 Base64 膨胀。

---

## 3. 卡片语法、渲染与液态玻璃 UI 管线

### 统一解析与交互题型

`lib/content/card_syntax.dart` 实现了统一的源码扫描与解析管线，编辑预览、卡片详情、导入预览、每日学习与专项练习共用同一解析器与渲染器（`lib/ui/content_view.dart`）：

- **题答分隔**：独立一行 `---` 划分题面与答案，多卡文本支持自定义独立分隔行（默认 `===CARD===`），解析与切卡均跳过围栏代码块与成对标签内部。
- **富文本、公式、代码与表格**：支持 Markdown 常用格式与 `[T#...#...]` 行内样式、`[P#...#...]` 段落样式、`[E##...]` / `$$...$$` / `\(...\)` LaTeX 公式（含 `\ce{}` / `\pu{}`）、围栏代码块（```` ```lang ... ``` ```` 语法高亮、横向滚动与一键复制）及轻量 Markdown 表格。
- **交互题型与媒体**：支持分组挖空 `[F#组号#答案]` / `{{c1::...}}`（含提示词与公式内挖空）、单选/多选 `[Choice#...# ... ]`、选项匹配 `[Match#...# ... ]`、**拼写输入题 `[Type#答案]`**（未揭晓提供输入框、揭晓自动执行字符级 LCS Diff 标红对比）、**图片遮挡 `[Mask#ID/...#...]`**（可视化编辑器 `image_mask_editor.dart` + 分组遮罩渲染 `image_mask_view.dart`）、本地图片、录音、TTS 朗读与双向卡片引用。
- **悬浮草稿板**：`lib/ui/scratchpad.dart` 为学习与专项练习提供透明演算画板（快捷键 `D`），收起后恢复卡片滚动与手势，切卡自动清屏。

### 双轨液态玻璃、触感与文本交互系统（`lib/ui/glass/`）

- **双轨玻璃管线**：同时支持经典着色器管线（`liquid_glass.dart` + `shaders/liquid_glass.frag`）与新版液态玻璃组件（`adaptive_controls.dart`，基于 `liquid_glass_widgets` 适配），用户可在外观设置中按档位关闭 / 标准 / 超高切换，并微调全局透明度与背景模糊度；切换时保持统一超椭圆圆角、视觉对齐与平滑过渡。
- **水桥融合与交互动效**：`goo.dart` 为悬浮工具栏、弹窗与胶囊操作组提供柔和黏滞融合；`motion.dart`、`search_motion.dart` 与 `navigation_dock.dart` 统一管理页面展开/收回动效，全面响应系统及应用内“减少动态效果”设置。
- **全局分级触感反馈**：`haptics.dart`（`AppHaptics` / `AppHapticsScope`）提供 `selection`、`light`、`medium` 三档克制触感，并内置 24 ms 防叠震合并窗口，防止父子手势叠加双震。
- **液态玻璃文本选择功能单**：`text_context_menu.dart`（`GlassTextContextMenu`）替代系统默认选词菜单，提供统一中文化与图标化的剪切/复制/粘贴/全选等快捷胶囊，支持横向滑动切换、窄屏或大字号自动原地展开竖向菜单，严格跟随主题、动态取色与玻璃材质设置。

---

## 4. 间隔重复调度与离线参数拟合

`lib/algorithms/fsrs6.dart` 实现公开的 FSRS-6 模型，默认目标记忆保留率为 85%，并支持按牌组独立配置 **70%–97%** 目标保留率（含同等稳定性间隔缩放预览与卡片详情动态目标参考线）。底层评分映射为：忘记 `1`、模糊 `2`、认识 `3`、熟知 `4`（界面展示顺序始终保持 **认识、模糊、忘记**，长按认识触发 **熟知**）。

`lib/algorithms/fsrs6_optimizer.dart` 提供纯 Dart 离线评估与拟合引擎：可在后台 Isolate 中基于本牌组正式复习与 Anki 导入历史计算预测校准指标（LogLoss 与 10 分箱 RMSE），并在有效跨日复习记录达到 400 条后通过带正则化收缩的 Adam 优化器拟合个人 21 参数。

调度核心遵循以下一致性约束：

1. **统一学习日口径**：正式复习间隔、下次到期日与 Anki 历史重放统一按 `dayStartHour` 切分的学习日计算。
2. **长期状态隔离与跨日衔接**：巩固重学与专项练习（含按章节/标签筛选与今日错题加练）均不改写长期稳定性与到期时间；跨日保留的巩固任务与当日正式复习分离。
3. **每日学习预算与积压分期**：`lib/data/learning_plans.dart` 按最近 30 天作答耗时估算预算，并将逾期卡均匀分摊到 `recoveryDay`；Android 原生提醒与桌面小组件同步对齐该口径。
4. **统计与持久度解耦**：记忆持久度基于记忆状态或正式评分时记录的排期间隔计算，不受暂停分日恢复或考前冲刺改写 `dueAt` 的影响。

---

## 5. 数据导入、Backup v2、WebDAV E2EE 与自托管更新

- **文本、表格、Markdown/Obsidian 与 Anki 导入**：支持文本切卡、`.xlsx` / `.csv` / `.tsv` 列映射、`.apkg` / `.colpkg` 迁移、`.mdeck` 分享包；`lib/content/markdown_import.dart` 与 `markdown_sync*.dart` 支持无侵入 Markdown 解析、目录批量同步与牌组内一键重读 Diff 增量更新。
- **Backup v2**：完整 ZIP 备份将结构化表数据写入 `mecard.json`（`version: 2`），媒体二进制以无压缩独立条目 `media/<id>` 写入 ZIP，消除大媒体包 Base64 内存峰值；解码向后兼容 v1，恢复前提供轻量摘要对比防呆弹窗。
- **WebDAV 增量同步与端到端认证加密（E2EE）**：
  - `lib/data/secure_credentials*.dart` 接入系统密钥库保存 WebDAV 密码与 E2EE 口令（AndroidKeyStore / Windows DPAPI / macOS Keychain / Linux Secret Service）；
  - `lib/data/e2ee.dart` 实现可选客户端认证加密封装（`MCE1`：PBKDF2-HMAC-SHA256 100,000 次迭代 + RFC 7539 ChaCha20 + Encrypt-then-MAC HMAC-SHA256），关闭或切换档案时覆写零字节清理内存密钥缓存；
  - `lib/data/webdav_sync.dart` 基于追加式复习日志、实体 `updatedAt` LWW、删除墓碑与媒体按需传输实现无中心双向合并同步，并支持同步前只读预览、启动/学完静默自动同步及脱敏本地同步历史。
- **可选自托管更新**：`lib/data/app_updater*.dart` 支持按用户配置或构建注入的静态 `latest.json` 清单地址检查版本，流式写入 `.part` 临时文件并同步核对 **文件字节长度（`size`）与 SHA-256 摘要**，通过校验后重命名并拉起系统安装器。

---

## 6. 平台能力与开源许可边界

- **Android 本地学习提醒与桌面小组件**：`StudyReminders.kt` 与 `StudyAppWidgetProvider.kt` 共用只读 SQLite 快照统计逻辑，按学习日切点计算待学张数并绘制近 7/30 天热力点阵，不依赖后台常驻服务或网络请求。
- **应用与第三方许可**：Mecard 整体按 **GNU General Public License v3.0（GPL-3.0）** 开源，分发源码或完整二进制均须遵守 GPL-3.0 并保留上游原有版权、许可和修改声明，具体见：
  - [LICENSE](LICENSE)（项目主许可）
  - [third_party/GPL-3.0/NOTICE.md](third_party/GPL-3.0/NOTICE.md)（FlClash 液态玻璃组件衍生声明）
  - [third_party/liquid_glass_widgets/LICENSE](third_party/liquid_glass_widgets/LICENSE) 与 [third_party/liquid_glass_widgets/THIRD_PARTY_NOTICES](third_party/liquid_glass_widgets/THIRD_PARTY_NOTICES)（新版液态玻璃组件许可与致谢）
  - [third_party/py-fsrs/NOTICE.md](third_party/py-fsrs/NOTICE.md)（FSRS-6 算法实现参考声明）
