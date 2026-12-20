import Foundation
import WebKit

extension AppDelegate {

    // MARK: 实时翻译

    func shouldShowCaption(_ now: Date) -> Bool {
        guard currentScene.isVisible else { return false }
        if let o = captionOverride { return o }
        return captionAutoVisible(now)
    }

    /// 按日期、画面和时段，现在应不应该自动显示
    func captionAutoVisible(_ now: Date) -> Bool {
        if slidesMode { return captionForced == true }   // Slides 模式：启动时隐藏（--caption 时一开始就显示）
        return captionToday && cfg.caption.showDuring.contains(currentScene.key) && captionInWindow(now)
    }

    /// 在 caption.from ~ caption.to 时段内（测试模式的时间表是压缩的，不看时段）
    func captionInWindow(_ now: Date) -> Bool {
        if testMode { return true }
        let day = Calendar.current.startOfDay(for: now)
        if let f = captionFrom, now < dateOn(day, f) { return false }
        if let t = captionTo, now >= dateOn(day, t) { return false }
        return true
    }

    /// 下一次自动显示实时翻译的时间（画面开始时间和 from 时间取较晚的）
    func nextCaptionStart(_ now: Date) -> Date? {
        let day = Calendar.current.startOfDay(for: now)
        var start: Date?
        if cfg.caption.showDuring.contains(currentScene.key) {
            start = now
        } else {
            let idx = currentItemIndex(now)
            if let j = timeline.indices.first(where: { $0 > idx && cfg.caption.showDuring.contains(timeline[$0].show) }) {
                start = timeline[j].at
            }
        }
        guard var s = start else { return nil }
        if !testMode {
            if let f = captionFrom, dateOn(day, f) > s { s = dateOn(day, f) }
            if let t = captionTo, s >= dateOn(day, t) { return nil }
        }
        return s
    }

    /// 现在或 2 分钟内要显示实时翻译 → 需要载入网页
    func captionNeededSoon(_ now: Date) -> Bool {
        if slidesMode { return captionToday }   // Slides 模式：识别一直准备好（照常记录），按 ⌃⌥T 马上有字
        if shouldShowCaption(now) || captionOverride == true { return true }
        if captionOverride == false || !captionToday { return false }
        guard let start = nextCaptionStart(now) else { return false }
        return start.timeIntervalSince(now) < 120
    }

    func updateCaptionVisibility(_ now: Date) {
        // 手动开关只管到下一个自动开关点（例如 10:40 自动打开、画面结束自动关闭），之后恢复自动
        if captionOverride != nil && captionAutoVisible(now) != captionOverrideBase {
            captionOverride = nil
            writeLog("实时翻译：到了自动开关的时间，恢复自动")
        }
        let show = shouldShowCaption(now)
        guard show != captionVisible else { return }
        captionVisible = show
        writeLog(show ? "显示实时翻译" : "隐藏实时翻译")
        layoutContent()
        if show { applySourceMode() }
    }

    func captionTick(_ now: Date) {
        guard !recordingFinished else { return }     // 正在退出（退出前上传时）：识别已经停了，不要再打开
        let needed = captionNeededSoon(now)
        if captionSource == "apple" {
            guard let r = recognizer else { return }
            if needed || backgroundTranscribe {
                if !r.running {
                    if let retry = r.retryAt, Date() < retry { return }
                    startRecognizer(needed ? "要显示本机识别字幕" : "后台识别（\(backgroundWhy)）")
                }
                r.clearIfIdle(after: cfg.caption.apple.clearAfterSeconds)
            } else if r.running {
                stopRecognizer("现在不需要显示字幕" + (backgroundWhy.isEmpty ? "" : "，后台识别已关（\(backgroundWhy)）"))
            }
            return
        }
        // 字幕来源是 Kaleo：后台识别开着时，本机识别照样在后台运行（只记录，不显示），Kaleo 网页也一直载入
        if let r = recognizer {
            if backgroundTranscribe {
                if !r.running, r.retryAt.map({ Date() >= $0 }) ?? true { startRecognizer("后台识别（\(backgroundWhy)）") }
                r.clearIfIdle(after: cfg.caption.apple.clearAfterSeconds)
            } else if r.running {
                stopRecognizer("后台识别已关（\(backgroundWhy)）")
            }
        }
        if let at = kaleoPendingAt, now.timeIntervalSince(at) > 20 { flushKaleo() }
        guard needed || backgroundTranscribe else { return }
        if !sourceRequested {
            loadSource("开始载入")
        } else if let r = sourceRetryAt, now >= r {
            loadSource("重试")
        } else if captionVisible, captionPath != nil, cfg.caption.reloadIfStaleMinutes > 0,
                  now.timeIntervalSince(captionActivity) > cfg.caption.reloadIfStaleMinutes * 60 {
            loadSource("文字超过 \(durationText(cfg.caption.reloadIfStaleMinutes * 60)) 没有更新，重新载入")
        }
    }

    func loadSource(_ why: String) {
        sourceRequested = true
        sourceRetryAt = nil
        captionPath = nil
        captionActivity = appNow()
        guard let url = URL(string: cfg.caption.url), url.scheme == "https" || url.scheme == "http" else {
            sourceState = "⚠️ 网址无效：\(cfg.caption.url)"
            writeLog("⚠️ 实时翻译网址无效：\(cfg.caption.url)")
            return
        }
        sourceState = "载入中…"
        writeLog("实时翻译网页：\(why)（\(url.absoluteString)）")
        sourceView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "presenter", let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        if type == "text" {
            let t = (body["text"] as? String) ?? ""
            if t != captionText {
                captionText = t
                if !t.isEmpty {
                    captionTextAt = appNow()
                    captionActivity = appNow()
                }
                kaleoCaption(t)
                recordKaleo(t)
            }
        } else if type == "status" {
            let path = (body["path"] as? String) ?? ""
            if path != (captionPath ?? "") {
                captionPath = path.isEmpty ? nil : path
                let order = (body["newestFirst"] as? Bool) == true ? "新内容在顶部" : "新内容在底部"
                writeLog("实时翻译：文字区域 = \(path)（\(order)）")
            }
        }
    }

    /// Kaleo 网页的最新文字（滑动窗口）→ 接到滚动字幕后面
    func kaleoCaption(_ t: String) {
        guard captionSource == "kaleo" else { return }
        let m = kaleoMerger.merge(t)
        captionFeed.b.append(m.append)
        captionFeed.b.setTail(m.tail)
        scheduleCaptionPush()
    }

    /// 本机识别的字幕变化 → 滚动字幕（英文段落之间加空格，中文不加）
    func appleCaption(_ ev: CaptionEvent) {
        guard captionSource == "apple" else { return }
        let origEnglish = !appleLanguage.hasPrefix("zh")
        switch ev {
        case .clear:
            captionFeed.reset()
        case .committed(let s):
            captionFeed.a.append(spaced(s, after: captionFeed.a, english: origEnglish))
            captionFeed.a.setTail("")
        case .volatile(let s):
            captionFeed.a.setTail(s.isEmpty ? "" : spaced(s, after: captionFeed.a, english: origEnglish))
        case .translation(let s):
            captionFeed.b.append(spaced(s, after: captionFeed.b, english: appleTargetFor(appleLanguage).hasPrefix("en")))
        }
        scheduleCaptionPush()
    }

    func spaced(_ s: String, after st: CaptionStream, english: Bool) -> String {
        guard english, st.hasCommitted, let f = s.first, !f.isWhitespace, !",.;:!?".contains(f) else { return s }
        return " " + s
    }

    /// 字幕显示方式：single（Kaleo）| both | original | translation
    func captionModeFor(_ display: String) -> String {
        if captionSource != "apple" { return "single" }
        if appleTargetFor(appleLanguage).isEmpty || recognizer?.translationProblem != nil { return "original" }
        switch display {
        case "original": return "original"
        case "translation": return "translation"
        default: return "both"
        }
    }

    /// 字幕有变化：这一轮事件处理完后推给投影字幕条（同一轮里多次变化只推一次）
    func scheduleCaptionPush() {
        if captionPushPending { return }
        captionPushPending = true
        DispatchQueue.main.async {
            self.captionPushPending = false
            self.pushCaptionToProjector()
        }
    }

    func pushCaptionToProjector() {
        guard captionPageLoaded else { return }
        let d = captionFeed.delta(epoch: projectorSent.e, a: projectorSent.a, b: projectorSent.b,
                                  mode: captionModeFor(appleDisplay), visible: true)
        projectorSent = (e: captionFeed.epoch, a: captionFeed.a.lastId, b: captionFeed.b.lastId)
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: []),
              let json = String(data: data, encoding: .utf8) else { return }
        captionView.evaluateJavaScript("window.capApply && window.capApply(\(json))", completionHandler: nil)
    }

    /// 把当前字幕来源的文字显示到字幕条
    func refreshCaptionDisplay() {
        scheduleCaptionPush()
    }
}
