import Cocoa

extension AppDelegate {

    // MARK: Google Slides 模式（--slides）
    //
    // 投影上是专用 Chrome 全屏放映 Google Slides，翻页键通过 Chrome 远程调试协议送过去。
    // 和 Keynote 模式共用的部分（字幕条、黑屏、预览、快捷键分派）在 AppDelegate+Deck.swift

    /// 要打开的 Slides：启动参数 --slides 网址 优先，其次 slides.url；slides.present = true 时换成放映网址
    func slidesTargetURL() -> String? {
        let raw = (slidesURLArg ?? cfg.slides.url).trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        return cfg.slides.present ? slidesPresentURL(raw) : raw
    }

    var slidesProfileDir: String {
        return expandPath(cfg.slides.profile, base: baseDir).path
    }

    /// 启动时：打开专用 Chrome（已经开着就连上）
    func startSlides() {
        let s = SlidesChrome(settings: SlidesChrome.Settings(
            chromeApp: expandPath(cfg.slides.chrome, base: baseDir).path,
            profileDir: slidesProfileDir,
            port: cfg.slides.port))
        s.onConnected = { [weak self] in self?.slidesConnected() }
        slides = s
        cleanDeckCache()
        let url = slidesTargetURL()
        writeLog("Google Slides 模式：" + (url.map { "打开 \($0)" } ?? "没指定网址，控制 Chrome 里开着的 Slides"))
        s.start(url: url)
    }

    /// 连上（或换了）标签页。启动后、菜单“重新连接”后第一次连上时移到投影屏并全屏（slides.fullscreenOnLaunch；已经在投影屏全屏的不动）
    func slidesConnected() {
        deckPreviewCheck()
        guard !slidesFullscreenDone else { return }
        slidesFullscreenDone = true
        guard cfg.slides.fullscreenOnLaunch else { return }
        // 稍等一下：刚打开的 Chrome 窗口还在出现
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.slidesFullscreen(why: "启动后自动", announce: false)
        }
    }

    /// Chrome 移到投影屏并全屏。announce：按快捷键、点菜单时在内建屏提示结果（自动时只提示失败）
    func slidesFullscreen(why: String, announce: Bool) {
        guard let s = slides else { return }
        guard let screen = targetScreen() else {
            writeLog("Slides：没有投影屏，Chrome 不移动（\(why)）")
            if announce { infoHUD.show("没检测到投影屏（要“扩展”模式，不要镜像）：Chrome 没有移动", on: builtInScreen(), seconds: 5) }
            return
        }
        writeLog("Slides：Chrome 移到投影屏并全屏（\(why)）")
        s.moveToScreen(screen) { [weak self] msg, ok in
            guard let self = self, announce || !ok else { return }
            var text = msg
            if !ok, let k = self.hotkeyLabels[.slidesFullscreen] { text += "\n再试：\(k)" }
            self.infoHUD.show(text, on: self.builtInScreen(), seconds: ok ? 3 : 6)
        }
    }

    /// 翻页键送给 Chrome；送不到时在内建屏提示（直播中要马上知道）
    func slidesKey(_ k: SlidesKey) {
        slides?.sendKey(k) { [weak self] err in
            guard let self = self else { return }
            guard let e = err else {
                // 预览马上跟上（不等每秒一次的查询）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.deckAskPage() }
                return
            }
            self.infoHUD.show("⚠️ \(k.title)没有送到 Chrome：\(e)\n菜单 › 重新连接 Chrome（Chrome 关了会重新打开）", on: self.builtInScreen(), seconds: 6)
        }
    }

    /// Slides 模式的翻页、全屏快捷键（AppDelegate+Deck.swift 的 runInDeckMode 分派过来）
    func slidesHotkey(_ action: HotAction) {
        switch action {
        case .next: slidesKey(.next)
        case .prev: slidesKey(.prev)
        case .first: slidesKey(.first)
        case .last: slidesKey(.last)
        case .slidesFullscreen: slidesFullscreen(why: "快捷键", announce: true)
        default: break
        }
    }

    /// 菜单、启动提示里的一行：Chrome 连上没有、控制的是哪份 Slides
    func slidesStatusText() -> String {
        guard let s = slides else { return "Chrome：还没启动" }
        guard s.connected else { return "Chrome：⚠️ \(s.state)" }
        if let t = s.deckTitle { return "Chrome：✅ 已连接“\(t)”" }
        if s.deckID != nil { return "Chrome：✅ 已连接 Slides（标题还没读到）" }
        return "Chrome：⚠️ 已连接，但控制的不是 Slides（\(s.tabTitle.isEmpty ? s.tabURL : s.tabTitle)）"
    }

    var slidesWarning: Bool {
        return deckMode && slides?.connected != true
    }

    func logSlidesSummary() {
        let c = cfg.slides
        writeLog("Google Slides 模式：网址 " + (slidesTargetURL() ?? "没指定（控制 Chrome 里开着的 Slides）")
                 + (slidesURLArg != nil ? "（--slides）" : "") + (c.present ? "；打开放映网址" : "；打开原网址")
                 + "；Chrome \(c.chrome)；配置文件 \(slidesProfileDir)；端口 \(c.port)"
                 + "；启动后" + (c.fullscreenOnLaunch ? "自动移到投影屏全屏" : "不自动全屏")
                 + "；字幕条高 \(Int(deckStripPercent))%（启动时隐藏）；字幕记录 \(c.transcriptName).txt"
                 + "；内建屏预览" + (cfg.preview.enabled ? "（PDF 存在 slides-cache/）" : "已关闭（preview.enabled）"))
    }

    // MARK: Slides 模式的菜单

    func addSlidesInfoMenu(_ menu: NSMenu) {
        addInfo(menu, "Google Slides 模式" + (testMode ? "（测试）" : "") + "：没有时间表，不会自动切换画面或退出")
        addInfo(menu, slidesStatusText())
        if let u = slides?.url { addInfo(menu, "网址：" + (u.count > 90 ? String(u.prefix(90)) + "…" : u)) }
        if cfg.preview.enabled { addInfo(menu, deckPreviewStatusText()) }
    }

    func addSlidesActionMenu(_ menu: NSMenu) {
        addAction(menu, .slidesFullscreen, "Chrome 移到投影屏并全屏", #selector(menuSlidesFullscreen))
        addAction(menu, .first, "回到第一页", #selector(menuSlidesFirst))
        addAction(menu, .black, "黑屏", #selector(menuBlack), on: !blackView.isHidden)
        addAction(menu, nil, "打开 Slides 网址…（换一份 Slides）", #selector(menuSlidesOpenURL))
        addAction(menu, nil, "重新连接 Chrome（Chrome 关了会重新打开）", #selector(menuSlidesReconnect))
        if cfg.preview.enabled {
            addAction(menu, .preview, "幻灯片预览（本机屏幕角落：上一页 / 投影中 / 下一页）", #selector(menuPreviewToggle), on: previewOn)
            addAction(menu, nil, "重新下载预览（Slides 改过以后）", #selector(menuDeckPreviewRefresh))
        }
        let keys = [hotkeyLabels[.next], hotkeyLabels[.prev]].compactMap { $0 }
        if !keys.isEmpty { addInfo(menu, "（翻页：\(keys.joined(separator: " / "))，焦点在哪个程序都可以）") }
    }

    @objc func menuSlidesFullscreen() { slidesFullscreen(why: "菜单", announce: true) }
    @objc func menuSlidesFirst() { slidesKey(.first) }

    @objc func menuSlidesReconnect() {
        guard let s = slides else { return }
        writeLog("Slides：重新连接 Chrome（菜单）")
        slidesFullscreenDone = false    // 连上后再自动全屏一次（Chrome 重新打开时窗口在内建屏上）
        s.start(url: s.url ?? slidesTargetURL())
        infoHUD.show("正在重新连接 Chrome…（Chrome 关了会重新打开）", on: builtInScreen(), seconds: 3)
    }

    /// 换一份 Slides：已经开着的切到那个标签页，没开的开一个新标签页（在全屏的 Chrome 里就直接出现在投影上）
    @objc func menuSlidesOpenURL() {
        guard let s = slides else { return }
        let a = NSAlert()
        a.messageText = "打开 Google Slides"
        a.informativeText = "贴上 Slides 的网址" + (cfg.slides.present ? "（编辑网址也可以，会换成放映网址，从第一页开始）" : "")
            + "。已经开着的会切到那个标签页。\n只是这一次用；以后都用这份的话，写进 config-local.json 的 slides.url"
        let tf = PasteableTextField(frame: NSRect(x: 0, y: 0, width: 480, height: 24))
        tf.placeholderString = "https://docs.google.com/presentation/d/…"
        // 剪贴板里是 Slides 网址就先填上
        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           slidesDeckID(clip) != nil {
            tf.stringValue = clip
        } else {
            tf.stringValue = s.url ?? ""
        }
        a.accessoryView = tf
        a.addButton(withTitle: "打开")
        a.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        a.window.initialFirstResponder = tf
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let raw = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        guard raw.hasPrefix("https://") || raw.hasPrefix("http://") else {
            infoHUD.show("⚠️ 网址要以 https:// 开头，没有打开", on: builtInScreen(), seconds: 4)
            return
        }
        let u = cfg.slides.present ? slidesPresentURL(raw) : raw
        writeLog("Slides：菜单打开网址 \(u)")
        s.open(url: u)
    }
}
