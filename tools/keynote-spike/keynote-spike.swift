// keynote-spike — Keynote 模式的小实验（和 slides-spike 一样，用完就丢，不进 Presenter）。要确认：
//   ① 字幕条能不能盖在 Keynote 全屏放映的上面（Keynote 放映时可能把整块屏“独占”）
//   ② 焦点在 OBS（或别的程序）时，全局快捷键能不能让 Keynote 翻页（AppleScript：show next / show previous），多快
//   ③ 放映中能不能读出第几页、共几页、哪些页跳过
//   ④ 能不能导出 PDF（以后给内建屏预览用），要多久，跳过的页在不在里面
//   ⑤ Keynote 放映时用哪块屏、内建屏（OBS 在那里）会不会被“演讲者显示”占掉
//
// Presenter 用 AppleScript（Apple 事件）控制 Keynote：第一次会问“终端想要控制 Keynote”，要点“好”。
// 编译：./build.sh       运行：./keynote-spike [文件.key 或 .pptx] [选项]（见 --help 或 README.md）

import Cocoa
import Carbon
import PDFKit

// MARK: - 日志

let spikeDir: URL = {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    return exe.deletingLastPathComponent()
}()
let logURL = spikeDir.appendingPathComponent("keynote-spike.log")

func log(_ message: String) {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    let data = Data("[\(f.string(from: Date()))] \(message)\n".utf8)
    try? FileHandle.standardError.write(contentsOf: data)
    if let h = try? FileHandle(forWritingTo: logURL) {
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    } else {
        try? data.write(to: logURL)
    }
}

func ms(since t: Date) -> Int { Int((Date().timeIntervalSince(t) * 1000).rounded()) }

func frontApp() -> String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "?" }

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}

// MARK: - 启动参数

struct Options {
    var file: String?
    var screenIndex: Int?          // nil = 自动：有第二块屏就用最后一块
    var heightPercent = 20.0

    static let help = """
    用法：./keynote-spike [文件.key 或 .pptx] [选项]
      文件                    启动时用 Keynote 打开（PPTX 会先转换，可能弹出“有些效果不支持”的清单）
      --screen N              字幕条放在第 N 块屏（0 = 主屏；默认：有外接屏就用外接屏）
      --height 20             字幕条占屏幕高度的百分比
    快捷键（Control + Option + …）：
      S      从第一页开始放映             X      停止放映
      → / ↓  下一页（show next）          ← / ↑  上一页（show previous）
      T      字幕条 显示/隐藏             L      换字幕条的窗口层级（盖不住 Keynote 时一个个试）
      I      打印状态（第几页、跳过的页、Keynote 的窗口在哪块屏、什么层级）
      E      导出 PDF（存到 export.pdf，看要多久、几页）
      W      Keynote 自己说有哪些窗口      M      试着用 AppleScript 把最前面的窗口移到投影屏
      1      试着回到第一页
      F      移到投影屏并自动全屏（要“辅助功能”权限；从终端运行算在终端头上）
      G      备用：移到投影屏，把 Keynote 切到前面，发 ⌃⌘F（一样要“辅助功能”权限）
      Esc    退出（Keynote 不关）
    """

    static func parse(_ args: [String]) -> Options {
        var o = Options()
        var i = 1
        func value() -> String {
            i += 1
            guard i < args.count else { log("❌ \(args[i - 1]) 后面缺少值"); exit(2) }
            return args[i]
        }
        while i < args.count {
            switch args[i] {
            case "--screen": o.screenIndex = Int(value())
            case "--height": o.heightPercent = Double(value()) ?? o.heightPercent
            case "-h", "--help": print(help); exit(0)
            default:
                if args[i].hasPrefix("--") { log("❌ 不认识的参数：\(args[i])\n\(help)"); exit(2) }
                o.file = (args[i] as NSString).expandingTildeInPath
            }
            i += 1
        }
        return o
    }
}

// MARK: - Keynote（AppleScript）

final class Keynote {
    private var compiled: [String: NSAppleScript] = [:]

    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Keynote").isEmpty }

    /// 运行一段 tell application "Keynote" … end tell；最多等 timeout 秒（Keynote 弹着对话框时不会一直卡住）。
    /// 返回 (结果文字, 毫秒, 错误)
    @discardableResult
    func run(_ body: String, _ what: String, quiet: Bool = false, timeout: Int = 5) -> (String?, Int, String?) {
        let src = "with timeout of \(timeout) seconds\ntell application \"Keynote\"\n\(body)\nend tell\nend timeout"
        let t0 = Date()
        let script: NSAppleScript
        if let s = compiled[src] { script = s } else {
            guard let s = NSAppleScript(source: src) else { log("❌ \(what)：脚本建不起来"); return (nil, 0, "脚本建不起来") }
            compiled[src] = s
            script = s
        }
        var err: NSDictionary?
        let r = script.executeAndReturnError(&err)
        let t = ms(since: t0)
        if let e = err {
            let msg = "\(e[NSAppleScript.errorNumber] ?? "?")：\(e[NSAppleScript.errorMessage] ?? e)"
            log("❌ \(what)：\(msg)（\(t) ms，焦点在 \(frontApp())）")
            if (e[NSAppleScript.errorNumber] as? Int) == -1743 {
                log("   ↑ 没有控制 Keynote 的权限：系统设置 › 隐私与安全性 › 自动化 › 终端 › 勾上 Keynote")
            }
            return (nil, t, msg)
        }
        if !quiet { log("\(what)：\(r.stringValue ?? "（无返回）")（\(t) ms，焦点在 \(frontApp())）") }
        return (r.stringValue, t, nil)
    }

    /// Presenter 打算用的打开方法（第五轮试）：
    ///   别的文件没改过的都关掉（不保存）；改过没存的留着，不丢别人的修改；
    ///   要放的文件已经开着、而且改过没存 → 直接用它；否则关掉重开（拿到磁盘上最新的）。
    /// 按名字关、关之前再查一次“改过没有”：按序号关的话，关掉一个后序号会变，可能关错。
    func openExclusive(_ path: String) {
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        run("""
            set n to \(asString(base))
            set out to ""
            set keep to ""
            set names to name of every document
            repeat with dn in names
                set dn to dn as text
                try
                    if modified of document dn then
                        set out to out & "留着（改过没存）：" & dn & "；"
                        if dn is n or dn is (n & ".key") or dn is (n & ".pptx") then set keep to dn
                    else
                        try
                            stop document dn
                        end try
                        close document dn saving no
                        set out to out & "关掉：" & dn & "；"
                    end if
                on error e
                    set out to out & "处理 " & dn & " 出错：" & e & "；"
                end try
            end repeat
            if keep is not "" then return out & "要放的文件改过没存，直接用它：" & keep
            open (POSIX file \(asString(path)))
            repeat 120 times
                repeat with d in (get every document)
                    set dn to name of d
                    if dn is n or dn is (n & ".key") or dn is (n & ".pptx") then return out & "打开了：" & dn & "（改过=" & (modified of d as text) & "）"
                end repeat
                delay 0.5
            end repeat
            error "60 秒内没看到打开的文件"
            """, "打开 \(path)（先关掉别的文件）", timeout: 90)
    }

    func start() {
        run("start front document from slide 1 of front document\nreturn \"已开始\"", "从第一页开始放映")
    }

    func stop() {
        run("stop front document\nreturn \"已停止\"", "停止放映")
    }

    /// 第几页 / 共几页（放映中、没放映都可以读）
    func current(quiet: Bool = false) -> String? {
        run("""
            if (count of documents) = 0 then return "没有打开的文件"
            set d to front document
            return ((slide number of current slide of d) as text) & "/" & ((count of slides of d) as text) & " 放映中=" & (playing as text)
            """, "当前页", quiet: quiet).0
    }

    func next(_ forward: Bool) -> (Bool, Int) {
        let r = run(forward ? "show next" : "show previous", forward ? "下一页" : "上一页", quiet: true)
        return (r.2 == nil, r.1)
    }

    func info() {
        run("""
            set out to "放映中=" & (playing as text) & "；版本 " & (version as text)
            if (count of documents) = 0 then return out & "；没有打开的文件"
            set out to out & "；开着的文件："
            repeat with x in (get every document)
                set out to out & (name of x) & "（改过=" & (modified of x as text) & "） "
            end repeat
            set d to front document
            set out to out & "；文件 " & (name of d) & "；共 " & ((count of slides of d) as text) & " 页"
            try
                set out to out & "；当前第 " & ((slide number of current slide of d) as text) & " 页"
            end try
            set sk to {}
            repeat with s in slides of d
                if skipped of s then set end of sk to ((slide number of s) as text)
            end repeat
            set AppleScript's text item delimiters to ","
            set out to out & "；跳过的页：" & (sk as text)
            set AppleScript's text item delimiters to ""
            try
                set out to out & "；大小 " & ((width of d) as text) & "×" & ((height of d) as text)
            end try
            return out
            """, "状态")
    }

    /// Keynote 自己说有哪些窗口（放映窗口在不在里面、能不能用 AppleScript 移动）
    func windows() {
        run("""
            set out to ""
            repeat with w in windows
                set out to out & "【" & (name of w) & "】"
                try
                    set b to bounds of w
                    set out to out & " bounds " & (item 1 of b as text) & "," & (item 2 of b as text) & "," & (item 3 of b as text) & "," & (item 4 of b as text)
                end try
                try
                    set out to out & " 可移动=" & (resizable of w as text) & " 全屏？zoomed=" & (zoomed of w as text)
                end try
                set out to out & "；"
            end repeat
            return out
            """, "Keynote 的窗口")
    }

    /// 试：用 AppleScript 把最前面的 Keynote 窗口放到这块屏（bounds 是左上角为原点的坐标）
    func moveFrontWindow(to screen: NSScreen) {
        let main = NSScreen.screens[0].frame.height
        let f = screen.frame
        let l = Int(f.minX), t = Int(main - f.maxY), r = Int(f.maxX), b = Int(main - f.minY)
        run("""
            set bounds of front window to {\(l), \(t), \(r), \(b)}
            return "已设 bounds"
            """, "最前面的窗口移到 {\(l), \(t), \(r), \(b)}")
    }

    /// 试两种回到第一页的写法（放映中不能再 start）
    func first() {
        let a = run("""
            show slide 1 of front document
            return "show slide 可用"
            """, "回第一页（show slide）")
        guard a.2 != nil else { return }
        run("""
            set current slide of front document to slide 1 of front document
            return "设 current slide 可用"
            """, "回第一页（current slide）")
    }

    /// 导出 PDF：先试“不含跳过的页”，不认这个选项就用默认的
    func exportPDF(to file: URL) {
        try? FileManager.default.removeItem(at: file)
        let p = asString(file.path)
        var r = run("""
            export front document to (POSIX file \(p)) as PDF with properties {PDF image quality:Good, skipped slides:false}
            return "已导出（不含跳过的页）"
            """, "导出 PDF", timeout: 180)
        if let e = r.2, !e.hasPrefix("-1712") {   // 超时（-1712）时不再导出第二次
            r = run("""
                export front document to (POSIX file \(p)) as PDF
                return "已导出（默认选项）"
                """, "导出 PDF（默认选项）", timeout: 180)
        }
        guard r.2 == nil else { return }
        // 导出可能是在后台写完的：等文件出现
        var waited = 0
        while waited < 60_000, PDFDocument(url: file) == nil {
            Thread.sleep(forTimeInterval: 0.2)
            waited += 200
        }
        if let d = PDFDocument(url: file) {
            let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int) ?? 0
            let box = d.page(at: 0)?.bounds(for: .cropBox).size ?? .zero
            log("导出的 PDF：\(d.pageCount) 页，\(size / 1_000_000) MB，页面 \(Int(box.width))×\(Int(box.height))（导出 \(r.1) ms + 等文件 \(waited) ms）")
        } else {
            log("❌ 导出后 60 秒内读不到 \(file.path)")
        }
    }

    private func asString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

// MARK: - 自动全屏（第五轮试：辅助功能接口，设 Keynote 放映窗口的 AXFullScreen，等于点绿色按钮）

func axRawValue(_ el: AXUIElement, _ attr: String) -> AXValue? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let val = v,
          CFGetTypeID(val) == AXValueGetTypeID() else { return nil }
    return (val as! AXValue)
}

func axPoint(_ el: AXUIElement, _ attr: String) -> CGPoint {
    var p = CGPoint.zero
    if let v = axRawValue(el, attr) { AXValueGetValue(v, .cgPoint, &p) }
    return p
}

func axSize(_ el: AXUIElement, _ attr: String) -> CGSize {
    var s = CGSize.zero
    if let v = axRawValue(el, attr) { AXValueGetValue(v, .cgSize, &s) }
    return s
}

func axAttr(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
}

/// 投影屏上 Keynote 的窗口设成全屏。从终端运行时，权限算在“终端”头上
func axFullScreen(on screen: NSScreen) {
    let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    guard AXIsProcessTrustedWithOptions(prompt) else {
        log("❌ 自动全屏：没有“辅助功能”权限。系统设置 › 隐私与安全性 › 辅助功能 › 打开“终端”（测完可以关掉），再按一次 ⌃⌥F")
        return
    }
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Keynote").first else {
        log("❌ 自动全屏：Keynote 没开")
        return
    }
    let t0 = Date()
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    guard let wins = axAttr(ax, kAXWindowsAttribute) as? [AXUIElement] else {
        log("❌ 自动全屏：读不到 Keynote 的窗口")
        return
    }
    // 辅助功能的坐标和 CG 一样：原点在主屏左上角
    let main = NSScreen.screens[0].frame.height
    let target = CGRect(x: screen.frame.minX, y: main - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
    var pick: AXUIElement?
    for (i, w) in wins.enumerated() {
        let title = axAttr(w, kAXTitleAttribute) as? String ?? "?"
        let sub = axAttr(w, kAXSubroleAttribute) as? String ?? "?"
        let pos = axPoint(w, kAXPositionAttribute)
        let size = axSize(w, kAXSizeAttribute)
        let fs = (axAttr(w, "AXFullScreen") as? Bool).map { $0 ? "是" : "否" } ?? "?"
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(w, "AXFullScreen" as CFString, &settable)
        let r = CGRect(origin: pos, size: size)
        let onTarget = size.width > 400 && target.contains(CGPoint(x: r.midX, y: r.midY))
        log("   辅助功能窗口 \(i)：【\(title)】\(sub) \(Int(size.width))×\(Int(size.height)) @ (\(Int(pos.x)),\(Int(pos.y))) 全屏=\(fs) 可设全屏=\(settable.boolValue)\(onTarget ? " ← 在投影屏上" : "")")
        if pick == nil && onTarget { pick = w }
    }
    guard let w = pick else {
        log("❌ 自动全屏：投影屏上没找到 Keynote 的窗口")
        return
    }
    let e = AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanTrue)
    log(e == .success ? "自动全屏：已设 AXFullScreen（\(ms(since: t0)) ms，焦点在 \(frontApp())）"
                      : "❌ 自动全屏：设 AXFullScreen 失败，错误 \(e.rawValue)（\(ms(since: t0)) ms）")
}

/// 备用办法：把 Keynote 切到前面，给它发 ⌃⌘F（菜单“进入全屏幕”）。
/// 一样要“辅助功能”权限；按键只会送到 Keynote 最前面的窗口，所以要先确认放映窗口在前面
func keystrokeFullScreen() {
    if !CGPreflightPostEventAccess() {
        _ = CGRequestPostEventAccess()
        log("❌ 发 ⌃⌘F：没有发按键的权限（系统设置 › 隐私与安全性 › 辅助功能 › 打开“终端”），开了再按一次 ⌃⌥G")
        return
    }
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Keynote").first else {
        log("❌ 发 ⌃⌘F：Keynote 没开")
        return
    }
    let before = frontApp()
    app.activate()
    // 等 Keynote 到前面；也让手上按着的 ⌃⌥ 松开
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        let src = CGEventSource(stateID: .hidSystemState)
        let flags: CGEventFlags = [.maskControl, .maskCommand]
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_F), keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_F), keyDown: false) else {
            log("❌ 发 ⌃⌘F：建不起按键事件")
            return
        }
        down.flags = flags
        up.flags = flags
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
        log("发 ⌃⌘F 给 Keynote：已发送（之前焦点在 \(before)，发的时候在 \(frontApp())）")
    }
}

// MARK: - 字幕条：投影屏下方、不抢焦点、鼠标穿透（和 Presenter 一样），层级可以换

final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class CaptionStrip {
    let panel: StripPanel
    private let line1 = NSTextField(labelWithString: "")
    private let line2 = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var tick = 0
    var lastAction = "—"
    let heightPercent: Double
    let screenIndex: Int?
    /// 一个个试的层级：Presenter 现在用的 .screenSaver（1000）→ 屏幕保护罩层（Keynote 若“独占”屏幕时用的）→ 更高
    let levels: [(String, NSWindow.Level)] = [
        ("screenSaver（Presenter 现在用的）", .screenSaver),
        ("shielding（独占屏幕的层级）", NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))),
        ("shielding + 1", NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)),
        ("maximumWindow", NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))),
    ]
    var levelIndex = 0

    init(heightPercent: Double, screenIndex: Int?) {
        self.heightPercent = heightPercent
        self.screenIndex = screenIndex
        panel = StripPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 160),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = levels[0].1
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none

        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        panel.contentView = v
        for (l, size, color) in [(line1, 30.0, NSColor(white: 0.75, alpha: 1)), (line2, 40.0, NSColor.white)] {
            l.font = .systemFont(ofSize: CGFloat(size), weight: .medium)
            l.textColor = color
            l.lineBreakMode = .byTruncatingTail
            v.addSubview(l)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            log("屏幕变了：\(NSScreen.screens.count) 块")
            self?.layout()
        }
    }

    var screen: NSScreen {
        let s = NSScreen.screens
        if let i = screenIndex, let sc = s[safe: i] { return sc }
        return s.count > 1 ? s[s.count - 1] : s[0]
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        layout()
        panel.orderFrontRegardless()
        update()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }

    func toggle() { isVisible ? hide() : show() }

    func nextLevel() {
        levelIndex = (levelIndex + 1) % levels.count
        panel.level = levels[levelIndex].1
        if isVisible { panel.orderFrontRegardless() }
        log("字幕条层级换成 \(levels[levelIndex].0) = \(levels[levelIndex].1.rawValue)")
    }

    func layout() {
        let f = screen.frame
        let h = (f.height * CGFloat(heightPercent) / 100).rounded()
        panel.setFrame(NSRect(x: f.minX, y: f.minY, width: f.width, height: h), display: true)
        let margin = (f.width * 0.08).rounded()
        let w = f.width - margin * 2
        line2.frame = NSRect(x: margin, y: h * 0.14, width: w, height: 52)
        line1.frame = NSRect(x: margin, y: h * 0.14 + 58, width: w, height: 40)
        log("字幕条：屏幕 \(NSScreen.screens.firstIndex(of: screen) ?? -1)（\(Int(f.width))×\(Int(f.height))），高 \(Int(h))，层级 \(levels[levelIndex].0)")
    }

    func update() {
        tick += 1
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        line1.stringValue = "测试字幕 \(f.string(from: Date())) · 层级 \(levels[levelIndex].1.rawValue) · 最近：\(lastAction)"
        line2.stringValue = "Test caption #\(tick) — this bar should stay on top of Keynote"
    }
}

/// 屏幕上 Keynote 和自己的窗口：在哪、什么层级（看 Keynote 放映时用的层级，字幕条要比它高）
func logWindows() {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
        log("读不到窗口列表")
        return
    }
    let me = ProcessInfo.processInfo.processIdentifier
    for w in list {
        let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
        let pid = w[kCGWindowOwnerPID as String] as? Int32 ?? 0
        guard owner == "Keynote" || pid == me else { continue }
        let layer = w[kCGWindowLayer as String] as? Int ?? 0
        let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let x = b["X"] as? Double ?? 0, y = b["Y"] as? Double ?? 0, wd = b["Width"] as? Double ?? 0, ht = b["Height"] as? Double ?? 0
        let screenNo = NSScreen.screens.firstIndex { s in
            // CG 坐标原点在主屏左上角，换算成 NSScreen 的（左下角）
            let main = NSScreen.screens[0].frame.height
            let r = NSRect(x: x, y: main - y - ht, width: wd, height: ht)
            return s.frame.intersects(r) && s.frame.contains(NSPoint(x: r.midX, y: r.midY))
        } ?? -1
        log("   窗口：\(pid == me ? "（字幕条）" : owner) 层级 \(layer)，\(Int(wd))×\(Int(ht)) @ (\(Int(x)),\(Int(y)))，屏幕 \(screenNo)")
    }
}

// MARK: - 全局快捷键（系统热键接口，不需要辅助功能权限）

var hotKeyHandler: ((UInt32) -> Void)?

final class HotKeys {
    private var refs: [EventHotKeyRef] = []

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
            var hk = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if err == 0 { let id = hk.id; DispatchQueue.main.async { hotKeyHandler?(id) } }
            return 0
        }, 1, &spec, nil, nil)
    }

    /// Control + Option + keyCode
    func register(_ keyCode: Int, id: UInt32, name: String) {
        var ref: EventHotKeyRef?
        let hk = EventHotKeyID(signature: OSType(0x4B4E_4F54), id: id)  // 'KNOT'
        let st = RegisterEventHotKey(UInt32(keyCode), UInt32(controlKey | optionKey), hk, GetApplicationEventTarget(), 0, &ref)
        if st == 0, let r = ref {
            refs.append(r)
        } else {
            log("⚠️ 快捷键 ⌃⌥\(name) 注册失败（\(st)）：被别的程序占用了？Presenter 开着的话先退出")
        }
    }
}

// MARK: - 程序

enum Action: UInt32 { case next = 1, prev, start, stop, toggle, level, info, export, quit, windows, move, first, fullscreen, keystroke }

final class App: NSObject, NSApplicationDelegate {
    let opt: Options
    let keynote = Keynote()
    let strip: CaptionStrip
    var hotKeys: HotKeys?
    var sent = 0, failed = 0, totalMs = 0

    init(opt: Options) {
        self.opt = opt
        strip = CaptionStrip(heightPercent: opt.heightPercent, screenIndex: opt.screenIndex)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        log("===== keynote-spike 启动：macOS \(ProcessInfo.processInfo.operatingSystemVersionString)，\(NSScreen.screens.count) 块屏 =====")
        for (i, s) in NSScreen.screens.enumerated() {
            log("   屏幕 \(i)：\(s.localizedName) \(Int(s.frame.width))×\(Int(s.frame.height)) @ (\(Int(s.frame.minX)),\(Int(s.frame.minY)))")
        }
        let hk = HotKeys()
        let keys: [(Int, Action, String)] = [
            (kVK_RightArrow, .next, "→"), (kVK_DownArrow, .next, "↓"),
            (kVK_LeftArrow, .prev, "←"), (kVK_UpArrow, .prev, "↑"),
            (kVK_ANSI_S, .start, "S"), (kVK_ANSI_X, .stop, "X"),
            (kVK_ANSI_T, .toggle, "T"), (kVK_ANSI_L, .level, "L"),
            (kVK_ANSI_I, .info, "I"), (kVK_ANSI_E, .export, "E"), (kVK_Escape, .quit, "Esc"),
            (kVK_ANSI_W, .windows, "W"), (kVK_ANSI_M, .move, "M"), (kVK_ANSI_1, .first, "1"),
            (kVK_ANSI_F, .fullscreen, "F"), (kVK_ANSI_G, .keystroke, "G"),
        ]
        for (i, k) in keys.enumerated() {
            hk.register(k.0, id: k.1.rawValue * 100 + UInt32(i), name: k.2)
        }
        hotKeys = hk
        hotKeyHandler = { [weak self] id in
            guard let a = Action(rawValue: id / 100) else { return }
            self?.perform(a)
        }
        strip.show()
        log("快捷键：⌃⌥S 开始放映 · X 停止 · →/← 翻页 · 1 回第一页 · T 字幕条 · L 换层级 · I 状态 · W Keynote 窗口 · M 窗口移到投影屏 · F 移到投影屏并全屏 · G 发 ⌃⌘F 全屏 · E 导出 PDF · Esc 退出")
        log("Keynote \(keynote.isRunning ? "已经开着" : "还没开（第一次控制时会打开）")")
        if let f = opt.file {
            guard FileManager.default.fileExists(atPath: f) else { log("❌ 找不到文件：\(f)"); return }
            if keynote.isRunning { keynote.info() }   // 打开前有哪些文件、改过没有
            keynote.openExclusive(f)
            keynote.info()
        }
    }

    func perform(_ a: Action) {
        switch a {
        case .next, .prev:
            let forward = a == .next
            let front = frontApp()
            let (ok, t) = keynote.next(forward)
            if ok { sent += 1; totalMs += t } else { failed += 1 }
            let label = forward ? "下一页" : "上一页"
            strip.lastAction = "\(label) \(ok ? "✓" : "✗") \(t) ms"
            // 稍等一下再读当前页（有动画时一次“下一页”可能只是播一个动画，页号不变）
            // 0.3 秒和 1.5 秒后各读一次：换页效果长的时候，页号可能要等效果播完才变
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                let cur = self?.keynote.current(quiet: true) ?? "?"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    let later = self?.keynote.current(quiet: true) ?? "?"
                    log("\(label) \(ok ? "已发送" : "失败")（\(t) ms，焦点在 \(front)）→ 0.3 秒后 \(cur)，1.5 秒后 \(later)")
                }
            }
        case .start:
            keynote.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                log("开始放映 2 秒后：焦点在 \(frontApp())")
                logWindows()
                if self?.strip.isVisible == true { self?.strip.panel.orderFrontRegardless() }
            }
        case .stop:
            keynote.stop()
        case .toggle:
            strip.toggle()
            log("字幕条：\(strip.isVisible ? "显示" : "隐藏")")
        case .level:
            strip.nextLevel()
            strip.lastAction = "层级 \(strip.levels[strip.levelIndex].0)"
        case .info:
            log("焦点在：\(frontApp())；字幕条\(strip.isVisible ? "显示中" : "隐藏")，层级 \(strip.levels[strip.levelIndex].0)")
            keynote.info()
            logWindows()
        case .windows:
            keynote.windows()
            logWindows()
        case .move:
            keynote.moveFrontWindow(to: strip.screen)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { logWindows() }
        case .first:
            keynote.first()
        case .keystroke:
            // 先移到投影屏，再发 ⌃⌘F
            keynote.moveFrontWindow(to: strip.screen)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                keystrokeFullScreen()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    log("发 ⌃⌘F 2 秒后：")
                    logWindows()
                    if self?.strip.isVisible == true { self?.strip.panel.orderFrontRegardless() }
                }
            }
        case .fullscreen:
            // 先用 AppleScript 移到投影屏（第四轮证实可以），再用辅助功能设全屏
            keynote.moveFrontWindow(to: strip.screen)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self else { return }
                axFullScreen(on: self.strip.screen)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    log("全屏 2 秒后：")
                    logWindows()
                    if self?.strip.isVisible == true { self?.strip.panel.orderFrontRegardless() }
                }
            }
        case .export:
            keynote.exportPDF(to: spikeDir.appendingPathComponent("export.pdf"))
        case .quit:
            let avg = sent > 0 ? totalMs / sent : 0
            log("===== 退出：翻页成功 \(sent) 次（平均 \(avg) ms），失败 \(failed) 次。Keynote 保持打开 =====")
            NSApp.terminate(nil)
        }
    }
}

let options = Options.parse(CommandLine.arguments)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // 不出现在 Dock，也不抢焦点
let delegate = App(opt: options)
app.delegate = delegate
app.run()
