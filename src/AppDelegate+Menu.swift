import Cocoa

extension AppDelegate {

    // MARK: 菜单栏

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        statusItem.button?.title = "⏱"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func addInfo(_ menu: NSMenu, _ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    func addAction(_ menu: NSMenu, _ action: HotAction?, _ title: String, _ selector: Selector,
                   on: Bool = false, object: Any? = nil) {
        var text = title
        if let a = action, let label = hotkeyLabels[a] { text += "      " + label }
        let item = NSMenuItem(title: text, action: selector, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        item.representedObject = object
        menu.addItem(item)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if slidesMode { addSlidesInfoMenu(menu) } else { addTimelineInfoMenu(menu) }
        if let sc = targetScreen() {
            addInfo(menu, "投影屏：✅ \(screenLabel(sc))")
        } else {
            addInfo(menu, testMode ? "投影屏：未检测到（测试模式用小窗预览）" : "投影屏：⚠️ 未检测到（需要“扩展”模式，不要镜像）")
        }
        for p in problems { addInfo(menu, "⚠️ \(p)") }
        if let free = diskFreeGB {
            addInfo(menu, (diskLevel > 0 ? "磁盘：⚠️ 只剩 " : "磁盘：✅ 剩余 ") + gbText(free)
                    + (diskLevel > 0 ? "（低于 \(gbText(diskLevel == 2 ? cfg.disk.criticalGB : cfg.disk.warnGB))，请清理旧的 OBS 录像）" : ""))
        }
        menu.addItem(NSMenuItem.separator())

        if slidesMode { addSlidesActionMenu(menu) } else { addTimelineActionMenu(menu) }
        menu.addItem(NSMenuItem.separator())

        // 实时翻译
        let capItem = NSMenuItem(title: "实时翻译" + (captionVisible ? "（显示中）" : ""), action: nil, keyEquivalent: "")
        let cm = NSMenu()
        addInfo(cm, captionDayText())
        cm.addItem(NSMenuItem.separator())
        addInfo(cm, "字幕来源：")
        addAction(cm, nil, "Kaleo 网页", #selector(menuSourceKaleo), on: captionSource == "kaleo")
        addAction(cm, nil, "本机识别 + 翻译（Apple）", #selector(menuSourceApple), on: captionSource == "apple")
        addAction(cm, .captionSource, "切换字幕来源", #selector(menuSourceToggle))
        cm.addItem(NSMenuItem.separator())
        addAction(cm, .caption, "显示/隐藏（切换）", #selector(menuCaptionToggle))
        addAction(cm, nil, slidesMode ? "自动（Slides 模式：启动时隐藏）" : "自动（按日期和时间表）", #selector(menuCaptionAuto), on: captionOverride == nil)
        addAction(cm, nil, "显示", #selector(menuCaptionOn), on: captionOverride == true)
        addAction(cm, nil, "隐藏", #selector(menuCaptionOff), on: captionOverride == false)
        if !slidesMode { addInfo(cm, "（手动显示/隐藏到下一个自动开关时间为止）") }
        cm.addItem(NSMenuItem.separator())
        // 本机识别
        addInfo(cm, "本机识别：\(appleStatus)")
        if let p = recognizer?.translationProblem { addInfo(cm, "翻译：⚠️ \(p)") }
        addAction(cm, nil, "识别普通话（翻成英语）", #selector(menuAppleZh), on: appleLanguage.hasPrefix("zh"))
        addAction(cm, nil, "识别英语（翻成中文）", #selector(menuAppleEn), on: appleLanguage.hasPrefix("en"))
        addAction(cm, .captionLanguage, "切换识别语言", #selector(menuAppleLangToggle))
        addAction(cm, .showBoth, "显示：原文 + 译文", #selector(menuAppleBoth), on: appleDisplay == "both")
        addAction(cm, .showTranslation, "显示：只显示译文", #selector(menuAppleTranslation), on: appleDisplay == "translation")
        addAction(cm, .showOriginal, "显示：只显示原文", #selector(menuAppleOriginal), on: appleDisplay == "original")
        addAction(cm, .sentenceMode, "整句翻译（一句说完再翻，更准）", #selector(menuSentenceToggle), on: sentenceMode)
        addAction(cm, .transcribe, "后台识别并记录（不管字幕来源和是否显示）", #selector(menuTranscribeToggle), on: backgroundTranscribe)
        if hasSlideMarks {
            for k in pdfKeys() {
                if let i = slideInfo[k], i.hasMarks { addInfo(cm, "　按幻灯片标记自动开关：\(pdfName(k)) \(i.rangesText)") }
            }
            if let t = slideStopAt { addInfo(cm, "　\(Int(max(0, t.timeIntervalSinceNow))) 秒后停止后台识别") }
        } else if !slidesMode {
            addInfo(cm, "　今天的 PDF 里没有识别标记（不自动开关）")
        }
        addAction(cm, nil, "翻译质量：高保真（Apple Intelligence 可用时）", #selector(menuQualityHigh), on: highFidelity)
        addAction(cm, nil, "翻译质量：快速", #selector(menuQualityFast), on: !highFidelity)
        if let st = recognizer?.translationStats, !st.isEmpty { addInfo(cm, st) }
        // 术语表和字幕记录
        let gItem = NSMenuItem(title: "术语表和字幕记录" + (glossaryProblems.isEmpty ? "" : " ⚠️"), action: nil, keyEquivalent: "")
        let gm = NSMenu()
        addInfo(gm, glossaryInfo)
        if let g = glossary, !g.todayTerms.isEmpty {
            let shown = g.todayTerms.prefix(12).joined(separator: "、")
            addInfo(gm, "今日术语：" + shown + (g.todayTerms.count > 12 ? " 等 \(g.todayTerms.count) 个" : ""))
        }
        if gdriveReady && cfg.glossary.fromGoogleDrive, let st = gdriveStatus["terms"] { addInfo(gm, "Google Drive 今日术语：\(st)") }
        if uploadReady && cfg.glossary.localFromGoogleDrive, let st = gdriveStatus["glossaryLocal"] {
            addInfo(gm, "Google Drive 教会术语表：\(st)")
        }
        if !glossaryProblems.isEmpty { addInfo(gm, "⚠️ 术语表有 \(glossaryProblems.count) 行看不懂（详见日志）") }
        addAction(gm, nil, "打开教会术语表 glossary-local.csv", #selector(menuOpenGlossary))
        if let t = scan.terms { addAction(gm, nil, "打开今日术语 \(t.lastPathComponent)", #selector(menuOpenTerms)) }
        addAction(gm, nil, "重新载入术语表", #selector(menuReloadGlossary))
        gm.addItem(NSMenuItem.separator())
        addAction(gm, nil, "打开今天的字幕记录", #selector(menuOpenTranscript))
        addAction(gm, nil, reviewBusy ? "正在复查…" : "复查最近一天的字幕记录（生成 review 文件）", #selector(menuReview))
        addAction(gm, nil, "打开字幕记录文件夹", #selector(menuOpenTranscriptFolder))
        gItem.submenu = gm
        cm.addItem(gItem)
        addInfo(cm, "音频输入：\(cfg.caption.apple.inputDevice.isEmpty ? "系统默认输入" : cfg.caption.apple.inputDevice)"
                + (cfg.caption.apple.channel > 0 ? "，第 \(cfg.caption.apple.channel) 路" : ""))
        if let names = recognizer?.inputNames(), !names.isEmpty {
            addInfo(cm, "这台 Mac 的音频输入：" + names.joined(separator: "、"))
        }
        cm.addItem(NSMenuItem.separator())
        // OBS
        addInfo(cm, obsStatusText())
        if cfg.obs.enabled && captionServer != nil {
            addAction(cm, nil, "复制 OBS 字幕网址（浏览器来源用）", #selector(menuCopyOBSURL))
            addAction(cm, nil, "在浏览器里预览 OBS 字幕页", #selector(menuOpenOBSPage))
            addAction(cm, nil, "OBS 字幕：跟投影字幕条一起显示/隐藏", #selector(menuOBSSame), on: cfg.obs.visibility == "same")
            addAction(cm, nil, "OBS 字幕：字幕时段内一直显示（投影上隐藏也显示）", #selector(menuOBSAuto), on: cfg.obs.visibility == "auto")
            addAction(cm, .obsCaption, "OBS 字幕：手动关闭（只关直播画面，投影照旧）", #selector(menuOBSHiddenToggle), on: obsHidden)
        }
        cm.addItem(NSMenuItem.separator())
        // Kaleo
        addInfo(cm, "Kaleo 网页：" + (sourceRequested ? sourceState : "未载入（需要时自动载入）"))
        addInfo(cm, captionTextStatus())
        if let p = captionPath { addInfo(cm, "文字区域：\(p)") }
        addAction(cm, nil, "显示方式：提取文字（大字）", #selector(menuCaptionText), on: captionMode == "text")
        addAction(cm, nil, "显示方式：原网页", #selector(menuCaptionPage), on: captionMode == "page")
        cm.addItem(NSMenuItem.separator())
        addAction(cm, nil, "重新载入翻译网页", #selector(menuCaptionReload))
        addAction(cm, nil, "打开可点击的翻译网页窗口（首次设置用）", #selector(menuCaptionSetup))
        addAction(cm, nil, "保存网页结构和截图（发给开发者调整用）", #selector(menuCaptionDump))
        capItem.submenu = cm
        menu.addItem(capItem)
        menu.addItem(NSMenuItem.separator())

        let tools = NSMenuItem(title: "工具", action: nil, keyEquivalent: "")
        let tm = NSMenu()
        addAction(tm, nil, "打开 Presenter 文件夹", #selector(menuOpenBase))
        addAction(tm, nil, "查看日志", #selector(menuOpenLog))
        addAction(tm, .reloadConfig, "重新读取设置（config-local.json，不用重开）", #selector(menuReloadConfig))
        addInfo(tm, cfg.autoReloadConfig ? "　改了设置文件存盘后会自动重新读取" : "　自动重新读取已关（autoReloadConfig）")
        tm.addItem(NSMenuItem.separator())
        if uploadReady {
            addAction(tm, nil, uploadBusy ? "正在上传记录到 Google Drive…" : "上传记录到 Google Drive（现在）", #selector(menuUploadNow))
            addInfo(tm, "上次上传：\(uploadStatus)")
        } else {
            addInfo(tm, "上传记录到 Google Drive：没有设置（config-local.json 的 upload.url / token）")
        }
        tools.submenu = tm
        menu.addItem(tools)

        let hk = NSMenuItem(title: hotkeyProblems > 0 ? "快捷键 ⚠️" : "快捷键", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for line in hotkeyReport { sub.addItem(NSMenuItem(title: line, action: nil, keyEquivalent: "")) }
        sub.addItem(NSMenuItem.separator())
        sub.addItem(NSMenuItem(title: obsSummary, action: nil, keyEquivalent: ""))
        sub.addItem(NSMenuItem(title: "修改：在 config-local.json 里改 hotkeys，存盘后自动生效", action: nil, keyEquivalent: ""))
        hk.submenu = sub
        menu.addItem(hk)
        menu.addItem(NSMenuItem.separator())

        addAction(menu, .restart, "重新启动 Presenter（投影回到现在这页）", #selector(menuRestart))
        let quit = NSMenuItem(title: "退出 Presenter", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    /// 时间表、当前画面、PDF（Slides 模式换成 addSlidesInfoMenu）
    func addTimelineInfoMenu(_ menu: NSMenu) {
        addInfo(menu, "时间表" + (testMode ? "（测试）" : "") + "：")
        for (i, e) in timeline.enumerated() {
            let mark = i == sceneIndex ? "▶ " : "　 "
            var line = "\(mark)\(shortTime(e.at))  \(showLabel(e.show))"
            if let u = holdUntil, holdIndex == i { line += "（已延长到 \(shortTime(u))）" }
            addInfo(menu, line)
        }
        addInfo(menu, "当前：\(currentScene.label)" + (manual == nil ? "（自动）" : "（手动）"))
        menu.addItem(NSMenuItem.separator())

        // PDF：主菜单只放一行摘要和“重新下载”，其余放进“PDF 文件”二级菜单
        addInfo(menu, "PDF：" + pdfSummary())
        let gdOn = cfg.gdrive.enabled && !noGDrive
        if gdOn && gdriveReady {
            addAction(menu, nil, gdriveBusyKeys.isEmpty ? "从 Google Drive 重新下载" : "正在从 Google Drive 下载…（点击可排队再下载一次）",
                      #selector(menuGDriveFetch))
        }
        let pdfItem = NSMenuItem(title: "PDF 文件", action: nil, keyEquivalent: "")
        let pm = NSMenu()
        addInfo(pm, "PDF 文件夹：\(pdfFolderURL.path)")
        if scan.checked && !scan.readable { addInfo(pm, folderStatus()) }
        for key in pdfKeys() { addInfo(pm, "\(pdfName(key))：\(pdfStatus(key))") }
        if !scan.unused.isEmpty {
            addInfo(pm, "注意：含今天日期但不符合规则（不会使用）：")
            for name in scan.unused.prefix(6) { addInfo(pm, "　　\(name)") }
        }
        if gdOn {
            pm.addItem(NSMenuItem.separator())
            if gdriveReady {
                addInfo(pm, "Google Drive 文件夹：\(cfg.gdrive.folderId)")
                for key in pdfKeys() { addInfo(pm, "　\(pdfName(key))：\(gdriveStatus[key] ?? "—")") }
            } else {
                addInfo(pm, "Google Drive：⚠️ \(gdriveSetupProblem ?? "没有启用")")
            }
        }
        pm.addItem(NSMenuItem.separator())
        addAction(pm, nil, "重新检查 PDF / 重新载入当前 PDF", #selector(menuReload))
        addAction(pm, nil, "打开 PDF 文件夹", #selector(menuOpenPDFFolder))
        if gdOn && gdriveReady {
            addAction(pm, nil, "在浏览器打开 Google Drive 文件夹", #selector(menuGDriveOpen))
        }
        pdfItem.submenu = pm
        menu.addItem(pdfItem)
        addJumpMenu(menu)
    }

    /// 延长、手动切换画面、黑屏、预览（Slides 模式换成 addSlidesActionMenu）
    func addTimelineActionMenu(_ menu: NSMenu) {
        addAction(menu, .extend, "延长当前画面 +\(durationText(extendStep))", #selector(menuExtend))
        // 手动切换（到时间表的下一个时间点自动恢复）
        var seen: [String] = []
        for e in timeline where e.show != "quit" && !seen.contains(e.show) {
            seen.append(e.show)
            var title = "显示 \(showLabel(e.show))"
            var action: HotAction?
            var on = false
            switch e.show {
            case "welcome":
                action = .welcomeNow
                on = manual == .welcome
            case "clock":
                action = .clockNow
                on = manual == .clock
            case "countdown":
                title = "开始倒计时（\(Int(countdownLength(at: -1))) 秒）"
                action = .countdownNow
                if case .countdown? = manual { on = true }
            default:
                on = manual == .pdf(e.show)
            }
            addAction(menu, action, title, #selector(menuShow(_:)), on: on, object: e.show)
        }
        addAction(menu, .pdfNow, "立即显示 PDF（当前或下一个）", #selector(menuPDFNow))
        addAction(menu, .auto, "恢复按时间表（取消延长和手动切换）", #selector(menuAuto),
                  on: manual == nil && holdUntil == nil)
        addAction(menu, .black, "黑屏", #selector(menuBlack), on: !blackView.isHidden)
        if cfg.preview.enabled {
            addAction(menu, .preview, "幻灯片预览（本机屏幕角落：上一页 / 投影中 / 下一页）", #selector(menuPreviewToggle), on: previewOn)
        }
        addInfo(menu, "（手动切换到下一个时间点自动恢复按时间表）")
    }

    @objc func menuShow(_ sender: NSMenuItem) {
        guard let show = sender.representedObject as? String else { return }
        setManual(show)
    }
    @objc func menuExtend() { run(.extend) }
    @objc func menuPDFNow() { run(.pdfNow) }
    @objc func menuAuto() { run(.auto) }
    @objc func menuBlack() { run(.black) }
    @objc func menuCaptionToggle() { run(.caption) }
    @objc func menuTranscribeToggle() { setBackgroundTranscribe(!backgroundTranscribe) }
    @objc func menuSourceKaleo() { setCaptionSource("kaleo") }
    @objc func menuSourceApple() { setCaptionSource("apple") }
    @objc func menuSourceToggle() { run(.captionSource) }
    @objc func menuAppleZh() { setAppleLanguage("zh-CN") }
    @objc func menuAppleEn() { setAppleLanguage("en-US") }
    @objc func menuAppleLangToggle() { run(.captionLanguage) }
    @objc func menuAppleBoth() { setAppleDisplay("both") }
    @objc func menuAppleTranslation() { setAppleDisplay("translation") }
    @objc func menuAppleOriginal() { setAppleDisplay("original") }
    @objc func menuSentenceToggle() { run(.sentenceMode) }
    @objc func menuQualityHigh() { setHighFidelity(true) }
    @objc func menuQualityFast() { setHighFidelity(false) }
    @objc func menuOpenGlossary() {
        let url = glossaryFileURLs().first ?? baseDir.appendingPathComponent("glossary-local.csv")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? "中文,English,中文常被识别成,英文常被识别成,方向\n".write(to: url, atomically: true, encoding: .utf8)
        }
        openInTextEdit(url)
    }
    @objc func menuOpenTerms() {
        if let t = scan.terms { openInTextEdit(t) }
    }
    @objc func menuReloadGlossary() {
        rescanNow()
        rebuildGlossary("手动重新载入", announce: true)
    }
    @objc func menuOpenTranscript() {
        // 正在写的那个文件；没有就打开今天最近写的那个
        if let url = lastTranscriptURL ?? transcripts(on: dayString(appNow())).last,
           FileManager.default.fileExists(atPath: url.path) {
            openInTextEdit(url)
        } else {
            infoHUD.show("今天还没有字幕记录（本机识别开始后才有）", on: builtInScreen(), seconds: 4)
        }
    }
    @objc func menuReview() {
        if let d = newestTranscriptDay() {
            runReview(transcripts(on: d))
        } else {
            infoHUD.show("还没有字幕记录（本机识别开始后才有）", on: builtInScreen(), seconds: 4)
        }
    }
    @objc func menuOpenTranscriptFolder() {
        try? FileManager.default.createDirectory(at: transcriptFolder, withIntermediateDirectories: true, attributes: nil)
        _ = NSWorkspace.shared.open(transcriptFolder)
    }
    @objc func menuCaptionAuto() { setCaptionOverride(nil) }
    @objc func menuCaptionOn() { setCaptionOverride(true) }
    @objc func menuCaptionOff() { setCaptionOverride(false) }
    @objc func menuCaptionText() { setCaptionMode("text") }
    @objc func menuCaptionPage() { setCaptionMode("page") }
    @objc func menuCaptionReload() { loadSource("手动重新载入") }
    @objc func menuCaptionSetup() { openCaptionSetupWindow() }
    @objc func menuCaptionDump() { dumpCaptionPage() }
    @objc func menuCopyOBSURL() {
        guard let s = captionServer else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.url, forType: .string)
        infoHUD.show("已复制：\(s.url)\n在 OBS 里：来源 › + › 浏览器，粘贴到“URL”", on: builtInScreen(), seconds: 5)
    }
    @objc func menuOpenOBSPage() {
        guard let s = captionServer, let u = URL(string: s.url) else { return }
        _ = NSWorkspace.shared.open(u)
    }
    @objc func menuOBSSame() {
        cfg.obs.visibility = "same"
        infoHUD.show("OBS 字幕：跟投影字幕条一起显示/隐藏", on: builtInScreen(), seconds: 3)
    }
    @objc func menuOBSAuto() {
        cfg.obs.visibility = "auto"
        infoHUD.show("OBS 字幕：字幕时段内一直显示（投影上按 ⌃⌥T 隐藏时也显示）", on: builtInScreen(), seconds: 3)
    }
    @objc func menuReload() {
        rescanNow()
        if pdfShownKey == nil { tick() } else { reloadShownPDFKeepingPage() }
    }
    @objc func menuGDriveFetch() {
        startGDriveFetch(pdfKeys(), force: true, reason: "手动重新下载", announce: true)
        startTermsFetch()
        startGlossaryLocalFetch()
    }
    @objc func menuGDriveOpen() {
        if let u = URL(string: "https://drive.google.com/drive/folders/\(cfg.gdrive.folderId)") { NSWorkspace.shared.open(u) }
    }

    /// 重新载入正在显示的 PDF（文件更新了），停在原来那一页
    func reloadShownPDFKeepingPage() {
        guard let k = pdfShownKey else { return }
        var index = 0
        if let d = pdfView.document, let p = pdfView.currentPage { index = d.index(for: p) }
        docCache[k] = nil
        badFiles.removeAll()
        guard let doc = loadDoc(k) else { return }
        pdfView.document = doc
        if let p = doc.page(at: min(index, doc.pageCount - 1)) { pdfView.go(to: p) }
        pdfView.autoScales = true
        hidePDFScrollers()
    }
    @objc func menuOpenPDFFolder() { _ = NSWorkspace.shared.open(pdfFolderURL) }
    @objc func menuOpenBase() { _ = NSWorkspace.shared.open(baseDir) }
    @objc func menuOpenLog() {
        if let u = logFileURL { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }
    @objc func menuQuit() { NSApp.terminate(nil) }
}
