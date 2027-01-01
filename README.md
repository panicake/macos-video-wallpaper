# macOS Video Wallpaper

一个极简的原生 macOS 菜单栏应用，将任意本地视频（`.mp4` / `.mov` / `.m4v`）设为无缝循环播放的桌面动态壁纸。纯 Swift 编写，无任何第三方依赖，仅调用系统自带框架（`Cocoa`、`AVFoundation`、`QuartzCore`、`UniformTypeIdentifiers`）。

> A lightweight, zero-dependency native macOS menu bar app that plays any local video as a seamless looping desktop wallpaper below Finder icons and across all Spaces.

## 特性

- **原生轻量**：单文件 Swift + AppKit / AVFoundation，纯离线运行，无联网代码。
- **正确桌面层级**：窗口位于静态壁纸之上、桌面图标和所有应用窗口之下，不拦截鼠标操作，覆盖所有桌面空间（Spaces）。
- **多显示器同步**：共享单个 `AVQueuePlayer` + `AVPlayerLooper` 实例，屏幕参数或分辨率变化时自动重建窗口。
- **节能与护眼**：默认静音，不阻止屏幕休眠；锁屏或系统/屏幕休眠时自动暂停，解锁或唤醒后自动恢复。
- **开机自启**：通过用户级 `LaunchAgent` 实现登录自动启动，并可在菜单栏一键开关。
- **视频副本管理**：选中的视频自动复制到 `~/Library/Application Support/VideoWallpaper/`，避免后台自启访问 `~/Downloads` 时触发权限限制或误删原文件。

## 系统要求

- macOS 12.0+（通用二进制，原生支持 Apple Silicon M1–M4 与 Intel Mac）
- 若选择源码编译安装，还需 Xcode Command Line Tools（`xcode-select --install`）

## 快速开始

### 方式一：直接下载预编译版本（推荐，无需 Xcode）

1. 前往 [Releases](https://github.com/panicake/macos-video-wallpaper/releases) 下载最新的 `VideoWallpaper-v1.0.0-macos-universal.zip`（通用二进制，原生支持 Apple Silicon M1–M4 与 Intel Mac，macOS 12.0+）。
2. 解压后将 `VideoWallpaper.app` 拖入「应用程序」（`/Applications`）。
3. 由于本项目为开源免费软件，未使用 Apple 付费开发者账号公证，首次打开前需在终端运行一次解除 macOS 下载隔离标记：
   ```bash
   xattr -dr com.apple.quarantine /Applications/VideoWallpaper.app
   ```
4. 双击打开 `VideoWallpaper.app`，首次启动会自动弹出视频选择框；选好视频后可点击右上角菜单栏图标勾选「开机自动启动」。

### 方式二：源码一键编译安装（需 Xcode Command Line Tools）

```bash
git clone https://github.com/panicake/macos-video-wallpaper.git
cd macos-video-wallpaper

# 传入要设为壁纸的本地视频路径（可选；不传则首次启动时弹出选择框）
./scripts/install.sh /path/to/your-video.mp4
```

脚本会自动完成以下操作：
1. 使用 `swiftc -O` 编译并本地签名 `~/Applications/VideoWallpaper.app`
2. 复制视频到 `~/Library/Application Support/VideoWallpaper/` 并记住路径
3. 写入并加载 `~/Library/LaunchAgents/com.local.videowallpaper.plist` 启动应用

### 2. 菜单栏控制

启动后点击右上角菜单栏中的桌面播放图标：

- **当前壁纸**：显示正在播放的文件名
- **暂停播放 / 继续播放**
- **开启声音 / 静音**（默认静音，修改后会记住）
- **铺满屏幕 (填充) / 完整显示 (适应)**（修改后会记住）
- **更换壁纸视频...**（选择新视频后自动复制并无缝切换）
- **开机自动启动**（勾选切换 LaunchAgent 配置文件）
- **退出动态壁纸**

### 3. 命令行指定视频

```bash
~/Applications/VideoWallpaper.app/Contents/MacOS/VideoWallpaper --video /path/to/video.mp4
```

启动参数顺序：`--video` > `UserDefaults` 已保存路径 > `~/Library/Application Support/VideoWallpaper/` 下按文件名排序的第一个视频 > 弹窗选择视频。

### 4. 卸载

```bash
# 卸载应用与开机自启（保留已复制的视频和日志）
./scripts/uninstall.sh

# 彻底卸载（同时删除视频副本、日志和偏好设置）
./scripts/uninstall.sh --purge
```

## 工作原理

- 创建无边框、不可聚焦（`canBecomeKey = false`、`canBecomeMain = false`）、忽略鼠标事件的 `NSWindow`。
- 将窗口层级设为 `min(desktopWindow + 1, desktopIconWindow - 1)`，并设置 `collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]`。
- 在窗口内容视图的根 `CALayer` 中挂载 `AVPlayerLayer`，通过 `AVPlayerLooper` 实现无缝循环播放。
- 监听 `NSWorkspace` 休眠/唤醒通知与 `DistributedNotificationCenter` 锁屏/解锁通知来自动暂停与恢复播放。

## 目录结构

```text
.
├── Sources/
│   └── VideoWallpaper/
│       └── main.swift        # 全部应用源码
├── Resources/
│   └── Info.plist            # App Bundle 元信息
├── scripts/
│   ├── build-release.sh      # 编译 Universal Binary (arm64 + x86_64) 并打包 Release zip
│   ├── install.sh            # 一键编译、签名、配置自启并运行
│   └── uninstall.sh          # 一键卸载（支持 --purge）
├── LICENSE                   # MIT License
└── README.md
```

## 许可协议

基于 [MIT License](LICENSE) 开源。
