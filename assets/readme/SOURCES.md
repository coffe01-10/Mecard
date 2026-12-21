# README 视觉素材说明

## 风格与参考范围

本目录中的 README SVG 视觉资产参考 [coffe01-10/MangaFlow](https://github.com/coffe01-10/MangaFlow) 与 [keli-wen/agy-staff](https://github.com/keli-wen/agy-staff) 的视觉组织方式：居中像素字标、两行像素阶梯徽章、纸墨点阵桌面/移动端双版流程概览图，以及同风格的统计示例图。

- 底板与中性色采用清透冷白卡片纸阶（`#f2f5fa` 纸底、`#ffffff` 卡片、`#161b24` 深蓝墨、`#d3dce9` 硬阴影），主色带统一收束在钴蓝 `#2e5da8`、青松绿 `#2b7a69`、石板蓝 `#4b5d75` 与静谧靛紫 `#5b569e`，贴合 Mecard 的界面气质；柔和琥珀 `#c4842d` 与珊瑚红 `#c0523c` 仅用于评分语义。
- 闪卡叠页图标、四步流程卡片、统计示例图与全部文案均为 Mecard 定制。
- 像素字形改编自 `agy-staff`（MIT 许可），完整声明保存在 [LICENSE.pixel-font.txt](LICENSE.pixel-font.txt)，并嵌入到 `logo.svg` 与 `badges/*.svg` 文件头。

## 文件清单

| 文件 | 用途 |
| --- | --- |
| [logo.svg](logo.svg) | 闪卡叠页图标与 `MECARD` 像素字标，前景色适配明暗主题 |
| [flutter.svg](badges/flutter.svg)、[fsrs6.svg](badges/fsrs6.svg) | 第一行：Flutter 版本与 FSRS-6 算法 |
| [platform.svg](badges/platform.svg)、[license.svg](badges/license.svg) | 第二行：运行平台与 MIT 开源许可 |
| [overview.svg](overview.svg) / [overview-mobile.svg](overview-mobile.svg) | 中文桌面横版（920 × 620）与窄屏竖版（430 × 904）流程示意 |
| [overview-en.svg](overview-en.svg) / [overview-mobile-en.svg](overview-mobile-en.svg) | 英文桌面横版与窄屏竖版流程示意 |
| `charts/*.svg` | 中英文遗忘曲线、未来 15 天负载预测与过去 30 天评级分布示例图 |

中英文 README 通过 `<picture>` 在窄屏下自动切换为纵向 `overview-mobile*.svg`，不支持该语法的阅读器回退到同语言桌面版。流程与统计图均为示意图，非实机截图。

## 再生成与校验

在仓库根目录执行（仅依赖 Python 标准库，无网络请求）：

```sh
python tool/gen_readme_assets.py --force
```

仅校验磁盘文件与生成器输出是否一致（不写文件）：

```sh
python tool/gen_readme_assets.py --check
```
