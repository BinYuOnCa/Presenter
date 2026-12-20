// slides-spike — 第 0 步小实验：Google Slides 放映时，Presenter 能不能
//   ① 在投影屏下方盖一条字幕（盖在 Chrome 全屏放映的上面，鼠标点击穿透）
//   ② 焦点在 OBS（或别的程序）时，用全局快捷键给 Chrome 翻页
//   ③ 读出当前是哪一页、页面里有没有在播放的音视频
//   ④ 截图（以后给内建屏预览用）
//   ⑤ 把 Chrome 窗口放到投影屏并全屏
//
// 做法：用一个专用的 Chrome 配置文件、加本机远程调试端口启动 Chrome，
//       Presenter 经 Chrome DevTools Protocol（CDP）把按键直接送进放映的标签页。
//       不需要“辅助功能”权限。
//
// 这是用完就丢的测试程序：只验证可行性，不进 Presenter。验证通过后，
// 先把 presenter.swift 的公用部分拆成几个文件，再在 Presenter 里实现 Slides 模式。
//
// 编译：./build.sh       运行：./slides-spike [选项]（选项见 --help 或 README.md）

import Cocoa
import Carbon

// MARK: - 日志

let spikeDir: URL = {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    return exe.deletingLastPathComponent()
}()
let logURL = spikeDir.appendingPathComponent("slides-spike.log")

func log(_ message: String) {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    let line = "[\(f.string(from: Date()))] \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile()
        h.write(Data(line.utf8))
        try? h.close()
    } else {
        try? Data(line.utf8).write(to: logURL)
    }
}

func ms(since t: Date) -> Int { Int((Date().timeIntervalSince(t) * 1000).rounded()) }

// MARK: - 启动参数

struct Options {
    var port = 9222
    var chromeApp = "/Applications/Google Chrome.app"
    var profileDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SlidesSpike/chrome-profile").path
    var url: String?
    var launch = true
    var screenIndex: Int?          // nil = 自动：有第二块屏就用最后一块非主屏
    var heightPercent = 20.0
    var focusEmulation = true
    var refocus = true             // 发键前把焦点从视频 iframe 拿回放映
    var targetMatch: String?       // 只控制网址里含这段文字的标签页

    static let help = """
    用法：./slides-spike [选项]
      --url 网址              启动 Chrome 时打开这个网址（例如 Google Slides 的 /edit 或 /present 网址）
      --no-launch             不启动 Chrome，只连接已经开着调试端口的 Chrome
      --port 9222             调试端口（只在本机 127.0.0.1 上）
      --profile 文件夹        专用 Chrome 配置文件（默认 ~/Library/Application Support/SlidesSpike/chrome-profile）
      --chrome 路径           Chrome.app 的位置（默认 /Applications/Google Chrome.app）
      --screen N              字幕条放在第 N 块屏（0 = 主屏；默认：有外接屏就用外接屏）
      --height 20             字幕条占屏幕高度的百分比
      --no-focus-emulation    不让页面以为自己有焦点（对比测试用）
      --no-refocus            翻页前不把焦点从视频拿回放映（对比测试用）
      --target 文字           只控制网址里含这段文字的标签页
    快捷键（Control + Option + …）：
      → / ↓  下一页（CDP 真按键）      ← / ↑  上一页
      J      下一页（网页脚本模拟按键，对比方案 B）
      K      播放/暂停当前页的视频、音频（交替）
      T      字幕条 显示/隐藏          F      Chrome 窗口移到投影屏并全屏
      I      打印状态（标签页、当前页、音视频）
      P      截图（存到 shots/）        Esc    退出（Chrome 不关）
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
            case "--url": o.url = value()
            case "--no-launch": o.launch = false
            case "--port": o.port = Int(value()) ?? o.port
            case "--profile": o.profileDir = (value() as NSString).expandingTildeInPath
            case "--chrome": o.chromeApp = value()
            case "--screen": o.screenIndex = Int(value())
            case "--height": o.heightPercent = Double(value()) ?? o.heightPercent
            case "--no-focus-emulation": o.focusEmulation = false
            case "--no-refocus": o.refocus = false
            case "--target": o.targetMatch = value()
            case "-h", "--help": print(help); exit(0)
            default: log("❌ 不认识的参数：\(args[i])\n\(help)"); exit(2)
            }
            i += 1
        }
        return o
    }
}

// MARK: - CDP：一条 WebSocket 连接（一个标签页，或整个浏览器）

final class CDPSocket {
    typealias Reply = (Result<[String: Any], Error>) -> Void
    struct CDPError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let name: String
    let url: URL
    private let task: URLSessionWebSocketTask
    private var nextID = 1
    private var pending: [Int: Reply] = [:]
    private(set) var isOpen = true
    private var pingTimer: Timer?
    var onClose: (() -> Void)?

    init(name: String, url: URL, session: URLSession) {
        self.name = name
        self.url = url
        task = session.webSocketTask(with: url)
        // 默认最多 1 MB：截图（base64）超过就会断线（实测 “Message too long”）
        task.maximumMessageSize = 64 * 1024 * 1024
        task.resume()
        receive()
        // 每 10 秒 ping 一次：保持连接，也能及早发现 Chrome 关了
        pingTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.task.sendPing { err in
                guard let err = err else { return }
                DispatchQueue.main.async { self?.lost("ping 失败：\(err.localizedDescription)") }
            }
        }
    }

    deinit { pingTimer?.invalidate() }

    private func lost(_ why: String) {
        guard isOpen else { return }
        log("⚠️ CDP \(name) 连接断开：\(why)")
        isOpen = false
        pingTimer?.invalidate()
        task.cancel(with: .goingAway, reason: nil)
        failAll("连接断开")
        onClose?()
    }

    func send(_ method: String, _ params: [String: Any] = [:], timeout: TimeInterval = 5, reply: Reply? = nil) {
        guard isOpen else { reply?(.failure(CDPError(message: "\(name) 连接已断开"))); return }
        let id = nextID
        nextID += 1
        let msg: [String: Any] = ["id": id, "method": method, "params": params]
        guard let data = try? JSONSerialization.data(withJSONObject: msg),
              let text = String(data: data, encoding: .utf8) else {
            reply?(.failure(CDPError(message: "无法编码 \(method)")))
            return
        }
        if let reply = reply { pending[id] = reply }
        task.send(.string(text)) { [weak self] err in
            guard let err = err else { return }
            DispatchQueue.main.async { self?.finish(id, .failure(err)) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(id, .failure(CDPError(message: "\(method) 超过 \(Int(timeout)) 秒没有回应")))
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        pingTimer?.invalidate()
        task.cancel(with: .goingAway, reason: nil)
        failAll("连接已关闭")
    }

    private func finish(_ id: Int, _ result: Result<[String: Any], Error>) {
        guard let r = pending.removeValue(forKey: id) else { return }
        r(result)
    }

    private func failAll(_ why: String) {
        let all = pending
        pending.removeAll()
        for (_, r) in all { r(.failure(CDPError(message: why))) }
    }

    private func receive() {
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .failure(let err):
                    self.lost(err.localizedDescription
                              + "（如果是 403：Chrome 没带 --remote-allow-origins，请用本程序重新启动 Chrome）")
                case .success(let message):
                    var data: Data?
                    switch message {
                    case .string(let s): data = Data(s.utf8)
                    case .data(let d): data = d
                    @unknown default: break
                    }
                    if let d = data, let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                        self.handle(obj)
                    }
                    self.receive()
                }
            }
        }
    }

    private func handle(_ obj: [String: Any]) {
        if let id = obj["id"] as? Int {
            if let e = obj["error"] as? [String: Any] {
                finish(id, .failure(CDPError(message: "\(e["message"] ?? e)")))
            } else {
                finish(id, .success(obj["result"] as? [String: Any] ?? [:]))
            }
        } else if let method = obj["method"] as? String {
            // 只记几种对实验有意义的事件
            if ["Inspector.detached", "Inspector.targetCrashed"].contains(method) {
                log("⚠️ CDP \(name) 事件：\(method) \(obj["params"] ?? "")")
            }
        }
    }
}

// MARK: - CDP：找 Chrome、选标签页、发命令

final class ChromeControl {
    let opt: Options
    private let http: URLSession       // 读 /json/…：3 秒超时
    private let ws: URLSession         // CDP 连接：长时间没有消息也不能断
    private var page: CDPSocket?
    private var pageTargetID: String?
    private(set) var pageDesc = "（还没连上）"
    private var browser: CDPSocket?
    private var pollTimer: Timer?
    var onStatus: ((String) -> Void)?

    private var base: String { "http://127.0.0.1:\(opt.port)" }

    init(opt: Options) {
        self.opt = opt
        let hc = URLSessionConfiguration.ephemeral
        hc.timeoutIntervalForRequest = 3
        hc.connectionProxyDictionary = [:]   // 本机地址不走代理
        http = URLSession(configuration: hc, delegate: nil, delegateQueue: .main)
        // 第一版用同一个 3 秒超时的会话建 WebSocket，结果连接空闲 3 秒就被断开：
        // 翻页时会重连所以照样能用，但“移动窗口”用的浏览器连接断了就再也不会恢复
        let wc = URLSessionConfiguration.ephemeral
        wc.timeoutIntervalForRequest = 24 * 3600
        wc.timeoutIntervalForResource = 7 * 24 * 3600
        wc.connectionProxyDictionary = [:]
        ws = URLSession(configuration: wc, delegate: nil, delegateQueue: .main)
    }

    // 读 http://127.0.0.1:端口/json/…
    private func getJSON(_ path: String, _ done: @escaping (Any?) -> Void) {
        guard let u = URL(string: base + path) else { done(nil); return }
        http.dataTask(with: u) { data, _, _ in
            let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            DispatchQueue.main.async { done(obj) }
        }.resume()
    }

    func start() {
        getJSON("/json/version") { [weak self] obj in
            guard let self = self else { return }
            if let v = obj as? [String: Any] {
                log("✅ 已有 Chrome 开着调试端口 \(self.opt.port)：\(v["Browser"] ?? "?")；直接连接"
                    + (self.opt.url != nil ? "（--url 的网址没有打开的话，会开一个新标签页）" : ""))
                self.connected(version: v)
                self.openURLIfMissing()
            } else if self.opt.launch {
                self.launchChrome()
            } else {
                log("❌ 端口 \(self.opt.port) 上没有 Chrome（用了 --no-launch）。去掉 --no-launch 让本程序启动 Chrome")
            }
        }
    }

    private func launchChrome() {
        guard FileManager.default.fileExists(atPath: opt.chromeApp) else {
            log("❌ 找不到 Chrome：\(opt.chromeApp)（用 --chrome 指定）")
            return
        }
        try? FileManager.default.createDirectory(atPath: opt.profileDir, withIntermediateDirectories: true)
        // open -n：即使平时的 Chrome 开着，也另起一个（配置文件不同，两边互不影响）
        var args = ["-na", opt.chromeApp, "--args",
                    "--user-data-dir=\(opt.profileDir)",
                    "--remote-debugging-port=\(opt.port)",
                    "--remote-allow-origins=http://127.0.0.1:\(opt.port)",
                    "--no-first-run", "--no-default-browser-check",
                    // 实测：⌃⌥K 发 playVideo 给 YouTube 播放器没反应——Chrome 的自动播放规则要求“用户点过”那个 iframe。
                    // 专用 Chrome 只放映，所以关掉这条规则（Slides 的“自动播放”视频也靠它）
                    "--autoplay-policy=no-user-gesture-required"]
        if let u = opt.url { args.append(u) }
        log("▶ 启动专用 Chrome：open \(args.joined(separator: " "))")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = args
        do { try p.run() } catch {
            log("❌ 启动 Chrome 失败：\(error.localizedDescription)")
            return
        }
        waitForPort(started: Date())
    }

    private func waitForPort(started: Date) {
        getJSON("/json/version") { [weak self] obj in
            guard let self = self else { return }
            if let v = obj as? [String: Any] {
                log("✅ Chrome 调试端口就绪（\(ms(since: started)) ms）：\(v["Browser"] ?? "?")")
                self.connected(version: v)
            } else if Date().timeIntervalSince(started) > 30 {
                log("❌ 30 秒内 Chrome 调试端口没有出现。可能已有同一配置文件的 Chrome 开着但没带调试端口：先退出它再试")
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.waitForPort(started: started) }
            }
        }
    }

    private func connected(version: [String: Any]) {
        connectBrowser(version)
        refreshTarget(reason: "启动")
        // 每 2 秒看一次标签页：开始放映、换了标签页时自动换到新的那个
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshTarget(reason: nil)
        }
    }

    private func connectBrowser(_ version: [String: Any]) {
        guard let s = version["webSocketDebuggerUrl"] as? String, let u = URL(string: s) else {
            log("⚠️ /json/version 里没有浏览器的连接地址")
            return
        }
        browser?.close()
        browser = CDPSocket(name: "browser", url: u, session: ws)
        log("🔗 已连接浏览器（移动窗口、全屏用）")
    }

    /// 浏览器连接断了就重新连（Chrome 重开过时地址会变，所以重新读 /json/version）
    private func withBrowser(_ what: String, _ body: @escaping (CDPSocket) -> Void) {
        if let b = browser, b.isOpen { body(b); return }
        getJSON("/json/version") { [weak self] obj in
            guard let self = self else { return }
            guard let v = obj as? [String: Any] else {
                log("❌ \(what)：端口 \(self.opt.port) 上没有 Chrome（专用 Chrome 关了？重新运行本程序会再开）")
                return
            }
            self.connectBrowser(v)
            if let b = self.browser { body(b) }
        }
    }

    /// 选要控制的标签页：Google Slides 优先，其中网址含 /present 的优先
    private func pickTarget(_ list: [[String: Any]]) -> [String: Any]? {
        let pages = list.filter { ($0["type"] as? String) == "page" }
        func url(_ t: [String: Any]) -> String { t["url"] as? String ?? "" }
        if let m = opt.targetMatch { return pages.first { url($0).contains(m) } }
        let slides = pages.filter { url($0).contains("docs.google.com/presentation") }
        return slides.first { url($0).contains("/present") } ?? slides.first ?? pages.first
    }

    /// Chrome 开着但一个窗口都没有（Mac 上关掉最后一个窗口，Chrome 还在后台运行，调试端口照样有回应）：
    /// 开一个新窗口，有 --url 就打开它
    private func openWindow(_ done: @escaping () -> Void) {
        let url = opt.url ?? "about:blank"
        log("🪟 专用 Chrome 开着但没有窗口（关掉窗口后 Chrome 仍在后台运行）。开一个新窗口：\(url)"
            + (opt.url == nil ? "（没给 --url，请在新窗口里打开 Slides）" : ""))
        withBrowser("开新窗口") { b in
            b.send("Target.createTarget", ["url": url, "newWindow": true]) { r in
                if case .failure(let e) = r { log("❌ 开新窗口失败：\(e.localizedDescription)") }
                done()
            }
        }
    }

    /// 连上已经开着的 Chrome 时：--url 的那份 Slides 没开着，就开一个新标签页
    private func openURLIfMissing() {
        guard let url = opt.url else { return }
        // 只比较 /presentation/d/文件ID 这一段（网址后面的 ?slide=、#slide= 会变）
        let key = url.range(of: #"/presentation/d/[^/?#]+"#, options: .regularExpression).map { String(url[$0]) } ?? url
        getJSON("/json/list") { [weak self] obj in
            guard let self = self, let list = obj as? [[String: Any]] else { return }
            let pages = list.filter { ($0["type"] as? String) == "page" }
            if pages.isEmpty { return }   // 没有窗口的情况由 refreshTarget 开新窗口
            if pages.contains(where: { ($0["url"] as? String ?? "").contains(key) }) { return }
            log("🗂 --url 的 Slides 没开着，开一个新标签页")
            self.withBrowser("开新标签页") { b in
                b.send("Target.createTarget", ["url": url]) { r in
                    if case .failure(let e) = r { log("❌ 开新标签页失败：\(e.localizedDescription)") }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refreshTarget(reason: "打开 --url") }
                }
            }
        }
    }

    func refreshTarget(reason: String?, allowOpen: Bool = true, _ done: (() -> Void)? = nil) {
        getJSON("/json/list") { [weak self] obj in
            guard let self = self else { return }
            guard let list = obj as? [[String: Any]] else {
                if reason != nil { log("⚠️ 读不到标签页列表（Chrome 还开着吗？）") }
                self.onStatus?("Chrome 未连接")
                done?()
                return
            }
            guard let t = self.pickTarget(list), let id = t["id"] as? String,
                  let ws = t["webSocketDebuggerUrl"] as? String, let u = URL(string: ws) else {
                let pages = list.filter { ($0["type"] as? String) == "page" }.count
                // 只在启动和按快捷键时自动开窗口；每 2 秒的检查不开，免得用户关掉窗口后又被打开
                if let r = reason, allowOpen, pages == 0 {
                    self.openWindow {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            self.refreshTarget(reason: r, allowOpen: false, done)
                        }
                    }
                    return
                }
                if reason != nil { log("⚠️ 没有可控制的标签页（\(list.count) 个目标，其中 \(pages) 个网页）") }
                done?()
                return
            }
            let desc = "\(t["title"] ?? "")｜\(t["url"] ?? "")"
            if id == self.pageTargetID, self.page?.isOpen == true {
                self.pageDesc = desc
                done?()
                return
            }
            self.page?.close()
            self.pageTargetID = id
            self.pageDesc = desc
            let s = CDPSocket(name: "page", url: u, session: self.ws)
            s.onClose = { [weak self] in self?.pageTargetID = nil }
            self.page = s
            log("🔗 控制标签页（\(reason ?? "标签页变了")）：\(desc)")
            self.onStatus?("已连接")
            if self.opt.focusEmulation {
                s.send("Emulation.setFocusEmulationEnabled", ["enabled": true]) { r in
                    if case .failure(let e) = r { log("⚠️ 焦点模拟没打开：\(e.localizedDescription)") }
                }
            }
            done?()
        }
    }

    // MARK: 动作

    private func withPage(_ what: String, _ body: @escaping (CDPSocket) -> Void) {
        if let p = page, p.isOpen { body(p); return }
        refreshTarget(reason: what) { [weak self] in
            if let p = self?.page, p.isOpen { body(p) } else { log("❌ \(what)：没有连上 Chrome 标签页") }
        }
    }

    /// 方案 A：CDP 真按键（Chrome 当成用户按的键）
    func sendKey(next: Bool, done: @escaping (Bool, Int) -> Void) {
        let t0 = Date()
        let key = next ? "ArrowRight" : "ArrowLeft"
        let (win, mac) = next ? (39, 124) : (37, 123)
        withPage(next ? "下一页" : "上一页") { [weak self] p in
            let base: [String: Any] = ["key": key, "code": key, "windowsVirtualKeyCode": win, "nativeVirtualKeyCode": mac]
            var down = base; down["type"] = "rawKeyDown"
            var up = base; up["type"] = "keyUp"
            let press = {
                p.send("Input.dispatchKeyEvent", down) { r in
                    switch r {
                    case .success:
                        p.send("Input.dispatchKeyEvent", up)
                        done(true, ms(since: t0))
                    case .failure(let e):
                        log("❌ 发送 \(key) 失败：\(e.localizedDescription)")
                        done(false, ms(since: t0))
                    }
                }
            }
            guard let self = self, self.opt.refocus else { press(); return }
            self.refocusSlideshow(p) { press() }
        }
    }

    /// 实测：视频播放过（鼠标点过或 ⌃⌥K）以后，键盘焦点在放映里的 YouTube iframe 上，它不认方向键（disablekb=1），
    /// 方向键就到不了放映：投影不翻页，地址栏里的页码却在变。所以发键前先把焦点拿回放映 iframe（视频照样播放）
    private func refocusSlideshow(_ p: CDPSocket, _ then: @escaping () -> Void) {
        let js = """
        (() => {
          const f = [...document.querySelectorAll('iframe')].find(f => /\\/(local)?present/.test(f.src || ''));
          if (!f) return '';
          let inner = '';
          try {
            const a = f.contentDocument.activeElement;
            if (a && a.tagName === 'IFRAME') { inner = (a.src || '').replace(/^https?:\\/\\/([^/]+).*$/, '$1'); a.blur(); }
          } catch (e) {}
          if (document.activeElement !== f || inner) f.contentWindow.focus();
          return inner;
        })()
        """
        p.send("Runtime.evaluate", ["expression": js, "returnByValue": true], timeout: 1) { r in
            if case .success(let res) = r, let v = (res["result"] as? [String: Any])?["value"] as? String, !v.isEmpty {
                log("🎯 焦点原来在放映里的 iframe（\(v)），已拿回放映")
            }
            then()   // 出错或超时也照样发键
        }
    }

    /// 方案 B：网页脚本模拟按键（isTrusted = false，Slides 可能不认）。只做对比
    func sendSyntheticNext() {
        let js = """
        (() => {
          let d = document, el = d.activeElement;
          while (el && el.tagName === 'IFRAME') {
            try { d = el.contentDocument; el = d.activeElement; } catch (e) { break; }
          }
          el = el || d.body;
          const o = {key: 'ArrowRight', code: 'ArrowRight', bubbles: true, cancelable: true};
          el.dispatchEvent(new KeyboardEvent('keydown', o));
          el.dispatchEvent(new KeyboardEvent('keyup', o));
          return el.tagName + (el.className ? '.' + String(el.className).slice(0, 60) : '');
        })()
        """
        currentSlide { [weak self] before in
            self?.evaluate(js, what: "方案 B 下一页") { v in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self?.currentSlide { after in
                        log("方案 B：模拟按键送到 \(v ?? "?")；之前 \(before ?? "?") → 之后 \(after ?? "?")"
                            + "（\(before == after ? "没有翻页" : "翻页了")）")
                    }
                }
            }
        }
    }

    /// 播放/暂停当前页的视频、音频。
    /// 实测：Slides 里的 Drive 视频是 youtube.googleapis.com/embed 的 iframe（另一个网域，读不到里面），
    /// 但它带 enablejsapi=1，可以用 YouTube 播放器的 postMessage 命令控制；同网域的 audio/video 直接 play()
    func playMedia(play: Bool) {
        let cmd = play ? "playVideo" : "pauseVideo"
        let js = """
        (() => {
          const found = [];
          const onScreen = el => {
            const r = el.getBoundingClientRect();
            return r.width > 20 && r.height > 20 && r.right > 0 && r.bottom > 0
                   && r.left < innerWidth && r.top < innerHeight && getComputedStyle(el).visibility !== 'hidden';
          };
          const play = \(play ? "true" : "false");
          const videos = [], audios = [];
          const visit = (d, path) => {
            d.querySelectorAll('iframe').forEach((f, i) => {
              const p = path + '/' + i, src = f.src || '';
              if (/youtube(-nocookie)?(\\.googleapis)?\\.com\\/embed/.test(src)) videos.push({f, p, vis: onScreen(f)});
              try { if (f.contentDocument) visit(f.contentDocument, p); } catch (e) {}
            });
            d.querySelectorAll('audio,video').forEach((m, i) => audios.push({m, p: m.tagName + path + '#' + i}));
          };
          visit(document, '');
          const visibleVideo = videos.some(v => v.vis);
          videos.forEach(v => {
            found.push('YouTube' + v.p + (v.vis ? '（在画面上，已发 \(cmd)）' : '（不在画面上，跳过）'));
            if (v.vis) v.f.contentWindow.postMessage(JSON.stringify({event: 'command', func: '\(cmd)', args: []}), '*');
          });
          // 实测：audio 元素去过那页以后一直留在页面里，看不出属于哪一页。
          // 画面上有视频时只管视频（免得在视频页把别页的音频放出来）；暂停时全部暂停
          audios.forEach(a => {
            const what = a.p + ' ' + (a.m.currentSrc || '').slice(0, 60);
            if (!play) { a.m.pause(); found.push(what + '（pause）'); }
            else if (visibleVideo) { found.push(what + '（画面上有视频，不放）'); }
            else { a.m.play().then(() => {}, e => console.log('play failed', e)); found.push(what + '（play）'); }
          });
          return found.length ? found.join('；') : '这一页没找到视频或音频';
        })()
        """
        evaluate(js, what: play ? "播放" : "暂停", userGesture: true) { v in
            log("\(play ? "▶ 播放" : "⏸ 暂停")：\(v ?? "?")")
        }
    }

    func evaluate(_ js: String, what: String, userGesture: Bool = false, _ done: @escaping (String?) -> Void) {
        withPage(what) { p in
            p.send("Runtime.evaluate", ["expression": js, "returnByValue": true, "userGesture": userGesture]) { r in
                switch r {
                case .success(let res):
                    if let ex = res["exceptionDetails"] { log("⚠️ \(what) 脚本出错：\(ex)") }
                    let v = (res["result"] as? [String: Any])?["value"]
                    done(v.map { "\($0)" })
                case .failure(let e):
                    log("❌ \(what)：\(e.localizedDescription)")
                    done(nil)
                }
            }
        }
    }

    /// 当前页的标识：顶层和同源 iframe 里含 slide= 的网址
    func currentSlide(_ done: @escaping (String?) -> Void) {
        let js = """
        (() => {
          // 第一次实测：地址栏的 #slide= 会慢半拍，放映 iframe 里的才是当前页，所以两个都列出来
          const ids = h => [...h.matchAll(/slide=([^&#]+)/g)].map(m => m[1]);
          const out = ['地址栏=' + (ids(location.hash).pop() || '-')];
          document.querySelectorAll('iframe').forEach((f, i) => {
            try {
              const v = ids(f.contentWindow.location.href).pop();
              if (v) out.push('放映iframe' + i + '=' + v);
            } catch (e) {}
          });
          return out.join(' ');
        })()
        """
        evaluate(js, what: "读当前页", done)
    }

    func printInfo() {
        getJSON("/json/list") { [weak self] obj in
            guard let self = self else { return }
            let list = obj as? [[String: Any]] ?? []
            log("—— 状态 ——  控制中：\(self.pageDesc)")
            for t in list {
                log("   目标 \(t["type"] ?? "?")：\(t["title"] ?? "")｜\(t["url"] ?? "")")
            }
            let js = """
            (() => {
              const r = {url: location.href, title: document.title, hasFocus: document.hasFocus(),
                         visibility: document.visibilityState, fullscreen: !!document.fullscreenElement,
                         media: [], frames: []};
              const scan = (d, path) => {
                d.querySelectorAll('video,audio').forEach(m => r.media.push(
                  {path, tag: m.tagName, paused: m.paused, muted: m.muted, t: Math.round(m.currentTime),
                   src: (m.currentSrc || '').slice(0, 80)}));
                d.querySelectorAll('iframe').forEach((f, i) => {
                  let same = false;
                  try { if (f.contentDocument) { same = true; scan(f.contentDocument, path + '/' + i); } } catch (e) {}
                  if (r.frames.length < 15) r.frames.push({path: path + '/' + i, same, src: (f.src || '').slice(0, 100)});
                });
              };
              scan(document, '');
              return JSON.stringify(r, null, 1);
            })()
            """
            self.evaluate(js, what: "状态") { v in log("   页面：\(v ?? "（读不到）")") }
        }
    }

    func screenshot() {
        let t0 = Date()
        withPage("截图") { p in
            // JPEG 比 PNG 小很多（预览用够了）；同时把连接的消息上限调到了 64 MB
            p.send("Page.captureScreenshot", ["format": "jpeg", "quality": 80], timeout: 10) { r in
                switch r {
                case .success(let res):
                    guard let b64 = res["data"] as? String, let data = Data(base64Encoded: b64) else {
                        log("❌ 截图：没有数据")
                        return
                    }
                    let dir = spikeDir.appendingPathComponent("shots")
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let f = DateFormatter()
                    f.dateFormat = "HHmmss"
                    let url = dir.appendingPathComponent("shot-\(f.string(from: Date())).jpg")
                    do {
                        try data.write(to: url)
                        log("📸 截图 \(data.count / 1024) KB，\(ms(since: t0)) ms：\(url.path)")
                    } catch {
                        log("❌ 截图存不进去：\(error.localizedDescription)")
                    }
                case .failure(let e):
                    log("❌ 截图失败：\(e.localizedDescription)")
                }
            }
        }
    }

    /// Chrome 窗口移到指定屏幕并全屏（窗口全屏；放映还是要在 Slides 里点“幻灯片放映”）
    func moveToScreen(_ screen: NSScreen) {
        // 先确保有标签页（用来找它所在的窗口），再确保有浏览器连接
        withPage("移动窗口") { [weak self] _ in
            guard let self = self, let id = self.pageTargetID else { return }
            self.withBrowser("移动窗口") { b in self.moveWindow(of: id, to: screen, via: b) }
        }
    }

    private func moveWindow(of id: String, to screen: NSScreen, via b: CDPSocket) {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let f = screen.frame
        // Chrome 的屏幕坐标：主屏左上角为原点，向下为正
        let bounds: [String: Any] = ["left": Int(f.minX), "top": Int(primaryTop - f.maxY),
                                     "width": Int(f.width), "height": Int(f.height)]
        b.send("Browser.getWindowForTarget", ["targetId": id]) { r in
            guard case .success(let res) = r, let wid = res["windowId"] as? Int else {
                if case .failure(let e) = r { log("❌ 找不到 Chrome 窗口：\(e.localizedDescription)") }
                return
            }
            log("▶ Chrome 窗口 \(wid) 当前：\(res["bounds"] ?? "?")，移到 \(bounds) 再全屏")
            let wasFullscreen = ((res["bounds"] as? [String: Any])?["windowState"] as? String) == "fullscreen"
            b.send("Browser.setWindowBounds", ["windowId": wid, "bounds": ["windowState": "normal"]]) { _ in
                // 从全屏退出有动画，等它做完再移动
                DispatchQueue.main.asyncAfter(deadline: .now() + (wasFullscreen ? 1.5 : 0)) {
                    b.send("Browser.setWindowBounds", ["windowId": wid, "bounds": bounds]) { r2 in
                        if case .failure(let e) = r2 { log("❌ 移动窗口失败：\(e.localizedDescription)"); return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            b.send("Browser.setWindowBounds", ["windowId": wid, "bounds": ["windowState": "fullscreen"]]) { r3 in
                                switch r3 {
                                case .success: log("✅ Chrome 窗口已移到投影屏并全屏")
                                case .failure(let e): log("❌ 全屏失败：\(e.localizedDescription)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 字幕条：投影屏下方、不抢焦点、鼠标穿透、盖在全屏程序上面

final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class CaptionStrip {
    private let panel: StripPanel
    private let line1 = NSTextField(labelWithString: "")
    private let line2 = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var tick = 0
    var lastAction = "—"
    let heightPercent: Double
    let screenIndex: Int?

    init(heightPercent: Double, screenIndex: Int?) {
        self.heightPercent = heightPercent
        self.screenIndex = screenIndex
        panel = StripPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 160),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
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
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }

    func toggle() { isVisible ? hide() : show() }

    func layout() {
        let f = screen.frame
        let h = (f.height * CGFloat(heightPercent) / 100).rounded()
        panel.setFrame(NSRect(x: f.minX, y: f.minY, width: f.width, height: h), display: true)
        let margin = (f.width * 0.08).rounded()
        let w = f.width - margin * 2
        line2.frame = NSRect(x: margin, y: h * 0.14, width: w, height: 52)
        line1.frame = NSRect(x: margin, y: h * 0.14 + 58, width: w, height: 40)
        log("字幕条：屏幕 \(NSScreen.screens.firstIndex(of: screen) ?? -1)（\(Int(f.width))×\(Int(f.height))），高 \(Int(h))")
    }

    func update() {
        tick += 1
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        line1.stringValue = "测试字幕 \(f.string(from: Date())) · 最近：\(lastAction)"
        line2.stringValue = "Test caption #\(tick) — this bar should stay on top of the slideshow"
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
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
        let hk = EventHotKeyID(signature: OSType(0x5350_494B), id: id)  // 'SPIK'
        let st = RegisterEventHotKey(UInt32(keyCode), UInt32(controlKey | optionKey), hk, GetApplicationEventTarget(), 0, &ref)
        if st == 0, let r = ref {
            refs.append(r)
        } else {
            log("⚠️ 快捷键 ⌃⌥\(name) 注册失败（\(st)）：被别的程序占用了？Presenter 开着的话先退出")
        }
    }
}

// MARK: - 程序

enum Action: UInt32 { case next = 1, prev, synthetic, toggle, fullscreen, info, shot, quit, media }

final class App: NSObject, NSApplicationDelegate {
    let opt: Options
    let chrome: ChromeControl
    let strip: CaptionStrip
    var hotKeys: HotKeys?
    var sent = 0, failed = 0, totalMs = 0
    var mediaPlaying = false   // ⌃⌥K 播放/暂停交替；翻页后重新从“播放”开始

    init(opt: Options) {
        self.opt = opt
        chrome = ChromeControl(opt: opt)
        strip = CaptionStrip(heightPercent: opt.heightPercent, screenIndex: opt.screenIndex)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        log("===== slides-spike 启动：macOS \(ProcessInfo.processInfo.operatingSystemVersionString)，\(NSScreen.screens.count) 块屏 =====")
        for (i, s) in NSScreen.screens.enumerated() {
            log("   屏幕 \(i)：\(s.localizedName) \(Int(s.frame.width))×\(Int(s.frame.height)) @ (\(Int(s.frame.minX)),\(Int(s.frame.minY)))")
        }
        let hk = HotKeys()
        let keys: [(Int, Action, String)] = [
            (kVK_RightArrow, .next, "→"), (kVK_DownArrow, .next, "↓"),
            (kVK_LeftArrow, .prev, "←"), (kVK_UpArrow, .prev, "↑"),
            (kVK_ANSI_J, .synthetic, "J"), (kVK_ANSI_T, .toggle, "T"), (kVK_ANSI_F, .fullscreen, "F"),
            (kVK_ANSI_I, .info, "I"), (kVK_ANSI_P, .shot, "P"), (kVK_ANSI_K, .media, "K"), (kVK_Escape, .quit, "Esc"),
        ]
        for (i, k) in keys.enumerated() {
            hk.register(k.0, id: k.1.rawValue * 100 + UInt32(i), name: k.2)
        }
        hotKeys = hk
        hotKeyHandler = { [weak self] id in
            guard let a = Action(rawValue: id / 100) else { return }
            self?.perform(a)
        }
        chrome.onStatus = { [weak self] s in self?.strip.lastAction = s }
        strip.show()
        chrome.start()
        log("快捷键：⌃⌥→/← 翻页 · J 方案 B · K 播放/暂停视频音频 · T 字幕条 · F 移到投影屏全屏 · I 状态 · P 截图 · Esc 退出")
    }

    func perform(_ a: Action) {
        switch a {
        case .next, .prev:
            let next = a == .next
            mediaPlaying = false
            let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
            chrome.sendKey(next: next) { [weak self] ok, t in
                guard let self = self else { return }
                if ok { self.sent += 1; self.totalMs += t } else { self.failed += 1 }
                let label = next ? "下一页" : "上一页"
                self.strip.lastAction = "\(label) \(ok ? "✓" : "✗") \(t) ms"
                // 稍等一下再读当前页，看网址里的页码有没有变
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.chrome.currentSlide { s in
                        log("\(label) \(ok ? "已发送" : "失败")（\(t) ms，焦点在：\(front)）→ 现在：\(s ?? "?")")
                    }
                }
            }
        case .media:
            mediaPlaying.toggle()
            chrome.playMedia(play: mediaPlaying)
        case .synthetic:
            chrome.sendSyntheticNext()
        case .toggle:
            strip.toggle()
            log("字幕条：\(strip.isVisible ? "显示" : "隐藏")")
        case .fullscreen:
            chrome.moveToScreen(strip.screen)
        case .info:
            log("焦点在：\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")；字幕条\(strip.isVisible ? "显示中" : "隐藏")")
            chrome.printInfo()
        case .shot:
            chrome.screenshot()
        case .quit:
            let avg = sent > 0 ? totalMs / sent : 0
            log("===== 退出：翻页发送成功 \(sent) 次（平均 \(avg) ms），失败 \(failed) 次。Chrome 保持打开 =====")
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
