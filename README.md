<p align="center">
  <img src="assets/readme/logo.svg" width="406" alt="Mecard：闪卡叠页图标与像素字标">
</p>
<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>
<p align="center">
  <a href="pubspec.yaml"><img src="assets/readme/badges/flutter.svg" height="24" alt="Flutter 3.47"></a>
  <a href="third_party/py-fsrs/NOTICE.md"><img src="assets/readme/badges/fsrs6.svg" height="24" alt="算法：FSRS-6"></a>
</p>
<p align="center">
  <a href="ARCHITECTURE.md"><img src="assets/readme/badges/platform.svg" height="24" alt="运行平台：Android 与 Web"></a>
  <a href="LICENSE"><img src="assets/readme/badges/license.svg" height="24" alt="开源许可：MIT"></a>
</p>
<p align="center"><strong>把知识做成卡片，把复习节奏交回自己手里。</strong></p>

Mecard 是离线优先的开源记忆卡应用，基于 Flutter 与 Drift/SQLite 构建。卡片、媒体和复习记录默认存在本机：你可以直接写纯文本、从表格或 Anki 迁移，也可以绑定本地 Markdown / Obsidian 文件夹同步笔记；需要跨设备时，再按需连上自己的 WebDAV 目录。

[工作方式](#工作方式) · [从 Anki 搬家](#从-anki-搬家) · [快速开始](#快速开始) · [第一轮学习怎么走](#第一轮学习怎么走) · [算法与数据边界](#算法与数据边界) · [开发与验证](#开发与验证) · [文档导航](#文档导航)

<picture>
  <source media="(max-width: 600px)" srcset="assets/readme/overview-mobile.svg">
  <img src="assets/readme/overview.svg" width="920" alt="流程示意，非界面截图：写卡与导入 → 选卡入计划 → 主动回忆 → FSRS-6 排期；数据默认存于本机 SQLite，可选自有 WebDAV 同步与 E2EE。">
</picture>

写卡或导入 → 选卡加入计划 → 先回忆再评分 → 按 FSRS-6 排期循环。

这是一张工作流程图，不是产品截图。Mecard 不会把刚导入的卡片自动塞进今日任务：哪些卡片开始背、每天背多少，仍由你决定。

## 工作方式

### 从学习中的具体问题出发

- **一次导入五百张卡，不会第二天全压在今天。** 新导入的卡片先留在资料库，由你分批勾选加入计划；复习时评为模糊或忘记的卡只在当天巩固，不打乱后续长期间隔。
- **原笔记改了，不用再到卡片里手动改一遍。** 绑定本地 Markdown 或 Obsidian 文件夹后，改完原文只需重新读取，在 Diff 页核对变更即可更新卡片，原有 FSRS 进度保留。
- **从 Anki 换过来，不必把背过的记录归零。** 导入 `.apkg` / `.colpkg` 时按学习日重放有效复习历史，近似重建记忆状态；导入前就能看清多少张可接续、多少张从新卡开始。

### 已有能力

| 你要完成的事 | Mecard 提供的支持 |
| --- | --- |
| 写各类常见题型的卡片 | 问答、分组挖空、单选 / 多选、配对、拼写对比、图片遮挡、LaTeX 与化学公式、高亮代码块、表格、音频 / TTS、卡片引用与旗标 |
| 导入现有笔记或外部牌组 | 纯文本切卡、`.xlsx` / `.csv` / `.tsv`、Markdown / Obsidian 目录 Diff 同步、Anki `.apkg` / `.colpkg`、`.mdeck` 分享包，以及内置 AI 制卡提示词 |
| 专心回忆、少被界面打断 | 固定「认识 / 模糊 / 忘记」评分顺序（长按认识评熟知）、悬浮草稿板（`D`）、多步撤销（`Z` 或右滑）、快捷键与命令面板（`Ctrl/Cmd+K`）、液态玻璃外观与触感反馈 |
| 按自己的节奏控制 FSRS-6 | 按牌组调节 70%–97% 目标保留率、每日时间预算与积压分摊、考前冲刺、负载模拟器（CMRR），满 400 条记录后可在本地拟合个人 21 参数 |
| 看统计并针对薄弱项加练 | 遗忘曲线、未来 15 天负载、过去 30 天评级分布、记忆持久度与连续记录；支持按收藏、难卡、反复遗忘、章节、标签或今日错题单独加练，也支持限时测验 |
| 整理多套资料并导出带走 | 多资料档案（独立 SQLite）、FTS5 全文检索、资料库体检与孤立媒体回收、查重合并；支持导出 `.mdeck`、`.apkg`、Markdown ZIP、可打印 HTML 与 TXT |
| 定时提醒与跨设备同步 | Android 本地每日通知与桌面小组件（待学数 + 7/30 天热力图）；Backup v2 ZIP 备份；WebDAV 增量同步、可选 E2EE 与自托管 APK 更新 |

部分系统能力因平台而异（例如提醒与桌面小组件只在 Android 生效），具体限制见下文[算法与数据边界](#算法与数据边界)和[验证记录](docs/VALIDATION.md)。

### 卡片语法示例

编辑预览、详情和学习页共用同一套解析器，完整语法见[卡片语法与文本导入](docs/IMPORT.md)。

```text
# 微积分 · 基本定理
如果 F 是 f 的一个原函数，定积分如何计算？
---
$$\int_a^b f(x)\,dx=F(b)-F(a)$$
===CARD===
# 分组挖空
记忆是在 {{c1::恰当的时间}} 进行 {{c2::主动回忆}}。
===CARD===
“短暂的；转瞬即逝的”英文拼写：
{{type::ephemeral}}
```

### 统计视图

统计页按全局或单个牌组展示记忆状态，下面三张为示例图，并非真实用户账号截图。

![遗忘曲线示例：个人遗忘曲线对比艾宾浩斯曲线](assets/readme/charts/retention-curve-zh.svg)

<details>
<summary>展开其余两张示例图（未来 15 天负载 · 过去 30 天评级分布）</summary>

![未来 15 天负载预测示例](assets/readme/charts/forecast-zh.svg)

![过去 30 天评级分布示例](assets/readme/charts/cognition-zh.svg)

</details>

## 从 Anki 搬家

导入 `.apkg` 或 `.colpkg` 时，题答、标签、子牌组（转为章节）、图片、音频和 TTS 朗读都会随包带入。带有效复习记录的单卡会按学习日重放历史，以目标牌组的 FSRS-6 参数近似重建记忆状态。

原 Anki 的到期日、间隔、算法参数和暂停状态不会原样沿用，会按目标牌组重新排期；合并后的多挖空卡也从新卡开始。导入前可以先核对可接续张数、新卡张数和跳过项，详见[《从 Anki 搬家》](docs/ANKI-MIGRATION.md)。

## 快速开始

以下命令在仓库根目录执行。需要 Flutter 3.47.7 与 Dart `^3.13.5`（版本要求见 [pubspec.yaml](pubspec.yaml) 与 [ci.yml](.github/workflows/ci.yml)）；本地 Web 预览还需要 Node.js。

### 1. 准备源码与依赖

```sh
git clone https://github.com/coffe01-10/Mecard.git
cd Mecard
flutter pub get
```

已有仓库时直接进入目录运行 `flutter pub get`。应用不依赖云端账号或 API Key。

### 2. 构建 Android APK

```sh
flutter build apk --release --split-per-abi
```

Windows 路径包含空格或中文时，改用仓库里的脚本（会自动建立临时目录联接）：

```powershell
./tool/build_android.ps1
```

常规手机装 `arm64-v8a` 即可。本地签正式 Release 包需要在 `android/key.properties` 配置 keystore；缺省时保持未签名，不回退使用 debug 密钥。如果要打包分架构 APK 和 `latest.json` 放到自己的服务器或 NAS，运行 `./tool/package_release.ps1`，见[自托管更新](docs/self_hosted_updates.md)。

iOS 版通过 [ios-unsigned.yml](.github/workflows/ios-unsigned.yml) 构建未签名 IPA。推送与 `pubspec.yaml` 版本一致的标签（如 `v1.0.25`）后，工作流会自动创建 GitHub Release 并上传 IPA 与 SHA-256 校验文件；该标签已有 Release 时只追加附件。手动运行工作流只生成构建产物。

### 3. 本地运行与 Web 预览

开发调试：

```sh
flutter run -d web-server --web-port 5127 --no-pub
```

构建离线 Web 产物并启动预览服务：

```sh
flutter build web --no-pub --no-web-resources-cdn
node tool/preview.mjs
```

- [打开宽屏预览](http://127.0.0.1:5127)
- [打开手机容器预览](http://127.0.0.1:5127/phone)

## 第一轮学习怎么走

1. **放进第一批卡片。** 首次打开自带一副「使用教程」牌组，也可以新建牌组导入 `examples/` 里的示例文件、本地笔记或 Anki 包。
2. **选卡加入计划。** 在牌组里筛出近期要背的内容，勾选后点「加入计划」。
3. **回「今日」回忆评分。** 先在心里回忆再揭晓，按真实感受点认识、模糊或忘记；点错了按 `Z` 或右滑就能撤回。
4. **用专项练习补短板。** 挑出收藏、难卡、反复遗忘、指定章节或今日错题单独加练，不改长期排期。
5. **按统计调上限并做好备份。** 根据未来 15 天负载调整每日新学与复习上限；定期导出 Backup v2 ZIP，或接上自有 WebDAV 同步。

## 算法与数据边界

调度核心改写自 [py-fsrs v6.3.0](third_party/py-fsrs/NOTICE.md)，默认目标保留率 85%，学习日默认从凌晨 4:00 算起。当日巩固、专项练习、限时测验和 Anki 导入记录都不计入每日额度和真实留存率。改动牌组参数或切换主牌组时，会按已有历史重算记忆状态。

应用日常学习与存储完全离线，不内置云端词库；仅在用户主动在「设置 → 关于 → 检查更新」检查新版本时才会访问 GitHub Releases 官方清单。

- 本地数据存在 `mecard.sqlite`（多资料档案各自对应 `mecard_profile_<id>.sqlite`），完整备份采用 Backup v2 ZIP，恢复前先比对摘要并自动留一份本地快照。
- `.mdeck` 分享包只含卡片和媒体，不含学习记录，不能拿来代替完整备份。
- WebDAV 支持全量快照与增量合并，同步前可预览变更，也可开启启动或学完后自动同步。密码和 E2EE 口令存在系统密钥库，浏览器端只在当前标签页内存留存、不落盘。
- E2EE 默认关闭，开启后只加密之后新写入的文件；忘掉口令无法恢复远端密文，客户端也不会把密文静默降级成明文，细节见[WebDAV 与 E2EE 说明](docs/WEBDAV.md)。
- 本地通知和桌面小组件只在 Android 生效，走普通定时闹钟，系统省电或强行停止会影响提醒。TTS 依赖系统语音包，Linux 桌面端暂不支持 TTS（内嵌音频不受影响）。Web 版连 WebDAV 受浏览器 CORS 和混合内容限制。

## 开发与验证

应用基于 Flutter 3.47.7 / Dart `^3.13.5` 与 Drift/SQLite 构建，液态玻璃控件基于 MIT 许可的 `liquid_glass_widgets` 与原创 Flutter 组件实现。CI（[.github/workflows/ci.yml](.github/workflows/ci.yml)）在 `ubuntu-latest` 上跑静态分析和测试。

| 命令 | 实际范围 |
| --- | --- |
| `dart format lib test` | 格式化 Dart 源码与测试 |
| `flutter analyze` | 运行 `flutter_lints` 静态分析 |
| `flutter test --no-pub` | 跑单元、调度、导入、同步与 Widget 回归测试 |
| `flutter build web --no-pub --no-web-resources-cdn` | 构建离线 Web 产物，配 `node tool/preview.mjs` 预览 |
| `./tool/build_android.ps1` | 构建分架构 Android APK（兼容 Windows 空格与中文路径） |

自动测试覆盖不到真机上的通知渠道、桌面小组件、动态取色、触感与系统返回手势，实测记录和未覆盖项见 [docs/VALIDATION.md](docs/VALIDATION.md)。

```text
lib/algorithms/  FSRS-6 调度、离线参数拟合与负载模拟
lib/content/     卡片语法解析、图片遮挡、Markdown/Obsidian 同步与导入
lib/data/        SQLite/Drift、FTS5、多档案、Backup v2、E2EE、密钥库与 WebDAV
lib/domain/      牌组、卡片、学习计划、队列与统计模型
lib/ui/          页面、悬浮草稿板、渲染器、主题与液态玻璃控件（lib/ui/glass/）
android/         Android 本地提醒、小组件、Keystore 与 APK 安装通道
web/             Web 宿主、SQLite Wasm 与 Drift Worker
windows/ linux/  桌面端宿主工程与系统密钥库接入
test/            算法、导入、事务、同步与界面回归测试
tool/            构建、发布打包、Web 预览与图表脚本
docs/            迁移、语法、学习规则、WebDAV、提醒与验证记录
```

代码风格、共享玻璃控件与提交流程约定见 [AGENTS.md](AGENTS.md)。

## 文档导航

| 想了解什么 | 从这里开始 |
| --- | --- |
| 从 Anki 迁移的步骤、边界与起步设置 | [从 Anki 搬家](docs/ANKI-MIGRATION.md) |
| 卡片语法、题型示例、Markdown 同步与各类导入 | [卡片语法与文本导入](docs/IMPORT.md) |
| 评分规则、快捷键、日切点、时间预算与考试计划 | [学习操作与每日安排](docs/STUDY.md) |
| WebDAV 增量同步、E2EE、Backup v2 防呆与密钥库 | [WebDAV 备份与多端增量同步](docs/WEBDAV.md) |
| Android 本地每日学习通知与权限说明 | [学习提醒](docs/REMINDERS.md) |
| 用自有服务器或 NAS 托管 `latest.json` 与 APK | [自托管更新](docs/self_hosted_updates.md) · [更新机制](docs/UPDATES.md) |
| 模块划分、SQLite 表结构、液态玻璃管线与 FSRS-6 约束 | [技术架构说明](ARCHITECTURE.md) |
| 自动测试、浏览器检查与真机未实测边界 | [本地验证记录](docs/VALIDATION.md) |
| 代码规范、共享玻璃动效约定与开发习惯 | [仓库开发指南](AGENTS.md) |
| 本地宣传视频与制作工程说明（不随仓库分发） | [宣传素材](docs/PROMO.md) |
| README 视觉素材来源与 SVG 再生脚本 | [README 素材说明](assets/readme/SOURCES.md) |

## 许可证

本项目采用 [MIT License](LICENSE) 开源，分发或修改时请保留原有版权、许可及第三方声明。

[MIT License](LICENSE) · [py-fsrs (MIT)](third_party/py-fsrs/NOTICE.md) · [liquid_glass_widgets (MIT)](third_party/liquid_glass_widgets/LICENSE) · [第三方声明](third_party/liquid_glass_widgets/THIRD_PARTY_NOTICES) · [像素字形许可](assets/readme/LICENSE.pixel-font.txt)
