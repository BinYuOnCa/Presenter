import Foundation

extension AppDelegate {

    // MARK: 后台识别并记录（⌃⌥M）

    /// 开：本机识别一直在后台运行，识别结果照常写进字幕记录；字幕来源是 Kaleo 时，Kaleo 网页的文字也记进 *_Kaleo.txt。
    /// 不管实时翻译显示没显示、字幕来源是哪个。关：恢复原来的做法（只在要显示本机识别字幕时识别）
    /// why：按幻灯片标记自动开关时的原因（显示在提示里）；nil = 手动（⌃⌥M、菜单）
    func setBackgroundTranscribe(_ on: Bool, why: String? = nil) {
        slideStopAt = nil
        if on && recognizer == nil {
            infoHUD.show("后台识别不可用：\(appleStatus)", on: builtInScreen(), seconds: 5)
            return
        }
        if on && !cfg.caption.apple.saveTranscript {
            infoHUD.show("后台识别：config.json 的 caption.apple.saveTranscript 是 false，识别结果不会保存", on: builtInScreen(), seconds: 6)
        }
        backgroundTranscribe = on
        backgroundWhy = why ?? "手动"
        var msg = "后台识别并记录：" + (on ? "开" : "关") + (why.map { "（\($0)）" } ?? "（手动）")
        if on {
            msg += captionSource == "kaleo" ? "\n本机识别记到 transcripts/，Kaleo 文字记到 *_Kaleo.txt" : "\n本机识别记到 transcripts/"
        } else {
            flushKaleo(final: true)
        }
        if let k = hotkeyLabels[.transcribe] { msg += "\n再按 \(k) " + (on ? "关闭" : "打开") }
        writeLog(msg.replacingOccurrences(of: "\n", with: "；"))
        infoHUD.show(msg, on: builtInScreen(), seconds: 4)
        if recognizer?.running == true { transcriptHeaderPending = true }
        captionTick(appNow())
    }

    /// Kaleo 的字幕记录文件：和本机识别同名，后面加 _Kaleo（例如 Worship_20261122_Kaleo.txt）
    func kaleoTranscriptURL(for d: Date) -> URL {
        let u = transcriptURL(for: d)
        let base = u.deletingPathExtension().lastPathComponent
        return u.deletingLastPathComponent().appendingPathComponent(base + "_Kaleo.txt")
    }

    /// Kaleo 网页的最新文字（滑动窗口）→ 定下来的部分攒起来，一句说完或攒多了再写进文件
    func recordKaleo(_ snap: String) {
        guard backgroundTranscribe, captionSource == "kaleo", cfg.caption.apple.saveTranscript else { return }
        let m = kaleoRecordMerger.merge(snap)
        kaleoTail = m.tail
        guard !m.append.isEmpty else { return }
        if kaleoPending.isEmpty { kaleoPendingAt = appNow() }
        kaleoPending += m.append
        let t = kaleoPending.trimmingCharacters(in: .whitespaces)
        if t.count >= 300 || (t.count >= 60 && ".?!。？！".contains(t.last ?? " ")) { flushKaleo() }
    }

    /// 把攒着的 Kaleo 文字写进文件；final = 停止记录时，连最后还可能改的几十个字也写进去
    func flushKaleo(final: Bool = false) {
        var text = kaleoPending
        if final {
            text += kaleoTail
            kaleoTail = ""
            kaleoRecordMerger.reset()
        }
        let at = kaleoPendingAt ?? appNow()
        kaleoPending = ""
        kaleoPendingAt = nil
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, cfg.caption.apple.saveTranscript else { return }
        let url = kaleoTranscriptURL(for: at)
        if url != lastKaleoURL {
            lastKaleoURL = url
            writeLog("Kaleo 文字记录写入 transcripts/\(url.lastPathComponent)")
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            appendTranscript("\n===== \(f.string(from: Date())) Kaleo 网页文字（后台识别时同时记录；本机识别的结果在同名不带 _Kaleo 的文件里）=====\n\n", to: url)
        }
        appendTranscript("[\(hms(at))]\nKaleo：\(t)\n\n", to: url)
    }

    func transcriptHeader() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let t = appleTargetFor(appleLanguage)
        var s = "\n===== \(f.string(from: Date())) 本机识别"
        if !recognizerStartWhy.isEmpty { s += "（\(recognizerStartWhy)）" }
        s += "：\(languageName(appleLanguage))"
        s += t.isEmpty ? "，不翻译" : " → \(languageName(t))"
        s += "（\(appleLanguage)→\(t)）"
        s += " · 整句翻译" + (sentenceMode ? "开" : "关")
        s += " · 翻译" + (highFidelity ? "高保真" : "快速")
        if testMode { s += " · 测试模式" }
        if slidesMode { s += " · Google Slides：" + (slides?.deckTitle ?? "（标题还没读到）") }
        s += " =====\n" + transcriptParams() + "\n\(glossaryInfo)\n"
        if let g = glossary, !g.todayTerms.isEmpty { s += "今日术语：" + g.todayTerms.joined(separator: "、") + "\n" }
        return s + "\n"
    }

    /// 当时生效的识别参数，一行 key=value（名字同 config.json 的 caption.apple / glossary），
    /// 以后可以对照不同讲员的语速调整。断句、标点的数值取识别器里正在用的值
    func transcriptParams() -> String {
        func num(_ d: Double) -> String {
            return d == d.rounded() ? String(Int(d)) : String(format: "%g", d)
        }
        func str(_ v: String) -> String {
            return v.isEmpty || v.contains(" ") ? "\"\(v)\"" : v
        }
        let a = cfg.caption.apple
        let r = recognizer
        var p: [String] = []
        p.append("source=\(captionSource)")
        p.append("language=\(appleLanguage)")
        p.append("translateTo=\(a.translateTo)")
        p.append("display=\(appleDisplay)")
        p.append("inputDevice=\(str(a.inputDevice))")
        p.append("channel=\(a.channel)")
        p.append("clearAfterSeconds=\(num(a.clearAfterSeconds))")
        p.append("sentenceMode=\(r?.sentenceMode ?? sentenceMode)")
        p.append("sentenceMaxSeconds=\(num(r?.sentenceMaxSeconds ?? a.sentenceMaxSeconds))")
        p.append("sentencePauseSeconds=\(num(r?.sentencePause ?? a.sentencePauseSeconds))")
        p.append("translationQuality=\((r?.highFidelity ?? highFidelity) ? "high" : "fast")")
        p.append("autoPunctuation=\(r?.autoPunctuation ?? a.autoPunctuation)")
        p.append("pauseComma=\(num(r?.pauseComma ?? a.pauseComma))")
        p.append("pausePeriod=\(num(r?.pausePeriod ?? a.pausePeriod))")
        p.append("glossary=\(cfg.glossary.enabled)")
        p.append("beforeTranslation=\(cfg.glossary.beforeTranslation)")
        p.append("fuzzy=\(cfg.glossary.fuzzy)")
        p.append("fuzzyMinLength=\(cfg.glossary.fuzzyMinLength)")
        p.append("captionLines=\(cfg.caption.lines)")
        p.append("background=\(backgroundTranscribe)")
        return "参数：" + p.joined(separator: "  ")
    }

    /// 一句的记录：原 = 识别原文；改 = 纠正后（Tab 后面是改了什么）；送 = 送去翻译的文字（术语已换成译名）；译 = 译文
    func transcriptBlock(_ r: CaptionRecord) -> String {
        var s = "[\(hms(r.time))]\n原：\(r.raw)\n"
        let applied = r.fixes.filter { $0.how != "可能" }
        let maybe = r.fixes.filter { $0.how == "可能" }
        if r.fixed != r.raw || !maybe.isEmpty {
            var notes = applied.map { "\($0.from)→\($0.to)" + ($0.how == "拼音" ? "（读音）" : "") }
            notes += maybe.map { "可能是 \($0.from)→\($0.to)？" }
            s += "改：\(r.fixed)"
            if !notes.isEmpty { s += "\t【" + notes.joined(separator: "；") + "】" }
            s += "\n"
        }
        if !r.sent.isEmpty && r.sent != r.fixed { s += "送：\(r.sent)\n" }
        if !r.translated.isEmpty { s += "译：\(r.translated)\n" }
        return s + "\n"
    }

    /// transcripts 文件夹里的字幕记录（不含 review- 复查报告），带文件名里的日期
    func transcriptFiles() -> [(url: URL, day: String, mod: Date)] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: transcriptFolder.path),
              let re = try? NSRegularExpression(pattern: "(20[0-9]{6})", options: []) else { return [] }
        var out: [(url: URL, day: String, mod: Date)] = []
        // *_Kaleo.txt 是 Kaleo 网页的文字，格式不同，不参加复查
        for n in names where n.lowercased().hasSuffix(".txt") && !n.hasPrefix("review-") && !n.hasPrefix(".")
            && !n.hasPrefix("asrtest-") && !n.hasSuffix("_Kaleo.txt") {
            let ns = n as NSString
            guard let m = re.firstMatch(in: n, options: [], range: NSRange(location: 0, length: ns.length)) else { continue }
            let u = transcriptFolder.appendingPathComponent(n)
            out.append((u, ns.substring(with: m.range(at: 1)), modDate(u) ?? .distantPast))
        }
        return out
    }

    /// 某一天的所有字幕记录，按时间先后（最后修改时间）排列
    func transcripts(on day: String) -> [URL] {
        return transcriptFiles().filter { $0.day == day }.sorted { $0.mod < $1.mod }.map { $0.url }
    }

    /// 最近一次有字幕记录的那一天
    func newestTranscriptDay() -> String? {
        return transcriptFiles().max { $0.mod < $1.mod }?.day
    }
}
