import Cocoa

// MARK: - Google Slides 模式：控制专用 Chrome（Chrome 远程调试协议 CDP）
//
// 做法都在第 0 步的实验（tools/slides-spike，结果见那里的 README）里验证过：
// · 用专用配置文件另开一个 Chrome，带调试端口（只在本机 127.0.0.1），和平时用的 Chrome 互不影响；登录 Google 一次以后记住
// · 翻页：Input.dispatchKeyEvent 发方向键，焦点在 OBS、终端等其他程序时也能翻（实测 2–40 ms）
// · 视频播放过以后，键盘焦点在放映里的 YouTube iframe 上，方向键到不了放映：发键前先把焦点拿回放映
// · 移到投影屏并全屏：Browser.setWindowBounds

private func msSince(_ t: Date) -> Int { Int((Date().timeIntervalSince(t) * 1000).rounded()) }

/// Slides 网址里的文件 ID（…/presentation/d/文件ID/…）；不是 Slides 文件网址（或是“发布到网络”的 /d/e/…）返回 nil
func slidesDeckID(_ url: String) -> String? {
    guard let r = url.range(of: #"/presentation/(u/[0-9]+/)?d/[^/?#]+"#, options: .regularExpression),
          let id = url[r].split(separator: "/").last.map(String.init), id != "e" else { return nil }
    return id
}

/// 编辑网址换成放映网址：…/presentation/d/文件ID/edit#slide=… → …/presentation/d/文件ID/present（从第一页开始）。
/// 不是 Slides 文件网址的原样返回
func slidesPresentURL(_ url: String) -> String {
    guard slidesDeckID(url) != nil,
          let r = url.range(of: #"^https?://[^/]+/presentation/(u/[0-9]+/)?d/[^/?#]+"#, options: .regularExpression) else { return url }
    return String(url[r]) + "/present"
}

/// 标签页标题去掉后面的“ - Google Slides”（各种语言）；还没载入完（标题是网址）等不像标题的返回 nil
func slidesTitle(fromTab title: String) -> String? {
    var s = title.trimmingCharacters(in: .whitespaces)
    if let r = s.range(of: #"\s+[-–—]\s+Google\s+\S+$"#, options: .regularExpression) { s.removeSubrange(r) }
    s = s.trimmingCharacters(in: .whitespaces)
    if s.isEmpty || s.contains("docs.google.com") || s.hasPrefix("http") || s.lowercased().hasPrefix("google ") { return nil }
    return s
}

/// 发给 Slides 的键
enum SlidesKey {
    case next, prev, first, last

    var title: String {
        switch self {
        case .next: return "下一页"
        case .prev: return "上一页"
        case .first: return "第一页"
        case .last: return "最后一页"
        }
    }

    /// CDP 按键参数：key/code、Windows 虚拟键码、Mac 键码
    var params: [String: Any] {
        let (key, win, mac): (String, Int, Int)
        switch self {
        case .next: (key, win, mac) = ("ArrowRight", 39, 124)
        case .prev: (key, win, mac) = ("ArrowLeft", 37, 123)
        case .first: (key, win, mac) = ("Home", 36, 115)
        case .last: (key, win, mac) = ("End", 35, 119)
        }
        return ["key": key, "code": key, "windowsVirtualKeyCode": win, "nativeVirtualKeyCode": mac]
    }
}

// MARK: CDP：一条 WebSocket 连接（一个标签页，或整个浏览器）

final class CDPSocket {
    typealias Reply = (Result<[String: Any], Error>) -> Void
    struct CDPError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let name: String
    private let task: URLSessionWebSocketTask
    private var nextID = 1
    private var pending: [Int: Reply] = [:]
    private(set) var isOpen = true
    private var pingTimer: Timer?
    var onClose: (() -> Void)?

    init(name: String, url: URL, session: URLSession) {
        self.name = name
        task = session.webSocketTask(with: url)
        // 默认最多 1 MB，超过就断线（实验里截图时遇到过 “Message too long”）
        task.maximumMessageSize = 64 * 1024 * 1024
        task.resume()
        receive()
        // 每 10 秒 ping 一次：保持连接，也能及早发现 Chrome 关了。放进 .common，菜单打开时照样运行
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            self?.task.sendPing { err in
                guard let err = err else { return }
                DispatchQueue.main.async { self?.lost("ping 失败：\(err.localizedDescription)") }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        pingTimer = t
    }

    deinit { pingTimer?.invalidate() }

    private func lost(_ why: String) {
        guard isOpen else { return }
        writeLog("⚠️ Slides：和 Chrome 的连接（\(name)）断开：\(why)")
        isOpen = false
        pingTimer?.invalidate()
        task.cancel(with: .goingAway, reason: nil)
        failAll("连接断开")
        onClose?()
    }

    func send(_ method: String, _ params: [String: Any] = [:], timeout: TimeInterval = 5, reply: Reply? = nil) {
        guard isOpen else { reply?(.failure(CDPError(message: "和 Chrome 的连接已断开"))); return }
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
            self?.finish(id, .failure(CDPError(message: "Chrome 超过 \(Int(timeout)) 秒没有回应（\(method)）")))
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
                    // 握手被拒（403）多半是 Chrome 不是 Presenter 打开的（没带 --remote-allow-origins）；正常关掉 Chrome 不加这句
                    var why = err.localizedDescription
                    if (err as NSError).code == NSURLErrorBadServerResponse || why.contains("403") {
                        why += "（Chrome 拒绝连接：可能不是 Presenter 打开的 Chrome，没带 --remote-allow-origins。退出专用 Chrome 后点菜单“重新连接 Chrome”）"
                    }
                    self.lost(why)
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
        } else if let method = obj["method"] as? String,
                  ["Inspector.detached", "Inspector.targetCrashed"].contains(method) {
            writeLog("⚠️ Slides：Chrome 通知 \(method) \(obj["params"] ?? "")")
        }
    }
}

// MARK: 专用 Chrome：启动或连上、选标签页、翻页、移到投影屏

final class SlidesChrome {
    struct Settings {
        var chromeApp: String       // Google Chrome.app 的位置
        var profileDir: String      // 专用配置文件夹
        var port: Int               // 远程调试端口
    }

    let settings: Settings
    /// 要控制的那份 Slides；nil = 没指定，控制 Chrome 里开着的 Slides
    private(set) var url: String?
    private let http: URLSession       // 读 /json/…：3 秒超时
    private let ws: URLSession         // CDP 连接：长时间没有消息也不能断
    private var page: CDPSocket?
    private var pageTargetID: String?
    private var browser: CDPSocket?
    private var pollTimer: Timer?
    private var titles: [String: String] = [:]   // 文件 ID → 第一次读到的标题（字幕记录的文件名用，中途不变）
    private(set) var state = "还没启动"          // 没连上时给人看的原因
    private(set) var tabTitle = ""
    private(set) var tabURL = ""
    /// 连上（或换了）要控制的标签页
    var onConnected: (() -> Void)?

    var connected: Bool { page?.isOpen == true }
    var deckID: String? { slidesDeckID(tabURL) }
    /// 正在控制的 Slides 的标题（不是 Slides 时 nil）
    var deckTitle: String? { deckID.flatMap { titles[$0] } }

    private var base: String { "http://127.0.0.1:\(settings.port)" }

    init(settings: Settings) {
        self.settings = settings
        let hc = URLSessionConfiguration.ephemeral
        hc.timeoutIntervalForRequest = 3
        hc.connectionProxyDictionary = [:]   // 本机地址不走代理
        http = URLSession(configuration: hc, delegate: nil, delegateQueue: .main)
        // 实验第一版用同一个 3 秒超时的会话建 WebSocket，连接空闲 3 秒就被断开，所以分开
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

    /// 启动：端口上已有 Chrome 就连上（要的 Slides 没开着就开一个标签页），没有就打开专用 Chrome。
    /// “重新连接”也用它（Chrome 关了就重新打开）
    func start(url: String?) {
        self.url = url
        pollTimer?.invalidate()
        pollTimer = nil
        page?.close()           // 重新连接：标签页也重新连
        pageTargetID = nil
        state = "正在找 Chrome…"
        getJSON("/json/version") { [weak self] obj in
            guard let self = self else { return }
            if let v = obj as? [String: Any] {
                writeLog("Slides：已有 Chrome 开着调试端口 \(self.settings.port)（\(v["Browser"] ?? "?")），直接连接")
                self.connected(version: v)
                self.openURLIfMissing(activate: false)
            } else {
                self.launchChrome()
            }
        }
    }

    /// 退出 Presenter 时：断开连接（Chrome 保持打开，放映不受影响）
    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        page?.close()
        browser?.close()
    }

    /// 换一份 Slides：已经开着就切到那个标签页，没开就开一个新标签页
    func open(url: String) {
        self.url = url
        openURLIfMissing(activate: true)
    }

    private func launchChrome() {
        guard FileManager.default.fileExists(atPath: settings.chromeApp) else {
            state = "找不到 Chrome：\(settings.chromeApp)（slides.chrome）"
            writeLog("❌ Slides：" + state)
            return
        }
        try? FileManager.default.createDirectory(atPath: settings.profileDir, withIntermediateDirectories: true)
        // open -n：平时用的 Chrome 开着也另起一个（配置文件不同，两边互不影响）
        var args = ["-na", settings.chromeApp, "--args",
                    "--user-data-dir=\(settings.profileDir)",
                    "--remote-debugging-port=\(settings.port)",
                    "--remote-allow-origins=http://127.0.0.1:\(settings.port)",
                    "--no-first-run", "--no-default-browser-check",
                    // 专用 Chrome 只放映：关掉“要用户点过才能自动播放”的规则（Slides 里设成自动播放的音频靠它）
                    "--autoplay-policy=no-user-gesture-required"]
        if let u = url { args.append(u) }
        writeLog("Slides：打开专用 Chrome：open \(args.joined(separator: " "))")
        state = "正在打开 Chrome…"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = args
        do { try p.run() } catch {
            state = "打开 Chrome 失败：\(error.localizedDescription)"
            writeLog("❌ Slides：" + state)
            return
        }
        waitForPort(started: Date())
    }

    private func waitForPort(started: Date) {
        getJSON("/json/version") { [weak self] obj in
            guard let self = self else { return }
            if let v = obj as? [String: Any] {
                writeLog("Slides：Chrome 调试端口就绪（\(msSince(started)) ms）：\(v["Browser"] ?? "?")")
                self.connected(version: v)
            } else if Date().timeIntervalSince(started) > 30 {
                self.state = "30 秒内 Chrome 没有打开调试端口（专用 Chrome 已经开着但没带调试端口？先退出它再重新连接）"
                writeLog("❌ Slides：" + self.state)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.waitForPort(started: started) }
            }
        }
    }

    private func connected(version: [String: Any]) {
        connectBrowser(version)
        refreshTarget(reason: "启动")
        // 每 2 秒看一次标签页：开始放映、换了标签页时自动换到新的那个；Chrome 关了也能及早知道
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshTarget(reason: nil) }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    private func connectBrowser(_ version: [String: Any]) {
        guard let s = version["webSocketDebuggerUrl"] as? String, let u = URL(string: s) else {
            writeLog("⚠️ Slides：/json/version 里没有浏览器的连接地址")
            return
        }
        browser?.close()
        browser = CDPSocket(name: "浏览器", url: u, session: ws)
    }

    /// 浏览器连接断了就重新连（Chrome 重开过时地址会变，所以重新读 /json/version）
    private func withBrowser(_ what: String, _ body: @escaping (CDPSocket?) -> Void) {
        if let b = browser, b.isOpen { body(b); return }
        getJSON("/json/version") { [weak self] obj in
            guard let self = self else { return }
            guard let v = obj as? [String: Any] else {
                writeLog("❌ Slides：\(what)：端口 \(self.settings.port) 上没有 Chrome")
                body(nil)
                return
            }
            self.connectBrowser(v)
            body(self.browser)
        }
    }

    private func pages(_ list: [[String: Any]]) -> [[String: Any]] {
        return list.filter { ($0["type"] as? String) == "page" }
    }

    /// 选要控制的标签页：正在放映的（网址含 /present）优先，其中要的那份优先；再是要的那份、别的 Slides、第一个网页
    private func pickTarget(_ list: [[String: Any]]) -> [String: Any]? {
        func tabURL(_ t: [String: Any]) -> String { t["url"] as? String ?? "" }
        let all = pages(list)
        let slides = all.filter { tabURL($0).contains("docs.google.com/presentation") }
        let wanted = self.url.flatMap { slidesDeckID($0) }
        func isWanted(_ t: [String: Any]) -> Bool { wanted != nil && slidesDeckID(tabURL(t)) == wanted }
        let presenting = slides.filter { tabURL($0).contains("/present") }
        return presenting.first(where: isWanted) ?? presenting.first ?? slides.first(where: isWanted) ?? slides.first ?? all.first
    }

    /// Chrome 开着但一个窗口都没有（Mac 上关掉最后一个窗口，Chrome 还在后台运行）：开一个新窗口
    private func openWindow(_ done: @escaping () -> Void) {
        let u = url ?? "about:blank"
        writeLog("Slides：专用 Chrome 开着但没有窗口，开一个新窗口：\(u)")
        withBrowser("开新窗口") { b in
            guard let b = b else { done(); return }
            b.send("Target.createTarget", ["url": u, "newWindow": true]) { r in
                if case .failure(let e) = r { writeLog("❌ Slides：开新窗口失败：\(e.localizedDescription)") }
                done()
            }
        }
    }

    /// 要的那份 Slides 没开着就开一个新标签页；activate：开着的话切到那个标签页（菜单“打开 Slides 网址”）
    private func openURLIfMissing(activate: Bool) {
        guard let u = url else { return }
        let key = slidesDeckID(u)
        getJSON("/json/list") { [weak self] obj in
            guard let self = self, let list = obj as? [[String: Any]] else { return }
            let all = self.pages(list)
            if all.isEmpty { return }   // 没有窗口的情况由 refreshTarget 开新窗口
            let same = all.filter { t in
                let tu = t["url"] as? String ?? ""
                return key.map { slidesDeckID(tu) == $0 } ?? (tu == u)
            }
            // 放映网址时：开着的必须也是放映（开着编辑页时另开放映）
            let match = same.first { !u.contains("/present") || ($0["url"] as? String ?? "").contains("/present") }
            if let m = match {
                guard activate, let id = m["id"] as? String else { return }
                self.withBrowser("切换标签页") { b in
                    b?.send("Target.activateTarget", ["targetId": id]) { _ in
                        writeLog("Slides：切到已经开着的标签页：\(m["title"] ?? "")")
                        self.refreshTarget(reason: "切换标签页")
                    }
                }
                return
            }
            writeLog("Slides：要的 Slides 没开着，开一个新标签页：\(u)")
            self.withBrowser("开新标签页") { b in
                b?.send("Target.createTarget", ["url": u]) { r in
                    if case .failure(let e) = r { writeLog("❌ Slides：开新标签页失败：\(e.localizedDescription)") }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refreshTarget(reason: "打开网址") }
                }
            }
        }
    }

    /// 重新选要控制的标签页。reason：nil = 每 2 秒的检查（不写日志、不开新窗口）
    func refreshTarget(reason: String?, allowOpen: Bool = true, _ done: (() -> Void)? = nil) {
        getJSON("/json/list") { [weak self] obj in
            guard let self = self else { return }
            guard let list = obj as? [[String: Any]] else {
                if self.state != "没连上 Chrome（关掉了？）" {
                    writeLog("⚠️ Slides：读不到 Chrome 的标签页（Chrome 关掉了？）")
                }
                self.state = "没连上 Chrome（关掉了？）"
                self.page?.close()
                done?()
                return
            }
            guard let t = self.pickTarget(list), let id = t["id"] as? String,
                  let wsText = t["webSocketDebuggerUrl"] as? String, let u = URL(string: wsText) else {
                let n = self.pages(list).count
                // 只在启动、按快捷键时自动开窗口；每 2 秒的检查不开，免得关掉窗口后又被打开
                if let r = reason, allowOpen, n == 0 {
                    self.openWindow {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refreshTarget(reason: r, allowOpen: false, done) }
                    }
                    return
                }
                if reason != nil { writeLog("⚠️ Slides：Chrome 里没有可控制的标签页（\(n) 个网页）") }
                self.state = "Chrome 里没有可控制的标签页"
                done?()
                return
            }
            self.state = "已连接"
            self.tabTitle = t["title"] as? String ?? ""
            self.tabURL = t["url"] as? String ?? ""
            if let d = self.deckID, self.titles[d] == nil, let title = slidesTitle(fromTab: self.tabTitle) {
                self.titles[d] = title
                writeLog("Slides：标题“\(title)”")
            }
            if id == self.pageTargetID, self.page?.isOpen == true {
                done?()
                return
            }
            self.page?.close()
            self.pageTargetID = id
            let s = CDPSocket(name: "标签页", url: u, session: self.ws)
            s.onClose = { [weak self] in self?.pageTargetID = nil }
            self.page = s
            writeLog("Slides：控制标签页（\(reason ?? "标签页变了")）：\(self.tabTitle)｜\(self.tabURL)")
            // 让网页以为自己有焦点（Presenter、OBS 在前面时 Slides 也照样认键）
            s.send("Emulation.setFocusEmulationEnabled", ["enabled": true]) { r in
                if case .failure(let e) = r { writeLog("⚠️ Slides：焦点模拟没打开：\(e.localizedDescription)") }
            }
            self.onConnected?()
            done?()
        }
    }

    private func withPage(_ what: String, _ body: @escaping (CDPSocket?) -> Void) {
        if let p = page, p.isOpen { body(p); return }
        refreshTarget(reason: what) { [weak self] in
            if let p = self?.page, p.isOpen { body(p) } else { body(nil) }
        }
    }

    // MARK: 动作

    /// 翻页：CDP 真按键（Chrome 当成用户按的键）。done(nil) = 送到了；否则是原因
    func sendKey(_ k: SlidesKey, done: @escaping (String?) -> Void) {
        let t0 = Date()
        withPage(k.title) { [weak self] p in
            guard let self = self, let p = p else {
                let why = self?.state ?? "没连上 Chrome"
                writeLog("❌ Slides：\(k.title)没有送出：\(why)")
                done(why)
                return
            }
            var down = k.params; down["type"] = "rawKeyDown"
            var up = k.params; up["type"] = "keyUp"
            self.refocusSlideshow(p) {
                p.send("Input.dispatchKeyEvent", down) { r in
                    switch r {
                    case .success:
                        p.send("Input.dispatchKeyEvent", up)
                        writeLog("Slides：\(k.title)（\(msSince(t0)) ms）")
                        done(nil)
                    case .failure(let e):
                        writeLog("❌ Slides：\(k.title)没有送出：\(e.localizedDescription)")
                        done(e.localizedDescription)
                    }
                }
            }
        }
    }

    /// 实验发现：视频播放过（鼠标点过）以后，键盘焦点在放映里的 YouTube iframe 上，它不认方向键，投影就不翻页。
    /// 所以发键前先把焦点拿回放映（视频照样播放）。编辑页里开始放映时放映在一个 iframe 里；打开 /present 网址时就在网页本身
    private func refocusSlideshow(_ p: CDPSocket, _ then: @escaping () -> Void) {
        let js = """
        (() => {
          const pf = [...document.querySelectorAll('iframe')].find(f => /\\/(local)?present/.test(f.src || ''));
          let doc = document;
          if (pf) { try { doc = pf.contentDocument; } catch (e) { doc = null; } }
          let inner = '';
          const a = doc && doc.activeElement;
          if (a && a.tagName === 'IFRAME') { inner = (a.src || '').replace(/^https?:\\/\\/([^/]+).*$/, '$1'); a.blur(); }
          if (pf && (document.activeElement !== pf || inner)) pf.contentWindow.focus();
          else if (!pf && inner) window.focus();
          return inner;
        })()
        """
        p.send("Runtime.evaluate", ["expression": js, "returnByValue": true], timeout: 1) { r in
            if case .success(let res) = r, let v = (res["result"] as? [String: Any])?["value"] as? String, !v.isEmpty {
                writeLog("Slides：焦点原来在放映里的 iframe（\(v)），已拿回放映")
            }
            then()   // 出错或超时也照样发键
        }
    }

    /// Chrome 窗口移到这块屏并全屏。已经在这块屏上全屏的不动（例如直播中重新启动 Presenter，免得投影闪一下）。
    /// done(给人看的结果, 成功没有)
    func moveToScreen(_ screen: NSScreen, done: @escaping (String, Bool) -> Void) {
        withPage("移到投影屏") { [weak self] p in
            guard let self = self, p != nil, let id = self.pageTargetID else {
                done("⚠️ 没连上 Chrome，没有移动：\(self?.state ?? "")", false)
                return
            }
            self.withBrowser("移到投影屏") { b in
                guard let b = b else { done("⚠️ 没连上 Chrome，没有移动", false); return }
                self.moveWindow(of: id, to: screen, via: b, done: done)
            }
        }
    }

    private func moveWindow(of id: String, to screen: NSScreen, via b: CDPSocket, done: @escaping (String, Bool) -> Void) {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let f = screen.frame
        // Chrome 的屏幕坐标：主屏左上角为原点，向下为正
        let left = Int(f.minX), top = Int(primaryTop - f.maxY)
        let bounds: [String: Any] = ["left": left, "top": top, "width": Int(f.width), "height": Int(f.height)]
        b.send("Browser.getWindowForTarget", ["targetId": id]) { r in
            guard case .success(let res) = r, let wid = res["windowId"] as? Int else {
                var why = ""
                if case .failure(let e) = r { why = e.localizedDescription }
                writeLog("❌ Slides：找不到 Chrome 窗口：\(why)")
                done("⚠️ 找不到 Chrome 窗口：\(why)", false)
                return
            }
            let cur = res["bounds"] as? [String: Any] ?? [:]
            let wasFullscreen = (cur["windowState"] as? String) == "fullscreen"
            let curLeft = cur["left"] as? Int ?? Int.min, curTop = cur["top"] as? Int ?? Int.min
            if wasFullscreen && abs(curLeft - left) <= 2 && abs(curTop - top) <= 2 {
                writeLog("Slides：Chrome 已经在投影屏上全屏，不动")
                done("Chrome 已经在投影屏上全屏", true)
                return
            }
            writeLog("Slides：Chrome 窗口 \(wid) 现在 \(cur)，移到 \(bounds) 再全屏")
            b.send("Browser.setWindowBounds", ["windowId": wid, "bounds": ["windowState": "normal"]]) { _ in
                // 从全屏退出有动画，等它做完再移动
                DispatchQueue.main.asyncAfter(deadline: .now() + (wasFullscreen ? 1.5 : 0)) {
                    b.send("Browser.setWindowBounds", ["windowId": wid, "bounds": bounds]) { r2 in
                        if case .failure(let e) = r2 {
                            writeLog("❌ Slides：移动 Chrome 窗口失败：\(e.localizedDescription)")
                            done("⚠️ 移动 Chrome 窗口失败：\(e.localizedDescription)", false)
                            return
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            b.send("Browser.setWindowBounds", ["windowId": wid, "bounds": ["windowState": "fullscreen"]]) { r3 in
                                switch r3 {
                                case .success:
                                    writeLog("Slides：Chrome 已移到投影屏并全屏")
                                    done("✅ Chrome 已移到投影屏并全屏", true)
                                case .failure(let e):
                                    writeLog("❌ Slides：全屏失败：\(e.localizedDescription)")
                                    done("⚠️ 全屏失败：\(e.localizedDescription)", false)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 内建屏预览用：放映到第几页、整份 Slides 的 PDF
    //
    // 2026-12-20 在 Air 上诊断（86 页的 Slides）：
    // · 放映页里 .punch-viewer-svgpage-a11yelement 的文字是“Slide 26 of 86:”，每次换页马上更新；网址 ?slide=id.… 也跟着变（只有页 ID，没有页号）
    // · 视频页第一次按“下一页”只开始播放视频，页号不变 → 不能靠数按键，要从放映读
    // · 在放映页里 fetch 导出网址失败（跳到 googleusercontent.com 的下载服务器，跨网站被挡）；
    //   用 Chrome 的登录 cookie 由 Presenter 自己下载可以：25 MB、33 秒，页数和放映一样

    /// 放映现在第几页（从 1 算）、共几页；不在放映（编辑页、读不到）时 nil
    func currentPage(done: @escaping ((index: Int, total: Int)?) -> Void) {
        let js = """
        (() => {
          const pf = [...document.querySelectorAll('iframe')].find(f => /\\/(local)?present/.test(f.src || ''));
          let doc = document;
          if (pf) { try { doc = pf.contentDocument; } catch (e) { return ''; } }
          if (!doc) return '';
          const all = [...doc.querySelectorAll('.punch-viewer-svgpage-a11yelement')];
          const a = all.find(e => e.offsetParent !== null) || all[0];
          const t = a ? (a.getAttribute('aria-label') || a.textContent || '') : '';
          const m = t.match(/(\\d+)\\D+(\\d+)/);
          return m ? m[1] + '/' + m[2] : '';
        })()
        """
        guard let p = page, p.isOpen else { done(nil); return }
        p.send("Runtime.evaluate", ["expression": js, "returnByValue": true], timeout: 2) { r in
            guard case .success(let res) = r, let v = (res["result"] as? [String: Any])?["value"] as? String else { done(nil); return }
            let n = v.split(separator: "/").compactMap { Int($0) }
            guard n.count == 2, n[0] >= 1, n[0] <= n[1] else { done(nil); return }
            done((n[0], n[1]))
        }
    }

    /// 正在控制的 Slides 的 PDF 下载网址（多个 Google 帐号时网址里有 /u/1/，照样带上）
    private var exportPDFURL: URL? {
        guard let r = tabURL.range(of: #"/presentation/(u/[0-9]+/)?d/[^/?#]+"#, options: .regularExpression),
              !tabURL[r].contains("/d/e/") else { return nil }
        return URL(string: "https://docs.google.com" + tabURL[r] + "/export/pdf")
    }

    /// 下载整份 Slides 的 PDF 存到 file：从 Chrome 读出 docs.google.com 的登录 cookie，Presenter 自己下载。
    /// cookie 只在内存里用这一次，不写进日志或文件；跳到别的网站（下载服务器）时不带。
    /// done(nil, 字节数) = 存好了；done(原因, 0) = 没成功
    func downloadPDF(to file: URL, done: @escaping (String?, Int) -> Void) {
        guard let u = exportPDFURL else { done("控制的标签页不是 Slides", 0); return }
        guard let p = page, p.isOpen else { done("没连上 Chrome", 0); return }
        p.send("Browser.getVersion") { rv in
            let ua = (try? rv.get())?["userAgent"] as? String
            p.send("Network.getCookies", ["urls": [u.absoluteString]]) { rc in
                let cookies: [[String: Any]]
                switch rc {
                case .success(let res): cookies = res["cookies"] as? [[String: Any]] ?? []
                case .failure(let e): done("读不到 Chrome 的登录：\(e.localizedDescription)", 0); return
                }
                let header = cookies.compactMap { c -> String? in
                    guard let n = c["name"] as? String, let v = c["value"] as? String else { return nil }
                    return n + "=" + v
                }.joined(separator: "; ")
                var req = URLRequest(url: u, timeoutInterval: 60)
                req.setValue(header, forHTTPHeaderField: "Cookie")
                if let ua = ua { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
                let cfg = URLSessionConfiguration.ephemeral
                cfg.httpShouldSetCookies = false
                cfg.httpCookieAcceptPolicy = .never
                cfg.timeoutIntervalForResource = 300
                let session = URLSession(configuration: cfg, delegate: CookieOnlyForDocs(), delegateQueue: .main)
                session.dataTask(with: req) { data, resp, err in
                    session.finishTasksAndInvalidate()
                    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    if let err = err { done(err.localizedDescription, 0); return }
                    guard let d = data, status == 200, d.starts(with: Array("%PDF".utf8)) else {
                        let type = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "?"
                        let hint = status == 200 ? "（多半是 Chrome 没登录能看这份 Slides 的 Google 帐号）" : ""
                        done("HTTP \(status)，\(type)，不是 PDF\(hint)", 0)
                        return
                    }
                    do {
                        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try d.write(to: file, options: .atomic)
                    } catch {
                        done("存不进 \(file.path)：\(error.localizedDescription)", 0)
                        return
                    }
                    done(nil, d.count)
                }.resume()
            }
        }
    }
}

/// 下载 PDF 时跳到别的网站（例如 Google 的下载服务器）就不带 docs.google.com 的 cookie
private final class CookieOnlyForDocs: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var r = request
        if r.url?.host != "docs.google.com" { r.setValue(nil, forHTTPHeaderField: "Cookie") }
        completionHandler(r)
    }
}
