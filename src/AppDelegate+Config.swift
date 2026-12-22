import Foundation

extension AppDelegate {

    // MARK: 读设置（config.json + config-local.json + 启动参数）

    /// 读一个 JSON 设置文件；没有文件返回空，格式错误记入 problems
    func readConfigFile(_ name: String) -> [String: Any]? {
        let url = baseDir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] else {
            problems.append("\(name) 格式有误，已忽略")
            writeLog("⚠️ \(name) 无法解析（检查逗号、引号），已忽略")
            return nil
        }
        return obj
    }

    /// 把 over 合并进 base（同名的子设置逐项合并，其余以 over 为准）
    func mergeConfig(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var r = base
        for (k, v) in over where !k.hasPrefix("_") {
            if let b = r[k] as? [String: Any], let o = v as? [String: Any] {
                r[k] = mergeConfig(b, o)
            } else {
                r[k] = v
            }
        }
        return r
    }

    func loadConfig() {
        // config.json：放进仓库的公共设置；config-local.json：这台电脑/本教会自己的设置（不进仓库），同名项覆盖 config.json
        let pub = readConfigFile("config.json")
        let local = readConfigFile("config-local.json")
        if pub == nil { writeLog("没有找到（或无法读取）config.json，使用默认设置") }
        if local != nil { writeLog("已读取 config-local.json") }
        guard pub != nil || local != nil else { return }
        let obj = mergeConfig(pub ?? [:], local ?? [:])
        if let arr = obj["schedule"] as? [[String: Any]] {
            var specs: [EventSpec] = []
            for item in arr {
                let at = (item["at"] as? String) ?? ""
                let show = (item["show"] as? String) ?? ""
                if at.isEmpty && show.isEmpty { continue }
                specs.append(EventSpec(at: at, show: show))
            }
            cfg.events = specs
        }
        if let v = obj["pdfFolder"] as? String, !v.isEmpty { cfg.pdfFolder = v }
        if let v = obj["dateFormat"] as? String, !v.isEmpty { cfg.dateFormat = v }
        if let p = obj["pdfs"] as? [String: Any] {
            var pats: [String: String] = [:]
            for (k, v) in p where !k.hasPrefix("_") {
                if let s = v as? String, !s.isEmpty { pats[k] = s }
            }
            if !pats.isEmpty { cfg.pdfPatterns = pats }
        }
        if let v = obj["screenName"] as? String { cfg.screenName = v }
        if let names = obj["pdfNames"] as? [String: Any] {
            for (k, v) in names where !k.hasPrefix("_") {
                if let n = v as? String { pdfDisplayNames[k] = n.trimmingCharacters(in: .whitespaces) }
            }
        }
        if let e = obj["extend"] as? [String: Any] {
            if let v = e["minutes"] as? Double, v > 0 { cfg.extendMinutes = v }
            if let v = e["warnSeconds"] as? Double, v >= 0 { cfg.warnSeconds = v }
            if let v = e["warnFor"] as? [String] { cfg.warnFor = v }
        }
        if let g = obj["gdrive"] as? [String: Any] {
            if let v = g["enabled"] as? Bool { cfg.gdrive.enabled = v }
            if let v = g["rclone"] as? String { cfg.gdrive.rclone = v.trimmingCharacters(in: .whitespaces) }
            if let v = g["remote"] as? String, !v.isEmpty {
                cfg.gdrive.remote = v.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: "")
            }
            if let v = g["folderId"] as? String { cfg.gdrive.folderId = v.trimmingCharacters(in: .whitespaces) }
            if let v = g["serviceAccountFile"] as? String { cfg.gdrive.serviceAccountFile = v.trimmingCharacters(in: .whitespaces) }
            if let v = g["recheckBeforeMinutes"] as? Double, v >= 0 { cfg.gdrive.recheckBeforeMinutes = v }
            if let v = g["waitSeconds"] as? Double, v >= 0 { cfg.gdrive.waitSeconds = v }
        }
        if let c = obj["caption"] as? [String: Any] {
            if let v = c["url"] as? String { cfg.caption.url = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["when"] as? String { cfg.caption.when = v }
            if let v = c["showDuring"] as? [String] { cfg.caption.showDuring = v }
            if let v = c["from"] as? String { cfg.caption.from = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["to"] as? String { cfg.caption.to = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["heightPercent"] as? Double, v >= 5, v <= 50 { cfg.caption.heightPercent = v }
            if let v = c["lines"] as? Int, v >= 1, v <= 6 { cfg.caption.lines = v }
            if let v = c["mode"] as? String, v == "text" || v == "page" { cfg.caption.mode = v }
            if let v = c["source"] as? String, v == "kaleo" || v == "apple" { cfg.caption.source = v }
            if let a = c["apple"] as? [String: Any] {
                if let v = a["language"] as? String { cfg.caption.apple.language = v.lowercased().hasPrefix("en") ? "en-US" : "zh-CN" }
                if let v = a["translateTo"] as? String { cfg.caption.apple.translateTo = v.trimmingCharacters(in: .whitespaces) }
                if let v = a["inputDevice"] as? String { cfg.caption.apple.inputDevice = v.trimmingCharacters(in: .whitespaces) }
                if let v = a["channel"] as? Int, v >= 0, v <= 16 { cfg.caption.apple.channel = v }
                if let v = a["display"] as? String, ["both", "translation", "original"].contains(v) { cfg.caption.apple.display = v }
                if let v = a["clearAfterSeconds"] as? Double, v >= 0 { cfg.caption.apple.clearAfterSeconds = v }
                if let v = a["sentenceMode"] as? Bool { cfg.caption.apple.sentenceMode = v }
                if let v = a["sentenceMaxSeconds"] as? Double, v >= 1, v <= 30 { cfg.caption.apple.sentenceMaxSeconds = v }
                if let v = a["sentencePauseSeconds"] as? Double, v >= 0.3, v <= 10 { cfg.caption.apple.sentencePauseSeconds = v }
                if let v = a["translationQuality"] as? String { cfg.caption.apple.translationQuality = v.lowercased() == "fast" ? "fast" : "high" }
                if let v = a["saveTranscript"] as? Bool { cfg.caption.apple.saveTranscript = v }
                if let v = a["autoPunctuation"] as? String, ["zh", "all", "off"].contains(v) { cfg.caption.apple.autoPunctuation = v }
                if let v = a["pauseComma"] as? Double, v >= 0.1, v <= 3 { cfg.caption.apple.pauseComma = v }
                if let v = a["pausePeriod"] as? Double, v >= 0.2, v <= 5 { cfg.caption.apple.pausePeriod = v }
                if let v = a["backgroundTranscribe"] as? Bool { cfg.caption.apple.backgroundTranscribe = v }
                if let v = a["transcribeStart"] as? [String] { cfg.caption.apple.transcribeStart = v.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
                if let v = a["transcribeStop"] as? [String] { cfg.caption.apple.transcribeStop = v.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
                if let v = a["transcribeStopDelay"] as? Double, v >= 0, v <= 600 { cfg.caption.apple.transcribeStopDelay = v }
            }
            if let v = c["marginPercent"] as? Double, v >= 0, v <= 30 { cfg.caption.marginPercent = v }
            if let v = c["textSelector"] as? String { cfg.caption.textSelector = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["color"] as? String, !v.isEmpty { cfg.caption.color = v }
            if let v = c["background"] as? String, !v.isEmpty { cfg.caption.background = v }
            if let v = c["overlay"] as? Bool { cfg.caption.overlay = v }
            if let v = c["pageZoom"] as? Double, v > 0 { cfg.caption.pageZoom = v }
            if let v = c["reloadIfStaleMinutes"] as? Double, v >= 0 { cfg.caption.reloadIfStaleMinutes = v }
        }
        if let u = obj["upload"] as? [String: Any] {
            if let v = u["enabled"] as? Bool { cfg.upload.enabled = v }
            if let v = u["url"] as? String { cfg.upload.url = v.trimmingCharacters(in: .whitespaces) }
            if let v = u["token"] as? String { cfg.upload.token = v.trimmingCharacters(in: .whitespaces) }
            if let v = u["onQuit"] as? Bool { cfg.upload.onQuit = v }
            if let v = u["onLaunch"] as? Bool { cfg.upload.onLaunch = v }
            if let v = u["quitWaitSeconds"] as? Double, v >= 5, v <= 600 { cfg.upload.quitWaitSeconds = v }
            if let v = u["launchDelaySeconds"] as? Double, v >= 0, v <= 3600 { cfg.upload.launchDelaySeconds = v }
            if let v = u["sinceDays"] as? Int, v >= 1, v <= 3650 { cfg.upload.sinceDays = v }
            if let v = u["label"] as? String { cfg.upload.label = v.trimmingCharacters(in: .whitespaces) }
        }
        if let o = obj["obs"] as? [String: Any] {
            if let v = o["enabled"] as? Bool { cfg.obs.enabled = v }
            if let v = o["port"] as? Int, v >= 1024, v <= 65535 { cfg.obs.port = v }
            if let v = o["visibility"] as? String, v == "same" || v == "auto" { cfg.obs.visibility = v }
            if let v = o["lines"] as? Int, v >= 1, v <= 6 { cfg.obs.lines = v }
            if let v = o["heightPercent"] as? Double, v >= 5, v <= 50 { cfg.obs.heightPercent = v }
            if let v = o["bottomPercent"] as? Double, v >= 0, v <= 50 { cfg.obs.bottomPercent = v }
            if let v = o["marginPercent"] as? Double, v >= 0, v <= 30 { cfg.obs.marginPercent = v }
            if let v = o["background"] as? String, !v.isEmpty { cfg.obs.background = v }
            if let v = o["color"] as? String, !v.isEmpty { cfg.obs.color = v }
        }
        if let p = obj["preview"] as? [String: Any] {
            if let v = p["enabled"] as? Bool { cfg.preview.enabled = v }
            if let v = p["position"] as? String, ["bottomLeft", "bottomRight", "topLeft", "topRight"].contains(v) { cfg.preview.position = v }
            if let v = p["widthPercent"] as? Double, v >= 8, v <= 50 { cfg.preview.widthPercent = v }
            if let v = p["heightPercent"] as? Double, v >= 20, v <= 100 { cfg.preview.heightPercent = v }
            if let v = p["showCurrent"] as? Bool { cfg.preview.showCurrent = v }
        }
        if let g = obj["glossary"] as? [String: Any] {
            if let v = g["enabled"] as? Bool { cfg.glossary.enabled = v }
            if let v = g["files"] as? [String] {
                cfg.glossary.files = v.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            if let v = g["beforeTranslation"] as? Bool { cfg.glossary.beforeTranslation = v }
            if let v = g["fuzzy"] as? String, ["today", "all", "off"].contains(v) { cfg.glossary.fuzzy = v }
            if let v = g["fuzzyMinLength"] as? Int, v >= 2, v <= 8 { cfg.glossary.fuzzyMinLength = v }
            if let v = g["pdfTerms"] as? Bool { cfg.glossary.pdfTerms = v }
            if let v = g["termsFile"] as? String, !v.isEmpty { cfg.glossary.termsFile = v }
            if let v = g["fromGoogleDrive"] as? Bool { cfg.glossary.fromGoogleDrive = v }
            if let v = g["localFromGoogleDrive"] as? Bool { cfg.glossary.localFromGoogleDrive = v }
        }
        if let t = obj["transcripts"] as? [String: Any] {
            if let v = t["files"] as? [[String: Any]] { cfg.transcriptRules = v }
            if let v = t["default"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty {
                cfg.transcriptDefault = v.trimmingCharacters(in: .whitespaces)
            }
        }
        if let s = obj["slides"] as? [String: Any] {
            if let v = s["url"] as? String { cfg.slides.url = v.trimmingCharacters(in: .whitespaces) }
            if let v = s["present"] as? Bool { cfg.slides.present = v }
            if let v = s["chrome"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty { cfg.slides.chrome = v.trimmingCharacters(in: .whitespaces) }
            if let v = s["profile"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty { cfg.slides.profile = v.trimmingCharacters(in: .whitespaces) }
            if let v = s["port"] as? Int, v >= 1024, v <= 65535 { cfg.slides.port = v }
            if let v = s["fullscreenOnLaunch"] as? Bool { cfg.slides.fullscreenOnLaunch = v }
            if let v = s["captionHeightPercent"] as? Double, v == 0 || (v >= 5 && v <= 50) { cfg.slides.captionHeightPercent = v }
            if let v = s["transcriptName"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty {
                cfg.slides.transcriptName = v.trimmingCharacters(in: .whitespaces)
            }
        }
        if let k = obj["keynote"] as? [String: Any] {
            if let v = k["file"] as? String { cfg.keynote.file = v.trimmingCharacters(in: .whitespaces) }
            if let v = k["captionHeightPercent"] as? Double, v == 0 || (v >= 5 && v <= 50) { cfg.keynote.captionHeightPercent = v }
            if let v = k["transcriptName"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty {
                cfg.keynote.transcriptName = v.trimmingCharacters(in: .whitespaces)
            }
        }
        if let v = obj["hotkeyStats"] as? Bool { cfg.hotkeyStats = v }
        if let v = obj["autoReloadConfig"] as? Bool { cfg.autoReloadConfig = v }
        if let d = obj["disk"] as? [String: Any] {
            if let v = d["warnGB"] as? Double, v >= 0 { cfg.disk.warnGB = v }
            if let v = d["criticalGB"] as? Double, v >= 0 { cfg.disk.criticalGB = v }
            if let v = d["checkSeconds"] as? Double, v >= 10 { cfg.disk.checkSeconds = v }
            if let v = d["recordingFolder"] as? String { cfg.disk.recordingFolder = v.trimmingCharacters(in: .whitespaces) }
        }
        if let v = obj["nextSundayOn"] as? [String] {
            cfg.nextSundayOn = []
            for d in v {
                if let w = parseWeekday(d), w != 1 {
                    cfg.nextSundayOn.insert(w)
                } else {
                    problems.append("nextSundayOn 里的“\(d)”不认识（写 mon … sat），已忽略")
                }
            }
        } else if let v = obj["nextSundayOn"] as? Bool, !v {
            cfg.nextSundayOn = []
        }
        if let hk = obj["hotkeys"] as? [String: Any] {
            for (k, v) in hk where !k.hasPrefix("_") {
                if let arr = v as? [String] {
                    cfg.hotkeys[k] = arr
                } else if let s = v as? String {
                    cfg.hotkeys[k] = s.isEmpty ? [] : [s]
                }
            }
        }
    }

    /// 检查时间表；有错就改用默认时间表。keepOnError（直播中重新读取设置时）：有错就什么都不改，返回 false
    @discardableResult
    func applyEvents(keepOnError: Bool = false) -> Bool {
        for k in Array(cfg.pdfPatterns.keys) where stageShows.contains(k) {
            problems.append("pdfs 里不能用“\(k)”这个名字，已忽略")
            cfg.pdfPatterns[k] = nil
        }
        var out: [ValidEvent] = []
        var err: String?
        for (i, e) in cfg.events.enumerated() {
            let n = i + 1
            guard let t = parseHMS(e.at) else {
                err = "时间表第 \(n) 项的时间“\(e.at)”格式不对（应为 HH:MM:SS）"
                break
            }
            if !stageShows.contains(e.show) && cfg.pdfPatterns[e.show] == nil {
                err = "时间表第 \(n) 项的“\(e.show)”不认识（可用 welcome、clock、countdown、quit 或 pdfs 里的名字）"
                break
            }
            if let last = out.last {
                if last.show == "quit" {
                    err = "quit 必须是时间表的最后一项"
                    break
                }
                if seconds(t) <= seconds(last.t) {
                    err = "时间表第 \(n) 项的时间没有比上一项晚"
                    break
                }
            }
            out.append(ValidEvent(t: t, show: e.show))
        }
        if err == nil {
            if out.isEmpty {
                err = "时间表是空的"
            } else if out.last?.show == "countdown" {
                err = "countdown 后面必须还有一项（倒计时到下一项开始为止）"
            }
        }
        if let e = err, keepOnError {
            problems.append(e + "，仍用原来的时间表")
            writeLog("⚠️ " + e + "，仍用原来的时间表")
            return false
        }
        if let e = err {
            problems.append(e + "，已改用默认时间表")
            writeLog("⚠️ " + e + "，已改用默认时间表")
            for (k, v) in defaultPDFPatterns where cfg.pdfPatterns[k] == nil { cfg.pdfPatterns[k] = v }
            out = defaultEventSpecs.compactMap { s in parseHMS(s.at).map { ValidEvent(t: $0, show: s.show) } }
        }
        validEvents = out
        return true
    }

    func validateCaption() {
        let known = stageShows.union(cfg.pdfPatterns.keys)
        for s in cfg.caption.showDuring where !known.contains(s) || s == "quit" {
            problems.append("caption.showDuring 里的“\(s)”不认识")
        }
        if !cfg.caption.from.isEmpty {
            if let t = parseHMS(cfg.caption.from) { captionFrom = t } else {
                problems.append("caption.from 的时间“\(cfg.caption.from)”格式不对（应为 HH:MM:SS），已忽略")
            }
        }
        if !cfg.caption.to.isEmpty {
            if let t = parseHMS(cfg.caption.to) { captionTo = t } else {
                problems.append("caption.to 的时间“\(cfg.caption.to)”格式不对（应为 HH:MM:SS），已忽略")
            }
        }
        if !["firstSunday", "sunday", "always", "never"].contains(cfg.caption.when) {
            problems.append("caption.when 只能是 firstSunday、sunday、always、never，已按 firstSunday 处理")
            cfg.caption.when = "firstSunday"
        }
    }

    /// 检查 transcripts.files（字幕记录按时段分文件），有错的项跳过
    func compileTranscriptRules() {
        transcriptRules = []
        for (i, item) in cfg.transcriptRules.enumerated() {
            let n = i + 1
            var r = TranscriptRule()
            var days: [String] = []
            if let v = item["days"] as? [String] { days = v } else if let v = item["days"] as? String { days = [v] }
            var bad: String?
            for d in days {
                if ["", "*", "all", "daily", "every"].contains(d.trimmingCharacters(in: .whitespaces).lowercased()) { r.days = []; break }
                if let w = parseWeekday(d) { r.days.insert(w) } else { bad = "days 里的“\(d)”不认识（写 sun、mon … sat）" }
            }
            let fromText = (item["from"] as? String) ?? ""
            let toText = (item["to"] as? String) ?? ""
            let name = ((item["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            if let f = parseHMS(fromText) { r.from = f } else { bad = bad ?? "from 的时间“\(fromText)”格式不对（应为 HH:MM）" }
            if let t = parseHMS(toText) { r.to = t } else { bad = bad ?? "to 的时间“\(toText)”格式不对（应为 HH:MM）" }
            if bad == nil && seconds(r.to) <= seconds(r.from) { bad = "to 必须比 from 晚" }
            if name.isEmpty { bad = bad ?? "没有写 name" }
            let ph = try? NSRegularExpression(pattern: "\\{([A-Za-z0-9_]+)\\}", options: [])
            let ns = name as NSString
            for m in ph?.matches(in: name, options: [], range: NSRange(location: 0, length: ns.length)) ?? [] {
                let k = ns.substring(with: m.range(at: 1))
                if k != "date" && k != "hour" && cfg.pdfPatterns[k] == nil {
                    bad = bad ?? "name 里的 {\(k)} 不认识（可用 {date}、{hour} 或 pdfs 里的名字）"
                }
            }
            if let b = bad {
                problems.append("transcripts.files 第 \(n) 项：\(b)，已忽略")
                writeLog("⚠️ transcripts.files 第 \(n) 项：\(b)，已忽略")
                continue
            }
            r.name = name
            let dayText = r.days.isEmpty ? "每天" : r.days.sorted().map { weekdayShort[$0 - 1] }.joined(separator: ",")
            r.text = "\(dayText) \(shortTime(dateOn(Date(), r.from)))-\(shortTime(dateOn(Date(), r.to))) → \(name).txt"
            transcriptRules.append(r)
        }
    }

    /// 今天要不要自动显示实时翻译
    func computeCaptionDay() {
        if let f = captionForced {
            captionToday = f
            return
        }
        if deckMode {                 // 放映模式哪天都可能用：不看 caption.when
            captionToday = true
            return
        }
        let d = dateOverride ?? appNow()
        let c = Calendar.current.dateComponents([.weekday, .day], from: d)
        let isSunday = c.weekday == 1
        switch cfg.caption.when {
        case "always": captionToday = true
        case "never": captionToday = false
        case "sunday": captionToday = isSunday
        default: captionToday = isSunday && (c.day ?? 99) <= 7
        }
    }

    func pdfDateString() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = cfg.dateFormat
        return f.string(from: dateOverride ?? appNow())
    }

    /// 把 {date} 换成当天日期，编译成正则表达式
    func compileRules() {
        rules = [:]
        rulePatterns = [:]
        let date = NSRegularExpression.escapedPattern(for: pdfDateString())
        for (key, pattern) in cfg.pdfPatterns {
            let p = pattern.replacingOccurrences(of: "{date}", with: date)
            do {
                rules[key] = try NSRegularExpression(pattern: p, options: [])
                rulePatterns[key] = p
            } catch {
                problems.append("PDF 规则“\(key)”不是有效的正则表达式：\(pattern)")
            }
        }
        termsRule = nil
        if cfg.glossary.enabled {
            let p = cfg.glossary.termsFile.replacingOccurrences(of: "{date}", with: date)
            termsRule = try? NSRegularExpression(pattern: p, options: [.caseInsensitive])
            if termsRule == nil { problems.append("glossary.termsFile 不是有效的正则表达式：\(cfg.glossary.termsFile)") }
        }
        compileFallbackRules()
    }

    /// 今天是 nextSundayOn 里的日子（默认星期五、六）：再编译一套接下来那个星期天日期的规则，没有今天的文件时用。
    /// 星期一到四不做（离下个星期天还远，文件多半还没准备好）
    func compileFallbackRules() {
        fallbackRules = [:]
        fallbackTermsRule = nil
        fallbackDate = nil
        let cal = Calendar.current
        let today = dateOverride ?? appNow()
        let wd = cal.component(.weekday, from: today)     // 1 = 星期天 … 7 = 星期六
        guard wd != 1 else { return }
        guard cfg.nextSundayOn.contains(wd) else {
            writeLog("今天 \(weekdayShort[wd - 1]) 不在 nextSundayOn 里：只用今天日期的文件，不顺延到星期天")
            return
        }
        guard let sunday = cal.date(byAdding: .day, value: 8 - wd, to: today) else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = cfg.dateFormat
        let ds = f.string(from: sunday)
        fallbackDate = ds
        let date = NSRegularExpression.escapedPattern(for: ds)
        for (key, pattern) in cfg.pdfPatterns {
            fallbackRules[key] = try? NSRegularExpression(pattern: pattern.replacingOccurrences(of: "{date}", with: date), options: [])
        }
        if cfg.glossary.enabled {
            fallbackTermsRule = try? NSRegularExpression(pattern: cfg.glossary.termsFile.replacingOccurrences(of: "{date}", with: date),
                                                         options: [.caseInsensitive])
        }
        writeLog("今天 \(weekdayShort[wd - 1])（nextSundayOn）：没有今天日期的文件时，改用星期天 \(ds) 的文件")
    }

    var fallbackLabel: String {
        return "星期天 \(fallbackDate ?? "")"
    }
}
