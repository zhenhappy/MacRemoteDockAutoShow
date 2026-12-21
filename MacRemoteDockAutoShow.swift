//  MacRemoteDockAutoShow.swift
//  菜单栏小程序：本机被 RustDesk / ToDesk 远程控制时，临时关闭 Dock 自动隐藏；会话结束后恢复。
//  无主窗口，常驻系统右上角状态栏。图标随状态变化。
//
//  编译:
//    swiftc -O -o MacRemoteDockAutoShow MacRemoteDockAutoShow.swift -framework AppKit
//
//  检测逻辑：
//  [RustDesk] ~/Library/Logs/RustDesk/server/*.log 中
//    "#N Connection opened from ..." / "#N Connection closed ..." 配对，
//    已打开未关闭且开启时间 < 12h 的连接视为活跃被控会话。
//  [ToDesk] 被控时系统会拉起 Helpers/ToDesk_Session.app（进程名 ToDesk_Session），
//    空闲和主控时不存在；ToDesk_Session_Proxy 是登录常驻代理，不算信号。
//    新版 ToDesk 的 session 日志为加密 .xlog，进程存活是最可靠的检测依据。

import AppKit
import Darwin
import ApplicationServices   // AX 辅助功能 API：遍历/调整其他 app 的窗口

// MARK: - 常量

let rustDeskLogDir = NSString(string: "~/Library/Logs/RustDesk/server").expandingTildeInPath
let sessionMaxAge: TimeInterval = 12 * 3600   // 12h，超龄未关闭连接视为残留
let pollInterval: TimeInterval = 3.0

// MARK: - RustDesk 检测

/// 计算当前 RustDesk 活跃的被控会话数
func countActiveSessions() -> Int {
    let fm = FileManager.default

    // 扫描 rCURRENT.log + 最近一份轮转日志（覆盖跨天轮转）
    var files = [rustDeskLogDir + "/RustDesk_rCURRENT.log"]
    if let all = try? fm.contentsOfDirectory(atPath: rustDeskLogDir) {
        if let prev = all
            .filter({ $0.hasPrefix("RustDesk_r2") && $0.hasSuffix(".log") })
            .sorted()
            .last {
            files.append(rustDeskLogDir + "/" + prev)
        }
    }

    // 日志时间戳为本地时间（+08:00），用当前时区解析
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
    df.timeZone = TimeZone.current
    let now = Date()

    var opened: [(date: Date, id: String)] = []
    var closedIDs = Set<String>()

    for path in files {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
        for rawLine in content.split(separator: "\n") {
            let s = String(rawLine)
            // 行首格式: "[2026-12-09 09:30:00.123456 +08:00] ..."，取偏移 1..<20 即 "2026-12-09 09:30:00"
            guard s.hasPrefix("["), s.count >= 21 else { continue }
            let dateStr = String(s[s.index(s.startIndex, offsetBy: 1)..<s.index(s.startIndex, offsetBy: 20)])

            if let kw = s.range(of: "Connection opened from") {
                // 连接号就在关键字前面的 "#N " 里
                let before = s[..<kw.lowerBound]
                if let hashIdx = before.lastIndex(of: "#") {
                    let digits = s[s.index(after: hashIdx)...].prefix(while: { $0.isNumber })
                    if let d = df.date(from: dateStr), !digits.isEmpty {
                        opened.append((d, String(digits)))
                    }
                }
            } else if let kw = s.range(of: "Connection closed") {
                let before = s[..<kw.lowerBound]
                if let hashIdx = before.lastIndex(of: "#") {
                    let digits = s[s.index(after: hashIdx)...].prefix(while: { $0.isNumber })
                    if !digits.isEmpty {
                        closedIDs.insert(String(digits))
                    }
                }
            }
        }
    }

    var active = 0
    for (date, id) in opened {
        if !closedIDs.contains(id), now.timeIntervalSince(date) < sessionMaxAge {
            active += 1
        }
    }
    return active
}

// MARK: - ToDesk 检测

/// ToDesk 被控会话进程是否存活
func toDeskSessionAlive(processName: String = "ToDesk_Session") -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    p.arguments = ["-x", processName]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = Pipe()
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    // exit 0 = 找到进程；1 = 未找到
    return p.terminationStatus == 0 && !data.isEmpty
}

// MARK: - UU远程 检测

// UURemote 的会话日志是加密 .slog，但规律可测（多轮真实会话实测校准）：
//   /Users/Shared/UURemote/<uid>/com.netease.uuremote.server/Logs/Streamer/
//   streamer_log_controlled_*.slog + connection_log_controlled_*.slog
// 实测数据汇总：
//   空闲小脉冲：约每 5 分钟 ~200B（15 分钟累计 +650B）
//   空闲大脉冲：偶发 KB 级批量写入，持续 24~27s（如日志归档/回写）——曾击穿 512B 和 2KB 阈值
//   会话：streamer 持续 +3~3.8KB/24s（30s 窗口 ~4.5KB），connection 更猛 +5~12KB/10s，
//         持续整个会话期（数分钟~数小时）
// 区分度本质：**持续性**。脉冲写 1~2 个窗口就停，会话每个窗口都在涨。
// 检测方法：30s 滚动窗口 + 3KB 阈值 + 连续 3 窗口确认 + 触发后存活确认
//   - 窗口 30s：覆盖大部分脉冲写入时长（10~27s），使脉冲后窗口自然静默、streak 清零
//   - 阈值 3KB：30s 会话窗口 ~4.5KB 稳超；大脉冲单窗口 <3KB（24~27s 写入 2KB 级）
//   - 连续 3 窗口：脉冲最长写 2 个窗口，第 3 个必静默 → 永远达不到 3
//   - 触发延迟 ~90s（3×30s），换来零误报
// 历史阈值迭代教训：512B 被脉冲击穿(误报) → 16KB 高于会话流量(漏检) → 2KB/24s 被大脉冲击穿(误报)

let uuLogBase = "/Users/Shared/UURemote"
let uuSizeGrowthThreshold = 3 * 1024    // bytes；30s 窗口内单文件增长超此值记一次"疑似"
let uuSnapshotDelay: TimeInterval = 30.0
let uuConsecutiveWindowsRequired = 3    // 连续 N 个窗口疑似才判定会话

// size 快照环形缓冲：延迟读取"24 秒前"记录下的 size
struct UUSizeSnapshot {
    let at: Date
    let sizes: [String: Int]   // path -> size
}
var uuSnapshots: [UUSizeSnapshot] = []
var uuSuspiciousStreak = 0              // 连续疑似窗口计数

func uuControlledLogSizes() -> [String: Int] {
    let fm = FileManager.default
    var out: [String: Int] = [:]
    // 所有用户 uid 都扫一遍（/Users/Shared/UURemote/<uid>/...）
    guard let uids = try? fm.contentsOfDirectory(atPath: uuLogBase) else { return out }
    for uid in uids {
        let dir = "\(uuLogBase)/\(uid)/com.netease.uuremote.server/Logs/Streamer"
        guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
        for f in files where (f.hasPrefix("streamer_log_controlled_") || f.hasPrefix("connection_log_controlled_")) && f.hasSuffix(".slog") {
            let p = dir + "/" + f
            if let attr = try? fm.attributesOfItem(atPath: p),
               let size = attr[.size] as? Int {
                out[p] = size
            }
        }
    }
    return out
}

/// 记录快照（每轮轮询调用一次），并用约 24s 前的快照与当前比较；
/// 连续 2 个窗口增长超阈值才判定会话（根治心跳脉冲误报）
func uuSessionActive() -> Bool {
    let now = Date()
    let current = uuControlledLogSizes()

    // 找到最早的、时间 ≥ uuSnapshotDelay 前的快照来比较
    var reference: UUSizeSnapshot?
    uuSnapshots = uuSnapshots.filter { snap in
        now.timeIntervalSince(snap.at) < uuSnapshotDelay + 10.0   // 保留最近 34s
    }
    if let oldest = uuSnapshots.first, now.timeIntervalSince(oldest.at) >= uuSnapshotDelay - 2.0 {
        reference = oldest
    }
    // 存当前快照供未来比较
    uuSnapshots.append(UUSizeSnapshot(at: now, sizes: current))
    if uuSnapshots.count > 12 { uuSnapshots.removeFirst(uuSnapshots.count - 12) }

    guard let ref = reference else {
        // 冷启动（app 刚启动，无 24s 前快照）：维持 streak 不清零不清增，
        // 让真实会话在下两个窗口自然确认
        return uuSuspiciousStreak >= uuConsecutiveWindowsRequired
    }

    var windowSuspicious = false
    for (path, curSize) in current {
        let oldSize = ref.sizes[path] ?? 0
        if curSize - oldSize >= uuSizeGrowthThreshold {
            windowSuspicious = true
            break
        }
    }

    if windowSuspicious {
        uuSuspiciousStreak += 1
    } else {
        uuSuspiciousStreak = 0
    }

    return uuSuspiciousStreak >= uuConsecutiveWindowsRequired
}

// MARK: - Dock 控制与状态持久化

let stateFile = NSString(string: "~/.macremotedockautoshow-state").expandingTildeInPath

func runDefaultsWithOutput(_ args: [String]) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = Pipe()
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { return nil }
    return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
}

func saveOriginalAutohide() {
    guard !FileManager.default.fileExists(atPath: stateFile) else { return }
    let raw = runDefaultsWithOutput(["read", "com.apple.dock", "autohide"]) ?? "0"
    let normalized = (raw == "1" || raw.lowercased() == "true") ? "true" : "false"
    try? normalized.write(toFile: stateFile, atomically: true, encoding: .utf8)
    logLine("saved original autohide=\(normalized)")
}

func setDockAutohide(_ enabled: Bool) {
    _ = runDefaultsWithOutput(["write", "com.apple.dock", "autohide", "-bool", enabled ? "true" : "false"])
    let kill = Process()
    kill.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
    kill.arguments = ["Dock"]
    kill.standardOutput = Pipe(); kill.standardError = Pipe()
    try? kill.run()
    kill.waitUntilExit()
}

func restoreAutohide() {
    let saved = (try? String(contentsOfFile: stateFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "true"
    setDockAutohide(saved == "true")
    try? FileManager.default.removeItem(atPath: stateFile)
    logLine("autohide restored to \(saved)")
    // 注意：此处只做一次 killall。解锁状态下单次重排即可；
    // 锁屏期间丢失的重排由 handleUnlock() 在解锁后统一补偿，
    // 不要在这里叠加二次重启——连环 killall 会打坏 LaunchPad。
}

func restartDockOnce() {
    let kill = Process()
    kill.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
    kill.arguments = ["Dock"]
    kill.standardOutput = Pipe(); kill.standardError = Pipe()
    try? kill.run()
    kill.waitUntilExit()
}

// MARK: - 窗口最大化（Dock 恢复后修复被挤占的窗口布局）

/// 检查辅助功能权限（修改其他 app 的窗口必须要有）
func isAccessibilityGranted() -> Bool {
    AXIsProcessTrusted()
}

/// 触发系统原生授权对话框：用户只需点一下「打开系统设置」，
/// 系统会自动把本 app 加进辅助功能列表（无需手动找 app 拖入）
func requestAccessibilityPermission() {
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(opts)
    logLine("accessibility permission prompt shown")
}

/// 遍历所有普通 app 的可见窗口，把窗口重铺到其所在屏幕的可用区域
/// （visibleFrame 已扣除 Dock 和菜单栏；不改变窗口的最小化/全屏状态）。
/// 返回调整的窗口数。
func maximizeAllWindows() -> Int {
    guard isAccessibilityGranted() else {
        logLine("accessibility permission not granted, skip maximize")
        return -1
    }

    // 屏幕候选：把全局坐标点归属到包含它的屏幕（多屏支持）
    func screenFor(_ point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { NSPointInRect(point, $0.frame) } ?? NSScreen.main
    }

    var adjusted = 0
    let myPid = ProcessInfo.processInfo.processIdentifier

    for app in NSWorkspace.shared.runningApplications {
        // 跳过自己、无窗口的辅助进程、系统 UI 进程
        guard app.processIdentifier != myPid,
              app.activationPolicy == .regular,
              let appEl = AXUIElementCreateApplication(app.processIdentifier) as AXUIElement?
        else { continue }

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else { continue }

        for win in windows {
            // 读当前位置
            var posRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &posRef) == .success,
                  let pVal = posRef else { continue }
            var pos = CGPoint.zero
            AXValueGetValue(pVal as! AXValue, .cgPoint, &pos)

            // 读当前大小
            var sz = CGSize(width: 0, height: 0)
            var sizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef) == .success,
               let sVal = sizeRef {
                AXValueGetValue(sVal as! AXValue, .cgSize, &sz)
            }

            // 窗口中心点决定归属屏幕（比左上角更稳，多屏场景）
            let center = CGPoint(x: pos.x + sz.width / 2, y: pos.y + sz.height / 2)
            guard let screen = screenFor(center) ?? screenFor(pos) else { continue }
            let visible = screen.visibleFrame

            // 已铺满可用区的窗口跳过（含全屏态窗口，其 size 等于整屏）
            if abs(sz.width - visible.width) < 2, abs(sz.height - visible.height) < 2 { continue }
            // 极小窗口（浮窗、画中画等）不动，避免破坏用户布局意图
            if sz.width < 200 || sz.height < 120 { continue }

            var newPos = visible.origin
            var newSize = visible.size
            guard let posVal = AXValueCreate(.cgPoint, &newPos),
                  let sizeVal = AXValueCreate(.cgSize, &newSize) else { continue }

            let r1 = AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, posVal)
            let r2 = AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sizeVal)
            if r1 == .success && r2 == .success {
                adjusted += 1
            }
        }
    }
    return adjusted
}

/// 恢复 Dock 后调用：等重排稳定再最大化所有窗口
func maximizeAfterRestore() {
    // 单次快照的局限：恢复后新打开/切换的窗口继承旧 frame（被 Dock 挤压时代的记忆），
    // 不会被那次最大化覆盖 → 用户感觉"没生效"。
    // 巡检节奏：2.5s 首轮（Dock 重排稳定后）→ 每 8s 一轮共 5 轮（覆盖至 ~42s）
    //          → 60s 收尾轮（兜底慢打开的窗口）
    // 已铺满的窗口自动跳过，重复巡检无副作用。
    // 注意：首轮太早（Dock 还没重排完）会拿到旧 visibleFrame，2.5s 延迟即为此设。
    let rounds = 5
    let interval: TimeInterval = 8.0
    let finalSweepDelay: TimeInterval = 60.0

    func runRound(_ round: Int, tag: String = "") {
        guard isAccessibilityGranted() else {
            logLine("maximize skipped: accessibility permission missing")
            return
        }
        let n = maximizeAllWindows()
        logLine("maximize round \(round)/\(rounds)\(tag): \(n) window(s)")
        if round < rounds {
            DispatchQueue.global().asyncAfter(deadline: .now() + interval) {
                runRound(round + 1, tag: tag)
            }
        } else {
            logLine("maximize sweep done\(tag)")
        }
    }

    DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
        runRound(1)
    }
    // 收尾轮：恢复 60s 后再补一次，覆盖巡检期之后才出现的新窗口
    DispatchQueue.global().asyncAfter(deadline: .now() + finalSweepDelay) {
        guard isAccessibilityGranted() else { return }
        let n = maximizeAllWindows()
        logLine("maximize final sweep: \(n) window(s)")
    }
}

// MARK: - 简单日志

let logFile = NSString(string: "~/.local/state/macremotedockautoshow.log").expandingTildeInPath

func logLine(_ s: String) {
    let dir = (logFile as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = "[\(f.string(from: Date()))] \(s)\n"
    if let fh = FileHandle(forWritingAtPath: logFile) {
        fh.seekToEndOfFile()
        fh.write(line.data(using: .utf8)!)
        fh.closeFile()
    } else {
        try? line.write(toFile: logFile, atomically: true, encoding: .utf8)
    }
}

// MARK: - 状态栏 App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    var timer: Timer?
    var controlled = false          // 当前是否处于被控状态
    var monitoringEnabled = true    // 用户可暂停监控
    var activeSources: [String] = []   // 当前活跃的被控来源（"RustDesk" / "ToDesk"）
    var sessionStartedAt: Date?        // 本次被控开始的时刻（用于识别脉冲型误触发）

    // ---- 菜单项 ----
    var statusMenuItem: NSMenuItem!
    var rustStatusItem: NSMenuItem!
    var toDeskStatusItem: NSMenuItem!
    var uuStatusItem: NSMenuItem!
    var axPermItem: NSMenuItem!

    func axPermissionTitle() -> String {
        isAccessibilityGranted() ? "辅助功能：已授权 ✓" : "⚠️ 需要授权窗口控制（点击授权，恢复 Dock 后自动最大化窗口）"
    }
    var toggleMonitorItem: NSMenuItem!
    var launchAtLoginItem: NSMenuItem!

    // ---- 登录自启 ----
    let launchAgentDir = NSString(string: "~/Library/LaunchAgents").expandingTildeInPath
    let launchAgentName = "com.zhenhappy.macremotedockautoshow"

    var appPath: String { Bundle.main.bundlePath }
    var launchAgentPath: String { launchAgentDir + "/\(launchAgentName).plist" }
    var isLaunchAtLoginEnabled: Bool { FileManager.default.fileExists(atPath: launchAgentPath) }

    func applicationDidFinishLaunching(_ n: Notification) {
        // 单实例锁：已被另一实例占用时静默退出（防止手动启动 + launchd 拉起出现双图标）
        let lockPath = NSString(string: "~/.macremotedockautoshow.lock").expandingTildeInPath
        if !acquireLock(lockPath) {
            logLine("another instance is running, exiting (pid=\(ProcessInfo.processInfo.processIdentifier))")
            NSApp.terminate(nil)
            return
        }

        // 无 Dock 图标、无主窗口的纯菜单栏 App
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = statusIcon(controlled: false)
        }

        let menu = NSMenu()
        menu.delegate = self
        statusMenuItem = NSMenuItem(title: "状态：空闲", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        rustStatusItem = NSMenuItem(title: "  RustDesk：空闲", action: nil, keyEquivalent: "")
        rustStatusItem.isEnabled = false
        menu.addItem(rustStatusItem)

        toDeskStatusItem = NSMenuItem(title: "  ToDesk：空闲", action: nil, keyEquivalent: "")
        toDeskStatusItem.isEnabled = false
        menu.addItem(toDeskStatusItem)

        uuStatusItem = NSMenuItem(title: "  UU远程：空闲", action: nil, keyEquivalent: "")
        uuStatusItem.isEnabled = false
        menu.addItem(uuStatusItem)

        menu.addItem(NSMenuItem.separator())

        toggleMonitorItem = NSMenuItem(title: "暂停监控", action: #selector(toggleMonitor), keyEquivalent: "p")
        toggleMonitorItem.target = self
        menu.addItem(toggleMonitorItem)

        launchAtLoginItem = NSMenuItem(title: "登录时启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "l")
        launchAtLoginItem.target = self
        launchAtLoginItem.state = isLaunchAtLoginEnabled ? .on : .off
        menu.addItem(launchAtLoginItem)

        let logItem = NSMenuItem(title: "查看日志", action: #selector(openLog), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        axPermItem = NSMenuItem(title: axPermissionTitle(), action: #selector(openAccessibilitySettings), keyEquivalent: "")
        axPermItem.target = self
        menu.addItem(axPermItem)

        let maximizeItem = NSMenuItem(title: "立即最大化所有窗口", action: #selector(maximizeNow), keyEquivalent: "m")
        maximizeItem.target = self
        menu.addItem(maximizeItem)

        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu

        startPolling()
        observeLockState()
        logLine("guard started (RustDesk + ToDesk + UURemote), pid=\(ProcessInfo.processInfo.processIdentifier)")
    }

    // ---- 锁屏监测：恢复动作若发生在锁屏期间，解锁后补一次 Dock 重排 ----
    var restoreHappenedDuringLock = false
    var screenIsLocked = false

    func observeLockState() {
        let nc = DistributedNotificationCenter.default
        nc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"),
                       object: nil, queue: .main) { [weak self] _ in
            self?.screenIsLocked = true
            logLine("screen locked")
        }
        nc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"),
                       object: nil, queue: .main) { [weak self] _ in
            self?.screenIsLocked = false
            self?.handleUnlock()
        }
    }

    func handleUnlock() {
        logLine("screen unlocked")
        guard restoreHappenedDuringLock else { return }
        restoreHappenedDuringLock = false
        logLine("restore happened during lock, re-kicking Dock once after settle")
        // 解锁后等窗口服务器完全就绪，补一次重排。
        // 只补一次：连环 killall 会让 LaunchPad（由 Dock 进程渲染）状态损坏打不开。
        DispatchQueue.global().asyncAfter(deadline: .now() + 3.0) {
            restartDockOnce()
            logLine("post-unlock dock re-kick done")
            // 重排落地后再最大化窗口（锁屏期间恢复的布局问题在这里一起修复）
            maximizeAfterRestore()
        }
    }

    func startPolling() {
        timer?.invalidate()
        let t = Timer(timeInterval: pollInterval, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    /// 返回当前活跃的被控来源列表
    func detectSources() -> [String] {
        var sources: [String] = []
        if countActiveSessions() > 0 { sources.append("RustDesk") }
        if toDeskSessionAlive() { sources.append("ToDesk") }
        if uuSessionActive() { sources.append("UURemote") }
        return sources
    }

    @objc func poll() {
        guard monitoringEnabled else { return }
        let sources = detectSources()

        if !sources.isEmpty && !controlled {
            saveOriginalAutohide()
            sessionStartedAt = Date()
            setDockAutohide(false)
            controlled = true
            activeSources = sources
            logLine("autohide disabled (active: \(sources.joined(separator: " + ")))")
            refreshIcon()
        } else if sources.isEmpty && controlled {
            // 双重确认，避免进程/日志抖动
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, self.controlled else { return }
                if self.detectSources().isEmpty {
                    restoreAutohide()
                    self.controlled = false
                    self.activeSources = []
                    // 远程结束常伴随锁屏：锁屏期间 Dock 重排会被窗口服务器忽略，
                    // 记录此事，解锁后 handleUnlock() 会补做重排 + 窗口最大化
                    if self.screenIsLocked {
                        self.restoreHappenedDuringLock = true
                        logLine("restored while screen locked, will re-kick on unlock")
                    } else {
                        // 解锁状态恢复：Dock 重排生效，直接最大化窗口修布局
                        maximizeAfterRestore()
                    }
                    // 如果这次"被控"存活不足 90 秒，大概率是日志脉冲误触发——
                    // 记录标记，供后续校准分析
                    if let start = self.sessionStartedAt,
                       Date().timeIntervalSince(start) < 90 {
                        logLine("short-lived session (\(Int(Date().timeIntervalSince(start)))s), likely a false positive from log pulse")
                    }
                    self.sessionStartedAt = nil
                    logLine("autohide restored")
                    self.refreshIcon()
                }
            }
        } else if !sources.isEmpty && controlled {
            // 持续被控中，刷新来源（比如 RustDesk 结束了但 ToDesk 还在）
            if sources != activeSources {
                activeSources = sources
                logLine("active sources changed: \(sources.joined(separator: " + "))")
                refreshIcon()
            }
        }
    }

    func refreshIcon() {
        statusItem.button?.image = statusIcon(controlled: controlled)
    }

    func statusIcon(controlled: Bool) -> NSImage? {
        // 被控时用红色实心显示器图标，空闲时用模板灰色显示器图标
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let color = controlled ? NSColor.systemRed : NSColor.labelColor
            color.setStroke()
            color.setFill()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1, y: 7, width: 16, height: 9.5), xRadius: 2, yRadius: 2)
            screen.lineWidth = 1.6
            screen.stroke()
            // 屏幕内填充示意"画面"：被控时实心红，空闲时空心
            if controlled {
                NSBezierPath(rect: NSRect(x: 3, y: 9, width: 12, height: 5.5)).fill()
            }
            let stand = NSBezierPath()
            stand.move(to: NSPoint(x: 6.5, y: 7))
            stand.line(to: NSPoint(x: 6.5, y: 4.5))
            stand.line(to: NSPoint(x: 4.5, y: 4.5))
            stand.lineWidth = 1.6
            stand.lineCapStyle = .round
            stand.stroke()
            let base = NSBezierPath(rect: NSRect(x: 4.5, y: 4.2, width: 9, height: 1.4))
            base.fill()
            return true
        }
        img.isTemplate = !controlled   // 被控时保持彩色（红色），空闲时随明暗模式
        return img
    }

    // ---- 菜单动作 ----

    func menuWillOpen(_ menu: NSMenu) {
        // 打开菜单时实时刷新各来源状态
        let sources = monitoringEnabled ? detectSources() : []
        statusMenuItem.title = {
            if !monitoringEnabled { return "状态：监控已暂停" }
            return sources.isEmpty ? "状态：空闲" : "状态：⚠️ 正在被控（\(sources.joined(separator: " + "))）"
        }()
        rustStatusItem.title = "  RustDesk：\(sources.contains("RustDesk") ? "被控中" : "空闲")"
        toDeskStatusItem.title = "  ToDesk：\(sources.contains("ToDesk") ? "被控中" : "空闲")"
        uuStatusItem.title = "  UU远程：\(sources.contains("UURemote") ? "被控中" : "空闲")"
        axPermItem.title = axPermissionTitle()
        toggleMonitorItem.title = monitoringEnabled ? "暂停监控" : "恢复监控"
    }

    @objc func toggleMonitor() {
        monitoringEnabled.toggle()
        if !monitoringEnabled, controlled {
            // 暂停监控时如果正在被控，先恢复
            restoreAutohide()
            controlled = false
            activeSources = []
            refreshIcon()
        }
        logLine("monitoring \(monitoringEnabled ? "resumed" : "paused")")
    }

    @objc func toggleLaunchAtLogin() {
        if isLaunchAtLoginEnabled {
            try? FileManager.default.removeItem(atPath: launchAgentPath)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["bootout", "gui/\(getuid())/\(launchAgentName)"]
            p.standardOutput = Pipe(); p.standardError = Pipe()
            try? p.run(); p.waitUntilExit()
            launchAtLoginItem.state = .off
        } else {
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key><string>\(launchAgentName)</string>
                <key>ProgramArguments</key>
                <array>
                    <string>\(appPath)/Contents/MacOS/MacRemoteDockAutoShow</string>
                </array>
                <key>RunAtLoad</key><true/>
            </dict>
            </plist>
            """
            try? FileManager.default.createDirectory(atPath: launchAgentDir, withIntermediateDirectories: true)
            try? plist.write(toFile: launchAgentPath, atomically: true, encoding: .utf8)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["bootstrap", "gui/\(getuid())", launchAgentPath]
            p.standardOutput = Pipe(); p.standardError = Pipe()
            try? p.run(); p.waitUntilExit()
            launchAtLoginItem.state = isLaunchAtLoginEnabled ? .on : .off
        }
        logLine("launch-at-login \(isLaunchAtLoginEnabled ? "enabled" : "disabled")")
    }

    @objc func openAccessibilitySettings() {
        if isAccessibilityGranted() {
            // 已授权：直接去设置页（用户可能想撤销）
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Accessibility")!
            NSWorkspace.shared.open(url)
        } else {
            // 未授权：弹系统原生对话框，用户点「打开系统设置」后
            // app 会被自动加入辅助功能列表，无需手动查找添加
            requestAccessibilityPermission()
        }
    }

    @objc func maximizeNow() {
        DispatchQueue.global().async {
            let n = maximizeAllWindows()
            logLine("manual maximize: \(n) window(s)")
        }
    }

    @objc func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: logFile))
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ n: Notification) {
        // 退出时若处于被控隐藏关闭状态，恢复用户设置，不留残留
        if controlled {
            restoreAutohide()
        }
        releaseLock()
        logLine("guard exited")
    }
}

// MARK: - 单实例锁（flock，进程崩溃时内核自动释放，无残留问题）

var lockFd: Int32 = -1

func acquireLock(_ path: String) -> Bool {
    // O_CREAT 创建锁文件（FileHandle(forWritingAtPath:) 不会创建新文件，返回 nil 会被误判为"已在运行"）
    let fd = open(path, O_RDWR | O_CREAT, 0o644)
    guard fd >= 0 else { return false }
    let r = flock(fd, LOCK_EX | LOCK_NB)   // 非阻塞独占
    if r != 0 { close(fd); return false }
    let pidText = String(ProcessInfo.processInfo.processIdentifier)
    if let pidData = pidText.data(using: .utf8) {
        _ = pidData.withUnsafeBytes { buf -> Int in
            Darwin.write(fd, buf.baseAddress, buf.count)
        }
    }
    lockFd = fd                             // 持有 fd 直到进程退出
    return true
}

func releaseLock() {
    if lockFd >= 0 {
        flock(lockFd, LOCK_UN)
        close(lockFd)
        lockFd = -1
    }
    let lockPath = NSString(string: "~/.macremotedockautoshow.lock").expandingTildeInPath
    try? FileManager.default.removeItem(atPath: lockPath)
}

// MARK: - main

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
