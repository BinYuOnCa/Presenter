import Cocoa
import WebKit
import PDFKit

extension AppDelegate {

    // MARK: 窗口

    func setupWindow() {
        let initial = NSRect(x: 0, y: 0, width: 1280, height: 720)
        panel = StagePanel(contentRect: initial, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .white
        panel.isOpaque = true
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.title = "Presenter"

        let c = StageContainer(frame: initial)
        c.wantsLayer = true
        c.layer?.backgroundColor = NSColor.white.cgColor
        c.autoresizesSubviews = false
        c.onResize = { [weak self] in self?.layoutContent() }
        panel.contentView = c
        container = c

        // 最底层：实时翻译网页。在其他画面后面运行，用来提取文字；“原网页”方式时移到字幕区显示
        let sc = WKWebViewConfiguration()
        sc.mediaTypesRequiringUserActionForPlayback = .all
        sc.applicationNameForUserAgent = "Version/17.4 Safari/605.1.15"
        let js = captionSourceJS.replacingOccurrences(of: "__SELECTOR__", with: jsString(cfg.caption.textSelector))
        sc.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        sc.userContentController.add(self, name: "presenter")
        // Slides 模式字幕隐藏时投影窗口收起来了：不让 WebKit 把翻译网页当成看不见的网页放慢（OBS 字幕、记录照常）
        if slidesMode, #available(macOS 14.0, *) { sc.preferences.inactiveSchedulingPolicy = .none }
        sourceView = WKWebView(frame: c.bounds, configuration: sc)
        sourceView.navigationDelegate = self
        c.addSubview(sourceView)

        // 舞台页（欢迎页/时钟/倒计时）
        webView = WKWebView(frame: c.bounds, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = self
        c.addSubview(webView)

        // PDF
        pdfView = PDFView(frame: c.bounds)
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = false
        pdfView.displayBox = .cropBox
        pdfView.backgroundColor = .black
        pdfView.autoScales = true
        pdfView.isHidden = true
        c.addSubview(pdfView)

        // 字幕条
        captionView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        captionView.navigationDelegate = self
        if slidesMode && cfg.caption.background.lowercased() == "transparent" {
            // Slides 模式的投影窗口就是字幕条：透明的话后面的翻译网页会露出来
            writeLog("Google Slides 模式：字幕条不能用透明背景，改用黑色")
            cfg.caption.background = "#000000"
        } else if cfg.caption.background.lowercased() == "transparent" {
            // 透明背景：字直接显示在 PDF 上（需要关掉网页视图自己的白底）
            if captionView.responds(to: NSSelectorFromString("setDrawsBackground:"))
                || captionView.responds(to: NSSelectorFromString("_setDrawsBackground:")) {
                captionView.setValue(false, forKey: "drawsBackground")
            } else {
                problems.append("这台 Mac 不支持透明的字幕条背景，已改用黑色")
                cfg.caption.background = "#000000"
            }
        }
        captionView.isHidden = true
        c.addSubview(captionView)
        captionView.loadHTMLString(captionHTML, baseURL: nil)

        // 最上层：黑屏
        blackView = NSView(frame: c.bounds)
        blackView.wantsLayer = true
        blackView.layer?.backgroundColor = NSColor.black.cgColor
        blackView.isHidden = true
        c.addSubview(blackView)

        layoutContent()
    }

    /// 排版：有字幕条时，PDF/舞台页在上方，字幕条在下方。
    /// Slides 模式：投影窗口本身就是字幕条（黑屏时整屏），先摆好窗口，字幕占满整个窗口
    func layoutContent() {
        guard let c = container, webView != nil, pdfView != nil, captionView != nil,
              sourceView != nil, blackView != nil else { return }
        let slidesStrip = slidesMode && currentScene == .slides
        if slidesStrip { placeSlidesPanel() }
        let b = c.bounds
        var capH = captionVisible ? (b.height * CGFloat(cfg.caption.heightPercent) / 100).rounded() : 0
        if slidesStrip && blackView.isHidden { capH = captionVisible ? b.height : 0 }
        let capRect = NSRect(x: 0, y: 0, width: b.width, height: capH)
        var mainRect = b
        if captionVisible && !cfg.caption.overlay {
            mainRect = NSRect(x: 0, y: capH, width: b.width, height: b.height - capH)
        }
        webView.frame = mainRect
        webView.isHidden = slidesMode       // Slides 模式没有欢迎页、时钟
        pdfView.frame = mainRect
        blackView.frame = b

        let pageOnTop = captionVisible && captionMode == "page" && captionSource == "kaleo"
        if pageOnTop != sourceOnTop {
            sourceOnTop = pageOnTop
            if pageOnTop {
                c.addSubview(sourceView, positioned: .below, relativeTo: blackView)
            } else {
                c.addSubview(sourceView, positioned: .below, relativeTo: webView)
            }
        }
        sourceView.frame = pageOnTop ? capRect : b
        captionView.frame = capRect
        captionView.isHidden = !(captionVisible && !pageOnTop)
        if pdfShownKey != nil {
            pdfView.autoScales = true
            pdfView.layoutDocumentView()
        }
    }

    func loadStage() {
        pageLoaded = false
        // stage-local.html（本教会自己的画面，不进仓库）优先，没有再用 stage.html
        let names = ["stage-local.html", "stage.html"]
        if let url = names.map({ baseDir.appendingPathComponent($0) })
                          .first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            writeLog("欢迎/时钟画面：\(url.lastPathComponent)")
            webView.loadFileURL(url, allowingReadAccessTo: baseDir)
        } else {
            writeLog("⚠️ 没找到 stage-local.html 或 stage.html，使用内置的简易页面")
            webView.loadHTMLString(fallbackStageHTML, baseURL: nil)
        }
    }

    func webView(_ wv: WKWebView, didFinish navigation: WKNavigation!) {
        if wv === sourceView {
            sourceState = "✅ 已载入"
            writeLog("实时翻译网页：已载入")
            applySourceMode()
        } else if wv === captionView {
            captionPageLoaded = true
            projectorSent = (e: 0, a: 0, b: 0)
            applyCaptionStyle()
            refreshCaptionDisplay()
        } else {
            pageLoaded = true
            pushStageMode()
        }
    }

    func webView(_ wv: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadError(wv, error)
    }

    func webView(_ wv: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadError(wv, error)
    }

    func handleLoadError(_ wv: WKWebView, _ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }  // 被新的载入取消，正常
        if wv === sourceView {
            sourceState = "⚠️ 载入失败：\(error.localizedDescription)"
            sourceRetryAt = appNow().addingTimeInterval(15)
            writeLog("⚠️ 实时翻译网页载入失败：\(error.localizedDescription)，15 秒后重试")
        } else if wv === captionView {
            writeLog("⚠️ 字幕条页面载入失败：\(error.localizedDescription)")
        } else {
            writeLog("⚠️ 舞台页加载失败：\(error.localizedDescription)")
        }
    }

    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        if wv === sourceView {
            loadSource("网页进程意外退出，重新载入")
        } else if wv === captionView {
            writeLog("⚠️ 字幕条进程意外退出，重新载入")
            captionPageLoaded = false
            captionView.loadHTMLString(captionHTML, baseURL: nil)
        } else {
            writeLog("⚠️ 舞台页进程意外退出，重新载入")
            loadStage()
        }
    }

    func pushStageMode() {
        guard pageLoaded else { return }
        var target: Int64 = 0
        if let t = stageTarget { target = Int64(t.timeIntervalSince1970 * 1000) }
        let offset = Int64(timeOffset * 1000)
        let js = "window.setMode && window.setMode('\(stageMode)', \(target), \(offset))"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func isBuiltIn(_ s: NSScreen) -> Bool {
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return CGDisplayIsBuiltin(n.uint32Value) != 0
    }

    func builtInScreen() -> NSScreen? {
        return NSScreen.screens.first(where: { isBuiltIn($0) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    func screenLabel(_ s: NSScreen) -> String {
        var label = "\(s.localizedName)（\(Int(s.frame.width))×\(Int(s.frame.height))"
        if isBuiltIn(s) { label += "，内建" }
        label += "）"
        return label
    }

    /// 投影屏：优先按 config 里的 screenName 匹配，否则取第一块非内建屏。
    /// 只有一块屏时不算投影屏（避免盖住 OBS）。
    func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard screens.count >= 2 else { return nil }
        let wanted = cfg.screenName.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty, let s = screens.first(where: { $0.localizedName.localizedCaseInsensitiveContains(wanted) }) {
            return s
        }
        return screens.first(where: { !isBuiltIn($0) })
    }

    func placePanel() {
        if slidesMode && currentScene == .slides {
            placeSlidesPanel()
            return
        }
        if let s = targetScreen() {
            panel.level = .screenSaver
            if panel.frame != s.frame { panel.setFrame(s.frame, display: true) }
        } else if testMode, let s = NSScreen.main ?? NSScreen.screens.first {
            // 测试且没有外接屏：在当前屏幕中间开一个小预览窗
            let f = s.visibleFrame
            let w = (f.width * 0.55).rounded()
            let h = (w * 9 / 16).rounded()
            panel.level = .floating
            panel.setFrame(NSRect(x: f.midX - w / 2, y: f.midY - h / 2, width: w, height: h), display: true)
        } else {
            panel.orderOut(nil)
            return
        }
        panel.orderFrontRegardless()
    }

    @objc func screensChanged(_ note: Notification) {
        writeLog("显示器变化：" + NSScreen.screens.map { screenLabel($0) }.joined(separator: "，"))
        if currentScene.isVisible { placePanel() } else { panel.orderOut(nil) }
        layoutContent()
        periodicChecks()
    }

    @objc func didWake(_ note: Notification) {
        writeLog("系统唤醒")
        if sourceRequested && captionSource == "kaleo" { loadSource("系统唤醒后重新载入") }
        if let r = recognizer, r.running, captionSource == "apple" || backgroundTranscribe { startRecognizer("系统唤醒后重新开始") }
        tick()
    }
}
