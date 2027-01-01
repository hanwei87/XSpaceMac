# XSpaceMac

轻量级、高效率的 macOS 原生多窗格文件管理器（基于 AppKit 构建），集成了多标签页、工作区管理、文件暂存架、7-Zip 归档浏览与压缩/解压、网络 NAS（SMB / WebDAV）挂载保活、区域截图标注与鼠标光标主题管理。

> **上游声明与致谢**：本项目基于开源项目 **[`xbiceberg/XSpace`](https://github.com/xbiceberg/XSpace)** 进行深度二次开发。由于功能与架构改动幅度较大、避免向原仓库提交大范围 PR 影响原作者项目稳定性，现独立仓库维护并更名为 **`XSpaceMac`**。衷心感谢原作者 [`xbiceberg`](https://github.com/xbiceberg) 的优秀工作。

---

## 界面预览

![XSpaceMac 四宫格多标签主界面](./docs/screenshots/main-window.png)
*四宫格工作区、独立窗格多标签栏、原生统一工具栏、侧边栏暂存架与服务器列表（个人文件名与服务器名称已打码处理）*

<p align="center">
  <img src="./docs/screenshots/preferences.png" alt="XSpaceMac 偏好设置界面" width="460" />
</p>
<p align="center"><em>偏好设置（常规 / 快捷键 / 布局与 NAS / 外观 / 右键菜单 / 7-ZIP / 图标 / 光标）</em></p>

---

## 核心特性

### 基础能力（继承并优化自 `xbiceberg/XSpace`）
- **文件浏览与管理**：图标 / 列表双视图、自然排序、搜索过滤、路径栏跳转（`⌘L` / `⌘⇧G`，支持 bash 转义路径还原）、异步图片圆角缩略图、`.ico` / `.ani` / `.cur` 图标预览。
- **高效操作与安全防护**：撤销栈（默认 5 步，可调 1~20 步）、批量重命名、MD5/SHA-1/SHA-256/SHA-512 流式哈希计算、Windows 风格复制/移动进度窗口（支持暂停/继续/取消、同卷 rename 瞬时移动、≤50MB 单文件静默完成、SMB 流式复制兼容）。
- **自定义右键菜单与文件图标**：支持可视化增删与拖拽排序右键菜单项；支持按扩展名自定义图标。
- **7-Zip 归档管理**：内置 `7zz` 命令行工具，双击即可浏览压缩包内容；支持创建 `7z` / `zip` / `tar`，解压 `rar` / `rar5` / `iso` / `cab` / `zst` / `wim` 等常见格式；归档弹窗配备独立 Dock 图标助手。
- **区域截图标注**：支持选区缩放、矩形/椭圆/画笔/箭头/马赛克涂抹/文字标注，全局热键（默认 `⇧⌘S`）随时触发。
- **鼠标光标主题**：兼容 Mousecape `.cape` 主题，内置 Windows `右键安装.inf` → `.cape` 批量转换器、光标映射编辑器、左手模式、VNC 静态首帧模式；首次启动不再自动篡改系统光标。
- **中英文双语**：内置完整中文 / English 界面切换。

### 二次开发新增 / 重点强化（`XSpaceMac`）
- **1~4 窗格 9 种布局**：新增 3×3 矢量布局选择弹窗（`LayoutPickerPopover`），支持单窗格、左右/上下双栏、三列并排、左一右二、左二右一、上一下二、上二下一与四宫格。
- **窗格独立多标签栏**：每个窗格顶部独立标签栏（`PaneTabBar`），支持新建/关闭/复制、同窗格实时拖拽重排、跨窗格拖放转移标签页，以及直接将文件拖至标签页移动/复制。
- **工作区管理与会话恢复**：支持保存、切换、更新、重命名与删除多组工作区（内置「日常双栏」「四宫格总览」示例）；自动持久化并恢复上次关闭时的完整布局、全部标签页、分割比例与窗口位置。
- **文件暂存架（Stash Shelf）**：提供侧边栏顶部常驻拖放区、工具栏带计数徽章弹窗与底部可停靠横向栏三种形态，支持跨目录收集文件并一键复制/移动（`⌘⇧B`）。
- **原生统一工具栏与深浅色外观**：重构为 macOS 原生 `NSToolbar`；新增 `AppearanceManager` 与 `QSpaceTheme` 语义色板，支持跟随系统 / 浅色 / 深色模式即时切换。
- **新建常见文档模板**：右键菜单支持快速新建 Word（`.docx`）、Excel（`.xlsx`）、PPT（`.pptx`）空白文档（内置合法 OOXML 模板）、`.txt` 与 `.md`。
- **网络 NAS / WebDAV 增强**：支持 SMB 与 WebDAV（HTTP / HTTPS），支持自定义端口与子路径；采用本机硬件 UUID 派生的 AES-256-GCM 本地加密保险库保存密码（自动迁移旧钥匙串条目，避免自签名重编译反复弹窗）；纯内存 `getfsstat` 读取挂载表防卡死 + 5 秒静默保活与唤醒重连。
- **Quick Look 与新版「显示简介」**：支持空格键 / `⌘Y` 调用 macOS 原生快速查看；重构「显示简介」窗口，支持后台递归实时统计文件夹大小/占用空间/文件数、查看 POSIX 权限与切换「已锁定」状态。
- **系统集成与细节**：默认显示完整文件后缀名、动态 UTI 类型回退显示（区分 `.mkv`/`.mp4` 等）、注册 Reveal AppleEvent 支持外部定位文件、单实例保护。

---

## 环境要求与系统权限

- **操作系统**：macOS
  - 当前 `Info.plist` 中 `LSMinimumSystemVersion` 为 `12.0`；`build.sh` 默认 `MACOSX_DEPLOYMENT_TARGET` 为 `15.0`（可在构建时通过环境变量覆盖）。
- **系统权限**（按需授权）：
  - **本地网络权限**：用于发现并连接局域网内的 SMB / NAS 共享（已在 `Info.plist` 声明 `NSLocalNetworkUsageDescription`）。
  - **屏幕录制权限**：仅使用全局截图功能时需要。
  - **辅助功能权限（可选）**：增强全屏播放器独占键盘时的截图热键触发。

---

## 从源码构建与打包

构建需要安装 Xcode Command Line Tools（`swiftc`、`codesign`）。项目无 `.xcodeproj`，直接使用根目录脚本编译：

```bash
git clone https://github.com/hanwei87/XSpaceMac
cd XSpaceMac
./build.sh
```

支持通过环境变量自定义目标架构与最低部署版本：

```bash
# 例：显式指定架构与最低 macOS 版本
ARCH=arm64 MACOSX_DEPLOYMENT_TARGET=15.0 ./build.sh
```

> **说明**：`build.sh` 与 `release-dmg.sh` 已配置为 `XSpaceMac`（产物 `build/XSpaceMac.app`，发布仓库 `hanwei87/XSpaceMac`）。为兼容存量配置与辅助进程通信，`CFBundleIdentifier` 暂保持为 `com.workbuddy.xspace`。
>
> 如需打包 DMG，仓库内置了 `release-dmg.sh`（依赖 `diskutil` / `hdiutil` / `python3`）。

---

## 项目结构概览

```text
XSpaceMac/
├── Info.plist                  # 应用配置（当前版本 1.5.25）
├── build.sh                    # 主 App 与两个 Helper 的编译/签名脚本
├── release-dmg.sh              # DMG 打包与 Release 上传脚本
├── PRD.md                      # 面向开发者的产品需求与架构交接文档
├── Sources/
│   ├── main.swift              # 入口、AppDelegate、热键/菜单/偏好设置
│   ├── MainViewController.swift# 多窗格分割树、工作区/暂存架/会话恢复、Quick Look
│   ├── PaneViewController.swift# 单窗格浏览、多标签管理、拖拽与文件操作
│   ├── PaneTabBar.swift        # 独立窗格标签栏（支持同窗格/跨窗格拖拽）
│   ├── LayoutPickerPopover.swift# 9 种多窗格布局矢量图标与 3×3 选择弹窗
│   ├── WorkspaceManager.swift  # 工作区持久化与切换弹窗
│   ├── WorkspaceToolbar.swift  # 原生 NSToolbar 统一工具栏
│   ├── StashShelf.swift        # 文件暂存架管理器、弹窗与底部停靠栏
│   ├── AppearanceManager.swift # 浅色/深色/跟随系统主题与 QSpaceTheme 语义色板
│   ├── SidebarViewController.swift# 侧边栏（暂存架/书签/服务器/容量条）
│   ├── Store.swift             # 设置持久化与枚举定义
│   ├── NASMount.swift          # SMB/WebDAV 挂载、加密凭据库与保活巡检
│   ├── NASSettingsView.swift   # NAS 列表与三步添加向导
│   ├── FileModel.swift         # 文件模型、UTI 回退与缩略图缓存
│   ├── FileInfoUI.swift        # 显示简介窗口与后台目录统计
│   ├── Utilities.swift         # 截图、哈希、壁纸、SMB/同卷文件操作、新建模板等
│   ├── SevenZip*.swift         # 7-Zip 封装、UI 与独立 Dock 图标控制
│   ├── Mousecape*.swift / WindowsCursorConverter.swift / CursorRemapWindowController.swift
│   └── ...                     # 批量重命名、复制进度、撤销栈、图标、本地化等
├── Helper/
│   ├── SevenZipDock/           # 7-Zip 弹窗独立 Dock 图标辅助进程
│   └── CursorApply/            # 独立光标主题注册辅助进程
├── Vendor/
│   └── MousecapeCore/          # Objective-C 光标核心（源自 Mousecape）
├── Resources/
│   ├── 7zz                     # 预编译 7-Zip 命令行工具
│   ├── Capes/                  # 内置光标主题（Blau、Eldar）
│   └── Templates/              # 空白 Office 模板（docx/xlsx/pptx）
└── Assets/                     # 应用图标、默认壁纸与文件类型图标资源
```

---

## 延伸阅读

- [PRD.md](./PRD.md)：面向后续开发者与维护者的完整产品需求、模块架构、数据持久化、兼容性注意事项与更名迁移说明。

---

## 开源致谢与许可说明

- **[`xbiceberg/XSpace`](https://github.com/xbiceberg/XSpace)**：本项目上游来源，感谢原作者提供坚实的基础架构与核心功能实现。说明：截至本次调研，上游仓库顶层未附带 `LICENSE` 文件；如需二次分发请留意相关许可状态。
- **[7-Zip](https://www.7-zip.org)**：归档核心 `7zz` 与 LZMA SDK（作者 Igor Pavlov），遵循 **LGPL-2.1+**。
- **[Mousecape](https://github.com/alexzielenski/Mousecape)**：`Vendor/MousecapeCore` 中的 Objective-C 光标核心代码版权归 Alex Zielenski 所有，遵循其目录内 `LICENSE` 所列的 BSD 风格条款（**含「仅限个人非商业用途」限制**），详情见 [`Vendor/MousecapeCore/NOTICE.md`](./Vendor/MousecapeCore/NOTICE.md)。
- **[Mousecape-swiftUI](https://github.com/sdmj76/Mousecape-swiftUI)**：仅作功能形态参考，未复制其源码或编译产物。
