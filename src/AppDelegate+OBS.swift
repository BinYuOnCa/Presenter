import Cocoa
import WebKit

extension AppDelegate {

    // MARK: OBS 字幕叠加

    func startCaptionServer() {
        guard cfg.obs.enabled, captionServer == nil else { return }
        let server = CaptionServer(port: UInt16(cfg.obs.port))
        server.handler = { [weak self] path, query in
            guard let self = self else { return (status: 404, type: "text/plain", body: Data()) }
            return self.handleOBSRequest(path, query)
        }
        captionServer = server
        server.start()
    }

    func handleOBSRequest(_ path: String, _ q: [String: String]) -> (status: Int, type: String, body: Data) {
        switch path {
        case "/", "/caption", "/caption.html":
            return (status: 200, type: "text/html; charset=utf-8", body: Data(obsCaptionHTML(cfg.obs).utf8))
        case "/state":
            obsLastPoll = Date()
            var d = captionFeed.delta(epoch: Int(q["e"] ?? "") ?? -1, a: Int(q["a"] ?? "") ?? 0, b: Int(q["b"] ?? "") ?? 0,
                                      mode: captionModeFor(appleDisplay), visible: obsVisible())
            d["style"] = obsStyleTag(cfg.obs)
            let data = (try? JSONSerialization.data(withJSONObject: d, options: [])) ?? Data("{}".utf8)
            return (status: 200, type: "application/json; charset=utf-8", body: data)
        default:
            return (status: 404, type: "text/plain; charset=utf-8", body: Data("not found".utf8))
        }
    }

    /// OBS 上要不要显示：same = 跟投影字幕条一样；auto = 字幕时段内（或手动打开时）一直显示
    func obsVisible() -> Bool {
        if obsHidden { return false }
        if cfg.obs.visibility == "auto" {
            // Slides 模式没有字幕时段：整场都算（投影上隐藏时线上照样有）
            return captionVisible || captionAutoVisible(appNow()) || (slidesMode && captionToday)
        }
        return captionVisible
    }

    func obsStatusText() -> String {
        guard cfg.obs.enabled else { return "OBS 字幕叠加：已关闭（config.json 的 obs.enabled）" }
        guard let s = captionServer else { return "OBS 字幕叠加：未启动" }
        var t = "OBS 字幕叠加：\(s.state)"
        if let last = obsLastPoll {
            t += Date().timeIntervalSince(last) < 5 ? "（OBS 已连接）" : "（OBS \(durationText(Date().timeIntervalSince(last))) 前连接过）"
        } else {
            t += "（OBS 还没连接）"
        }
        if obsHidden { t += "　·　🚫 手动关闭中" }
        return t
    }

    /// ⌃⌥C：只关掉 / 恢复直播画面（OBS）上的字幕，投影上的字幕条不受影响。一直有效，到再按一次（或重开 Presenter）为止
    func setOBSHidden(_ hidden: Bool) {
        guard cfg.obs.enabled else {
            infoHUD.show("OBS 字幕叠加没有打开（config.json 的 obs.enabled）", on: builtInScreen(), seconds: 4)
            return
        }
        obsHidden = hidden
        writeLog(hidden ? "OBS 字幕：手动关闭（投影字幕条照旧）" : "OBS 字幕：恢复")
        var msg: String
        if hidden {
            msg = "OBS 字幕：已关闭（直播画面上不显示，投影照旧）"
        } else {
            msg = "OBS 字幕：已恢复" + (obsVisible() ? "，直播画面上显示中" : "（现在没有字幕；字幕出现时直播画面上也会显示）")
        }
        if let k = hotkeyLabels[.obsCaption] { msg += "\n再按 \(k) " + (hidden ? "恢复" : "关闭") }
        infoHUD.show(msg, on: builtInScreen(), seconds: 4)
    }

    /// 本机识别：要翻成哪种语言（空 = 不翻译）
    func appleTargetFor(_ lang: String) -> String {
        let t = cfg.caption.apple.translateTo.lowercased()
        if t == "auto" || t.isEmpty { return lang.hasPrefix("zh") ? "en-US" : "zh-CN" }
        if t == "none" { return "" }
        let target = t.hasPrefix("en") ? "en-US" : "zh-CN"
        return target == lang ? "" : target
    }

    func setupRecognizer() {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let r = LiveCaptionEngine()
            r.onUpdate = { [weak self] original, translated in
                guard let self = self else { return }
                self.appleOriginal = original
                self.appleTranslation = translated
            }
            r.onCaption = { [weak self] ev in self?.appleCaption(ev) }
            r.autoPunctuation = cfg.caption.apple.autoPunctuation
            r.pauseComma = cfg.caption.apple.pauseComma
            r.pausePeriod = cfg.caption.apple.pausePeriod
            r.onStatus = { [weak self] status in
                self?.appleStatus = status
                writeLog("本机识别：\(status)")
            }
            r.onRecord = { [weak self] rec in self?.handleRecord(rec) }
            r.sentenceMode = sentenceMode
            r.sentenceMaxSeconds = cfg.caption.apple.sentenceMaxSeconds
            r.sentencePause = cfg.caption.apple.sentencePauseSeconds
            r.highFidelity = highFidelity
            r.glossary = glossary
            recognizer = r
        }
        #endif
        if recognizer == nil {
            appleStatus = "⚠️ 本机识别需要 macOS 26，并用 Xcode 26 编译"
        }
    }

    func startRecognizer(_ why: String) {
        guard let r = recognizer else { return }
        appleOriginal = ""
        appleTranslation = ""
        if captionSource == "apple" {       // 字幕来源是 Kaleo 时只在后台记录，不动正在显示的 Kaleo 字幕
            captionFeed.reset()
            refreshCaptionDisplay()
        }
        writeLog("本机识别：开始 · \(why)（\(languageName(appleLanguage))，输入 \(cfg.caption.apple.inputDevice)）")
        recognizerStartWhy = why
        transcriptHeaderPending = true
        r.start(language: appleLanguage, target: appleTargetFor(appleLanguage),
                device: cfg.caption.apple.inputDevice, channel: cfg.caption.apple.channel)
    }

    /// 停止本机识别：写日志；这段识别已经写过字幕记录的，在那个文件里写一行结束（复查时一眼看出什么时候停的）
    func stopRecognizer(_ why: String) {
        guard let r = recognizer, r.running else { return }
        r.stop()
        writeLog("本机识别：停止 · \(why)")
        if let url = transcriptSegmentURL {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            appendTranscript("\n===== \(f.string(from: Date())) 本机识别停止：\(why) =====\n", to: url)
            transcriptSegmentURL = nil
        }
    }

    func captionSourceText() -> String {
        if captionSource == "apple" {
            let t = appleTargetFor(appleLanguage)
            return "本机识别（\(languageName(appleLanguage))" + (t.isEmpty ? "" : " → \(languageName(t))") + "）"
        }
        return "Kaleo 网页"
    }

    func setCaptionSource(_ src: String) {
        guard src != captionSource else { return }
        if src == "apple" && recognizer == nil {
            infoHUD.show("本机识别不可用：\(appleStatus)", on: builtInScreen(), seconds: 5)
            return
        }
        captionSource = src
        writeLog("字幕来源：\(captionSourceText())")
        infoHUD.show("字幕来源：\(captionSourceText())", on: builtInScreen(), seconds: 3)
        captionFeed.reset()
        kaleoMerger.reset()
        if src == "kaleo" {
            if !backgroundTranscribe { stopRecognizer("字幕来源换成 Kaleo") }
            kaleoRecordMerger.reset()
            kaleoTail = ""
            if !captionText.isEmpty { kaleoCaption(captionText) }
        } else {
            flushKaleo(final: true)
        }
        layoutContent()
        refreshCaptionDisplay()
        captionTick(appNow())
    }

    func setAppleLanguage(_ lang: String) {
        guard lang != appleLanguage else { return }
        appleLanguage = lang
        let msg = "本机识别语言：\(languageName(lang))" + (appleTargetFor(lang).isEmpty ? "" : "，翻成\(languageName(appleTargetFor(lang)))")
        writeLog(msg)
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
        if let r = recognizer, r.running { startRecognizer("切换语言") }
    }

    func setAppleDisplay(_ d: String) {
        appleDisplay = d
        if recognizer?.running == true { transcriptHeaderPending = true }
        let name = d == "original" ? "只显示原文" : (d == "translation" ? "只显示译文" : "原文 + 译文")
        writeLog("本机识别字幕显示：\(name)")
        var msg = "字幕显示：\(name)"
        if captionSource != "apple" { msg += "\n（只对本机识别有效；现在的字幕来源是 Kaleo）" }
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
        refreshCaptionDisplay()
    }

    func applyCaptionStyle() {
        guard captionPageLoaded else { return }
        let c = cfg.caption
        let js = "window.capStyle && window.capStyle({fg:\(jsString(c.color)),bg:\(jsString(c.background)),lines:\(c.lines),"
            + "ph:\(jsString("实时翻译 · Live Translation")),margin:\(c.marginPercent)})"
        captionView.evaluateJavaScript(js, completionHandler: nil)
    }

    func applySourceMode() {
        guard sourceRequested else { return }
        let js = "window.__presenterSetMode && window.__presenterSetMode(\(jsString(captionMode)), \(cfg.caption.pageZoom))"
        sourceView.evaluateJavaScript(js, completionHandler: nil)
    }

    func setCaptionOverride(_ v: Bool?) {
        captionOverride = v
        captionOverrideBase = captionAutoVisible(appNow())
        let text = v == nil ? "自动" : (v == true ? "显示（手动）" : "隐藏（手动）")
        writeLog("实时翻译：\(text)")
        var hint = ""
        if let k = hotkeyLabels[.caption], v != nil { hint = "\n再按 \(k) " + (v == true ? "隐藏" : "显示") }
        infoHUD.show("实时翻译：\(text)\(hint)", on: builtInScreen(), seconds: 3)
        if v == true && !sourceRequested && captionSource == "kaleo" { loadSource("手动打开") }
        tick()
        captionTick(appNow())
    }

    func setCaptionMode(_ m: String) {
        guard m != captionMode else { return }
        captionMode = m
        writeLog("实时翻译显示方式：\(m == "page" ? "原网页" : "提取文字")")
        applySourceMode()
        layoutContent()
    }

    /// 打开一个可以点击的翻译网页窗口（首次需要选语言等设置时用；和投影里的网页共用设置）
    func openCaptionSetupWindow() {
        guard let url = URL(string: cfg.caption.url) else { return }
        let w: NSWindow
        if let existing = captionSetupWindow {
            w = existing
        } else {
            let frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
            w = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = "实时翻译网页（设置用；关闭后在菜单里选“重新载入翻译网页”）"
            let c = WKWebViewConfiguration()
            c.mediaTypesRequiringUserActionForPlayback = .all
            c.applicationNameForUserAgent = "Version/17.4 Safari/605.1.15"
            let wv = WKWebView(frame: frame, configuration: c)
            wv.autoresizingMask = [.width, .height]
            w.contentView = wv
            captionSetupWindow = w
        }
        (w.contentView as? WKWebView)?.load(URLRequest(url: url))
        if let s = builtInScreen() {
            let vf = s.visibleFrame
            w.setFrameOrigin(NSPoint(x: vf.midX - w.frame.width / 2, y: vf.midY - w.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// 保存翻译网页的结构、截图和提取情况（发给开发者调整文字提取用）
    func dumpCaptionPage() {
        guard sourceRequested else {
            infoHUD.show("翻译网页还没有载入：先在菜单里选“显示”或“重新载入翻译网页”", on: builtInScreen(), seconds: 5)
            return
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = f.string(from: Date())
        let htmlURL = baseDir.appendingPathComponent("caption-dump-\(stamp).html")
        let infoURL = baseDir.appendingPathComponent("caption-dump-\(stamp).txt")
        let pngURL = baseDir.appendingPathComponent("caption-dump-\(stamp).png")
        let js = "window.__presenterDump ? window.__presenterDump() : JSON.stringify({html: document.documentElement.outerHTML})"
        sourceView.evaluateJavaScript(js) { [weak self] result, error in
            guard let self = self else { return }
            var info = "时间：\(stamp)\n设置的网址：\(self.cfg.caption.url)\n显示方式：\(self.captionMode)\n网页状态：\(self.sourceState)\n"
            if let s = result as? String, let d = s.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: d, options: [])) as? [String: Any] {
                if let html = obj["html"] as? String {
                    try? html.write(to: htmlURL, atomically: true, encoding: .utf8)
                }
                info += "当前网址：\(obj["url"] as? String ?? "")\n"
                info += "文字区域：\(obj["path"] as? String ?? "")\n"
                info += "新内容在顶部：\(obj["newestFirst"] as? Bool ?? false)\n"
                info += "选择器：\(obj["selector"] as? String ?? "")\n"
                info += "提取到的文字：\(obj["sample"] as? String ?? "")\n"
            } else {
                info += "⚠️ 读取网页失败：\(error?.localizedDescription ?? "未知原因")\n"
            }
            try? info.write(to: infoURL, atomically: true, encoding: .utf8)
            self.sourceView.takeSnapshot(with: nil) { image, _ in
                if let img = image, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: pngURL)
                }
                writeLog("已保存翻译网页结构：caption-dump-\(stamp).html / .txt / .png")
                self.infoHUD.show("已保存到 Presenter 文件夹：caption-dump-\(stamp).html / .txt / .png", on: self.builtInScreen(), seconds: 6)
            }
        }
    }

    func setSentenceMode(_ on: Bool) {
        sentenceMode = on
        recognizer?.sentenceMode = on
        if recognizer?.running == true { transcriptHeaderPending = true }
        let msg = on ? "整句翻译：开（一句说完再翻，译文晚一两秒出来，更准）" : "整句翻译：关（每段马上翻）"
        writeLog(msg)
        var m = msg
        if captionSource != "apple" { m += "\n（只对本机识别有效；现在的字幕来源是 Kaleo）" }
        infoHUD.show(m, on: builtInScreen(), seconds: 3)
    }

    func setHighFidelity(_ on: Bool) {
        guard on != highFidelity else { return }
        highFidelity = on
        recognizer?.highFidelity = on
        if recognizer?.running == true { transcriptHeaderPending = true }
        let msg = on ? "翻译质量：高保真（Apple Intelligence 可用时用它，否则自动用普通模型）" : "翻译质量：快速"
        writeLog(msg)
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
    }
}
