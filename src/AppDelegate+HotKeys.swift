import Cocoa
import Carbon

extension AppDelegate {

    // MARK: 快捷键

    func setupHotkeys() {
        let obs = loadOBSBindings()
        obsSummary = obs.files == 0
            ? "OBS 快捷键：没找到 OBS 设置文件（请人工核对）"
            : "OBS 快捷键：已读取 \(obs.bindings.count) 个绑定并自动避开"
        hotKeys.install()
        var nextID: UInt32 = 1
        for action in HotAction.allCases {
            if action == .slidesFullscreen && !slidesMode { continue }   // 只在 Slides 模式注册，平时不占这个组合
            let combos = cfg.hotkeys[action.rawValue] ?? []
            if combos.isEmpty { continue }
            var shown: [String] = []
            for raw in combos {
                switch parseCombo(raw) {
                case .fail(let msg):
                    hotkeyProblems += 1
                    shown.append("⚠️“\(raw)”\(msg)")
                case .ok(let c):
                    if obs.bindings.contains(c.obs) {
                        hotkeyProblems += 1
                        shown.append("⚠️\(c.display) 与 OBS 快捷键相同，未启用")
                        continue
                    }
                    let st = hotKeys.register(c, id: nextID)
                    if st == 0 {
                        hotkeyActions[nextID] = action
                        hotkeyCombos[nextID] = c.display
                        nextID += 1
                        shown.append(c.display)
                        if hotkeyLabels[action] == nil { hotkeyLabels[action] = c.display }
                    } else if st == OSStatus(eventHotKeyExistsErr) {
                        hotkeyProblems += 1
                        shown.append("⚠️\(c.display) 已被其他程序占用")
                    } else {
                        hotkeyProblems += 1
                        shown.append("⚠️\(c.display) 注册失败（\(st)）")
                    }
                }
            }
            hotkeyReport.append(action.title + "：" + shown.joined(separator: "  "))
        }
        for k in cfg.hotkeys.keys.sorted() where HotAction(rawValue: k) == nil {
            hotkeyProblems += 1
            hotkeyReport.append("⚠️ config.json 里有不认识的动作“\(k)”")
        }
    }

    func handleHotKey(_ id: UInt32) {
        guard let action = hotkeyActions[id] else { return }
        recordHotkey(action, combo: hotkeyCombos[id] ?? "")
        run(action)
    }

    // MARK: 快捷键使用统计

    var hotkeyUsageURL: URL {
        return baseDir.appendingPathComponent("hotkey-usage.csv")
    }

    var hotkeyMode: String {
        return testMode ? "test" : "live"
    }

    /// 每按一次快捷键记一行到 hotkey-usage.csv（所有日子都在这一个文件里，方便以后用 Excel 统计）
    func recordHotkey(_ action: HotAction, combo: String) {
        guard cfg.hotkeyStats else { return }
        let now = appNow()
        let day = dayString(now)
        // 跨过午夜：先给前一天写报告
        for d in hotkeyDaysSeen where d != day && !hotkeyDaysReported.contains(d) { reportHotkeyUsage(day: d) }
        if !hotkeyDaysSeen.contains(day) { hotkeyDaysSeen.append(day) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd,HH:mm:ss"
        let name = action.title.replacingOccurrences(of: ",", with: "，")
        var line = "\(f.string(from: now)),\(action.rawValue),\(combo.replacingOccurrences(of: ",", with: " ")),\(name),\(hotkeyMode)\n"
        let url = hotkeyUsageURL
        if !FileManager.default.fileExists(atPath: url.path) { line = "date,time,action,key,name,mode\n" + line }
        appendToFile(Data(line.utf8), url)
    }

    /// 在日志里写某一天的快捷键使用报告：每 5 分钟一格，各快捷键次数，再加总计。
    /// 读的是 hotkey-usage.csv，所以同一天重开过 Presenter 的话，报告是全天累计。
    func reportHotkeyUsage(day: String) {
        hotkeyDaysReported.insert(day)
        let dayDash = day.count == 8
            ? "\(day.prefix(4))-\(day.dropFirst(4).prefix(2))-\(day.suffix(2))" : day
        var events: [(sec: Int, action: String, key: String)] = []
        if let text = readTextFile(hotkeyUsageURL) {
            for line in text.components(separatedBy: .newlines) {
                let p = line.components(separatedBy: ",")
                guard p.count >= 6, p[0] == dayDash, p[5] == hotkeyMode,
                      let t = parseHMS(p[1]) else { continue }
                events.append((seconds(t), p[2], p[3]))
            }
        }
        writeLog(hotkeyUsageReport(day: dayDash, events: events, test: testMode))
    }

    func applicationWillTerminateHotkeyReport() {
        guard cfg.hotkeyStats, !reviewMode else { return }
        var days = hotkeyDaysSeen
        let today = dayString(appNow())
        if !days.contains(today) { days.append(today) }
        for d in days where !hotkeyDaysReported.contains(d) { reportHotkeyUsage(day: d) }
    }

    func run(_ action: HotAction) {
        if slidesMode && runInSlidesMode(action) { return }   // 翻页转给 Chrome 等
        let pdfOn = pdfShownKey != nil && !pdfView.isHidden
        switch action {
        case .next:
            if pdfOn, pdfView.canGoToNextPage { pdfView.goToNextPage(nil) }
        case .prev:
            if pdfOn, pdfView.canGoToPreviousPage { pdfView.goToPreviousPage(nil) }
        case .first:
            if pdfOn { pdfView.goToFirstPage(nil) }
        case .last:
            if pdfOn { pdfView.goToLastPage(nil) }
        case .black:
            blackView.isHidden = !blackView.isHidden
            writeLog(blackView.isHidden ? "取消黑屏" : "黑屏")
            if slidesMode { layoutContent() }   // Slides 模式：窗口在字幕条和整屏之间切换
        case .extend:
            extendCurrent()
            return
        case .caption:
            setCaptionOverride(!captionVisible)
            return
        case .captionSource:
            setCaptionSource(captionSource == "apple" ? "kaleo" : "apple")
            return
        case .showOriginal, .showTranslation, .showBoth:
            let mode = action == .showOriginal ? "original" : (action == .showTranslation ? "translation" : "both")
            setAppleDisplay(mode)
            return
        case .sentenceMode:
            setSentenceMode(!sentenceMode)
            return
        case .transcribe:
            setBackgroundTranscribe(!backgroundTranscribe)
            return
        case .obsCaption:
            setOBSHidden(!obsHidden)
            return
        case .preview:
            setPreviewOn(!previewOn)
            return
        case .reloadConfig:
            reloadConfig("快捷键")
            return
        case .slidesFullscreen:
            // Slides 模式在 runInSlidesMode 里处理；平时不注册这个快捷键
            infoHUD.show("“\(action.title)”只在 Google Slides 模式（./presenter.sh slides）下有用", on: builtInScreen(), seconds: 4)
            return
        case .restart:
            // 防止误按：4 秒内连按两下才重开
            if let t = restartArmedUntil, Date() < t {
                restartArmedUntil = nil
                restartApp("快捷键")
            } else {
                restartArmedUntil = Date().addingTimeInterval(4)
                let k = hotkeyLabels[.restart] ?? "快捷键"
                infoHUD.show("要重新启动 Presenter 吗？4 秒内再按一次 \(k)\n重开后投影回到现在这一页（约 5 秒）", on: builtInScreen(), seconds: 4)
            }
            return
        case .captionLanguage:
            if captionSource != "apple" {
                infoHUD.show("现在的字幕来源是 Kaleo；先按 \(hotkeyLabels[.captionSource] ?? "菜单") 切换到本机识别", on: builtInScreen(), seconds: 4)
            } else {
                setAppleLanguage(appleLanguage.hasPrefix("zh") ? "en-US" : "zh-CN")
            }
            return
        case .pdfNow:
            if let s = pdfNowShow() { setManual(s) }
            return
        case .welcomeNow:
            setManual("welcome")
            return
        case .clockNow:
            setManual("clock")
            return
        case .countdownNow:
            setManual("countdown")
            return
        case .auto:
            let had = manual != nil || holdUntil != nil
            manual = nil
            holdUntil = nil
            holdIndex = -1
            writeLog("恢复按时间表（取消延长和手动切换）")
            if had { infoHUD.show("已恢复按时间表", on: builtInScreen(), seconds: 3) }
        case .quit:
            NSApp.terminate(nil)
            return
        }
        tick()
    }
}
