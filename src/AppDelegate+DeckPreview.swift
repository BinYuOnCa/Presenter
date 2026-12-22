import Cocoa
import PDFKit

extension AppDelegate {

    // MARK: 放映模式的内建屏预览（⌃⌥V，和主日的 PDF 预览同一个窗口）
    //
    // 缩略图来自整份幻灯片的 PDF，存在 slides-cache/，下次启动先用它：
    //   Google Slides：用专用 Chrome 的登录下载（大的要半分钟以上），存成“文件ID.pdf”；30 分钟内下载过的不再下载。
    //   Keynote：让 Keynote 导出（不含跳过的页；15 页不到 2 秒），存成“keynote-文件名.pdf”。导出时 Keynote 不理别的命令，
    //            放映中导出会让翻页停顿，所以只在没放映时自动导出：打开文件后导出一次，页数对不上时再导出一次；
    //            放映中对不上就等停止放映后再导出（菜单“重新生成预览”可以马上导出）。
    // 放映到第几页每秒问一次（翻页后 0.3 秒也问）；不能靠数按键：视频页第一次按“下一页”只是开始播放，
    // Keynote 换页效果没播完时再按会被吞掉。放映的页数和 PDF 对不上时不显示预览，免得显示错的页

    var deckCacheDir: URL { baseDir.appendingPathComponent("slides-cache", isDirectory: true) }

    /// Slides：刚下载过的就不再下载（直播中 ⌃⌥⇧R 重新启动时不必再下 20 多 MB）；Slides 改过以后用菜单“重新下载预览”
    var slidesPDFFreshSeconds: TimeInterval { 30 * 60 }

    /// 这份放映在 slides-cache 里的名字（Slides：文件 ID；Keynote：keynote-文件名）；还不知道时 nil
    var deckPreviewKey: String? {
        if keynoteMode {
            // 有文件路径时用带扩展名的文件名：testing.key 和 testing.pptx 在 Keynote 里都叫“testing”
            guard let k = keynote, k.docName != nil, let n = k.filePath.map({ ($0 as NSString).lastPathComponent }) ?? k.docName else { return nil }
            var t = n
            for ch in ["/", ":", "\\"] { t = t.replacingOccurrences(of: ch, with: "-") }
            return "keynote-" + t
        }
        return slides?.deckID
    }

    /// 预览能不能显示：Slides 连着 Chrome；Keynote 正在放映
    var deckShowing: Bool { keynoteMode ? keynoteStatus?.playing == true : slides?.connected == true }

    /// 连上（或换了）放映的文件时：先用上次的 PDF；Slides 太旧或没有就在后台下载，Keynote 没放映就导出
    func deckPreviewCheck() {
        guard cfg.preview.enabled, let key = deckPreviewKey, key != deckPDFKey else { return }
        deckPDFKey = key
        deckPDF = nil
        deckPage = nil
        previewKey = ""
        let file = deckCacheDir.appendingPathComponent(key + ".pdf")
        let verb = keynoteMode ? "导出" : "下载"
        if let d = PDFDocument(url: file), d.pageCount > 0 {
            deckPDF = d
            let mod = modDate(file)
            let age = mod.map { Date().timeIntervalSince($0) } ?? .infinity
            let when = mod.map { deckShortTime($0) } ?? "?"
            writeLog("\(deckModeName)预览：用 slides-cache 里 \(when) \(verb)的 PDF（\(d.pageCount) 页）")
            deckPDFInfo = "\(d.pageCount) 页（\(when) \(verb)）"
            if slidesMode && age < slidesPDFFreshSeconds { return }
        }
        if keynoteMode {
            keynoteExportIfIdle(why: deckPDF == nil ? "第一次用这个文件" : "打开文件后更新一次")
        } else {
            fetchDeckPDF(why: deckPDF == nil ? "第一次用这份 Slides" : "上次下载的超过 \(Int(slidesPDFFreshSeconds / 60)) 分钟")
        }
    }

    /// Keynote：没在放映时才导出（放映中导出会让翻页停顿）
    func keynoteExportIfIdle(why: String) {
        guard keynoteMode, cfg.preview.enabled, let st = keynoteStatus else { return }   // 还不知道在不在放映：下次问到再说
        guard !st.playing else {
            if deckPDF == nil || deckPDF?.pageCount != st.shownTotal {
                deckPDFInfo = (deckPDF == nil ? "还没导出" : "PDF 和放映的页数对不上") + "：放映中不自动导出（会让翻页停顿），停止放映后自动导出"
            }
            return
        }
        fetchDeckPDF(why: why)
    }

    /// 后台拿整份 PDF（Slides 下载、Keynote 导出），拿到了换上
    func fetchDeckPDF(why: String) {
        guard let key = deckPreviewKey, !deckPDFLoading else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: deckCacheDir, withIntermediateDirectories: true)
        let file = deckCacheDir.appendingPathComponent(key + ".pdf")
        let t0 = Date()
        let verb = keynoteMode ? "导出" : "下载"
        let name = deckModeName
        // 拿到的临时文件；Keynote 有沙盒，导出到“下载”文件夹（试过可以），再搬进 slides-cache
        let tmp: URL
        let fetch: (@escaping (String?) -> Void) -> Void
        if keynoteMode {
            guard let k = keynote else { return }
            let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? deckCacheDir
            tmp = downloads.appendingPathComponent(".presenter-keynote-preview.pdf")
            fetch = { done in k.exportPDF(to: tmp) { e in done(e?.text) } }
        } else {
            guard let s = slides else { return }
            tmp = deckCacheDir.appendingPathComponent(key + ".download")
            fetch = { done in s.downloadPDF(to: tmp) { e, _ in done(e) } }
        }
        deckPDFLoading = true
        writeLog("\(name)预览：开始\(verb) PDF（\(why)）")
        fetch { [weak self] err in
            guard let self = self else { return }
            self.deckPDFLoading = false
            let sec = Int(Date().timeIntervalSince(t0).rounded())
            if let e = err {
                writeLog("⚠️ \(name)预览：\(verb) PDF 失败（\(sec) 秒）：\(e)")
                self.deckPDFInfo = (self.deckPDF != nil && self.deckPDFKey == key ? "用上次\(verb)的；这次\(verb)失败：" : "⚠️ \(verb)失败：") + e
                return
            }
            let bytes = ((try? fm.attributesOfItem(atPath: tmp.path))?[.size] as? Int) ?? 0
            do {
                if fm.fileExists(atPath: file.path) { _ = try fm.replaceItemAt(file, withItemAt: tmp) }
                else { try fm.moveItem(at: tmp, to: file) }
            } catch {
                writeLog("⚠️ \(name)预览：PDF 存不进 \(file.path)：\(error.localizedDescription)")
                self.deckPDFInfo = "⚠️ PDF 存不进 slides-cache：\(error.localizedDescription)"
                return
            }
            guard let d = PDFDocument(url: file), d.pageCount > 0 else {
                writeLog("⚠️ \(name)预览：\(verb)的 PDF 打不开")
                self.deckPDFInfo = "⚠️ \(verb)的 PDF 打不开"
                return
            }
            writeLog("\(name)预览：PDF \(verb)好了，\(d.pageCount) 页，\(bytes / 1_000_000) MB，\(sec) 秒")
            guard self.deckPDFKey == key else { return }   // 这期间换了别的文件
            self.deckPDF = d
            self.deckPDFInfo = "\(d.pageCount) 页（\(self.deckShortTime(Date())) \(verb)）"
            self.previewKey = ""
            self.deckAskPage()
        }
    }

    /// 问放映到第几页（每秒一次、翻页后 0.3 秒）。Keynote 每秒都要问（还要看在不在放映、有没有全屏），Slides 预览关着时不问
    func deckAskPage() {
        if keynoteMode { keynotePoll(); return }
        guard slidesMode, cfg.preview.enabled, previewOn, !deckPageAsking, let s = slides, s.connected else { return }
        deckPreviewCheck()
        guard deckPDF != nil else { return }
        deckPageAsking = true
        s.currentPage { [weak self] p in
            guard let self = self else { return }
            self.deckPageAsking = false
            self.deckPageChanged(p)
        }
    }

    /// 读到了第几页（Slides 每次问到；Keynote 每秒的状态里）：记日志，页数对不上时自动重新拿一次 PDF，更新预览
    func deckPageChanged(_ p: (index: Int, total: Int)?) {
        let old = deckPage
        deckPage = p
        if let p = p, old == nil || old!.index != p.index || old!.total != p.total {
            writeLog("\(deckApp?.name ?? "放映")：放映第 \(p.index)/\(p.total) 页")
        }
        // 页数对不上：多半是改过（加减了页）→ 自动重新拿一次（每份每次运行只自动一次）
        if let p = p, let d = deckPDF, p.total != d.pageCount, !deckPDFLoading, !deckPDFRetried.contains(deckPDFKey) {
            if keynoteMode && keynoteStatus?.playing == true {
                deckPDFInfo = "PDF \(d.pageCount) 页、放映 \(p.total) 页，对不上：放映中不自动导出（会让翻页停顿），停止放映后自动导出"
            } else {
                deckPDFRetried.insert(deckPDFKey)
                writeLog("\(deckModeName)预览：放映共 \(p.total) 页，PDF \(d.pageCount) 页，对不上（改过？）")
                fetchDeckPDF(why: "页数对不上")
            }
        }
        previewTick()
    }

    /// previewTick 的放映模式版：有 PDF、知道放映到第几页、页数对得上才显示
    func deckPreviewTick() {
        guard cfg.preview.enabled, previewOn, !restarting, deckShowing,
              let d = deckPDF, let p = deckPage, p.total == d.pageCount,
              let screen = previewScreen() else {
            if slidePreview.isVisible { slidePreview.hide() }
            previewKey = ""
            return
        }
        let idx = p.index - 1
        let black = !blackView.isHidden
        let k = "deck|\(ObjectIdentifier(d).hashValue)|\(idx)|\(d.pageCount)|\(black)|\(screen.visibleFrame)|\(screen.backingScaleFactor)"
        if k == previewKey && slidePreview.isVisible { return }
        previewKey = k
        slidePreview.show(doc: d, index: idx, titles: [], name: deckTitle ?? deckApp?.name ?? "",
                          black: black, cfg: cfg.preview, on: screen)
    }

    /// 菜单里的一行：预览 PDF 现在怎样
    func deckPreviewStatusText() -> String {
        let verb = keynoteMode ? "导出" : "下载"
        var t = "预览："
        if deckPDFLoading { t += "正在\(verb) PDF…" + (deckPDF != nil ? "（先用上次\(verb)的）" : keynoteMode ? "" : "（大的要半分钟以上）") }
        else if deckPDFInfo.isEmpty { t += deckPreviewKey == nil ? "等连上\(deckApp?.name ?? "")" : "还没\(verb)" }
        else { t += deckPDFInfo }
        if let d = deckPDF, let p = deckPage, p.total != d.pageCount, !deckPDFInfo.contains("对不上") {
            t += "；⚠️ 放映共 \(p.total) 页、PDF \(d.pageCount) 页，对不上，不显示（改过就点“重新\(keynoteMode ? "生成" : "下载")预览”）"
        }
        if !previewOn { t += "；已隐藏" }
        return t
    }

    @objc func menuDeckPreviewRefresh() {
        guard deckPreviewKey != nil else {
            infoHUD.show("还没连上\(deckApp?.name ?? "")，没法\(keynoteMode ? "生成" : "下载")预览", on: builtInScreen(), seconds: 4)
            return
        }
        if deckPDFLoading {
            infoHUD.show("预览的 PDF 正在\(keynoteMode ? "导出" : "下载")，请稍等", on: builtInScreen(), seconds: 3)
            return
        }
        if keynoteMode && keynoteStatus?.playing == true {
            let a = NSAlert()
            a.messageText = "放映中重新生成预览？"
            a.informativeText = "导出 PDF 时 Keynote 不理别的命令：这几秒里（每 10 页约 1 秒）按翻页键会等导出完才翻。\n不急的话，停止放映后会自动生成。"
            a.addButton(withTitle: "现在生成")
            a.addButton(withTitle: "取消")
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        deckPDFRetried.remove(deckPDFKey)
        fetchDeckPDF(why: "菜单")
        infoHUD.show(keynoteMode ? "正在重新生成预览的 PDF，好了自动换上"
                                 : "正在重新下载预览的 PDF（大的要半分钟以上），下载好了自动换上", on: builtInScreen(), seconds: 4)
    }

    /// 启动时删掉 60 天没用过的预览 PDF（每份一个文件，大的 20 多 MB）
    func cleanDeckCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: deckCacheDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let limit = Date().addingTimeInterval(-60 * 24 * 3600)
        for f in files {
            guard let m = modDate(f), m < limit else { continue }
            if (try? fm.removeItem(at: f)) != nil { writeLog("放映预览：删掉 60 天前的 \(f.lastPathComponent)") }
        }
    }

    func deckShortTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "M/d HH:mm"
        return f.string(from: d)
    }
}
