# XSpaceMac 产品需求与架构交接文档（PRD）

## 1. 文档信息与版本演进背景

| 项目 | 说明 |
| :--- | :--- |
| **产品名称** | `XSpaceMac`（`Info.plist` / `build.sh` / `release-dmg.sh` 已更名为 `XSpaceMac`；`CFBundleIdentifier` 与数据目录暂保留原标识以兼容存量配置） |
| **仓库地址** | `https://github.com/hanwei87/XSpaceMac` |
| **上游来源** | `https://github.com/xbiceberg/XSpace`（原作者：`xbiceberg`） |
| **当前版本** | `1.5.7`（`Info.plist` 中 `CFBundleShortVersionString` 与 `CFBundleVersion` 均为 `1.5.7`） |
| **开发语言与框架** | Swift + AppKit（核心 UI），Objective-C（`Vendor/MousecapeCore` 光标核心） |
| **目标平台** | macOS（Apple Silicon `arm64` 为主，支持通过 `ARCH` 环境变量切换目标架构） |
| **最低系统版本（存在差异）** | `Info.plist` 声明 `LSMinimumSystemVersion` 为 `12.0`；`build.sh` 默认 `MACOSX_DEPLOYMENT_TARGET` 为 `15.0`；两个 Helper 子进程 `Info.plist` 均为 `11.0`。发布前需统一评估并对齐。 |

**独立演进原因**：本项目在 `xbiceberg/XSpace` 基础上进行了较大规模的深度二次开发（涵盖 1~4 窗格 9 种布局、窗格独立多标签栏与跨窗格拖拽、工作区管理、文件暂存架、深浅色外观主题、Office 空白文档模板、NAS 多协议扩展与本地加密凭据库、原生 `NSToolbar` 重构等）。为避免向原仓库提交大范围 PR 影响原作者项目稳定性，现已独立为 `XSpaceMac` 仓库持续维护。

---

## 2. 产品定位与目标用户

`XSpaceMac` 是一款基于 macOS 原生 AppKit 构建的轻量级多窗格文件管理器，定位接近 **QSpace Pro** 的高效多窗格操作体验，同时内置 **7-Zip 归档管理**、**网络 NAS（SMB / WebDAV）挂载与保活**、**区域截图标注** 以及 **Mousecape / Windows 光标主题转换与管理** 等常用系统增强工具。

**目标用户**：
- 需要在多个目录间频繁对照、拖拽、复制/移动文件的 macOS 进阶用户与开发者。
- 有局域网/公网 NAS（如飞牛 NAS、群晖等）日常挂载与稳定重连需求的用户。
- 习惯使用 7-Zip 格式压缩/解压、浏览压缩包内部结构以及自定义系统鼠标光标主题的用户。

---

## 3. 功能全景与模块需求拆解

以下按功能模块区分**继承自上游的核心能力**与 **`XSpaceMac` 新增/强化的二开能力**（均已对照源码核实）。

### 3.1 布局与多窗格 / 多标签（二开重点强化）
- **核心文件**：`Sources/LayoutPickerPopover.swift`、`Sources/PaneTabBar.swift`、`Sources/MainViewController.swift`、`Sources/Store.swift`
- **二开新增/强化**：
  - 窗格布局扩展为 **1~4 窗格、共 9 种预设**：单窗格（`single`）、左右双栏（`twoColumns`）、上下双栏（`twoRows`）、三列并排（`threeColumns`）、左一右二（`threeLeftOne`）、左二右一（`threeLeftTwo`）、上一下二（`threeTopOne`）、上二下一（`threeBottomOne`）、四宫格（`four`）。
  - 工具栏提供 3×3 矢量布局选择弹窗（`LayoutPickerPopoverController` / `PaneLayoutIcon`），偏好设置「布局」页同步提供两列单选按钮。
  - 每个窗格顶部新增独立标签栏 `PaneTabBarView`（高 28pt）：支持新建标签页（`⌘T` / 双击空白处）、关闭（`⌘W` / 中键点击）、复制、关闭其他、在其他窗格中打开、同窗格拖拽重排（带动画与中点迟滞）、**跨窗格拖放转移标签页**，以及将文件直接拖拽到某个标签页上执行移动/复制（按住 `Option` 为复制）。
  - 活动窗格通过顶部 2pt 强调色指示条（`topAccentLine`）标识，取代原先整框粗边框；支持 `⌃Tab` / `⌃⇧Tab`（以及 `⌘⇧[` / `⌘⇧]`）切换标签页。
  - 支持主窗口关闭/退出时自动保存完整会话快照（`last_session.json`），包含布局、全部窗格与标签页路径、各标签视图/排序状态、侧边栏显隐与宽度、分割条比例及窗口 frame；重启后自动恢复。

### 3.2 工作区管理与原生工具栏（二开新增）
- **核心文件**：`Sources/WorkspaceManager.swift`、`Sources/WorkspaceToolbar.swift`
- **二开新增**：
  - `WorkspaceManager` 持久化管理多组工作区（`workspaces.json`），开箱内置「日常双栏」与「四宫格总览」两个示例工作区；支持新建、覆盖更新、重命名、删除与一键切换。
  - 新增 `WorkspaceTabStripView` 组件（当前在 `MainViewController` 中默认隐藏，仅保留 `WorkspacePopoverController` 与侧边栏入口，避免顶部堆叠多层铬条）。
  - `WorkspaceToolbarController` 实现原生 `NSToolbar`（`toolbarStyle = .unified`），集成：侧边栏开关、后退/前进、工作区切换胶囊、视图模式（图标/列表）、布局选择器、新建标签页、带实时数字徽章的暂存架按钮、更多操作菜单、深浅色外观切换、偏好设置入口。独立单窗口（`XSpaceStandalone`）自动精简工作区与布局按钮。

### 3.3 文件暂存架 Stash Shelf（二开新增）
- **核心文件**：`Sources/StashShelf.swift`、`Sources/SidebarViewController.swift`
- **二开新增**：
  - `StashManager` 维护跨目录收集的文件 URL 列表，自动持久化至 `UserDefaults`（`xspace.stashPaths`），并在读取与刷新时剔除已失效路径。
  - 提供三种交互形态：
    1. **侧边栏顶部常驻拖放区**（`SidebarStashView`，高 114pt），支持直接拖入/拖出及一键复制/移动/清空。
    2. **工具栏弹窗**（`StashPopoverController`），带计数徽章、定位所在目录、单条移除、多选批量复制/移动。
    3. **主窗口底部可停靠横向栏**（`StashBarView`，高 54pt），可拖动 `StashChipView` 文件卡片到任意窗格或访达。
  - 快捷键 `⌘⇧B` 可将当前选中项添加到暂存架。

### 3.4 外观与深浅色主题（二开新增）
- **核心文件**：`Sources/AppearanceManager.swift`、`Sources/Store.swift`、`Sources/main.swift`
- **二开新增**：
  - `AppearanceManager` 支持三种外观模式：**跟随系统**（`system`）、**浅色**（`light`）、**深色**（`dark`），默认跟随系统，支持工具栏、菜单栏与偏好设置「外观」页实时切换。
  - 新增 `QSpaceTheme` 语义色板，动态解析窗格背景、标签栏底色、胶囊背景、路径栏、状态栏、细分割线与暂存架配色，避免硬编码 RGB 在深浅色切换时错位。
  - 继承自上游：全局壁纸与单窗格自定义壁纸（含高斯模糊与拉伸/平铺/居中/填充 4 种模式，默认关闭全局壁纸以保持原生观感）、每个窗格独立的图标大小（40~256pt）与文字大小（10~20pt）、文件间距、修饰键 + 滚轮缩放图标。

### 3.5 新建文档模板（二开新增）
- **核心文件**：`Resources/Templates/blank.docx` / `blank.xlsx` / `blank.pptx`、`Sources/Utilities.swift`
- **二开新增**：
  - `FileOperations.NewFileTemplate` 支持通过右键菜单快速新建：Word 文档（`.docx`）、Excel 表格（`.xlsx`）、PPT 演示文稿（`.pptx`）、文本文档（`.txt`）、Markdown 文档（`.md`），以及自定义文件名创建（`createCustomFile`）。
  - Office 格式使用内置的合法 OOXML 空白模板复制生成，避免空文件被 WPS / Office 报错；新建操作接入撤销栈。

### 3.6 文件浏览、操作、信息面板与辅助工具（继承上游 + 二开强化）
- **核心文件**：`Sources/PaneViewController.swift`、`Sources/FileModel.swift`、`Sources/FileInfoUI.swift`、`Sources/CopyProgressWindow.swift`、`Sources/BulkRename.swift`、`Sources/BulkRenameUI.swift`、`Sources/UndoStack.swift`、`Sources/DirectorySizeCache.swift`、`Sources/FileIcons.swift`、`Sources/NameSort.swift`、`Sources/Utilities.swift`
- **继承自上游的核心能力**：
  - 图标 / 列表双视图、按名称/修改日期/大小/类型排序与升降序、搜索过滤、路径栏跳转（`⌘L` / `⌘⇧G`，支持 bash 转义路径还原）。
  - 图片异步圆角缩略图（`NSCache` 限额 128MB / 400 张）、`.ico` / `.ani` / `.cur` 图标预览、`.app` 包按单个应用处理并缓存大小。
  - 文件操作与撤销栈（`FileUndoStack`，默认 5 步，可调 1~20 步，支持 `⌘Z` 或自定义快捷键）。
  - 批量重命名窗口（`BulkRenameWindowController`）、流式文件哈希计算（MD5 / SHA-1 / SHA-256 / SHA-512）。
  - Windows 风格复制/移动进度窗口（`CopyProgressWindowController`）：百分比、自绘圆角进度条、实时速度、剩余时间、当前文件卡片、暂停/继续/取消及完成态自动关闭。
  - 自定义右键菜单（左侧已启用可拖拽排序 / 右侧可用功能库）。
  - 全局区域截图编辑器（`ScreenshotEditorController`）：整屏定格、选区 8 控制点缩放、矩形/椭圆/画笔/箭头/涂抹马赛克/文字标注；Carbon 热键 + listen-only `CGEventTap` + `NSMenu.performKeyEquivalent` 拦截三通道保障全屏/菜单打开时仍可触发。
- **二开重点强化**：
  - 集成 macOS 原生 **快速查看（Quick Look）**（空格键 / `⌘Y` 预览，支持单选时方向键联动窗格切换）。
  - 重构「显示简介」窗口 `FileInfoWindowController`（`Sources/FileInfoUI.swift`）：大图标头部、后台递归实时统计文件夹逻辑大小/磁盘占用/子项与文件数量、创建/修改/访问时间、所有者与 POSIX 权限、可交互「已锁定」复选框（`isUserImmutable`）。
  - `FileModel.swift` 新增 `FileKindResolver`：系统动态 UTI 无描述时（如 `.mkv` 或网络卷上的 `.mp4`）按扩展名回退显示可读类型（视频/音频/字幕/压缩包/图像/文档/磁盘映像等）。
  - 默认显示完整文件后缀名（`hideKnownExtensions` 默认 `false`），支持在工具栏/偏好设置快速切换。
  - 注册 macOS Reveal AppleEvent（`'misc'` / `'mvis'`），支持外部应用将文件定位至 XSpace。
  - 复制/剪贴板项新增 `FinderClipboardItem`（保留 NSURL 全套文件类型同时仅首项写入纯文本，兼容 Qt/WPS 多选粘贴），拖放继续使用 `FinderDragItem` 以兼容 Electron/Chromium 应用。
  - 窗口支持单实例保护（`LSMultipleInstancesProhibited` + `applicationWillFinishLaunching` 查重）、`⌘Q`/红叉默认隐藏到后台保活截图热键，系统关机/重启/注销自动放行。

### 3.7 侧边栏与网络 NAS / WebDAV（继承上游 + 二开深度强化）
- **核心文件**：`Sources/SidebarViewController.swift`、`Sources/NASMount.swift`、`Sources/NASSettingsView.swift`
- **二开强化**：
  - 侧边栏重组为「顶部暂存架」+「书签（含标准目录、自定义快速访问、用户书签、废纸篓）」+「服务器（已配置 NAS + 本地/外置卷及容量条）」+「底部快捷工具条」。
  - `NASProtocol` 扩展支持 **SMB（`smb://`）**、**WebDAV HTTP（`http://`）**、**WebDAV HTTPS（`https://`）**，支持自定义端口与子路径。
  - `NASWizard` 支持自动识别粘贴的 `smb://`/`http://`/`https://` 前缀与路径；外网自定义端口 SMB 可跳过 `smbutil view` 枚举直接填共享名直连。
  - 凭证存储升级为 **本地加密保险库 `nas_credentials.vault`**：使用本机 `IOPlatformUUID` + 用户名经 SHA-256 派生的 **AES-256-GCM** 密钥加密存储（文件权限 `0600`），避免自签名本地重新编译后 CDHash 变化导致登录钥匙串反复弹窗；首次读取旧钥匙串条目成功后自动迁移并清理旧条目。
  - 使用 POSIX `getfsstat(..., MNT_NOWAIT)` 纯内存读取内核挂载表（<0.05ms，零网络 I/O），杜绝离线 SMB 卡死主线程；挂载/巡检前先做非阻塞 TCP 端口探测（1.2s/2.5s 超时）。
  - 后台 5 秒静默保活 + 系统唤醒（`NSWorkspace.didWakeNotification`）重置冷却：离线僵尸挂载自动 `umount -f` 强制卸载，恢复可达后静默重连，并清理孤儿 `NASMounts` 目录。
  - 偏好设置「布局」页中的 `NASSettingsView` 增加「在工作区打开」按钮，侧边栏右键支持在当前窗格/新标签页/其他窗格打开。

### 3.8 7-Zip 归档管理与独立 Dock 助手（继承上游 + 微调）
- **核心文件**：`Sources/SevenZip.swift`、`Sources/SevenZipUI.swift`、`Sources/SevenZipDockIcon.swift`、`Helper/SevenZipDock/`、`Resources/7zz`
- **能力**：
  - 内置 `7zz` 命令行工具（`Sources/SevenZip.swift` 注释标注为 7-Zip 25.01 arm64；若捆绑文件缺失或无执行位则自动尝试 `chmod 0755` 或回退 `PATH` 中的 `7zz`）。
  - 支持创建 `7z` / `zip` / `tar`（可配压缩级别 0~9、字典大小、分卷大小、密码、压缩后删除源），解压 `rar` / `rar5` / `iso` / `cab` / `zst` / `wim` 等多种常见格式（注：RAR 为专有格式，仅解压不创建）。
  - 二开微调：默认压缩包命名规则优化为「单选文件夹取完整名（含点号不截断），单选文件去扩展名，多选取当前目录名」；更新 `Resources/7zz` 二进制。
  - 独立 Dock 助手 `SevenZipDock.app`：归档浏览弹窗期间单独在 Dock 显示 7-Zip 图标，点击后通过临时标记文件通知主 App 聚焦窗口，主 App 异常退出时 2 秒轮询自动收起。

### 3.9 鼠标光标主题与 Windows 光标转换（继承上游 + 微调）
- **核心文件**：`Sources/MousecapeSettings.swift`、`Sources/WindowsCursorConverter.swift`、`Sources/CursorRemapWindowController.swift`、`Helper/CursorApply/`、`Vendor/MousecapeCore/`
- **能力**：
  - 管理 `.cape` 光标主题（随包附带 `Blau.cape` 与 `Eldar v1.0 (Medium).cape`），支持导入 `.cape`、按 Windows `右键安装.inf` 批量转换 `.ani/.cur` 生成 `.cape`、双击主题逐项重映射光标状态、左手镜像模式、VNC 静态首帧模式、开机自启动。
  - 二开调整：`adoptBundledDefaultIfNeeded()` 改为**不再首次启动自动修改用户系统光标**，仅在用户显式点击应用主题后生效并记录。
  - 独立助手 `CursorApply.app`：以普通应用进程（`.regular`）注册/恢复主光标别名（解决 macOS 26 起对主光标注册的限制，见第 6.2 节）。

### 3.10 国际化与偏好设置（继承上游 + 二开扩充）
- **核心文件**：`Sources/Localization.swift`、`Sources/Store.swift`、`Sources/main.swift`
- **能力**：
  - 中英文双语界面（`L("...")`），切换语言后提示重启应用生效。
  - 偏好设置窗口（`560×610`）包含 8 个标签页：`常规`、`快捷键`、`布局`（含网络 NAS）、`外观`（含深浅色外观、全局/分窗格壁纸与图标文字大小）、`右键菜单`、`7-ZIP`、`图标`、`光标`。
  - 支持环境变量自动化直达：`XSPACE_OPEN_PREFS=1`、`XSPACE_PREFS_TAB=<id>`、`XSPACE_OPEN_BULK_RENAME=1`、`XSPACE_START_SCREENSHOT=1`。

---

## 4. 系统架构与目录映射

### 4.1 顶层目录与核心文件职责

| 路径 | 职责说明 | 来源/变更状态 |
| :--- | :--- | :--- |
| `Info.plist` | 主应用配置（版本 `1.5.7`、Bundle ID、文档类型关联、本地网络权限描述） | 修改 |
| `build.sh` | 一键编译脚本（Swift + OC 桥接、拷贝资源/模板/7zz/Capes、编译两个 Helper、分别 Ad-hoc 签名） | 修改 |
| `release-dmg.sh` | 打包 DMG（`diskutil` + `hdiutil verify`）并上传 GitHub Release 脚本（已指向 `hanwei87/XSpaceMac`） | 修改 |
| `Sources/main.swift` | 程序入口、`AppDelegate`、单实例保护、全局键盘/热键/菜单拦截、偏好设置窗口构建 | 修改 |
| `Sources/MainViewController.swift` | 主窗口容器、1~4 窗格嵌套 `NSSplitView` 树、工作区/暂存架/会话持久化、Quick Look 代理 | 修改 |
| `Sources/PaneViewController.swift` | 单个窗格控制器（图标/列表视图、导航历史、多标签页管理、拖拽、右键菜单、状态栏） | 修改 |
| `Sources/PaneTabBar.swift` | 窗格顶部独立标签栏 UI、同窗格实时拖拽排序与跨窗格拖放转移 | **新增** |
| `Sources/LayoutPickerPopover.swift` | 9 种多窗格布局矢量图标绘制（`PaneLayoutIcon`）与 3×3 选择弹窗 | **新增** |
| `Sources/WorkspaceManager.swift` | 工作区模型/持久化、`WorkspacePopoverController`、`WorkspaceTabStripView` | **新增** |
| `Sources/WorkspaceToolbar.swift` | 原生 `NSToolbar` 统一工具栏控制器与带徽章暂存架按钮 | **新增** |
| `Sources/StashShelf.swift` | `StashManager`、`StashPopoverController`、`StashBarView` | **新增** |
| `Sources/AppearanceManager.swift` | 浅色/深色/跟随系统外观切换管理器与 `QSpaceTheme` 语义色板 | **新增** |
| `Sources/SidebarViewController.swift` | 侧边栏（顶部暂存架、书签、服务器/NAS/磁盘容量、底部工具条） | 修改 |
| `Sources/Store.swift` | `UserDefaults` 设置项、`PaneLayout`、`AppAppearanceMode`、`ContextMenuItemID`、`last_session.json` 存取 | 修改 |
| `Sources/NASMount.swift` | SMB/WebDAV 挂载、AES-256-GCM 本地凭据库、内核挂载表零 I/O 查询、5s 保活巡检 | 修改 |
| `Sources/NASSettingsView.swift` | 偏好设置中的 NAS 列表与三步添加向导（`NASWizard`） | 修改 |
| `Sources/FileModel.swift` | `FileItem`、`FileKindResolver`（动态 UTI 回退）、`IconCache`、异步缩略图 | 修改 |
| `Sources/FileInfoUI.swift` | 「显示简介」窗口与后台递归目录统计 | 修改 |
| `Sources/Utilities.swift` | 截图编辑器、哈希计算、壁纸渲染、弹窗工具、SMB/同卷文件操作、新建文件模板、`FinderDragItem`/`FinderClipboardItem` | 修改 |
| `Sources/SevenZip.swift` / `SevenZipUI.swift` / `SevenZipDockIcon.swift` | 7-Zip 命令封装、压缩/解压/浏览窗口、独立 Dock 图标控制 | 修改/继承 |
| `Sources/MousecapeSettings.swift` / `WindowsCursorConverter.swift` / `CursorRemapWindowController.swift` | 光标主题管理、Windows `.inf/.ani/.cur` 转换器、光标映射编辑器 | 修改/继承 |
| `Sources/CopyProgressWindow.swift` | Windows 风格复制/移动进度窗口 | 继承 |
| `Sources/BulkRename.swift` / `BulkRenameUI.swift` | 批量重命名规则引擎与窗口 | 继承 |
| `Sources/FileIcons.swift` / `DirectorySizeCache.swift` / `UndoStack.swift` / `NameSort.swift` / `LaunchAtLogin.swift` / `Tooltip.swift` / `Localization.swift` | 自定义文件图标、目录大小缓存、撤销栈、自然排序、登录项、气泡提示、双语本地化 | 继承 |
| `Sources/XSpace-Bridging-Header.h` | Swift 与 `MousecapeCore` Objective-C 桥接头文件 | 继承 |
| `Helper/SevenZipDock/` | 独立 Dock 图标辅助进程源码与 `Info.plist` | 继承 |
| `Helper/CursorApply/` | 独立光标注册辅助进程源码与 `Info.plist` | 继承 |
| `Vendor/MousecapeCore/` | 来自 `alexzielenski/Mousecape` 的 OC 光标核心源码与 `CGSInternal` 私有头文件 | 继承 |
| `Resources/7zz` | 预编译 `7zz` 命令行可执行文件 | 修改 |
| `Resources/Capes/` | 内置 `.cape` 光标主题（`Blau.cape`、`Eldar v1.0 (Medium).cape`） | 继承 |
| `Resources/Templates/` | 新建文档空白模板（`blank.docx` / `blank.xlsx` / `blank.pptx`） | **新增** |

### 4.2 两个独立 Helper 子进程的设计原因

1. **`SevenZipDock.app`（`com.workbuddy.xspace.sevenzipdock`）**
   - 存放位置：`XSpaceMac.app/Contents/Resources/SevenZipDock.app`
   - 原因：macOS 下单个进程在 Dock 栏只能显示一个图标。为了在 7-Zip 归档弹窗打开期间独立显示一个 7-Zip 图标，必须启动独立进程并设置 `NSApp.setActivationPolicy(.regular)`。
   - 通信方式：主 App 关闭弹窗时发送分布式通知 `XSpaceSevenZipDockClose`；用户点击 7-Zip Dock 图标时，助手向临时目录写入 `xspace-sevenzip-focus.request` 标记文件（避免模态循环收不到分布式通知）；主 App 异常退出时助手每 2 秒检查 `com.workbuddy.xspace` 是否存活并自动退出。

2. **`CursorApply.app`（`com.workbuddy.xspace.cursorapply`）**
   - 存放位置：`XSpaceMac.app/Contents/Resources/CursorApply.app`
   - 原因：根据 `Helper/CursorApply/main.swift` 注释，自 macOS 26 起，WindowServer 仅接受「普通应用进程」（`.regular`）对主光标标识（`Arrow` / `IBeam` 及 `ArrowS` / `IBeamS` 别名）的注册，且同进程内对同一标识的后续注册会被静默忽略。因此切换主题或恢复默认时，由独立进程短暂启动并完成注册后退出（注册结果在退出后继续保留）。
   - 调用参数：
     - `CursorApply <cape 路径> <状态分组>`：备份系统原始光标并应用补齐后的主题。
     - `CursorApply --reset <状态分组>`：按分组备份覆盖恢复系统默认光标。

### 4.3 Swift 与 Objective-C（`MousecapeCore`）桥接编译方式
项目不使用 `.xcodeproj` 或 `Package.swift`，而是通过 `build.sh` 直接调用 `swiftc` 一次性编译全部 `Sources/*.swift` 与 `Vendor/MousecapeCore/*.m`：
- 使用 `-import-objc-header "$ROOT/Sources/XSpace-Bridging-Header.h"` 与 `-I "$CORE"` 引入 `MousecapeBridge.h`。
- 链接框架：`SystemConfiguration`、`NetFS`、`QuickLookUI`、`IOKit`（`CursorApply` 仅链接 `SystemConfiguration`）。
- 签名策略：分别为 `SevenZipDock.app`、`CursorApply.app` 和主 `XSpaceMac.app` 执行 Ad-hoc 签名（`codesign --force --sign -`），避免 `--deep` 将 `.cstemp` 临时文件封入清单报错。

---

## 5. 数据持久化与系统依赖

### 5.1 持久化存储位置

| 存储介质 | 键 / 路径 | 说明 |
| :--- | :--- | :--- |
| `UserDefaults` | `qspacelite.*`（历史键前缀） | 窗格路径、默认路径、书签、快速访问、隐藏文件、后缀名、侧边栏显隐/容量模式、语言、确认开关、视图/排序、图标/文字大小与间距、快捷键（截图/撤销/全选）、撤销步数、壁纸配置、右键菜单、7-Zip 默认参数、光标主题开关、自定义图标、NAS 元数据（不含密码）等 |
| `UserDefaults` | `xspace.*`（二开新增键前缀） | `xspace.appearanceMode`、`xspace.stashPinned`、`xspace.stashPaths`、`xspace.activeWorkspaceID` |
| Application Support | `~/Library/Application Support/XSpace/workspaces.json` | 已保存的工作区列表（布局 + 全部窗格与标签快照） |
| Application Support | `~/Library/Application Support/XSpace/last_session.json` | 主窗口上次关闭时的完整会话快照 |
| Application Support | `~/Library/Application Support/XSpace/nas_credentials.vault` | NAS 密码 AES-256-GCM 密文库（权限 `0600`，基于本机 `IOPlatformUUID` + 用户名派生密钥） |
| Application Support | `~/Library/Application Support/XSpace/directory-sizes.plist` | `.app` 包等目录大小持久化缓存 |
| Application Support | `~/Library/Application Support/XSpace/FileIcons/` | 自定义扩展名图标存储目录 |
| Application Support | `~/Library/Application Support/XSpace/NASMounts/` | SMB 回退挂载与孤儿挂载清理目录 |
| 系统钥匙串（兼容迁移） | Service: `com.workbuddy.xspace.nas` | 仅用于兼容旧版迁移；成功读取一次后自动写入 `nas_credentials.vault` 并删除旧钥匙串项 |
| 临时目录 | `NSTemporaryDirectory()` | `xspace-sevenzip-focus.request`、`XSpaceApplied.cape`、`XSpace-7z-*`、`xspace_screen_*.png` |
| 登录项（LaunchAtLogin） | Label: `com.workbuddy.xspace.startup` | 开机自启配置 |

### 5.2 系统权限与框架依赖
- **本地网络权限**：`Info.plist` 声明 `NSLocalNetworkUsageDescription`（发现并连接局域网内的 SMB / NAS 网络共享文件夹）。
- **屏幕录制权限**：全局区域截图（`/usr/sbin/screencapture`）所需。
- **辅助功能权限（可选）**：用于增强全屏播放器独占键盘时的 `CGEventTap` 截图热键触发（无权限时仍保留 Carbon 热键通道）。
- **系统框架**：`AppKit`、`Foundation`、`UniformTypeIdentifiers`、`Security`、`CryptoKit`、`NetFS`、`SystemConfiguration`、`QuickLookUI`、`IOKit`、`Carbon.HIToolbox`、`Vision`、`CoreImage`、`CoreGraphics`、`ImageIO`。
- **外部系统命令依赖**：`/usr/bin/smbutil`（SMB 共享枚举）、`/sbin/mount_smbfs`（SMB 兜底挂载）、`/sbin/umount`（卸载/强制卸载）、`/sbin/mount`（`FileOperations` 读取文件系统类型）、`/usr/sbin/screencapture`（截屏）、`/usr/bin/open`（重启语言生效等）。

---

## 6. 核心交互流程与非功能性 / 兼容性约束

### 6.1 复制 / 移动策略与阈值
- **同卷、非 SMB 文件移动**：直接使用 `FileManager.moveItem`（底层目录项 rename），瞬时完成且**不弹进度窗口**（单个或多个文件均静默；文件夹移动仍弹进度窗）。
- **单个非文件夹文件 ≤ 50MB**（`smallFileThreshold`）：即使跨卷也静默完成，不弹进度窗。
- **进度窗显示阈值**：非瞬时移动且非单个小文件时，总字节数 **≥ 4MB**（`progressThreshold`）弹出 `CopyProgressWindowController`。
- **SMB 挂载点复制/移动**：因 macOS 27 上 `FileManager.copyItem/moveItem` 对 `smbfs` 目录可能误报权限错误，自动降级为 `InputStream`/`OutputStream`（256KB 缓冲）流式复制 + `copyfile(..., COPYFILE_METADATA)` 补全元数据，移动时完成后删除源文件。
- **只读卷保护**：源文件位于只读卷（如挂载的 DMG、光盘）时，移动操作自动降级为复制。
- **同名冲突处理**：移动遇到同名文件时，先比对大小再做 SHA-256 流式比对；内容完全相同则自动去重保留目标，不同则弹窗让用户选择「替换 / 改名 / 取消」。
- **无废纸篓卷**：`FileOperations.supportsTrash(at:)` 会判断 `smbfs`/`nfs`/`afpfs`/`webdav`/`ftpfs` 或无 `.Trashes` 目录的卷，避免弹出「宗卷没有废纸篓」错误。

### 6.2 已知平台兼容性注意事项
1. **最低系统版本不一致**：`Info.plist` 为 `12.0`，但 `build.sh` 默认 `MACOSX_DEPLOYMENT_TARGET=15.0`。在 macOS 12~14 上直接运行默认脚本编译的二进制可能无法启动，需要按目标环境显式指定 `MACOSX_DEPLOYMENT_TARGET=12.0` 并进行实机回归测试。
2. **macOS 26 光标注册限制**：主光标别名（`ArrowS` / `IBeamS` 等）仅接受 `.regular` 普通应用进程注册，且同进程内后续注册会被忽略，故必须保留 `CursorApply.app` 助手进程，且打包时务必确保 `chmod +x` 与独立签名。
3. **NAS 离线防卡死**：主线程严禁对 SMB/WebDAV 挂载点调用 `fileExists`、`URL(fileURLWithPath:)`（无 `isDirectory` 参数）或 `icon(forFile:)`。当前通过 `getfsstat(..., MNT_NOWAIT)` 纯内存查询挂载表规避。
4. **嵌套 RunLoop 回调限制**：带进度条的复制/移动在主线程运行嵌套 `RunLoop` 以保持暂停/取消响应，期间 `DispatchQueue.main.async` 不会被派发，因此完成通知与定时关窗均采用锁标志位轮询与主线程 `Timer` 实现。
5. **Ad-hoc 签名与 Helper 可执行位**：构建或打包分发后，需确保 `Contents/Resources/7zz`、`SevenZipDock.app/Contents/MacOS/SevenZipDock`、`CursorApply.app/Contents/MacOS/CursorApply` 具有 `+x` 执行权限，且主 App 与 Helper 分别签名。

---

## 7. 已知问题、技术债与待办事项（含更名迁移注意事项）

1. **标识兼容与渐进更名状态**
   - `Info.plist`（显示名/名称/可执行文件）、`build.sh`、`release-dmg.sh`（已指向 `hanwei87/XSpaceMac`）及 `Sources/LaunchAtLogin.swift` 路径已切换至 `XSpaceMac`。
   - `CFBundleIdentifier` 暂保留 `com.workbuddy.xspace`，避免旧版 `UserDefaults` 域、`Helper/SevenZipDock/main.swift` 存活检测与登录项失效。
   - `Sources/NASMount.swift`：本地加密库路径 `Application Support/XSpace/nas_credentials.vault` 与派生密钥盐值字符串 `com.workbuddy.xspace.nas.vault.v1::...` 均保留旧标识。**修改盐值会导致现有用户无法解密已保存的 NAS 密码**，如需迁移应做双盐兼容读取。
   - `UserDefaults`：存在大量历史前缀 `qspacelite.*` 与新前缀 `xspace.*`，属于兼容存量配置，建议短期保留不改或仅做渐进迁移。
   - 界面内部分文案/窗口标题（如 `main.swift`、`MainViewController.swift`、`Localization.swift`）已或可按需继续统一为 `XSpaceMac`。

2. **根目录残留未纳入版本管理的临时文件**
   - 项目根目录存在一个 `main` 二进制文件（53,480 字节，修改时间 2026-12-12），未见于构建脚本引用，疑似临时编译产物，建议在初始化 Git 仓库或提交前清理或加入 `.gitignore`。

3. **预编译二进制 `Resources/7zz` 来源与架构限制**
   - 代码注释标注为 `7-Zip 25.01 (arm64)`，后续若需支持 Intel（`x86_64`）或 Universal Binary，需替换为对应架构或通用二进制版本，并随分发补充 7-Zip 的 LGPL-2.1+ 许可声明。

4. **开源许可与版权合规提醒**
   - 上游 `xbiceberg/XSpace` 仓库当前根目录未附带顶层 `LICENSE` 文件，二次开发仓库在确定对外开源许可证前需注意合规与署名说明。
   - `Vendor/MousecapeCore` 遵循 `Vendor/MousecapeCore/LICENSE` 中的 BSD 风格条款，明确包含**「仅限个人非商业用途（solely for personal benefit and not for any commercial purpose or for monetary gain）」**限制。

5. **冗余/未启用代码**
   - `WorkspaceTabStripView` 在 `MainViewController` 中目前设置 `isHidden = true` 未挂入视图层级，后续若确定不启用可考虑清理或做成可选开关。
   - `AppDelegate` 中 `setupStatusItem()` 存在但未调用（注释说明不在顶部菜单栏常驻多余图标）。

---

## 8. 开发者上手指南与二开约定

### 8.1 环境要求
- macOS（建议 macOS 15+ 进行默认构建与验证）
- Xcode Command Line Tools（提供 `swiftc`、`codesign`、`clang`）
- 打包 DMG 额外需要：`python3`、`curl`、`diskutil`、`hdiutil`

### 8.2 常用构建与调试命令
```bash
# 默认构建（输出 build/XSpaceMac.app，架构跟随当前主机）
./build.sh

# 指定架构或最低部署版本
ARCH=arm64 MACOSX_DEPLOYMENT_TARGET=15.0 ./build.sh

# 自动化启动到指定偏好设置标签页（调试用）
XSPACE_OPEN_PREFS=1 XSPACE_PREFS_TAB=layout ./build/XSpaceMac.app/Contents/MacOS/XSpaceMac
```
可选环境变量：`XSPACE_OPEN_PREFS=1`、`XSPACE_PREFS_TAB`（`appearance` | `layout` | `general` | `contextMenu` | `shortcuts` | `sevenZip` | `fileIcons` | `mousecape`）、`XSPACE_OPEN_BULK_RENAME=1`、`XSPACE_START_SCREENSHOT=1`。

### 8.3 新增功能接入约定
- **新增设置项**：统一添加到 `Sources/Store.swift` 的 `AppSettings` 枚举中，新键建议使用 `xspace.` 前缀（或后续统一迁移后的新前缀），状态变更通过 `Notification.Name` 广播。
- **UI 配色**：新增视图应使用 `QSpaceTheme` 动态语义色或 AppKit 系统语义色（如 `.labelColor`、`.secondaryLabelColor`、`.controlAccentColor`），并在 `viewDidChangeEffectiveAppearance()` 中更新 `CALayer` 颜色，确保浅色/深色模式切换正常。
- **国际化文案**：所有用户可见字符串使用 `L("中文原文")` 包裹，并在 `Sources/Localization.swift` 中补充对应英文翻译。
- **与上游对比策略**：上游仓库为 `https://github.com/xbiceberg/XSpace`。后续如需借鉴上游修复，建议按模块 cherry-pick 或人工对照合入（重点关注 `PaneViewController.swift`、`NASMount.swift`、`main.swift` 等大文件），避免直接覆盖二开模块。
