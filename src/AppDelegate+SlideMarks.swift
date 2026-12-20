import Cocoa
import PDFKit

extension AppDelegate {

    // MARK: 幻灯片标记、停在第几页

    /// 今天的 PDF 有新文件：后台读出每页的标题和识别标记
    func updateSlideInfo() {
        for key in pdfKeys() {
            guard let u = scan.matches[key] else { continue }
            let mod = scan.mods[key]
            if let old = slideInfo[key], old.url == u, old.mod == mod { continue }
            if slideBusy.contains(key) { continue }
            slideBusy.insert(key)
            let start = cfg.caption.apple.transcribeStart
            let stop = cfg.caption.apple.transcribeStop
            textQueue.async {
                let info = readSlides(u, mod: mod, start: start, stop: stop)
                DispatchQueue.main.async {
                    self.slideBusy.remove(key)
                    self.slideInfo[key] = info
                    self.slideWant = nil            // 标记可能变了：下次按现在的页重新判断
                    self.logSlideMarks(key, info)
                }
            }
        }
    }

    func logSlideMarks(_ key: String, _ info: SlideInfo) {
        for i in info.both {
            writeLog("\(pdfName(key))：第 \(i + 1) 页同时有识别开始和结束的词（多半是聚会程序页），不算标记")
        }
        guard info.hasMarks else {
            writeLog("\(pdfName(key))：没有识别标记")
            return
        }
        let list = info.marks.keys.sorted().map { i -> String in
            let m = info.marks[i]!
            return "第 \(i + 1) 页\(m.on ? "开始" : "结束")（\(m.word)）"
        }
        writeLog("\(pdfName(key))：识别标记 " + list.joined(separator: "、") + " → 后台识别 \(info.rangesText)")
    }

    /// 今天的 PDF 里有没有识别标记（有才按幻灯片自动开关）
    var hasSlideMarks: Bool {
        return pdfKeys().contains { k in
            guard let i = slideInfo[k], let u = scan.matches[k] else { return false }
            return i.url == u && i.hasMarks
        }
    }

    /// 正在显示的 PDF 那一页的识别标记信息（当前文件的）
    func currentSlideInfo() -> (key: String, info: SlideInfo, page: Int)? {
        guard let key = pdfShownKey, !pdfView.isHidden, let d = pdfView.document, let p = pdfView.currentPage,
              let c = docCache[key], c.doc === d, let info = slideInfo[key], info.url == c.url, info.mod == c.mod else { return nil }
        return (key, info, d.index(for: p))
    }

    /// 按幻灯片标记开关后台识别：翻进识别范围马上开；往前翻到“结束”页、或 PDF 结束（换到欢迎页等）后再过
    /// transcribeStopDelay 秒关（这期间翻回来就不关）。从识别范围里往回翻到开始页之前（回看经文、上一首诗歌）：照样识别，不关。
    /// 只在“该不该识别”变了的时候动作，所以中间用 ⌃⌥M 手动开关的，到下一次跨过标记前都照手动的
    func slideTranscribeTick(_ now: Date) {
        guard hasSlideMarks, recognizer != nil, !recordingFinished, !noBackgroundArg, cfg.caption.apple.saveTranscript else { return }
        var want = false
        var why = ""
        if let c = currentSlideInfo(), c.page < c.info.on.count {
            if c.info.on[c.page] {
                want = true
                // 记下现在在哪一段识别范围里（往回翻时用）
                var a = c.page
                while a > 0 && c.info.on[a - 1] { a -= 1 }
                var b = c.page
                while b + 1 < c.info.on.count && c.info.on[b + 1] { b += 1 }
                slideRange = (c.key, a, b)
            } else if let r = slideRange, r.key == c.key, c.page < r.start {
                // 从识别范围里往回翻：讲员多半还在讲，照样识别
                want = true
                if slideWant == true && slideBackPage != c.page {
                    writeLog("按幻灯片标记：往回翻到第 \(c.page + 1) 页（识别范围第 \(r.start + 1)–\(r.end + 1) 页之前），继续识别")
                }
                slideBackPage = c.page
            } else {
                slideRange = nil
            }
            // 找出是哪个标记让它开/关的（最近的前面一个标记）
            if let i = c.info.marks.keys.filter({ $0 <= c.page }).max(), let m = c.info.marks[i] {
                why = "\(pdfName(c.key)) 第 \(i + 1) 页：\(m.word)"
            }
        } else {
            why = "现在没有显示 PDF"
            slideRange = nil
        }
        if want && slideStopAt != nil {
            // 翻到结束页后，在关闭前又翻回来了（例如多按了一下）
            slideStopAt = nil
            writeLog("按幻灯片标记：又翻回识别范围，继续识别")
        }
        if want != slideWant {
            let first = slideWant == nil
            slideWant = want
            if want {
                slideStopAt = nil
                if !backgroundTranscribe { setBackgroundTranscribe(true, why: why) }
            } else if backgroundTranscribe && !first {
                // 刚启动、或标记刚读出来时不在范围里：什么都不做（不关掉手动打开的）
                slideStopAt = now.addingTimeInterval(cfg.caption.apple.transcribeStopDelay)
                writeLog("按幻灯片标记：\(why)，\(Int(cfg.caption.apple.transcribeStopDelay)) 秒后停止后台识别")
            }
        }
        if let t = slideStopAt, now >= t {
            slideStopAt = nil
            if backgroundTranscribe { setBackgroundTranscribe(false, why: why) }
        }
    }

    var pageStateURL: URL {
        return baseDir.appendingPathComponent("page-state.json")
    }

    func loadSavedPages() {
        guard let d = try? Data(contentsOf: pageStateURL),
              let o = (try? JSONSerialization.jsonObject(with: d, options: [])) as? [String: [String: Any]] else { return }
        savedPages = o
    }

    /// 翻页了就记下来（哪个文件、第几页、什么时候、是不是测试模式）
    func savePageIfChanged() {
        guard let key = pdfShownKey, let d = pdfView.document, let p = pdfView.currentPage,
              let c = docCache[key], c.doc === d else { return }
        let idx = d.index(for: p)
        let modValue = c.mod?.timeIntervalSince1970 ?? 0
        if let s = savedPages[key], (s["page"] as? Int) == idx, (s["file"] as? String) == c.url.lastPathComponent,
           (s["mod"] as? Double) == modValue, (s["test"] as? Bool) == testMode { return }
        savedPages[key] = ["file": c.url.lastPathComponent, "mod": modValue,
                           "page": idx, "at": Date().timeIntervalSince1970, "test": testMode]
        if let data = try? JSONSerialization.data(withJSONObject: savedPages, options: [.prettyPrinted]) {
            try? data.write(to: pageStateURL, options: .atomic)
        }
    }

    /// 重开前停在第几页：同一个文件、3 小时内、同是正式或同是测试模式才算；第 1 页不用回
    func resumePage(_ key: String, doc: PDFDocument) -> Int? {
        guard let s = savedPages[key], let c = docCache[key], let page = s["page"] as? Int, page > 0,
              (s["file"] as? String) == c.url.lastPathComponent,
              abs(((s["mod"] as? Double) ?? -1) - (c.mod?.timeIntervalSince1970 ?? 0)) < 1,
              (s["test"] as? Bool) == testMode,
              let at = s["at"] as? Double, Date().timeIntervalSince1970 - at < 3 * 3600 else { return nil }
        return min(page, doc.pageCount - 1)
    }

    /// 菜单“跳到…”：点哪页就跳到哪页
    @objc func menuJumpToPage(_ sender: NSMenuItem) {
        guard let i = sender.representedObject as? Int, pdfShownKey != nil, let d = pdfView.document,
              let pg = d.page(at: i) else { return }
        pdfView.go(to: pg)
        writeLog("菜单：跳到第 \(i + 1) 页")
    }

    /// “跳到…”子菜单：正在显示的 PDF 每一页（页码、标题、识别标记）
    func addJumpMenu(_ menu: NSMenu) {
        guard let key = pdfShownKey, !pdfView.isHidden, let d = pdfView.document else { return }
        let cur = pdfView.currentPage.map { d.index(for: $0) } ?? -1
        let info = currentSlideInfo()?.info
        let item = NSMenuItem(title: "跳到…（\(pdfName(key))，现在第 \(cur + 1) / \(d.pageCount) 页）", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for i in 0..<d.pageCount {
            var t = "\(i + 1)"
            if let title = info?.titles[safe: i], !title.isEmpty { t += "　" + title }
            if let m = info?.marks[i] { t += m.on ? "　🎙识别开始" : "　⏹识别结束" }
            let it = NSMenuItem(title: t, action: #selector(menuJumpToPage(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = i
            it.state = i == cur ? .on : .off
            sub.addItem(it)
        }
        item.submenu = sub
        menu.addItem(item)
    }
}
