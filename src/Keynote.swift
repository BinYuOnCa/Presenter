import Cocoa
import ApplicationServices

// MARK: - Keynote 模式：用 AppleScript（Apple 事件）控制 Keynote
//
// 2026-12-20/21 在 Air 上用 tools/keynote-spike 试过五轮（Keynote 16.0，进程名“Keynote Creator Studio”）：
//   - Keynote 的全屏放映会占住两块屏、焦点一离开就退出放映 → 只能用“播放 › 在窗口中播放幻灯片”（勾上后一直有效）
//   - 窗口放映时焦点在 OBS 也能翻页（show next / previous，几十毫秒）；字幕条用 screenSaver 层级就盖得住
//   - 页号要等换页效果播完才变（1.5 秒内）；效果没播完时再按“下一页”会被吞掉
//   - AppleScript 的 set bounds 能把放映窗口移到投影屏，但只有 1867×1050；全屏要用辅助功能设 AXFullScreen
//     （等于点绿色按钮；重复设没有副作用）。发 ⌃⌘F 也行，但要先把 Keynote 切到前面，而且是“切换”，不用
//   - 不在放映时去移窗口、设全屏，动的是编辑窗口 → 只在放映中做
//   - AppleScript 的窗口列表里有别的文件留下的“幽灵”窗口 → 判断投影屏上有没有放映用 CGWindowList
// 12-22 第六轮（Presenter 里）：
//   - testing.key 和 testing.pptx 在 Keynote 里名字都叫“testing”，按名字认会认错 → 按文件路径认，认到以后用文档 id 控制
//   - repeat with x in (skipped of every slide of d) 会报 -1700：要先 get 成列表再循环
//   - 刚开始放映的一瞬间 current slide 取不到（-1700）：当作第 0 张，下一秒再问
//
// 所有 AppleScript 都在一个串行队列里跑（Keynote 卡住、弹着对话框时不会卡住 Presenter 的字幕），结果回主线程。

let keynoteBundleID = "com.apple.Keynote"

/// AppleScript 的错误：给人看的说明 + 原始错误号
struct KeynoteError: Error {
    let code: Int
    let message: String

    var text: String {
        switch code {
        case -1743: return "没有控制 Keynote 的权限：系统设置 › 隐私与安全性 › 自动化 › Presenter › 勾上 Keynote"
        case -1712: return "Keynote 没有回应（弹着对话框？）"
        case -600, -609: return "Keynote 没开（或刚退出）"
        default: return message
        }
    }
}

/// 每秒问一次的状态
struct KeynoteStatus {
    var playing: Bool
    var slide: Int          // 当前是第几张（Keynote 的编号，算跳过的页）
    var modified: Bool      // 改过没存
    var skipped: [Bool]     // 每张是不是跳过

    var total: Int { skipped.count }
    /// 不算跳过的页：一共几页、当前是第几页（和导出的 PDF 对得上：导出时不含跳过的页）
    var shownTotal: Int { skipped.filter { !$0 }.count }
    var shownIndex: Int? {
        guard slide >= 1, slide <= skipped.count, !skipped[slide - 1] else { return nil }
        return skipped[0..<slide].filter { !$0 }.count
    }

    /// 解析状态脚本的结果：“true|5|false|0010…”
    init?(_ s: String) {
        let p = s.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 4, let n = Int(p[1]) else { return nil }
        playing = p[0] == "true"
        slide = n
        modified = p[2] == "true"
        skipped = p[3].map { $0 == "1" }
    }
}

final class KeynoteRemote {
    private let queue = DispatchQueue(label: "local.presenter.keynote")
    private var compiled: [String: NSAppleScript] = [:]     // 只在 queue 里用
    private(set) var docName: String?       // 控制的文件在 Keynote 里的名字（给人看；主线程）
    private(set) var docID: String?         // 控制的文件的文档 id（AppleScript 用它找文件：名字会重复）
    private(set) var filePath: String?      // 从哪个文件打开的（找最前面的文件时不知道）
    private(set) var attachedOther = false  // 启动时 Keynote 正在放映别的文件，先控制了正在放的（不是要放的文件）
    private var playedIDs = Set<String>()   // 这次运行里放映过的文件：再按 ⌃⌥F 接着停下的那页放，第一次从第一页放
    private var lastSlide: [String: Int] = [:]   // 放映中最后问到的是第几张（停了以后 Keynote 的 current slide 不一定是停下的那张）
    private(set) var state = "还没连上 Keynote"   // 没连上时给人看的原因
    private(set) var exporting = false

    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: keynoteBundleID).isEmpty }
    var pid: pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: keynoteBundleID).first?.processIdentifier }

    // MARK: 执行

    /// 在队列里运行 tell application id "com.apple.Keynote" … end tell，最多等 timeout 秒；结果回主线程。
    /// 注意：Keynote 没开时会把它打开，所以每秒的状态查询先看 isRunning
    func run(_ body: String, timeout: Int = 5, _ done: @escaping (Result<String, KeynoteError>) -> Void) {
        let src = "with timeout of \(timeout) seconds\ntell application id \"\(keynoteBundleID)\"\n\(body)\nend tell\nend timeout"
        queue.async { [weak self] in
            let r = self?.execute(src) ?? .failure(KeynoteError(code: 0, message: "已停止"))
            DispatchQueue.main.async { done(r) }
        }
    }

    private func execute(_ src: String) -> Result<String, KeynoteError> {
        let script: NSAppleScript
        if let s = compiled[src] { script = s } else {
            guard let s = NSAppleScript(source: src) else { return .failure(KeynoteError(code: 0, message: "AppleScript 建不起来")) }
            compiled[src] = s
            script = s
        }
        var err: NSDictionary?
        let r = script.executeAndReturnError(&err)
        if let e = err {
            let code = e[NSAppleScript.errorNumber] as? Int ?? 0
            let msg = e[NSAppleScript.errorMessage] as? String ?? "\(e)"
            return .failure(KeynoteError(code: code, message: msg))
        }
        return .success(r.stringValue ?? "")
    }

    /// AppleScript 字符串（带引号）
    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private var doc: String { "document id " + KeynoteRemote.quote(docID ?? "") }

    /// AppleScript 片段：文档 \(d) 是不是要放的文件，结果放在变量 hit。
    /// 有文件路径的按路径比（.key 是文件夹，路径末尾可能带 /）；没有路径的（PPTX 转进来的）要放的是 PPT 时才按名字比
    private static func matchScript(_ d: String) -> String {
        """
        set hit to false
        set f to ""
        set fobj to missing value
        try
            set fobj to file of \(d)
        end try
        if fobj is not missing value then
            try
                tell me to set f to POSIX path of fobj
            end try
        end if
        if f ends with "/" then set f to text 1 thru -2 of f
        if f is not "" then
            if f is target then set hit to true
        else if isPPT then
            set dn to name of \(d)
            if dn is n or dn is (n & ".pptx") or dn is (n & ".ppt") then set hit to true
        end if
        """
    }

    /// AppleScript 片段：第一张（或最后一张）不跳过的幻灯片的编号放在变量 i（全都跳过时报错）
    private static func shownSlideScript(last: Bool) -> String {
        """
        set sk to (get skipped of every slide of d)
        set i to 0
        repeat with j from \(last ? "(count of sk) to 1 by -1" : "1 to (count of sk)")
            if not (item j of sk) then
                set i to j
                exit repeat
            end if
        end repeat
        if i is 0 then error "所有幻灯片都设成了跳过" number 1005
        """
    }

    // MARK: 打开文件 / 接管最前面的文件

    /// 打开要放的文件，并把它当作控制对象：
    ///   - 别的文件没改过的都关掉（不保存）；改过没存的留着，不丢别人的修改
    ///   - 这个文件已经开着、而且正在放映它或改过没存 → 直接用它（重新启动 Presenter 时不打断放映）
    ///   - 否则关掉重开（拿到磁盘上最新的）
    ///   - Keynote 正在放映别的文件：mayStop 是 false（启动时）→ 什么都不关、不打开，先控制正在放的（attachedOther）；
    ///     mayStop 是 true（菜单换文件）→ 先停止放映再开。第八轮试过：放映中让 Keynote 打开文件，它一直不回应
    /// 按文件路径认（testing.key 和 testing.pptx 在 Keynote 里都叫“testing”）；按文档 id 关、关之前再查一次“改过没有”。
    /// 正在放映的是哪个文件：放映时 Keynote 最前面的文件。打开以后：没关掉的文件之外新出现的那个、或路径对得上的，就是它
    func open(_ path: String, mayStop: Bool, _ done: @escaping (Result<String, KeynoteError>) -> Void) {
        var target = (path as NSString).standardizingPath
        while target.count > 1 && target.hasSuffix("/") { target.removeLast() }
        let file = (target as NSString).lastPathComponent
        let base = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension.lowercased()
        let isPPT = ext == "pptx" || ext == "ppt"
        run("""
            set target to \(KeynoteRemote.quote(target))
            set n to \(KeynoteRemote.quote(base))
            set isPPT to \(isPPT ? "true" : "false")
            set out to ""
            set pid to ""
            if playing then
                try
                    set pid to id of front document
                end try
            end if
            set tid to ""
            set allIDs to (get id of every document)
            repeat with x in allIDs
                set x to contents of x
                set d to document id x
            \(KeynoteRemote.matchScript("d"))
                if hit then set tid to x
            end repeat
            if tid is not "" then
                set d to document id tid
                if tid is pid then return tid & linefeed & (name of d) & linefeed & "file" & linefeed & "直接用已经开着的（正在放映）"
                if pid is "" and (modified of d) then return tid & linefeed & (name of d) & linefeed & "file" & linefeed & "直接用已经开着的（改过没存）"
            end if
            if pid is not "" and not \(mayStop ? "true" : "false") then
                set d to document id pid
                return pid & linefeed & (name of d) & linefeed & "other" & linefeed & "Keynote 正在放映“" & (name of d) & "”，不是要放的文件：先控制正在放的，什么都没关、没打开"
            end if
            if pid is not "" then
                try
                    stop document id pid
                end try
                repeat 25 times
                    if not playing then exit repeat
                    delay 0.2
                end repeat
                set out to "先停止了放映；"
            end if
            set skipIDs to {}
            repeat with x in allIDs
                set x to contents of x
                try
                    set d to document id x
                    set dn to name of d
                    if modified of d then
                        set out to out & "留着（改过没存）：" & dn & "；"
                        set end of skipIDs to x
                    else
                        close d saving no
                        set out to out & "关掉：" & dn & "；"
                    end if
                on error e
                    set out to out & "处理 " & x & " 出错：" & e & "；"
                    set end of skipIDs to x
                end try
            end repeat
            open (POSIX file target)
            repeat 120 times
                repeat with x in (get id of every document)
                    set x to contents of x
                    set d to document id x
            \(KeynoteRemote.matchScript("d"))
                    if hit or (skipIDs does not contain x) then return x & linefeed & (name of d) & linefeed & "file" & linefeed & out & "打开了"
                end repeat
                delay 0.5
            end repeat
            error "60 秒内没看到打开的文件（PPTX 大的话转换要久一点，再试一次）" number 1001
            """, timeout: 120) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let s):
                let lines = s.components(separatedBy: "\n")
                guard lines.count >= 3, !lines[0].isEmpty else {
                    self.state = "打开文件失败：看不懂 Keynote 的回答"
                    done(.failure(KeynoteError(code: 0, message: "看不懂 Keynote 的回答：\(s)")))
                    return
                }
                self.docID = lines[0]
                self.docName = lines[1]
                self.attachedOther = lines[2] == "other"
                self.filePath = self.attachedOther ? nil : target
                self.state = "已连上"
                done(.success(lines.dropFirst(3).joined(separator: " ")))
            case .failure(let e):
                self.state = "打开文件失败：" + e.text
                done(.failure(e))
            }
        }
    }

    /// 控制的文件关掉了：忘掉它（没指定文件时，之后再接管最前面的文件）
    func forget() {
        docID = nil
        docName = nil
        attachedOther = false
        state = "控制的文件关掉了"
    }

    /// 没指定文件时：控制 Keynote 最前面的文件
    func attachFront(_ done: @escaping (Result<String, KeynoteError>) -> Void) {
        run("""
            if (count of documents) = 0 then error "Keynote 里没有打开的文件" number 1002
            set d to front document
            return (id of d) & linefeed & (name of d)
            """) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let s):
                let lines = s.components(separatedBy: "\n")
                guard lines.count >= 2, !lines[0].isEmpty else {
                    self.state = "看不懂 Keynote 的回答"
                    done(.failure(KeynoteError(code: 0, message: "看不懂 Keynote 的回答：\(s)")))
                    return
                }
                self.docID = lines[0]
                self.docName = lines[1]
                self.filePath = nil
                self.attachedOther = false
                self.state = "已连上"
                done(.success(lines[1]))
            case .failure(let e):
                self.state = e.text
                done(.failure(e))
            }
        }
    }

    // MARK: 状态和放映

    /// 在不在放映、第几张、改过没有、哪些页跳过（一次 Apple 事件拿全部跳过标记）
    func status(_ done: @escaping (Result<KeynoteStatus, KeynoteError>) -> Void) {
        guard docID != nil else { done(.failure(KeynoteError(code: 1002, message: state))); return }
        run("""
            if not (exists \(doc)) then error ("Keynote 里找不到“" & \(KeynoteRemote.quote(docName ?? "")) & "”（文件关掉了？）") number 1003
            set d to \(doc)
            set sk to (get skipped of every slide of d)
            set num to 0
            try
                set num to slide number of current slide of d
            end try
            set out to (playing as text) & "|" & (num as text) & "|" & ((modified of d) as text) & "|"
            repeat with b in sk
                if contents of b then
                    set out to out & "1"
                else
                    set out to out & "0"
                end if
            end repeat
            return out
            """, timeout: 3) { [weak self] r in
            switch r {
            case .success(let s):
                guard let st = KeynoteStatus(s) else { done(.failure(KeynoteError(code: 0, message: "看不懂 Keynote 的回答：\(s)"))); return }
                self?.state = "已连上"
                if st.playing, let id = self?.docID {
                    self?.playedIDs.insert(id)
                    if st.slide > 0 { self?.lastSlide[id] = st.slide }
                }
                done(.success(st))
            case .failure(let e):
                if e.code == 1003 || e.code == -600 || e.code == -609 || e.code == -1743 { self?.state = e.text }
                done(.failure(e))
            }
        }
    }

    /// 开始放映（已经在放映就不动）：这次运行里第一次放这个文件从第一页（不跳过的第一张）开始；
    /// 放过、停了以后再开始，接着停下的那页（直播中误停了，不用从头翻）。
    /// 停下的那页用放映中最后问到的页号：第七轮试过，停了以后 Keynote 的 current slide 有时是更早的一张（15 → 13、6 → 3）
    func start(_ done: @escaping (Result<String, KeynoteError>) -> Void) {
        let fromFirst = !(docID.map { playedIDs.contains($0) } ?? false)
        let body: String
        if fromFirst {
            body = """
                \(KeynoteRemote.shownSlideScript(last: false))
                start d from slide i of d
                return "已从第一页开始放映（第 " & i & " 张）"
                """
        } else if let id = docID, let n = lastSlide[id] {
            body = """
                set i to \(n)
                if i > (count of slides of d) then set i to (count of slides of d)
                start d from slide i of d
                return "已接着停下的那页开始放映（第 " & i & " 张）"
                """
        } else {
            body = """
                set i to slide number of current slide of d
                start d from (current slide of d)
                return "已从 Keynote 选中的那页开始放映（第 " & i & " 张）"
                """
        }
        run("""
            set d to \(doc)
            if playing then return "已经在放映"
            \(body)
            """) { [weak self] r in
            if case .success = r, let id = self?.docID { self?.playedIDs.insert(id) }
            done(r)
        }
    }

    func stop(_ done: @escaping (Result<String, KeynoteError>) -> Void) {
        run("""
            if not playing then return "本来就没在放映"
            stop \(doc)
            return "已停止放映"
            """, done)
    }

    enum Turn { case next, prev, first, last }

    /// 翻页：只在放映中（不在放映时 show next 会动编辑窗口里选中的幻灯片）
    func turn(_ t: Turn, _ done: @escaping (Result<String, KeynoteError>) -> Void) {
        let cmd: String
        switch t {
        case .next: cmd = "show next"
        case .prev: cmd = "show previous"
        case .first, .last:
            cmd = """
                set d to \(doc)
                \(KeynoteRemote.shownSlideScript(last: t == .last))
                show slide i of d
                """
        }
        run("""
            if not playing then error "Keynote 没在放映" number 1004
            \(cmd)
            return "ok"
            """, done)
    }

    /// 导出整份 PDF（不含跳过的页，和放映的页号对得上）。放映中导出会让翻页停顿，调用的地方只在没放映时自动做
    func exportPDF(to file: URL, _ done: @escaping (KeynoteError?) -> Void) {
        exporting = true
        try? FileManager.default.removeItem(at: file)
        run("""
            export \(doc) to (POSIX file \(KeynoteRemote.quote(file.path))) as PDF with properties {PDF image quality:Good, skipped slides:false}
            return "ok"
            """, timeout: 300) { [weak self] r in
            guard case .failure(let e) = r else {
                // 导出可能在后台才写完：在队列外等文件出现（最多 60 秒）
                DispatchQueue.global().async {
                    var waited = 0.0
                    while waited < 60, !FileManager.default.fileExists(atPath: file.path) {
                        Thread.sleep(forTimeInterval: 0.2)
                        waited += 0.2
                    }
                    let ok = FileManager.default.fileExists(atPath: file.path)
                    DispatchQueue.main.async {
                        self?.exporting = false
                        done(ok ? nil : KeynoteError(code: 0, message: "导出后 60 秒内没看到 PDF 文件"))
                    }
                }
                return
            }
            self?.exporting = false
            done(e)
        }
    }

    // MARK: 移到投影屏、全屏

    /// 投影屏上有没有铺满整块屏的 Keynote 窗口（CGWindowList，不需要权限）
    func coversScreen(_ screen: NSScreen) -> Bool {
        guard let pid = pid,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let f = screen.frame
        let want = CGRect(x: f.minX, y: primaryTop - f.maxY, width: f.width, height: f.height)   // CG 坐标：原点在主屏左上角
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int32) == pid, (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
            if abs(r.minX - want.minX) <= 2 && abs(r.minY - want.minY) <= 2
                && abs(r.width - want.width) <= 2 && abs(r.height - want.height) <= 2 { return true }
        }
        return false
    }

    /// 放映窗口移到投影屏（AppleScript；只在放映中：刚开始放映时最前面的窗口就是放映窗口）
    func moveToScreen(_ screen: NSScreen, _ done: @escaping (Result<String, KeynoteError>) -> Void) {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let f = screen.frame
        let l = Int(f.minX), t = Int(primaryTop - f.maxY), r = Int(f.maxX), b = Int(primaryTop - f.minY)
        run("""
            if not playing then error "Keynote 没在放映" number 1004
            set bounds of front window to {\(l), \(t), \(r), \(b)}
            return "ok"
            """, done)
    }

    /// 投影屏上的 Keynote 窗口设成全屏（辅助功能接口；没有权限时返回 nil 原因）。在队列里做：Keynote 卡住时不卡 Presenter
    func fullScreen(on screen: NSScreen, _ done: @escaping (Result<String, KeynoteError>) -> Void) {
        guard let pid = pid else { done(.failure(KeynoteError(code: -600, message: "Keynote 没开"))); return }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let f = screen.frame
        let target = CGRect(x: f.minX, y: primaryTop - f.maxY, width: f.width, height: f.height)
        queue.async {
            let r = KeynoteRemote.axFullScreen(pid: pid, target: target)
            DispatchQueue.main.async { done(r) }
        }
    }

    private static func axFullScreen(pid: pid_t, target: CGRect) -> Result<String, KeynoteError> {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
              let wins = v as? [AXUIElement] else {
            return .failure(KeynoteError(code: 0, message: "读不到 Keynote 的窗口"))
        }
        for w in wins {
            let r = CGRect(origin: axPoint(w, kAXPositionAttribute), size: axSize(w, kAXSizeAttribute))
            guard r.width > 400, target.contains(CGPoint(x: r.midX, y: r.midY)) else { continue }
            var fs: CFTypeRef?
            if AXUIElementCopyAttributeValue(w, "AXFullScreen" as CFString, &fs) == .success, (fs as? Bool) == true {
                return .success("已经是全屏")
            }
            let e = AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanTrue)
            return e == .success ? .success("已设成全屏") : .failure(KeynoteError(code: Int(e.rawValue), message: "设全屏失败（\(e.rawValue)）"))
        }
        return .failure(KeynoteError(code: 0, message: "投影屏上没找到 Keynote 的放映窗口"))
    }

    private static func axValue(_ el: AXUIElement, _ attr: String) -> AXValue? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let val = v,
              CFGetTypeID(val) == AXValueGetTypeID() else { return nil }
        return (val as! AXValue)
    }

    private static func axPoint(_ el: AXUIElement, _ attr: String) -> CGPoint {
        var p = CGPoint.zero
        if let v = axValue(el, attr) { AXValueGetValue(v, .cgPoint, &p) }
        return p
    }

    private static func axSize(_ el: AXUIElement, _ attr: String) -> CGSize {
        var s = CGSize.zero
        if let v = axValue(el, attr) { AXValueGetValue(v, .cgSize, &s) }
        return s
    }
}

/// Presenter 有没有“辅助功能”权限（自动全屏要用）。prompt = true 时系统会弹出询问（只在列表里还没有 Presenter 时）
func accessibilityTrusted(prompt: Bool) -> Bool {
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
    return AXIsProcessTrustedWithOptions(opts)
}
