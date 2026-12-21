<p align="center">
  <img src="assets/logo/wordmark.svg" width="192" alt="Mecard">
</p>

<p align="center">
  <strong>离线优先的开源记忆卡应用 · FSRS-6 间隔重复 · 液态玻璃界面</strong>
</p>

<p align="center">
  <a href="README.md">简体中文</a> ·
  <a href="README.en.md">English</a> ·
  <a href="#核心特性">特性</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#文档">文档</a> ·
  <a href="#许可证">许可证</a>
</p>

<p align="center">
  <img src="assets/badges/flutter.svg" height="24" alt="Flutter 3.47">&nbsp;&nbsp;<img src="assets/badges/platform.svg" height="24" alt="Platform: Android · Web">&nbsp;&nbsp;<img src="assets/badges/license.svg" height="24" alt="License: GPL-3.0">
</p>

<br>

**Mecard** 是一款完全在本地运行的开源记忆卡应用。用文本、Markdown / Obsidian 笔记、表格或 Anki 包制作卡片，让 **FSRS-6** 算法自动安排每天的复习与新学——你只需专注回忆本身。

<p align="center">
  <img src="assets/design.svg" width="100%" alt="应用概览：从制卡导入到 FSRS-6 间隔复习">
</p>

> [!TIP]
> **从 Anki 搬家？** 支持直接导入 `.apkg` / `.colpkg`，保留题答、标签与媒体，并可用有效复习记录近似重建记忆状态。👉 [阅读《从 Anki 搬家》指南](docs/ANKI-MIGRATION.md)

---

## 核心特性

- **多样制卡与笔记协同**：支持问答、分组挖空、选择、配对、拼写、图片遮挡、公式与代码块；支持 Markdown / Obsidian 无损增量同步与免代码 AI 制卡模板。
- **FSRS-6 科学排期**：采用 [py-fsrs v6.3.0](third_party/py-fsrs/NOTICE.md) 模型，支持牌组级目标保留率（70%–97%）与离线 21 参数拟合；内置时间预算、积压恢复、考前冲刺与独立专项练习。
- **专注回忆体验**：清晰保持 **认识 · 模糊 · 忘记** 评分交互，配备悬浮草稿板、键盘快捷键、多步撤销，以及 Android 本地提醒与桌面小组件。
- **液态玻璃界面**：支持经典与新版液态玻璃切换、浅色 / 深色 / 纯黑与动态主题、全局适度触感反馈与减少动态效果适配。
- **本地优先与 WebDAV 协同**：离线 SQLite 存储、多资料库与 Backup v2 快照；支持自建 WebDAV 双向增量同步与可选端到端加密（E2EE），凭据交由系统密钥库保存。
- **零打扰纯净离线**：默认不发起任何联网请求，不内置云端词库；可选配置自托管更新源校验安装。

---

## 数据洞察

按全局或单个牌组查看遗忘曲线预测、未来复习负载与近期评级分布，按自定义学习日切点记录连续学习。

<p align="center">
  <img src="assets/charts/retention-curve-zh.svg" width="100%" alt="遗忘曲线：你的记忆 vs 艾宾浩斯">
</p>

<details>
<summary>查看更多统计视图（未来 15 天复习负载 · 过去 30 天评级分布）</summary>

<p align="center">
  <img src="assets/charts/forecast-zh.svg" width="100%" alt="学习情况：未来 15 天复习负载">
</p>

<p align="center">
  <img src="assets/charts/cognition-zh.svg" width="100%" alt="认知情况：过去 30 天评级分布">
</p>

</details>

---

## 快速开始

**使用流程**：导入卡片（文本 / Markdown / 表格 / Anki / `.mdeck`） → 选卡 **加入计划** → 在 **今日** 完成回忆评分 → 按需导出 ZIP 备份或连接 WebDAV。

**构建 Android APK**（Windows 中文路径可执行 `./tool/build_android.ps1`）：

```sh
flutter pub get
flutter build apk --release --split-per-abi
```

**本地 Web 预览**（支持 `/phone` 手机容器预览）：

```sh
flutter build web --no-pub --no-web-resources-cdn
node tool/preview.mjs
```

---

## 文档

| 文档 | 说明 |
| --- | --- |
| [从 Anki 搬家](docs/ANKI-MIGRATION.md) | 导出 `.apkg`、迁移边界、接续复习历史与起步建议 |
| [卡片语法与导入](docs/IMPORT.md) | 全量卡片语法速查、Markdown/Obsidian 同步、表格、AI 制卡与语音 |
| [学习操作与每日安排](docs/STUDY.md) | 评分规则、快捷键、日切点、时间预算、考前冲刺与统计口径 |
| [WebDAV 同步与 E2EE](docs/WEBDAV.md) | 多端增量合并、端到端加密、Backup v2 快照与密钥库保护 |
| [学习提醒](docs/REMINDERS.md) | Android 本地定时通知与计数规则 |
| [自托管更新](docs/self_hosted_updates.md) | 通过自有服务器 / VPS / NAS 托管更新清单与分架构 APK |
| [技术架构说明](ARCHITECTURE.md) | 项目目录、SQLite 表结构、液态玻璃管线与 FSRS-6 约束 |

---

## 许可证

**Mecard 整体按 [GNU General Public License v3.0（GPL-3.0）](LICENSE) 开源。** 分发源码、二进制（含 APK）或修改版本均须遵守 GPL-3.0 并保留原有版权、许可与修改声明。

[GPL-3.0 协议原文](LICENSE) · [GPL-3.0 上游组件说明](third_party/GPL-3.0/NOTICE.md) · [py-fsrs 说明（MIT）](third_party/py-fsrs/NOTICE.md) · [liquid_glass_widgets 许可（MIT）](third_party/liquid_glass_widgets/LICENSE) · [liquid_glass_widgets 第三方声明](third_party/liquid_glass_widgets/THIRD_PARTY_NOTICES)
