import Foundation

extension AppDelegate {

    // MARK: 重新读取设置（直播中改了 config-local.json，不用重开 Presenter）

    /// 两个设置文件的修改时间和大小（变了 = 有人存盘了）
    func configFilesStamp() -> String {
        return configFileNames.map { n -> String in
            guard let a = try? FileManager.default.attributesOfItem(atPath: baseDir.appendingPathComponent(n).path) else { return "-" }
            let m = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(m)/\((a[.size] as? NSNumber)?.intValue ?? 0)"
        }.joined(separator: "|")
    }

    /// 启动参数 --input / --channel / --lang 优先于设置文件
    func applyArgOverrides(_ c: inout PresenterConfig) {
        if let v = inputArg { c.caption.apple.inputDevice = v.trimmingCharacters(in: .whitespaces) }
        if let v = channelArg { c.caption.apple.channel = v }
        if let v = langArg { c.caption.apple.language = v }
    }

    /// 读设置之后记下：文件的样子（下次比对改了什么）、读设置时发现的问题、文件修改时间
    func rememberConfig(_ snapshot: PresenterConfig, problemsFrom p0: Int) {
        fileCfg = snapshot
        configProblems = p0 < problems.count ? Array(problems[p0...]) : []
        configStamp = configFilesStamp()
        configStampPending = nil
        configFilesSeen = Set(configFileNames.filter { FileManager.default.fileExists(atPath: baseDir.appendingPathComponent($0).path) })
    }

    /// 每 2 秒（periodicChecks）：设置文件存盘了 → 下一次检查时修改时间没再变（确认写完）→ 重新读取
    func checkConfigFiles() {
        guard !reviewMode, !restarting, !recordingFinished else { return }
        let s = configFilesStamp()
        if s == configStamp {
            configStampPending = nil
            return
        }
        guard s == configStampPending else {
            configStampPending = s
            return
        }
        configStampPending = nil
        if cfg.autoReloadConfig {
            reloadConfig("设置文件存盘了，自动")
        } else {
            configStamp = s
            let k = hotkeyLabels[.reloadConfig].map { "按 \($0)" } ?? "菜单 › 工具 › 重新读取设置"
            writeLog("设置文件改了（autoReloadConfig 是 false，没有自动读）")
            infoHUD.show("设置文件改了：\(k) 生效", on: builtInScreen(), seconds: 6)
        }
    }

    /// 设置文件能不能读：nil = 没问题（或没有这个文件）；否则是给人看的原因
    func configFileError(_ name: String) -> String? {
        let url = baseDir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return configFilesSeen.contains(name) ? "\(name) 不见了（被删掉或改了名字）" : nil
        }
        guard let data = try? Data(contentsOf: url) else { return "\(name) 读不出来" }
        do {
            if try JSONSerialization.jsonObject(with: data, options: []) is [String: Any] { return nil }
            return "\(name) 最外层不是 { … }"
        } catch {
            var msg = "\(name) 格式有误"
            let d = ((error as NSError).userInfo["NSDebugDescription"] as? String) ?? ""
            if let r = d.range(of: "line [0-9]+", options: .regularExpression) {
                msg += "（第 \(d[r].dropFirst(5)) 行附近）"
            }
            return msg
        }
    }

    @objc func menuReloadConfig() { reloadConfig("菜单") }

    /// 重新读取 config.json + config-local.json，和上次读到的比对，改了的设置马上生效；
    /// 只有少数几项（字幕条透明背景、caption.textSelector）要重新启动才生效。
    /// 文件格式有误（或 config-local.json 不见了）就什么都不改，仍用原来的设置
    func reloadConfig(_ why: String) {
        configStamp = configFilesStamp()
        configStampPending = nil
        let errs = configFileNames.compactMap { configFileError($0) }
        if !errs.isEmpty {
            writeLog("⚠️ 重新读取设置（\(why)）：" + errs.joined(separator: "；") + "。没有生效，仍用原来的设置")
            infoHUD.show("⚠️ 设置没有生效，仍用原来的设置\n" + errs.joined(separator: "\n")
                         + "\n常见原因：引号要英文直引号 \"，每项之间要逗号，最后一项后面不要逗号\n改好存盘后自动再读", on: builtInScreen(), seconds: 12)
            return
        }
        writeLog("===== 重新读取设置（\(why)）=====")
        let old = fileCfg               // 上次从文件读到的
        let eff = cfg                   // 正在用的（含菜单里临时改的）
        let oldNames = pdfDisplayNames
        let oldValid = validEvents
        let oldRules = rulePatterns
        let oldTerms = termsRule?.pattern
        let oldFallback = fallbackDate
        problems.removeAll { configProblems.contains($0) }
        let p0 = problems.count
        let problemsBefore = Set(problems)
        var notes: [String] = []        // 其他提示
        cfg = PresenterConfig()
        pdfDisplayNames = defaultPDFDisplayNames
        loadConfig()
        applyArgOverrides(&cfg)
        let new = cfg
        if !applyEvents(keepOnError: true) {
            cfg.events = eff.events
            cfg.pdfPatterns = eff.pdfPatterns
            notes.append("时间表有错（见下面），仍用原来的时间表")
        }
        compileRules()
        captionFrom = nil
        captionTo = nil
        validateCaption()
        computeCaptionDay()
        compileTranscriptRules()
        rememberConfig(new, problemsFrom: p0)     // Google Drive 的问题不算（只在 gdrive 改了时重新检查）

        var done: [String] = []         // 已生效
        var restart: [String] = []      // 要重新启动才生效
        let ap = new.caption.apple, oap = old.caption.apple

        // 菜单里临时改的，文件里这一项没改：照旧
        if new.obs.visibility == old.obs.visibility { cfg.obs.visibility = eff.obs.visibility }
        // 字幕条透明背景要在建窗口时设：透明 ↔ 不透明要重开
        let newClear = new.caption.background.lowercased() == "transparent"
        if newClear != (old.caption.background.lowercased() == "transparent") {
            cfg.caption.background = eff.caption.background
            restart.append("caption.background（透明 ↔ 不透明）")
        } else if newClear {
            cfg.caption.background = eff.caption.background     // 透明（或这台 Mac 不支持透明时换成的黑色）照旧
        }
        if new.caption.textSelector != old.caption.textSelector { restart.append("caption.textSelector") }

        // 时间表、PDF 文件名规则、日期格式、PDF 文件夹、今日术语文件规则
        let fileRulesChanged = new.pdfPatterns != old.pdfPatterns || new.dateFormat != old.dateFormat
            || new.nextSundayOn != old.nextSundayOn || new.pdfFolder != old.pdfFolder
            || new.glossary.enabled != old.glossary.enabled || new.glossary.termsFile != old.glossary.termsFile
        if fileRulesChanged {
            if rulePatterns != oldRules || termsRule?.pattern != oldTerms || fallbackDate != oldFallback || new.pdfFolder != old.pdfFolder {
                done.append("PDF 文件夹 / 文件名规则")
            }
        }
        let validKey: ([ValidEvent]) -> [String] = { $0.map { "\(seconds($0.t)) \($0.show)" } }
        if validKey(validEvents) != validKey(oldValid) {
            if let w = rebuildTimelineForReload(oldValid: oldValid, eff: eff) {
                notes.append(w)
            } else {
                done.append("时间表")
            }
        }
        if pdfDisplayNames != oldNames { done.append("pdfNames") }
        if new.extendMinutes != old.extendMinutes || new.warnSeconds != old.warnSeconds || new.warnFor != old.warnFor {
            done.append("extend")
        }

        // Google Drive 下载
        if new.gdrive != old.gdrive {
            let g = new.gdrive, og = old.gdrive
            if g.enabled != og.enabled || g.rclone != og.rclone || g.remote != og.remote
                || g.folderId != og.folderId || g.serviceAccountFile != og.serviceAccountFile {
                problems.removeAll { $0 == gdriveSetupProblem }
                gdriveReady = false
                gdriveSetupProblem = nil
                gdriveExe = nil
                setupGDrive()
            }
            done.append("gdrive")
        }
        if fileRulesChanged || new.gdrive != old.gdrive {
            rescanNow()
            if gdriveReady {
                startGDriveFetch(pdfKeys(), force: false, reason: "设置改了，重新检查", announce: false)
                startTermsFetch()
            }
            // 正在显示的 PDF 换成了别的文件：换上（停在同一页）
            if let k = pdfShownKey, let u = scan.matches[k], docCache[k]?.url != u { reloadShownPDFKeepingPage() }
        }

        // 字幕显示时段
        if new.caption.when != old.caption.when || new.caption.showDuring != old.caption.showDuring
            || new.caption.from != old.caption.from || new.caption.to != old.caption.to {
            done.append("字幕时段（caption.when / showDuring / from / to）")
        }
        // 字幕条样式
        let c = new.caption, oc = old.caption
        if c.heightPercent != oc.heightPercent || c.overlay != oc.overlay {
            layoutContent()
            done.append("字幕条大小 / 位置")
        }
        if c.color != oc.color || c.background != oc.background || c.lines != oc.lines || c.marginPercent != oc.marginPercent {
            applyCaptionStyle()
            done.append("字幕条颜色 / 行数 / 留白")
        }
        if c.mode != oc.mode { setCaptionMode(c.mode); done.append("caption.mode") }
        if c.pageZoom != oc.pageZoom { applySourceMode(); done.append("caption.pageZoom") }
        if c.url != oc.url {
            if sourceRequested { loadSource("设置里的网址改了") }
            done.append("caption.url")
        }
        if c.reloadIfStaleMinutes != oc.reloadIfStaleMinutes || ap.clearAfterSeconds != oap.clearAfterSeconds { done.append("caption 其他") }
        if c.source != oc.source {
            setCaptionSource(c.source)
            if captionSource == c.source { done.append("caption.source") } else { notes.append("本机识别不可用，字幕来源仍是 Kaleo") }
        }

        // 本机识别
        var restartRecognizer = false
        if ap.language != oap.language {
            appleLanguage = ap.language
            restartRecognizer = true
            done.append("识别语言 \(languageName(ap.language))")
        }
        if ap.translateTo != oap.translateTo { restartRecognizer = true; done.append("translateTo") }
        if ap.inputDevice != oap.inputDevice || ap.channel != oap.channel {
            restartRecognizer = true
            done.append("音频输入 \(ap.inputDevice.isEmpty ? "系统默认" : ap.inputDevice)" + (ap.channel > 0 ? " 第 \(ap.channel) 路" : ""))
        }
        if ap.display != oap.display {
            appleDisplay = ap.display
            if recognizer?.running == true { transcriptHeaderPending = true }
            refreshCaptionDisplay()
            done.append("字幕显示原文/译文")
        }
        if ap.sentenceMode != oap.sentenceMode {
            sentenceMode = ap.sentenceMode
            recognizer?.sentenceMode = ap.sentenceMode
            done.append("整句翻译")
        }
        if ap.translationQuality != oap.translationQuality {
            highFidelity = ap.translationQuality != "fast"
            recognizer?.highFidelity = highFidelity
            done.append("翻译质量")
        }
        if ap.sentenceMaxSeconds != oap.sentenceMaxSeconds || ap.sentencePauseSeconds != oap.sentencePauseSeconds
            || ap.autoPunctuation != oap.autoPunctuation || ap.pauseComma != oap.pauseComma || ap.pausePeriod != oap.pausePeriod {
            if let r = recognizer {
                r.sentenceMaxSeconds = ap.sentenceMaxSeconds
                r.sentencePause = ap.sentencePauseSeconds
                r.autoPunctuation = ap.autoPunctuation
                r.pauseComma = ap.pauseComma
                r.pausePeriod = ap.pausePeriod
            }
            done.append("整句 / 补标点的秒数")
        }
        if ap.transcribeStart != oap.transcribeStart || ap.transcribeStop != oap.transcribeStop {
            slideInfo = [:]
            slideWant = nil
            updateSlideInfo()
            done.append("识别开始/结束标记")
        }
        if ap.transcribeStopDelay != oap.transcribeStopDelay || ap.saveTranscript != oap.saveTranscript { done.append("识别记录设置") }
        if ap.backgroundTranscribe != oap.backgroundTranscribe {
            notes.append("backgroundTranscribe 只在启动时用；现在要开/关后台识别请按 \(hotkeyLabels[.transcribe] ?? "菜单")")
        }
        if restartRecognizer, let r = recognizer, r.running { startRecognizer("设置改了") }

        // OBS 字幕
        let o = new.obs, oo = old.obs
        if o.enabled != oo.enabled || o.port != oo.port {
            captionServer?.stop()
            captionServer = nil
            startCaptionServer()
            done.append(o.enabled ? "OBS 字幕页 http://127.0.0.1:\(o.port)/caption" + (o.port != oo.port ? "（端口改了：OBS 里的网址也要改）" : "") : "OBS 字幕页已关")
        }
        if o.lines != oo.lines || o.heightPercent != oo.heightPercent || o.bottomPercent != oo.bottomPercent
            || o.marginPercent != oo.marginPercent || o.background != oo.background || o.color != oo.color {
            done.append("OBS 字幕样式（OBS 里的网页几秒内自动刷新）")
        }
        if o.visibility != oo.visibility { done.append("obs.visibility") }

        // Google Slides 模式
        if new.slides != old.slides {
            let sl = new.slides, osl = old.slides
            if !slidesMode {
                done.append("slides（Slides 模式用）")
            } else {
                if sl.chrome != osl.chrome || sl.profile != osl.profile || sl.port != osl.port {
                    restart.append("slides.chrome / profile / port")
                }
                if sl.captionHeightPercent != osl.captionHeightPercent {
                    layoutContent()
                    done.append("Slides 字幕条高度")
                }
                if sl.transcriptName != osl.transcriptName { done.append("Slides 字幕记录文件名") }
                if sl.fullscreenOnLaunch != osl.fullscreenOnLaunch { done.append("slides.fullscreenOnLaunch（下次启动用）") }
                if sl.url != osl.url || sl.present != osl.present {
                    if slidesURLArg == nil, let u = slidesTargetURL() {
                        slides?.open(url: u)        // 已经开着的切过去，没开的开新标签页
                        done.append("slides.url（已打开）")
                    } else {
                        done.append("slides.url" + (slidesURLArg != nil ? "（这次用的是启动参数里的网址，没有换）" : ""))
                    }
                }
            }
        }

        // Keynote 模式
        if new.keynote != old.keynote {
            let k = new.keynote, ok = old.keynote
            if !keynoteMode {
                done.append("keynote（Keynote 模式用）")
            } else {
                if k.captionHeightPercent != ok.captionHeightPercent {
                    layoutContent()
                    done.append("Keynote 字幕条高度")
                }
                if k.transcriptName != ok.transcriptName { done.append("Keynote 字幕记录文件名") }
                // 换文件会关掉别的文件、可能停掉放映：不自动做
                if k.file != ok.file { done.append("keynote.file（下次启动用；现在要换文件用菜单“打开 Keynote 文件…”）") }
            }
        }

        // 其他
        if new.preview != old.preview {
            previewKey = ""
            previewTick()
            done.append("幻灯片预览")
        }
        if new.glossary != old.glossary {
            rebuildGlossary("设置改了")
            done.append("术语表设置")
        }
        if !transcriptRulesEqual(new.transcriptRules, old.transcriptRules) || new.transcriptDefault != old.transcriptDefault {
            done.append("字幕记录分文件（下一段识别开始用）")
        }
        if new.hotkeys != old.hotkeys {
            hotKeys.unregisterAll()
            hotkeyActions = [:]
            hotkeyCombos = [:]
            hotkeyLabels = [:]
            hotkeyReport = []
            hotkeyProblems = 0
            setupHotkeys()
            done.append("快捷键" + (hotkeyProblems > 0 ? "（有 ⚠️，见菜单“快捷键”）" : ""))
        }
        if new.screenName != old.screenName {
            if currentScene.isVisible { placePanel() }
            layoutContent()
            done.append("screenName")
        }
        if new.disk != old.disk {
            checkDisk(force: true)
            done.append("磁盘提醒")
        }
        if new.upload != old.upload { done.append("upload") }
        if new.hotkeyStats != old.hotkeyStats { done.append("hotkeyStats") }
        if new.autoReloadConfig != old.autoReloadConfig {
            done.append("autoReloadConfig = \(new.autoReloadConfig)")
        }

        let newProblems = problems.filter { !problemsBefore.contains($0) }
        writeLog("重新读取设置：" + (done.isEmpty ? "没有要改的设置" : "已生效 " + done.joined(separator: "、")))
        for r in restart { writeLog("⚠️ 要重新启动 Presenter 才生效：\(r)") }
        for n in notes { writeLog("⚠️ " + n) }
        for p in newProblems { writeLog("⚠️ " + p) }

        var lines: [String] = []
        if done.isEmpty && restart.isEmpty && notes.isEmpty {
            lines.append("设置已重新读取：没有要改的设置")
        } else if !done.isEmpty {
            lines.append("✅ 设置已生效：" + done.joined(separator: "、"))
        } else {
            lines.append("设置已重新读取")
        }
        if !restart.isEmpty {
            lines.append("⚠️ 要重新启动 Presenter 才生效：" + restart.joined(separator: "、")
                         + (hotkeyLabels[.restart].map { "（4 秒内连按两下 \($0)）" } ?? ""))
        }
        lines += notes.map { "⚠️ " + $0 }
        lines += newProblems.prefix(5).map { "⚠️ " + $0 }
        infoHUD.show(lines.joined(separator: "\n"), on: builtInScreen(), seconds: restart.isEmpty && notes.isEmpty && newProblems.isEmpty ? 5 : 10)
        tick()
    }

    func transcriptRulesEqual(_ a: [[String: Any]], _ b: [[String: Any]]) -> Bool {
        func text(_ x: [[String: Any]]) -> Data? {
            return try? JSONSerialization.data(withJSONObject: x, options: [.sortedKeys])
        }
        return text(a) == text(b)
    }

    /// 时间表改了：按新时间表重排今天的时间。延长、手动切换尽量保留（同一个画面）；
    /// 新时间表里退出时间已经过了的，不换（免得 Presenter 马上退出），返回提示
    func rebuildTimelineForReload(oldValid: [ValidEvent], eff: PresenterConfig) -> String? {
        let now = appNow()
        let oldTimeline = timeline
        let oldHold = (index: holdIndex, until: holdUntil)
        let oldManual = (scene: manual, index: manualIndex)
        let oldChecked = gdriveRechecked
        func tag(_ e: TimelineEvent) -> String { return "\(e.show)@\(e.at.timeIntervalSince1970)" }
        let holdShow = holdUntil != nil && holdIndex >= 0 && holdIndex < oldTimeline.count ? oldTimeline[holdIndex].show : nil
        let manualShow = manual != nil && manualIndex >= 0 && manualIndex < oldTimeline.count ? oldTimeline[manualIndex].show : nil
        let checkedTags = Set(oldChecked.compactMap { $0 < oldTimeline.count ? tag(oldTimeline[$0]) : nil })

        // 测试模式的时间表从启动时排起：照原来的起点重排
        if testMode, let first = oldTimeline.first {
            buildTimeline(first.at.addingTimeInterval(-1.5))
        } else {
            buildTimeline(now)
        }
        if let hs = holdShow {
            if let j = timeline.indices.last(where: { timeline[$0].show == hs && timeline[$0].at <= now }) {
                holdIndex = j
            } else {
                holdIndex = -1
                holdUntil = nil
                writeLog("新时间表里找不到延长中的“\(showLabel(hs))”，取消延长")
            }
        }
        if let ms = manualShow { manualIndex = manualIndexFor(ms, now: now) }
        gdriveRechecked = Set(timeline.indices.filter { checkedTags.contains(tag(timeline[$0])) })

        let wasQuit: Bool = { if case .quit = currentScene { return true }; return false }()
        if !wasQuit, sceneForEvent(baseIndex(now)) == .quit {
            validEvents = oldValid
            timeline = oldTimeline
            holdIndex = oldHold.index
            holdUntil = oldHold.until
            manual = oldManual.scene
            manualIndex = oldManual.index
            gdriveRechecked = oldChecked
            cfg.events = eff.events
            let msg = "新时间表的退出时间已经过了：时间表没有改（免得 Presenter 马上退出）"
            writeLog("⚠️ " + msg + "；仍用 " + timelineSummary(" → "))
            return msg
        }
        return nil
    }
}
