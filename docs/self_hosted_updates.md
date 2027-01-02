# 自有服务器 / VPS / NAS 应用内更新发布指南

[← 返回首页](../README.md) · [技术架构](../ARCHITECTURE.md) · [GitHub Releases 更新说明](UPDATES.md)

Mecard 支持通过任意静态目录托管 `latest.json` 与分架构 APK，在 Android 客户端内完成版本检查、流式下载、**文件长度 + SHA-256 双重完整性校验**与系统安装器拉起，无需依赖第三方应用商店或 GitHub。

> [!NOTE]
> 默认构建内置官方 GitHub Releases 更新源（`https://github.com/coffe01-10/Mecard/releases/latest/download/latest.json`），客户端仅在用户主动点击“检查更新”时联网检查，无客户端自定义更新源入口。如自部署或打包自有镜像，可在编译期通过 `-UpdateUrl` / `MECARD_UPDATE_URL` 覆盖清单地址。

---

## 1. 准备版本号

每次发版前同步更新以下两处（Android 覆盖安装必须递增 `+` 后面的构建号）：

1. `pubspec.yaml` 中的 `version`（例如当前版本 `version: 1.0.25+26`）；
2. `lib/storage_names.dart` 中的 `appVersion`、`appDisplayVersion` 与 `appBuild`。

---

## 2. 生成发布目录与 `latest.json`

在项目根目录执行打包脚本：

```powershell
# 可选：通过 -UpdateUrl 把默认更新地址直接写进安装包，安装后免手动填写
.\tool\package_release.ps1 -UpdateUrl "https://your-domain.com/mecard" -Notes "1. 修复若干问题`n2. 优化性能"
```

脚本会自动完成以下工作：

1. 使用 `android/key.properties` 指向的固定正式签名密钥构建分架构 Release APK；
2. 将安装包复制到 `build/release/`；
3. 计算每个 APK 的精确字节长度（`size`）与 `SHA-256` 摘要，并生成使用相对路径的 `build/release/latest.json`。

---

## 3. 上传到自有服务器 / VPS / NAS

将 `build/release/` 目录中的全部文件（`latest.json` 与 `mecard-*.apk`）直接上传到服务器或 NAS 的静态目录（例如 `/var/www/mecard/`）：

- **`latest.json`**：建议关闭缓存或设置较短缓存（例如 Nginx 配置 `Cache-Control: no-cache`），确保客户端及时感知新版本；
- **APK 安装包**：文件名自带版本号，可直接配置长期缓存；
- **传输协议**：公网环境推荐启用 HTTPS（局域网 NAS 也支持 `http://` 地址）。

---

## 4. 在客户端检查更新与校验流程

- 默认构建已内置 GitHub Releases 更新源，安装后打开 **「设置 → 关于 → 检查更新」** 即可检查版本、下载并校验安装；
- 若需指向自托管服务器、VPS 或 NAS，可在打包或构建时通过 `-UpdateUrl`（即编译期注入 `MECARD_UPDATE_URL`）指定地址（支持目录或完整 `latest.json`）；若需纯离线禁用检查，构建时传入空字符串 `--dart-define=MECARD_UPDATE_URL=`。

客户端下载更新时的完整性保障流程：

1. 流式写入缓存目录下的 `updates/<name>.part` 临时文件，边下载边计算 SHA-256；
2. 下载完成后同时校验 **字节大小（`size`）** 与 **SHA-256 摘要**（清单提供对应字段时严格比对，任一项不符立即删除 `.part` 并报错）；
3. 校验通过后重命名为正式 `.apk`，自动清理缓存目录中残留的旧版 APK，随后拉起系统安装器。

---

## 5. 签名密钥备份提醒

> [!CAUTION]
> 正式签名密钥位于 `android/mecard-release.jks`，配置位于 `android/key.properties`（均已加入 `.gitignore`，不会进入 Git）。**请务必将这两个文件异地妥善备份。**

- 后续每次发版使用同一密钥签名，用户在应用内下载新版本即可直接覆盖安装并完整保留学习数据；
- 若密钥丢失后更换新密钥，Android 系统签名校验会要求先卸载旧版才能安装。
- 分发 APK 时请遵守 MIT 协议，保留原有版权、许可与第三方归属声明。
