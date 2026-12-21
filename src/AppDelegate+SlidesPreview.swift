import Cocoa
import PDFKit

extension AppDelegate {

    // MARK: Google Slides 模式的内建屏预览（⌃⌥V，和主日的 PDF 预览同一个窗口）
    //
    // 缩略图来自整份 Slides 的 PDF：用专用 Chrome 的登录下载，存在 slides-cache/文件ID.pdf，下次启动先用它。
    // 放映到第几页每秒问一次 Chrome（翻页后 0.3 秒也问）；不能靠数按键：视频页第一次按“下一页”只是开始播放。
    // Chrome 里的页数和 PDF 对不上（Slides 改过、有跳过的页）时不显示预览，免得显示错的页

    var slidesCacheDir: URL { baseDir.appendingPathComponent("slides-cache", isDirectory: true) }

    /// 刚下载过的就不再下载（直播中 ⌃⌥⇧R 重新启动时不必再下 20 多 MB）；Slides 改过以后用菜单“重新下载预览”
    var slidesPDFFreshSeconds: TimeInterval { 30 * 60 }

    /// 连上（或换了）Slides 时：先用上次下载的 PDF，太旧或没有就在后台下载
    func slidesPreviewCheckDeck() {
        guard cfg.preview.enabled, let s = slides, let id = s.deckID, id != slidesPDFDeck else { return }
        slidesPDFDeck = id
        slidesPDF = nil
        slidesPage = nil
        previewKey = ""
        let file = slidesCacheDir.appendingPathComponent(id + ".pdf")
        if let d = PDFDocument(url: file), d.pageCount > 0 {
            slidesPDF = d
            let mod = modDate(file)
            let age = mod.map { Date().timeIntervalSince($0) } ?? .infinity
            let when = mod.map { slidesShortTime($0) } ?? "?"
            writeLog("Slides 预览：用 slides-cache 里 \(when) 下载的 PDF（\(d.pageCount) 页）")
            slidesPDFInfo = "\(d.pageCount) 页（\(when) 下载）"
            if age < slidesPDFFreshSeconds { return }
        }
        downloadSlidesPDF(why: slidesPDF == nil ? "第一次用这份 Slides" : "上次下载的超过 \(Int(slidesPDFFreshSeconds / 60)) 分钟")
    }

    /// 后台下载整份 Slides 的 PDF（大的要半分钟以上），下载好了换上
    func downloadSlidesPDF(why: String) {
        guard let s = slides, let id = s.deckID, !slidesPDFLoading else { return }
        slidesPDFLoading = true
        let file = slidesCacheDir.appendingPathComponent(id + ".pdf")
        let tmp = slidesCacheDir.appendingPathComponent(id + ".download")
        let t0 = Date()
        writeLog("Slides 预览：开始下载 PDF（\(why)）")
        s.downloadPDF(to: tmp) { [weak self] err, bytes in
            guard let self = self else { return }
            self.slidesPDFLoading = false
            let sec = Int(Date().timeIntervalSince(t0).rounded())
            if let e = err {
                writeLog("⚠️ Slides 预览：下载 PDF 失败（\(sec) 秒）：\(e)")
                self.slidesPDFInfo = (self.slidesPDF != nil && self.slidesPDFDeck == id ? "用上次下载的；这次下载失败：" : "⚠️ 下载失败：") + e
                return
            }
            let fm = FileManager.default
            do {
                if fm.fileExists(atPath: file.path) { _ = try fm.replaceItemAt(file, withItemAt: tmp) }
                else { try fm.moveItem(at: tmp, to: file) }
            } catch {
                writeLog("⚠️ Slides 预览：PDF 存不进 \(file.path)：\(error.localizedDescription)")
                self.slidesPDFInfo = "⚠️ PDF 存不进 slides-cache：\(error.localizedDescription)"
                return
            }
            guard let d = PDFDocument(url: file), d.pageCount > 0 else {
                writeLog("⚠️ Slides 预览：下载的 PDF 打不开")
                self.slidesPDFInfo = "⚠️ 下载的 PDF 打不开"
                return
            }
            writeLog("Slides 预览：PDF 下载好了，\(d.pageCount) 页，\(bytes / 1_000_000) MB，\(sec) 秒")
            guard self.slidesPDFDeck == id else { return }   // 下载期间换了别的 Slides
            self.slidesPDF = d
            self.slidesPDFInfo = "\(d.pageCount) 页（\(self.slidesShortTime(Date())) 下载）"
            self.previewKey = ""
            self.slidesAskPage()
        }
    }

    /// 问 Chrome 放映到第几页（每秒一次、翻页后 0.3 秒）。预览关着时不问
    func slidesAskPage() {
        guard slidesMode, cfg.preview.enabled, previewOn, !slidesPageAsking, let s = slides, s.connected else { return }
        slidesPreviewCheckDeck()
        guard slidesPDF != nil else { return }
        slidesPageAsking = true
        s.currentPage { [weak self] p in
            guard let self = self else { return }
            self.slidesPageAsking = false
            let old = self.slidesPage
            self.slidesPage = p
            if let p = p, old == nil || old!.index != p.index || old!.total != p.total {
                writeLog("Slides：放映第 \(p.index)/\(p.total) 页")
            }
            // 页数对不上：多半是 Slides 改过（加减了页）→ 自动重新下载一次；有跳过的页时下载了也对不上
            if let p = p, let d = self.slidesPDF, p.total != d.pageCount, !self.slidesPDFLoading,
               !self.slidesPDFRetried.contains(self.slidesPDFDeck) {
                self.slidesPDFRetried.insert(self.slidesPDFDeck)
                writeLog("Slides 预览：放映共 \(p.total) 页，PDF \(d.pageCount) 页，对不上（Slides 改过？）")
                self.downloadSlidesPDF(why: "页数对不上")
            }
            self.previewTick()
        }
    }

    /// previewTick 的 Slides 模式版：有 PDF、知道放映到第几页、页数对得上才显示
    func slidesPreviewTick() {
        guard cfg.preview.enabled, previewOn, !restarting, slides?.connected == true,
              let d = slidesPDF, let p = slidesPage, p.total == d.pageCount,
              let screen = previewScreen() else {
            if slidePreview.isVisible { slidePreview.hide() }
            previewKey = ""
            return
        }
        let idx = p.index - 1
        let black = !blackView.isHidden
        let k = "slides|\(ObjectIdentifier(d).hashValue)|\(idx)|\(d.pageCount)|\(black)|\(screen.visibleFrame)|\(screen.backingScaleFactor)"
        if k == previewKey && slidePreview.isVisible { return }
        previewKey = k
        slidePreview.show(doc: d, index: idx, titles: [], name: slides?.deckTitle ?? "Google Slides",
                          black: black, cfg: cfg.preview, on: screen)
    }

    /// 菜单里的一行：预览 PDF 现在怎样
    func slidesPreviewStatusText() -> String {
        var t = "预览："
        if slidesPDFLoading { t += "正在下载 PDF…" + (slidesPDF != nil ? "（先用上次下载的）" : "（大的要半分钟以上）") }
        else if slidesPDFInfo.isEmpty { t += slides?.deckID == nil ? "等连上 Slides" : "还没下载" }
        else { t += slidesPDFInfo }
        if let d = slidesPDF, let p = slidesPage, p.total != d.pageCount {
            t += "；⚠️ 放映共 \(p.total) 页、PDF \(d.pageCount) 页，对不上，不显示（有跳过的页？Slides 改过就点“重新下载预览”）"
        }
        if !previewOn { t += "；已隐藏" }
        return t
    }

    @objc func menuSlidesRedownload() {
        guard slides?.deckID != nil else {
            infoHUD.show("还没连上 Slides，没法下载预览", on: builtInScreen(), seconds: 4)
            return
        }
        if slidesPDFLoading {
            infoHUD.show("预览的 PDF 正在下载，请稍等", on: builtInScreen(), seconds: 3)
            return
        }
        slidesPDFRetried.remove(slidesPDFDeck)
        downloadSlidesPDF(why: "菜单")
        infoHUD.show("正在重新下载预览的 PDF（大的要半分钟以上），下载好了自动换上", on: builtInScreen(), seconds: 4)
    }

    /// 启动时删掉 60 天没用过的预览 PDF（每份 Slides 一个文件，大的 20 多 MB）
    func cleanSlidesCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: slidesCacheDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let limit = Date().addingTimeInterval(-60 * 24 * 3600)
        for f in files {
            guard let m = modDate(f), m < limit else { continue }
            if (try? fm.removeItem(at: f)) != nil { writeLog("Slides 预览：删掉 60 天前的 \(f.lastPathComponent)") }
        }
    }

    func slidesShortTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "M/d HH:mm"
        return f.string(from: d)
    }
}
