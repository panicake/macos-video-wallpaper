import Cocoa
import AVFoundation
import QuartzCore
import UniformTypeIdentifiers

private let appBundleID = "com.local.videowallpaper"
private let supportedVideoExtensions: Set<String> = ["mp4", "mov", "m4v"]

private let homeDirURL = FileManager.default.homeDirectoryForCurrentUser
private let supportDirURL = homeDirURL.appendingPathComponent("Library/Application Support/VideoWallpaper", isDirectory: true)
private let appExecutablePath = Bundle.main.executablePath
    ?? homeDirURL.appendingPathComponent("Applications/VideoWallpaper.app/Contents/MacOS/VideoWallpaper").path
private let launchAgentPath = homeDirURL.appendingPathComponent("Library/LaunchAgents/\(appBundleID).plist").path

private let defaultsVideoPathKey = "videoPath"
private let defaultsMutedKey = "isMuted"
private let defaultsVideoGravityKey = "videoGravity"

private func xmlEscape(_ value: String) -> String {
    value
        .replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
}

private func buildLaunchAgentPlistXML() -> String {
    let execPath = xmlEscape(appExecutablePath)
    let stdoutPath = xmlEscape(supportDirURL.appendingPathComponent("stdout.log").path)
    let stderrPath = xmlEscape(supportDirURL.appendingPathComponent("stderr.log").path)
    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>Label</key>
        <string>\(appBundleID)</string>
        <key>ProgramArguments</key>
        <array>
            <string>\(execPath)</string>
        </array>
        <key>RunAtLoad</key>
        <true/>
        <key>KeepAlive</key>
        <false/>
        <key>LimitLoadToSessionType</key>
        <string>Aqua</string>
        <key>StandardOutPath</key>
        <string>\(stdoutPath)</string>
        <key>StandardErrorPath</key>
        <string>\(stderrPath)</string>
    </dict>
    </plist>
    """
}

private func logLine(_ message: String) {
    print(message)
    fflush(stdout)
}

final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class WallpaperView: NSView {
    let playerLayer: AVPlayerLayer

    init(frame: NSRect, player: AVQueuePlayer, videoGravity: AVLayerVideoGravity) {
        self.playerLayer = AVPlayerLayer(player: player)
        super.init(frame: frame)
        wantsLayer = true
        let rootLayer = CALayer()
        rootLayer.backgroundColor = NSColor.black.cgColor
        rootLayer.frame = bounds
        layer = rootLayer

        playerLayer.videoGravity = videoGravity
        playerLayer.backgroundColor = NSColor.black.cgColor
        playerLayer.frame = bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        rootLayer.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private let queuePlayer = AVQueuePlayer()
    private var playerLooper: AVPlayerLooper?
    private var windows: [WallpaperWindow] = []
    private var playerLayers: [AVPlayerLayer] = []
    private var statusItem: NSStatusItem?

    private var currentVideoURL: URL?
    private var userPaused = false
    private var systemPaused = false
    private var currentGravity: AVLayerVideoGravity = .resizeAspectFill

    private var titleMenuItem: NSMenuItem?
    private var playPauseMenuItem: NSMenuItem?
    private var muteMenuItem: NSMenuItem?
    private var fillMenuItem: NSMenuItem?
    private var fitMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateOtherInstances()
        loadPreferences()
        configurePlayer()
        setupStatusItem()
        setupObservers()

        if let videoURL = resolveInitialVideoURL() {
            loadVideo(url: videoURL)
            scheduleStartupDiagnostic()
        } else {
            logLine("[VideoWallpaper] No initial video configured; prompting user to select one.")
            updateMenu()
            DispatchQueue.main.async { [weak self] in
                self?.chooseVideo()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer.pause()
        queuePlayer.removeAllItems()
    }

    private func terminateOtherInstances() {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID)
        for app in running where app.processIdentifier != myPID {
            logLine("[VideoWallpaper] Terminating existing instance PID=\(app.processIdentifier)")
            app.terminate()
        }
    }

    private func loadPreferences() {
        if defaults.object(forKey: defaultsMutedKey) == nil {
            defaults.set(true, forKey: defaultsMutedKey)
        }
        queuePlayer.isMuted = defaults.bool(forKey: defaultsMutedKey)

        if let savedGravity = defaults.string(forKey: defaultsVideoGravityKey),
           savedGravity == AVLayerVideoGravity.resizeAspect.rawValue {
            currentGravity = .resizeAspect
        } else {
            currentGravity = .resizeAspectFill
        }
    }

    private func configurePlayer() {
        queuePlayer.preventsDisplaySleepDuringVideoPlayback = false
        queuePlayer.automaticallyWaitsToMinimizeStalling = false
        queuePlayer.actionAtItemEnd = .none
    }

    private func resolveInitialVideoURL() -> URL? {
        let fm = FileManager.default
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--video"), idx + 1 < args.count {
            let cliPath = (args[idx + 1] as NSString).expandingTildeInPath
            if fm.fileExists(atPath: cliPath) {
                let url = URL(fileURLWithPath: cliPath)
                defaults.set(url.path, forKey: defaultsVideoPathKey)
                return url
            }
            logLine("[VideoWallpaper] Warning: --video path not found: \(cliPath)")
        }

        if let savedPath = defaults.string(forKey: defaultsVideoPathKey),
           fm.fileExists(atPath: savedPath) {
            return URL(fileURLWithPath: savedPath)
        }

        if let contents = try? fm.contentsOfDirectory(
            at: supportDirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            let matching = contents
                .filter { supportedVideoExtensions.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if let first = matching.first {
                return first
            }
        }

        return nil
    }

    private func loadVideo(url: URL) {
        currentVideoURL = url
        logLine("[VideoWallpaper] Loading video: \(url.path)")

        playerLooper?.disableLooping()
        playerLooper = nil
        queuePlayer.pause()
        queuePlayer.removeAllItems()

        guard FileManager.default.fileExists(atPath: url.path) else {
            logLine("[VideoWallpaper] Error: video file does not exist at \(url.path)")
            updateMenu()
            return
        }

        let asset = AVURLAsset(url: url)
        let templateItem = AVPlayerItem(asset: asset)
        playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)

        if windows.isEmpty {
            rebuildWindows()
        }

        if !userPaused && !systemPaused {
            queuePlayer.play()
        }
        updateMenu()
    }

    private func rebuildWindows() {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        playerLayers.removeAll()

        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let targetLevel = NSWindow.Level(rawValue: min(desktopLevel + 1, iconLevel - 1))

        let screens = NSScreen.screens
        logLine("[VideoWallpaper] Rebuilding windows for \(screens.count) screen(s), desktopLevel=\(desktopLevel), iconLevel=\(iconLevel), targetLevel=\(targetLevel.rawValue)")

        for (index, screen) in screens.enumerated() {
            let window = WallpaperWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.level = targetLevel
            window.setFrame(screen.frame, display: true)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.canHide = false

            let viewBounds = NSRect(origin: .zero, size: screen.frame.size)
            let wallpaperView = WallpaperView(frame: viewBounds, player: queuePlayer, videoGravity: currentGravity)
            window.contentView = wallpaperView
            window.orderFront(nil)

            windows.append(window)
            playerLayers.append(wallpaperView.playerLayer)
            logLine("[VideoWallpaper] Window[\(index)] frame=\(NSStringFromRect(window.frame)) level=\(window.level.rawValue) visible=\(window.isVisible)")
        }
    }

    private func setupObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(self, selector: #selector(handleSystemPause(_:)), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleSystemPause(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleSystemResume(_:)), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleSystemResume(_:)), name: NSWorkspace.didWakeNotification, object: nil)

        let distCenter = DistributedNotificationCenter.default()
        distCenter.addObserver(self, selector: #selector(handleSystemPause(_:)), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        distCenter.addObserver(self, selector: #selector(handleSystemResume(_:)), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
    }

    @objc private func handleScreenParametersChanged(_ notification: Notification) {
        guard currentVideoURL != nil || !windows.isEmpty else { return }
        logLine("[VideoWallpaper] Screen parameters changed, rebuilding windows")
        rebuildWindows()
    }

    @objc private func handleSystemPause(_ notification: Notification) {
        systemPaused = true
        queuePlayer.pause()
        logLine("[VideoWallpaper] System pause triggered by \(notification.name.rawValue)")
    }

    @objc private func handleSystemResume(_ notification: Notification) {
        systemPaused = false
        if !userPaused {
            queuePlayer.play()
        }
        logLine("[VideoWallpaper] System resume triggered by \(notification.name.rawValue), userPaused=\(userPaused)")
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let symbol = NSImage(systemSymbolName: "play.desktopcomputer", accessibilityDescription: "动态壁纸")
                ?? NSImage(systemSymbolName: "film", accessibilityDescription: "动态壁纸")
            symbol?.isTemplate = true
            button.image = symbol
            if symbol == nil {
                button.title = "壁纸"
            }
            button.toolTip = "动态壁纸"
        }

        let menu = NSMenu()
        menu.delegate = self

        let titleItem = NSMenuItem(title: "当前壁纸: 未设置", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        self.titleMenuItem = titleItem

        menu.addItem(.separator())

        let playPauseItem = NSMenuItem(title: "暂停播放", action: #selector(togglePlayPause), keyEquivalent: "")
        playPauseItem.target = self
        menu.addItem(playPauseItem)
        self.playPauseMenuItem = playPauseItem

        let muteItem = NSMenuItem(title: "开启声音", action: #selector(toggleMute), keyEquivalent: "")
        muteItem.target = self
        menu.addItem(muteItem)
        self.muteMenuItem = muteItem

        menu.addItem(.separator())

        let fillItem = NSMenuItem(title: "铺满屏幕 (填充)", action: #selector(setFillMode), keyEquivalent: "")
        fillItem.target = self
        menu.addItem(fillItem)
        self.fillMenuItem = fillItem

        let fitItem = NSMenuItem(title: "完整显示 (适应)", action: #selector(setFitMode), keyEquivalent: "")
        fitItem.target = self
        menu.addItem(fitItem)
        self.fitMenuItem = fitItem

        menu.addItem(.separator())

        let chooseItem = NSMenuItem(title: "更换壁纸视频...", action: #selector(chooseVideo), keyEquivalent: "")
        chooseItem.target = self
        menu.addItem(chooseItem)

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        self.launchAtLoginMenuItem = loginItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出动态壁纸", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
        updateMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateMenu()
    }

    private func updateMenu() {
        let filename = currentVideoURL?.lastPathComponent ?? "未设置"
        titleMenuItem?.title = "当前壁纸: \(filename)"
        playPauseMenuItem?.title = userPaused ? "继续播放" : "暂停播放"
        muteMenuItem?.title = queuePlayer.isMuted ? "开启声音" : "静音"
        fillMenuItem?.state = (currentGravity == .resizeAspectFill) ? .on : .off
        fitMenuItem?.state = (currentGravity == .resizeAspect) ? .on : .off
        launchAtLoginMenuItem?.state = FileManager.default.fileExists(atPath: launchAgentPath) ? .on : .off
    }

    @objc private func togglePlayPause() {
        userPaused.toggle()
        if userPaused {
            queuePlayer.pause()
        } else if !systemPaused {
            queuePlayer.play()
        }
        updateMenu()
    }

    @objc private func toggleMute() {
        queuePlayer.isMuted.toggle()
        defaults.set(queuePlayer.isMuted, forKey: defaultsMutedKey)
        updateMenu()
    }

    @objc private func setFillMode() {
        applyVideoGravity(.resizeAspectFill)
    }

    @objc private func setFitMode() {
        applyVideoGravity(.resizeAspect)
    }

    private func applyVideoGravity(_ gravity: AVLayerVideoGravity) {
        currentGravity = gravity
        defaults.set(gravity.rawValue, forKey: defaultsVideoGravityKey)
        for layer in playerLayers {
            layer.videoGravity = gravity
        }
        updateMenu()
    }

    @objc private func chooseVideo() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "选择壁纸视频"
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return
        }

        let fm = FileManager.default
        let destinationURL = supportDirURL.appendingPathComponent(selectedURL.lastPathComponent)

        do {
            try fm.createDirectory(at: supportDirURL, withIntermediateDirectories: true)
            let standardizedSrc = selectedURL.standardizedFileURL.path
            let standardizedDst = destinationURL.standardizedFileURL.path
            if standardizedSrc != standardizedDst {
                if fm.fileExists(atPath: standardizedDst) {
                    try fm.removeItem(at: destinationURL)
                }
                try fm.copyItem(at: selectedURL, to: destinationURL)
            }
            defaults.set(destinationURL.path, forKey: defaultsVideoPathKey)
            userPaused = false
            loadVideo(url: destinationURL)
        } catch {
            logLine("[VideoWallpaper] Error copying selected video: \(error)")
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "无法设置所选视频"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if fm.fileExists(atPath: launchAgentPath) {
            do {
                try fm.removeItem(atPath: launchAgentPath)
                logLine("[VideoWallpaper] Removed LaunchAgent plist")
            } catch {
                logLine("[VideoWallpaper] Error removing LaunchAgent plist: \(error)")
            }
        } else {
            do {
                let parentDir = (launchAgentPath as NSString).deletingLastPathComponent
                try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
                try buildLaunchAgentPlistXML().write(toFile: launchAgentPath, atomically: true, encoding: .utf8)
                logLine("[VideoWallpaper] Wrote LaunchAgent plist")
            } catch {
                logLine("[VideoWallpaper] Error writing LaunchAgent plist: \(error)")
            }
        }
        updateMenu()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func scheduleStartupDiagnostic() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            let itemStatus = self.queuePlayer.currentItem?.status.rawValue ?? -1
            let itemError = self.queuePlayer.currentItem?.error?.localizedDescription ?? "none"
            let currentSeconds = self.queuePlayer.currentTime().seconds
            let secondsText = currentSeconds.isFinite ? String(format: "%.3f", currentSeconds) : "NaN"
            logLine("[VideoWallpaper] HealthCheck(2s): rate=\(self.queuePlayer.rate) timeControlStatus=\(self.queuePlayer.timeControlStatus.rawValue) itemStatus=\(itemStatus) itemError=\(itemError) currentTime=\(secondsText) muted=\(self.queuePlayer.isMuted) windows=\(self.windows.count)")
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
