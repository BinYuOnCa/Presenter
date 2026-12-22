import Cocoa

extension AppDelegate {

    // MARK: 时间表

    func buildTimeline(_ now: Date) {
        if deckMode {
            timeline = []
            writeLog("时间表：\(deckModeName)不用时间表（不会到点切换画面或退出）")
            return
        }
        if testMode {
            var t = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970) + 1)
            timeline = []
            for e in validEvents {
                timeline.append(TimelineEvent(at: t, show: e.show))
                t = t.addingTimeInterval(testDuration(e.show))
            }
        } else {
            let day = Calendar.current.startOfDay(for: now)
            timeline = validEvents.map { TimelineEvent(at: dateOn(day, $0.t), show: $0.show) }
        }
        writeLog("时间表：" + timelineSummary(" → "))
    }

    func testDuration(_ show: String) -> TimeInterval {
        switch show {
        case "welcome": return 5
        case "clock": return 6
        case "countdown": return testCountdown ?? 10
        case "quit": return 0
        default: return testPDFTime ?? 15
        }
    }

    func timelineSummary(_ sep: String) -> String {
        return timeline.map { "\(shortTime($0.at)) \(showLabel($0.show))" }.joined(separator: sep)
    }

    /// 时间表里出现的 PDF 名称（按顺序，不重复）
    func pdfKeys() -> [String] {
        var keys: [String] = []
        for e in timeline where isPDFShow(e.show) && !keys.contains(e.show) { keys.append(e.show) }
        return keys
    }

    /// 当前时间落在时间表第几项（-1 = 第一项之前）
    func autoIndex(_ now: Date) -> Int {
        var idx = -1
        for (i, e) in timeline.enumerated() {
            if e.at <= now { idx = i } else { break }
        }
        return idx
    }

    /// 考虑“延长”之后的当前项：延长期间停在被延长的那一项
    func baseIndex(_ now: Date) -> Int {
        var idx = autoIndex(now)
        if let u = holdUntil, now < u, idx > holdIndex { idx = holdIndex }
        return idx
    }

    /// 正在显示的是时间表第几项（手动切换时是手动对应的那项）
    func currentItemIndex(_ now: Date) -> Int {
        return manual != nil ? manualIndex : baseIndex(now)
    }

    /// 当前画面什么时候结束（考虑延长）
    func currentEnd(_ now: Date) -> Date? {
        let i = currentItemIndex(now)
        guard i >= 0, i + 1 < timeline.count else { return nil }
        var end = timeline[i + 1].at
        if let u = holdUntil, holdIndex == i, u > end { end = u }
        return end
    }

    func sceneForEvent(_ i: Int) -> Scene {
        if deckMode { return .slides }
        guard i >= 0, i < timeline.count else { return .waiting }
        let e = timeline[i]
        switch e.show {
        case "welcome": return .welcome
        case "clock": return .clock
        case "countdown":
            let end = i + 1 < timeline.count ? timeline[i + 1].at : e.at.addingTimeInterval(90)
            return .countdown(end)
        case "quit": return .quit
        default: return .pdf(e.show)
        }
    }

    /// 倒计时长度：时间表里倒计时那一项到下一项的间隔（默认 90 秒）
    func countdownLength(at i: Int) -> TimeInterval {
        if i >= 0, i + 1 < timeline.count, timeline[i].show == "countdown" {
            return timeline[i + 1].at.timeIntervalSince(timeline[i].at)
        }
        if let j = timeline.indices.first(where: { timeline[$0].show == "countdown" }), j + 1 < timeline.count {
            return timeline[j + 1].at.timeIntervalSince(timeline[j].at)
        }
        return 90
    }

    func sceneFor(show: String, index k: Int, now: Date) -> Scene {
        switch show {
        case "welcome": return .welcome
        case "clock": return .clock
        case "countdown": return .countdown(now.addingTimeInterval(countdownLength(at: k)))
        case "quit": return .quit
        default: return .pdf(show)
        }
    }

    /// 手动切换对应时间表的哪一项：当前项就是它 → 当前项；否则 → 后面第一次出现它的那项；
    /// 都没有 → 当前项。手动切换在这一项结束时自动失效，恢复按时间表。
    func manualIndexFor(_ show: String, now: Date) -> Int {
        let cur = baseIndex(now)
        if cur >= 0, cur < timeline.count, timeline[cur].show == show { return cur }
        if let j = timeline.indices.first(where: { $0 > cur && timeline[$0].show == show }) { return j }
        return max(cur, 0)
    }

    func setManual(_ show: String) {
        let now = appNow()
        holdUntil = nil
        holdIndex = -1
        let k = manualIndexFor(show, now: now)
        manual = sceneFor(show: show, index: k, now: now)
        manualIndex = k
        var until = "一直保持"
        if k + 1 < timeline.count { until = "保持到 \(shortTime(timeline[k + 1].at))" }
        writeLog("手动：\(showLabel(show))（\(until)，之后恢复按时间表）")
        tick()
    }

    /// ⌃⌥P：当前时段的 PDF；不在 PDF 时段 → 下一个 PDF；都过了 → 最后一个 PDF
    func pdfNowShow() -> String? {
        let cur = baseIndex(appNow())
        if cur >= 0, cur < timeline.count, isPDFShow(timeline[cur].show) { return timeline[cur].show }
        if let j = timeline.indices.first(where: { $0 > cur && isPDFShow(timeline[$0].show) }) { return timeline[j].show }
        return timeline.last(where: { isPDFShow($0.show) })?.show
    }

    /// ⌃⌥E：当前画面延长一段时间（可连按）
    func extendCurrent() {
        let now = appNow()
        switch currentScene {
        case .countdown:
            infoHUD.show("倒计时不能延长（它按时间表结束）", on: builtInScreen(), seconds: 3)
            return
        case .waiting, .quit:
            infoHUD.show("现在没有可延长的画面", on: builtInScreen(), seconds: 3)
            return
        default:
            break
        }
        let i = currentItemIndex(now)
        guard i >= 0, let end = currentEnd(now) else {
            infoHUD.show("当前画面是时间表的最后一项，不需要延长", on: builtInScreen(), seconds: 3)
            return
        }
        let newEnd = max(end, now).addingTimeInterval(extendStep)
        holdIndex = i
        holdUntil = newEnd
        writeLog("延长：\(currentScene.label) 保持到 \(hms(newEnd))")
        warnHUD.hide()
        var msg = "已延长：\(currentScene.label) 保持到 \(hms(newEnd))"
        var tips: [String] = []
        if let e = hotkeyLabels[.extend] { tips.append("再按 \(e) 继续延长") }
        if let r = hotkeyLabels[.auto] { tips.append("取消延长：\(r)") }
        if !tips.isEmpty { msg += "\n" + tips.joined(separator: "　·　") }
        infoHUD.show(msg, on: builtInScreen(), seconds: 6)
        tick()
    }

    @objc func tick() {
        let now = appNow()
        tickCount &+= 1
        if tickCount % 40 == 0 { periodicChecks() }  // 约每 2 秒
        if tickCount % 10 == 0 {                     // 约每 0.5 秒：记下停在第几页；按幻灯片标记开关后台识别
            savePageIfChanged()
            slideTranscribeTick(now)
        }

        if let u = holdUntil, now >= u {
            holdUntil = nil
            holdIndex = -1
            writeLog("延长时间到，恢复按时间表")
        }
        let idx = baseIndex(now)
        if manual != nil, idx > manualIndex {
            manual = nil
            writeLog("手动切换到期，恢复按时间表")
        }
        // 手动倒计时结束 → 时间表里倒计时后面那一项
        if case .countdown(let t)? = manual, now >= t {
            let k = manualIndex + 1
            if k < timeline.count {
                manual = sceneFor(show: timeline[k].show, index: k, now: now)
                manualIndex = k
            } else {
                manual = nil
            }
        }

        let desired: Scene
        let desiredIndex: Int
        if let m = manual {
            desired = m
            desiredIndex = manualIndex
        } else {
            desired = sceneForEvent(idx)
            desiredIndex = idx
        }

        if !applied || desired != currentScene {
            apply(desired, index: desiredIndex)
            applied = true
        }
        updateCaptionVisibility(now)

        // PDF 时间到了但文件缺失/打不开：每 2 秒重试
        if case .pdf(let key) = currentScene, pdfShownKey == nil, tickCount % 40 == 0, !waitingForDownload(key) {
            if showPDF(key) { writeLog("\(pdfName(key))：文件已找到，开始显示") }
        }

        if tickCount % 20 == 0 {
            gdriveTick(now)
            preloadUpcoming(now)
            captionTick(now)
        }
        if tickCount % 10 == 0 { checkEndWarning(now) }
        if deckMode && tickCount % 20 == 0 { deckAskPage() }   // 约每秒：放映到第几页（预览用）；Keynote 还看在不在放映、有没有全屏
        previewTick()
        updateStatusTitle(now)
    }

    func apply(_ s: Scene, index: Int) {
        let old = currentScene
        currentScene = s
        sceneIndex = index
        writeLog("切换：\(old.label) → \(s.label)" + (manual == nil ? "" : "（手动）"))
        warnHUD.hide()
        switch s {
        case .waiting:
            closePDF()
            panel.orderOut(nil)
        case .quit:
            closePDF()
            panel.orderOut(nil)
            scheduleQuit()
        case .welcome:
            showStage("welcome", target: nil)
        case .clock:
            showStage("clock", target: nil)
        case .countdown(let t):
            showStage("countdown", target: t)
        case .slides:
            closePDF()
            layoutContent()             // 投影窗口只占字幕条（见 placeDeckPanel）
        case .pdf(let key):
            if pdfShownKey != key { closePDF() }
            // 刚启动就在 PDF 时段（例如直播中重新启动）：不等下载，先显示 PDF 文件夹里已有的（回到原来那页）；
            // 下载到新版本后 gdriveFinished 会换上，停在同一页。只有到点切换到 PDF 时才等下载
            let launching = !applied
            if gdriveBusyKeys.contains(key) && cfg.gdrive.waitSeconds > 0 && !launching {
                // 正在从 Google Drive 下载最新版：先显示前一个画面，下载完马上显示（最多等 waitSeconds 秒）
                gdriveWaitUntil[key] = appNow().addingTimeInterval(cfg.gdrive.waitSeconds)
                writeLog("\(pdfName(key))：正在从 Google Drive 下载，最多等 \(Int(cfg.gdrive.waitSeconds)) 秒")
                showFallback(forIndex: index)
            } else if !showPDF(key, restore: manual != nil) {
                writeLog("⚠️ \(pdfName(key))：找不到或打不开 PDF，先显示前一个画面，每 2 秒重试")
                showFallback(forIndex: index)
            }
        }
    }

    func showStage(_ mode: String, target: Date?) {
        closePDF()
        stageMode = mode
        stageTarget = target
        pushStageMode()
        placePanel()
    }

    /// PDF 缺失时显示的画面：前一项是时钟 → 时钟；是倒计时 → 结束语（如“敬拜马上开始!”）；其他 → 欢迎页
    func showFallback(forIndex i: Int) {
        let prev = (i >= 1 && i - 1 < timeline.count) ? timeline[i - 1].show : "welcome"
        switch prev {
        case "clock": showStage("clock", target: nil)
        case "countdown": showStage("countdown", target: appNow())
        default: showStage("welcome", target: nil)
        }
    }

    func scheduleQuit() {
        if quitPending { return }
        quitPending = true
        let delay: TimeInterval = lateLaunch ? 10 : 1
        if lateLaunch {
            writeLog("启动时今天的时间表已结束，\(Int(delay)) 秒后退出")
        } else {
            writeLog("到达退出时间，Presenter 退出")
        }
        // 用 Timer，不用 DispatchQueue.main.asyncAfter：退出前上传要等（terminateLater），
        // 在主队列 block 里调用 terminate 会把主队列一直占着，等待期间别的主队列任务都轮不到
        Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
            NSApp.terminate(nil)
        }
    }

    /// PDF 结束前在内建屏上方提醒，可以按 ⌃⌥E 延长
    func checkEndWarning(_ now: Date) {
        guard warnLead > 0, case .pdf(let key) = currentScene, warnApplies(key),
              let end = currentEnd(now) else {
            warnHUD.hide()
            return
        }
        let left = end.timeIntervalSince(now)
        guard left > 0, left <= warnLead else {
            warnHUD.hide()
            return
        }
        let j = autoIndex(end)
        let nextShow = (j >= 0 && j < timeline.count) ? timeline[j].show : "welcome"
        let action = nextShow == "quit" ? "Presenter 将退出" : "切换到\(showLabel(nextShow))"
        var lines = ["⏰ \(Int(ceil(left))) 秒后（\(hms(end))）关闭\(pdfName(key))，\(action)"]
        if let e = hotkeyLabels[.extend] {
            lines.append("需要延长请按 \(e)（每按一次 +\(durationText(extendStep))）；不操作就按时切换")
        } else {
            lines.append("需要延长：菜单栏图标 › 延长当前画面")
        }
        if holdUntil != nil, let r = hotkeyLabels[.auto] {
            lines.append("（已延长过；取消延长：\(r)）")
        }
        warnHUD.show(lines.joined(separator: "\n"), on: builtInScreen(), seconds: nil)
    }

    func warnApplies(_ key: String) -> Bool {
        if let list = cfg.warnFor { return list.contains(key) }
        return true
    }
}
