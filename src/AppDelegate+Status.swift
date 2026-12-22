import Foundation

extension AppDelegate {

    // MARK: 定时检查、菜单栏图标的文字、菜单里的状态行

    func periodicChecks() {
        requestScan()
        checkDisk()
        checkConfigFiles()
        let noScreen = !testMode && targetScreen() == nil
        if noScreen != noScreenWarn {
            noScreenWarn = noScreen
            if noScreen {
                writeLog("⚠️ 没检测到外接投影屏（请用“扩展”模式，不要镜像）")
            } else if let s = targetScreen() {
                writeLog("投影屏：\(screenLabel(s))")
            }
        }
    }

    /// 现在及以后要用到的 PDF 有没有缺
    func upcomingPDFMissing() -> Bool {
        guard scan.checked else { return false }
        let from = max(sceneIndex, 0)
        for i in timeline.indices where i >= from && isPDFShow(timeline[i].show) {
            if pdfURL(for: timeline[i].show) == nil { return true }
        }
        return false
    }

    var hasWarning: Bool {
        if hotkeyProblems > 0 || !problems.isEmpty || noScreenWarn || diskLevel > 0 { return true }
        if gdriveStatus.values.contains(where: { $0.hasPrefix("⚠️") }) { return true }
        if deckMode { return deckWarning }   // 放映模式不用 PDF
        if scan.checked && !scan.readable { return true }
        return upcomingPDFMissing()
    }

    func updateStatusTitle(_ now: Date) {
        var t: String
        switch currentScene {
        case .waiting:
            if let next = timeline.first(where: { $0.at > now }) {
                t = "⏱" + shortTime(next.at)
            } else {
                t = "⏱"
            }
        case .welcome:
            t = "👋欢迎页"
        case .clock:
            t = "🕐时钟"
        case .countdown(let target):
            let left = max(0, Int(ceil(target.timeIntervalSince(now))))
            t = "⏳\(left / 60):" + pad2(left % 60)
        case .pdf:
            if pdfShownKey != nil, let doc = pdfView.document, let page = pdfView.currentPage {
                t = "📄\(doc.index(for: page) + 1)/\(doc.pageCount)"
            } else {
                t = "📄缺PDF"
            }
        case .slides:
            if keynoteMode {             // Keynote：放映中显示第几页；没连上、没全屏时前面有 ⚠️（hasWarning）
                t = "▶Keynote"
                if let st = keynoteStatus, st.playing, let i = st.shownIndex { t += " \(i)/\(st.shownTotal)" }
            } else {
                t = "▶Slides"            // 没连上 Chrome 时前面有 ⚠️（hasWarning）
            }
        case .quit:
            t = "⏱结束"
        }
        if let u = holdUntil { t += "→" + shortTime(u) }
        if captionVisible { t += captionSource == "apple" ? "🎙" : "💬" }
        if obsHidden { t += "🚫" }                   // OBS 字幕手动关闭中
        if !blackView.isHidden { t = "⬛" + t }
        if hasWarning { t = "⚠️" + t }
        if t != lastTitle {
            statusItem.button?.title = t
            lastTitle = t
        }
    }

    func folderStatus() -> String {
        if scan.permissionDenied {
            return "⚠️ 没有权限读取“下载”文件夹：系统设置 › 隐私与安全性 › 文件和文件夹 › Presenter，打开“下载文件夹”，然后重新打开 Presenter"
        }
        return "⚠️ PDF 文件夹无法读取：\(scan.error)"
    }

    func pdfStatus(_ key: String) -> String {
        if let u = scan.matches[key] {
            var s = "✅ \(u.lastPathComponent)"
            if let n = scan.counts[key], n > 1 { s += "（有 \(n) 个符合，用最新的）" }
            return s
        }
        if testMode, pdfURL(for: key) != nil { return "（测试）用 pdf/sample.pdf 代替" }
        if !scan.checked { return "检查中…" }
        if !scan.readable { return "⚠️ 无法读取文件夹" }
        return "⚠️ 找不到（规则 \(rulePatterns[key] ?? cfg.pdfPatterns[key] ?? "?")）"
    }

    /// 主菜单里的一行 PDF 摘要，例如“pdf1 ✅ · pdf2 ⚠️”
    func pdfSummary() -> String {
        if scan.checked && !scan.readable { return "⚠️ 无法读取 PDF 文件夹" }
        let parts = pdfKeys().map { key -> String in
            if pdfURL(for: key) != nil { return "\(pdfName(key)) ✅" }
            if gdriveBusyKeys.contains(key) { return "\(pdfName(key)) 下载中…" }
            return scan.checked ? "\(pdfName(key)) ⚠️ 缺" : "\(pdfName(key)) 检查中…"
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    func captionDuringText() -> String {
        var t = cfg.caption.showDuring.map { showLabel($0) }.joined(separator: "、")
        if let f = captionFrom, let e = captionTo {
            t += "（\(f.h):\(pad2(f.m))–\(e.h):\(pad2(e.m))）"
        } else if let f = captionFrom {
            t += "（\(f.h):\(pad2(f.m)) 起）"
        } else if let e = captionTo {
            t += "（到 \(e.h):\(pad2(e.m))）"
        }
        return t
    }

    func captionDayText() -> String {
        if deckMode {
            if captionForced == false { return "\(deckModeName)：启动参数要求不用实时翻译（--nocaption）" }
            return "\(deckModeName)：" + (captionForced == true ? "启动时就显示（--caption）" : "启动时隐藏")
                + "，识别一直准备好（字幕记录照常）" + (hotkeyLabels[.caption].map { "；\($0) 显示/隐藏" } ?? "")
        }
        if let f = captionForced {
            return f ? "今天：启动参数要求显示（--caption），\(captionDuringText()) 时显示" : "今天：启动参数要求不显示（--nocaption）"
        }
        switch cfg.caption.when {
        case "always": return "设置为每天：\(captionDuringText()) 时自动显示"
        case "never": return "设置为不自动显示（可手动打开）"
        case "sunday":
            return captionToday ? "今天是星期天：\(captionDuringText()) 时自动显示" : "今天不是星期天：不自动显示（可手动打开）"
        default:
            return captionToday ? "今天是本月第一个星期天：\(captionDuringText()) 时自动显示"
                                : "今天不是本月第一个星期天：不自动显示（可手动打开）"
        }
    }

    func captionTextStatus() -> String {
        if let at = captionTextAt { return "文字：✅ 最近更新 \(hms(at))" }
        if sourceRequested { return "文字：等待中（开始翻译后出现）" }
        return "文字：—"
    }

    /// 启动提示框和“再次打开”提示框里的状态
    func statusLines() -> [String] {
        var lines: [String] = []
        if deckMode {
            lines.append("\(deckModeName)（没有时间表）：" + deckStatusText())
            if keynoteMode { lines.append(keynoteAccessText()) }
            if cfg.preview.enabled { lines.append(deckPreviewStatusText()) }
        } else {
            lines.append("时间表：" + timelineSummary(" · "))
            lines.append("当前：\(currentScene.label)" + (manual == nil ? "" : "（手动）"))
        }
        if scan.checked && !scan.readable && !deckMode { lines.append(folderStatus()) }
        for key in pdfKeys() { lines.append("\(pdfName(key))：\(pdfStatus(key))") }
        if gdriveReady {
            for key in pdfKeys() { lines.append("Google Drive \(pdfName(key))：\(gdriveStatus[key] ?? "—")") }
        }
        if !scan.unused.isEmpty && !deckMode {
            lines.append("注意：这些 PDF 含今天日期但不符合规则，不会使用：" + scan.unused.prefix(3).joined(separator: "、"))
        }
        if let sc = targetScreen() {
            lines.append("投影屏：✅ \(screenLabel(sc))")
        } else if testMode {
            lines.append("投影屏：未检测到（测试模式在本屏中间小窗预览）")
        } else {
            lines.append("投影屏：⚠️ 未检测到，接上投影（扩展模式）后才会显示")
        }
        if deckMode {
            lines.append(captionToday ? "实时翻译：已准备好（来源：\(captionSourceText())），" + (hotkeyLabels[.caption].map { "按 \($0) 显示在投影下方" } ?? "用菜单显示")
                                      : "实时翻译：不用（--nocaption）")
        } else if captionToday {
            lines.append("实时翻译：✅ 今天在 \(captionDuringText()) 时显示在投影下方（来源：\(captionSourceText())）")
        } else if let t = hotkeyLabels[.caption] {
            lines.append("实时翻译：今天不自动显示（需要时按 \(t)）")
        }
        if captionSource == "apple" && cfg.glossary.enabled { lines.append(glossaryInfo) }
        if backgroundTranscribe {
            var s = "后台识别：✅ 开，本机识别结果记到 transcripts/" + (captionSource == "kaleo" ? "（Kaleo 文字另存 *_Kaleo.txt）" : "")
            if let k = hotkeyLabels[.transcribe] { s += "　·　关闭：\(k)" }
            lines.append(s)
        }
        if captionToday && cfg.obs.enabled { lines.append(obsStatusText()) }
        if hotkeyProblems > 0 { lines.append("快捷键：⚠️ 有冲突，详见菜单栏图标") }
        for p in problems { lines.append("⚠️ \(p)") }
        var control = "控制：点菜单栏图标"
        if deckMode {
            let turn = [hotkeyLabels[.next], hotkeyLabels[.prev]].compactMap { $0 }
            if !turn.isEmpty { control += "　·　翻页：" + turn.joined(separator: " / ") }
            if let f = hotkeyLabels[.slidesFullscreen] { control += keynoteMode ? "　·　开始放映并全屏：\(f)" : "　·　Chrome 全屏：\(f)" }
        } else if let e = hotkeyLabels[.extend] { control += "　·　延长当前画面：\(e)" }
        if let r = hotkeyLabels[.restart] { control += "　·　重新启动：连按两下 \(r)" }
        if let q = hotkeyLabels[.quit] { control += "　·　退出：\(q)" }
        lines.append(control)
        return lines
    }
}
