import Foundation
import PDFKit

extension AppDelegate {

    // MARK: PDF

    func requestScan() {
        if scanInFlight { return }
        scanInFlight = true
        let folder = pdfFolderURL
        let date = pdfDateString()
        let r = rules
        let tr = termsRule
        let fr = fallbackRules
        let ftr = fallbackTermsRule
        let base = baseDir
        let files = glossaryFileURLs()
        // 在后台线程读文件夹：第一次读“下载”时系统会弹权限请求，不会卡住画面
        scanQueue.async {
            let result = scanEverything(folder: folder, date: date, rules: r, termsRule: tr,
                                        fallbackRules: fr, fallbackTermsRule: ftr, baseDir: base, glossaryFiles: files)
            DispatchQueue.main.async {
                self.scanFinished(result)
            }
        }
    }

    func rescanNow() {
        scanFinished(scanEverything(folder: pdfFolderURL, date: pdfDateString(), rules: rules, termsRule: termsRule,
                                    fallbackRules: fallbackRules, fallbackTermsRule: fallbackTermsRule,
                                    baseDir: baseDir, glossaryFiles: glossaryFileURLs()))
    }

    func scanFinished(_ r: PDFScan) {
        let old = scan
        scan = r
        scanInFlight = false
        if r.readable != old.readable || (!old.checked && !r.readable) {
            if r.readable {
                writeLog("PDF 文件夹可以读取：\(pdfFolderURL.path)")
            } else {
                writeLog("⚠️ PDF 文件夹无法读取：\(r.error)")
            }
        }
        for key in pdfKeys() where old.matches[key] != r.matches[key] || !old.checked {
            if let u = r.matches[key] {
                writeLog("\(pdfName(key))：✅ \(u.lastPathComponent)" + (r.fallback.contains(key) ? "（没有今天的，用\(fallbackLabel)的）" : ""))
            } else if r.readable {
                writeLog("\(pdfName(key))：⚠️ 还没有符合规则的文件（\(rulePatterns[key] ?? "?")）")
            }
        }
        if r.unused != old.unused && !r.unused.isEmpty {
            writeLog("注意：含今天日期但不符合规则（不会使用）：" + r.unused.joined(separator: "、"))
        }
        // 正处在 PDF 时段但还没显示（例如程序晚开、文件刚放进来）：马上再试
        if case .pdf(let key) = currentScene, pdfShownKey == nil, !waitingForDownload(key), showPDF(key) {
            writeLog("\(pdfName(key))：文件已找到，开始显示")
        }
        // 术语表、今日术语文件改过 → 重新载入；今天的 PDF 换了 → 重新找 PDF 里的术语
        if r.glossaryStamp != glossaryStamp || !glossaryLoaded {
            let first = !glossaryLoaded
            glossaryStamp = r.glossaryStamp
            rebuildGlossary(first ? "载入" : "文件有变化，重新载入", announce: !first)
        }
        updatePDFTexts()
        updateSlideInfo()
        if !launchHUDShown { showLaunchHUD() }
    }

    func pdfURL(for key: String) -> URL? {
        if let u = scan.matches[key] { return u }
        if testMode {
            let u = baseDir.appendingPathComponent("pdf/sample.pdf")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    /// 载入 PDF（文件没变就用已载入的）
    func loadDoc(_ key: String) -> PDFDocument? {
        guard let url = pdfURL(for: key) else { return nil }
        let mod = modDate(url)
        if let c = docCache[key], c.url == url, c.mod == mod { return c.doc }
        let tag = url.path + "|" + String(mod?.timeIntervalSince1970 ?? 0)
        if badFiles.contains(tag) { return nil }
        guard let doc = PDFDocument(url: url) else {
            writeLog("⚠️ 无法打开 PDF：\(url.path)")
            badFiles.insert(tag)
            return nil
        }
        if doc.isLocked && !doc.unlock(withPassword: "") {
            writeLog("⚠️ PDF 有密码，无法打开：\(url.path)")
            badFiles.insert(tag)
            return nil
        }
        guard doc.pageCount > 0 else {
            writeLog("⚠️ PDF 没有页面：\(url.path)")
            badFiles.insert(tag)
            return nil
        }
        docCache[key] = CachedDoc(url: url, mod: mod, doc: doc)
        writeLog("已载入\(pdfName(key))：\(url.lastPathComponent)（\(doc.pageCount) 页）")
        return doc
    }

    /// 显示 PDF 第一页；restore = 手动重新打开时，回到 15 分钟内关闭时的那一页
    func showPDF(_ key: String, restore: Bool = false) -> Bool {
        guard let doc = loadDoc(key) else { return false }
        if pdfView.document !== doc { pdfView.document = doc }
        var target = 0
        var resumed = false
        if restore, let lp = lastPages[key], appNow().timeIntervalSince(lp.at) < 900 {
            target = max(0, min(lp.index, doc.pageCount - 1))
        } else if !resumeTried.contains(key) {
            // 这次启动后第一次显示这个 PDF：Presenter 重开前（3 小时内）正停在这个文件的第几页，就回到那页
            resumeTried.insert(key)
            if let p = resumePage(key, doc: doc) {
                target = p
                resumed = true
            }
        }
        if let pg = doc.page(at: target) { pdfView.go(to: pg) }
        if resumed {
            writeLog("\(pdfName(key))：Presenter 重开前停在第 \(target + 1) 页，回到这一页")
            infoHUD.show("\(pdfName(key))：回到第 \(target + 1) / \(doc.pageCount) 页（重开前停在这里）\n要从头开始：菜单 › 跳到… › 第 1 页",
                         on: builtInScreen(), seconds: 8)
        } else if target > 0 {
            writeLog("\(pdfName(key))：回到刚才的第 \(target + 1) 页")
        }
        pdfView.isHidden = false
        pdfShownKey = key
        placePanel()
        pdfView.autoScales = true
        pdfView.layoutDocumentView()
        hidePDFScrollers()
        return true
    }

    /// 关闭正在显示的 PDF
    func closePDF() {
        pdfView.isHidden = true
        guard let k = pdfShownKey else { return }
        if let d = pdfView.document, let p = pdfView.currentPage {
            lastPages[k] = (index: d.index(for: p), at: appNow())
        }
        pdfView.document = nil
        docCache[k] = nil
        pdfShownKey = nil
        writeLog("关闭\(pdfName(k))")
    }

    /// 下一项是 PDF 且 2 分钟内开始：提前载入，切换时立刻显示
    func preloadUpcoming(_ now: Date) {
        let j = currentItemIndex(now) + 1
        guard j >= 0, j < timeline.count, isPDFShow(timeline[j].show) else { return }
        guard timeline[j].at.timeIntervalSince(now) < 120 else { return }
        _ = loadDoc(timeline[j].show)
    }

    func hidePDFScrollers() {
        if let sv = pdfView.documentView?.enclosingScrollView {
            sv.hasVerticalScroller = false
            sv.hasHorizontalScroller = false
        }
    }
}
