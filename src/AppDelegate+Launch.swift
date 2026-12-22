import Cocoa

extension AppDelegate {

    // MARK: 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        parseArgs()
        if let d = dirArg {
            baseDir = URL(fileURLWithPath: (d as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            let b = Bundle.main.bundleURL
            baseDir = b.pathExtension == "app" ? b.deletingLastPathComponent() : b
        }
        setupLog()
        writeLog("===== Presenter 启动" + (testMode ? "（测试模式）" : "") + " =====")
        writeLog("工作文件夹：\(baseDir.path)")

        let configProblemsFrom = problems.count
        loadConfig()
        if reviewMode {
            startReviewMode()
            return
        }
        if uploadArg {
            reviewMode = true           // 和复查一样：不投影，不统计快捷键
            startUploadMode()
            return
        }
        // 设置文件里的原样（applyEvents、validateCaption 会改 cfg）：以后重新读取设置时比对改了哪些
        var configSnapshot = cfg
        applyArgOverrides(&configSnapshot)
        applyEvents()
        compileRules()
        validateCaption()
        compileTranscriptRules()
        rememberConfig(configSnapshot, problemsFrom: configProblemsFrom)
        if let at = atArg {
            let target = dateOn(Calendar.current.startOfDay(for: Date()), at)
            timeOffset = target.timeIntervalSince(Date())
            writeLog("模拟时间：从 \(hms(target)) 开始（--at）")
        }
        computeCaptionDay()
        captionMode = cfg.caption.mode
        captionSource = captionSourceArg ?? cfg.caption.source
        applyArgOverrides(&cfg)
        appleLanguage = cfg.caption.apple.language
        appleDisplay = cfg.caption.apple.display
        sentenceMode = cfg.caption.apple.sentenceMode
        highFidelity = cfg.caption.apple.translationQuality != "fast"
        setupRecognizer()
        if captionSource == "apple" && recognizer == nil {
            problems.append("本机识别需要 macOS 26，并用 Xcode 26 编译；字幕来源已改用 Kaleo")
            captionSource = "kaleo"
        }
        // 后台识别并记录：caption.apple.backgroundTranscribe = true 时一启动就打开（默认关；--nobackground 这次不开）；
        // 当天 PDF 里有识别标记时，按幻灯片自动开关（slideTranscribeTick）
        backgroundTranscribe = cfg.caption.apple.backgroundTranscribe && !noBackgroundArg
            && recognizer != nil && cfg.caption.apple.saveTranscript
        if backgroundTranscribe { backgroundWhy = "启动时打开（backgroundTranscribe）" }
        loadSavedPages()

        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled, .latencyCritical],
            reason: "Presenter 定时投影")

        setupWindow()
        if !deckMode { loadStage() }     // 放映模式没有欢迎页、时钟
        setupStatusItem()

        hotKeyHandler = { [weak self] id in self?.handleHotKey(id) }
        setupHotkeys()
        if deckMode { startDeck() }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake(_:)),
                                                          name: NSWorkspace.didWakeNotification, object: nil)

        buildTimeline(appNow())
        if let h = holdArg, !testMode, h.index >= 0, h.index < timeline.count, h.until > appNow() {
            holdIndex = h.index
            holdUntil = h.until
            writeLog("重新启动前延长过：\(showLabel(timeline[h.index].show)) 保持到 \(hms(h.until))")
        }
        lateLaunch = !testMode && sceneForEvent(baseIndex(appNow())) == .quit
        setupGDrive()
        if gdriveReady && !lateLaunch && !deckMode {   // 放映模式不用 PDF
            let lead = cfg.gdrive.recheckBeforeMinutes * 60 + 60
            for (j, e) in timeline.enumerated() where isPDFShow(e.show) && e.at.timeIntervalSince(appNow()) <= lead {
                gdriveRechecked.insert(j)
            }
            startGDriveFetch(pdfKeys(), force: false, reason: "启动时下载今天的 PDF", announce: true)
            startTermsFetch()
        }
        if !lateLaunch { startGlossaryLocalFetch() }
        startCaptionServer()
        logSummary()
        periodicChecks()
        if uploadReady && cfg.upload.onLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + cfg.upload.launchDelaySeconds) { [weak self] in
                self?.startUpload(reason: "启动后补传", wait: 300)
            }
        }

        let t = Timer(timeInterval: 0.05, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()

        // 启动提示：等第一次检查 PDF 文件夹完成后显示；最多等 2 秒
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.showLaunchHUD() }
    }

    /// 退出前要写完的记录（快捷键报告、Kaleo 最后几句、识别器里还没写的句子）。退出前上传时先做这一步，只做一次
    func finishRecording() {
        guard !recordingFinished else { return }
        recordingFinished = true
        applicationWillTerminateHotkeyReport()
        flushKaleo(final: true)
        stopRecognizer("Presenter 退出")
    }

    /// 退出前上传：先把记录写完，再上传（最多等 upload.quitWaitSeconds 秒），然后才真正退出
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 重新启动时不上传：直播中不要多等，重开后 launchDelaySeconds 秒会补传
        guard !quitUploadDone, !reviewMode, !restarting, uploadReady, cfg.upload.onQuit else { return .terminateNow }
        quitUploadDone = true
        finishRecording()
        let wait = cfg.upload.quitWaitSeconds
        infoHUD.show("正在上传记录到 Google Drive…（最多 \(Int(wait)) 秒，传完自动退出）", on: builtInScreen() ?? NSScreen.main, seconds: nil)
        var replied = false
        let done = {
            guard !replied else { return }
            replied = true
            writeLog("Presenter 退出")
            sender.reply(toApplicationShouldTerminate: true)
        }
        startUpload(reason: "退出前", wait: wait) { done() }
        // 保险：上传卡住了也照样退出（用 run loop 的 Timer，不用 DispatchQueue.main，原因见 startUpload）
        let guardTimer = Timer(timeInterval: wait + 10, repeats: false) { _ in
            if !replied { writeLog("⚠️ 上传超时，直接退出（没传完的下次启动时补传）") }
            done()
        }
        RunLoop.main.add(guardTimer, forMode: .common)
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        finishRecording()
        slides?.stop()                  // 只断开连接，Chrome 保持打开
        captionServer?.stop()
        hotKeys.unregisterAll()
        if let a = activity { ProcessInfo.processInfo.endActivity(a) }
        writeLog("===== Presenter 退出 =====")
    }

    // 程序已在运行时又被双击 / open：显示状态提示（新的启动参数不会生效）
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        writeLog("再次打开：程序已在运行，新的启动参数不会生效")
        var note = "要换成测试模式等其他参数，请先退出"
        if let q = hotkeyLabels[.quit] { note += "（\(q)）" }
        note += "再打开"
        showHUD(title: "Presenter 已经在运行", note: note, seconds: 8)
        return false
    }

    func parseArgs() {
        let args = Array(CommandLine.arguments.dropFirst())
        var i = 0
        func value() -> String? {
            i += 1
            return i < args.count ? args[i] : nil
        }
        while i < args.count {
            switch args[i] {
            case "--test":
                testMode = true
            case "--countdown":
                if let v = value(), let d = Double(v), d > 0 { testCountdown = d }
            case "--pdftime":
                if let v = value(), let d = Double(v), d > 0 { testPDFTime = d }
            case "--at":
                if let v = value() { atArg = parseHMS(v) }
            case "--dir":
                dirArg = value()
            case "--input":
                inputArg = value() ?? ""
            case "--channel":
                if let v = value(), let n = Int(v), n >= 0 { channelArg = n }
            case "--lang":
                if let v = value() { langArg = v.lowercased().hasPrefix("en") ? "en-US" : "zh-CN" }
            case "--upload":
                uploadArg = true
            case "--review":
                reviewMode = true
                if i + 1 < args.count, !args[i + 1].hasPrefix("--") { reviewArg = value() }
            case "--slides":
                // Google Slides 模式；后面可以跟网址（不写就用 slides.url）
                deckApp = .googleSlides
                if i + 1 < args.count, !args[i + 1].hasPrefix("--") { slidesURLArg = value() }
            case "--keynote":
                // Keynote 模式；后面可以跟文件（不写就用 keynote.file；都没有就控制 Keynote 最前面的文件）
                deckApp = .keynote
                if i + 1 < args.count, !args[i + 1].hasPrefix("--") { keynoteFileArg = value() }
            case "--nobackground":
                noBackgroundArg = true
            case "--hold":
                // 重新启动时带来的“延长”：时间表第几项、延长到什么时候（Unix 秒）
                if let a = value(), let idx = Int(a), let b = value(), let ts = Double(b) { holdArg = (idx, Date(timeIntervalSince1970: ts)) }
            case "--apple":
                captionSourceArg = "apple"
            case "--kaleo":
                captionSourceArg = "kaleo"
            case "--caption":
                captionForced = true
            case "--nogdrive":
                noGDrive = true
            case "--nocaption":
                captionForced = false
            case "--date":
                if let v = value() {
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "en_US_POSIX")
                    f.dateFormat = "yyyyMMdd"
                    dateOverride = f.date(from: v)
                }
            default:
                break
            }
            i += 1
        }
    }

    func setupLog() {
        let url = baseDir.appendingPathComponent("presenter.log")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber, size.intValue > 2_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        logFileURL = url
    }
}
