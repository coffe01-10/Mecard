# 应用内更新（GitHub Releases 清单模式）

[← 返回首页](../README.md) · [自托管服务器 / NAS 更新指南](self_hosted_updates.md) · [技术架构](../ARCHITECTURE.md)

> [!NOTE]
> 本文档说明通过编译期限定单一 GitHub 仓库 Releases 的受限清单格式。如果你使用自有服务器、VPS 或 NAS 托管 `latest.json` 与分架构 APK，请优先阅读 [自托管更新发布指南](self_hosted_updates.md)。

默认构建不配置在线更新清单，关于页里的“检查更新”会提示此构建尚未配置更新源。若要启用 GitHub Releases 受限清单检查，构建时可同时传入：

- `--dart-define=MECARD_UPDATE_URL=<清单的 HTTPS 地址>`
- `--dart-define=MECARD_UPDATE_REPOSITORY=owner/repo`

---

## 清单结构示例

清单提供版本、说明、下载地址和按架构列出的可选 SHA-256。下载地址必须是上面那个仓库的 GitHub Releases 路径。以下为占位示例，并非真实发布地址：

```json
{
  "version": "1.0.24",
  "notes": "更新说明",
  "downloadUrl": "https://github.com/example/mecard/releases/tag/v1.24",
  "android": {
    "arm64-v8a": "https://github.com/example/mecard/releases/download/v1.24/mecard-1.24-android-arm64-v8a.apk"
  },
  "androidSha256": {
    "arm64-v8a": "<64-char-sha256-hex>"
  }
}
```

先发布 APK，再把 GitHub Release 附件的 `digest`（去掉 `sha256:` 前缀）填写到清单；也可用 `Get-FileHash -Algorithm SHA256 <apk>` 或 `sha256sum <apk>` 从对应文件计算。仓库清单中的摘要应与对应版本的 APK 文件保持一致。

---

## 下载校验与安全边界

- **临时文件与双重校验**：下载先写入 `.part`，完成后核对字节长度；提供摘要时边下载边流式计算 SHA-256，匹配后才保留 APK 并打开系统安装器。校验不通过的临时文件会自动清理。旧清单未提供摘要时保持兼容，继续依靠 HTTPS、受限下载来源与 Android 安装签名检查，不得将其描述为已完成 SHA-256 验证。
- **来源限制**：在 GitHub Releases 受限模式下，应用内下载仅接受 HTTPS、`github.com` 与构建时指定仓库的 `/releases/` 路径。未配置时清单地址为空，应用不会主动发起网络请求。
- **签名信任根**：SHA-256 用于发现传输损坏或清单不一致，并非清单数字签名；APK 签名密钥仍是应用更新的最终信任依据。生产签名密钥应与发布账号、令牌分开保管。
- **GPL-3.0 合规分发**：分发 APK 时，应同时提供该构建对应的完整源码和构建文件，并注明完整应用按 GPL-3.0 开源、保留第三方版权与修改声明。仓库主分支的最新源码不能代替旧 APK 对应版本的源码。
