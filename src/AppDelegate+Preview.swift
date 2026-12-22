import Cocoa

extension AppDelegate {

    // MARK: 内建屏幻灯片预览（⌃⌥V）

    /// 预览放在哪块屏：内建屏（不是投影屏时）；没有内建屏（Mac mini）就用投影屏以外的另一块
    func previewScreen() -> NSScreen? {
        let target = targetScreen()
        if let b = NSScreen.screens.first(where: { isBuiltIn($0) }), b != target { return b }
        return NSScreen.screens.first(where: { $0 != target })
    }

    /// 每次 tick 调用：投影上正在显示 PDF 就更新预览（页码、黑屏、标题、屏幕有变化才重画），否则隐藏
    func previewTick() {
        if deckMode { deckPreviewTick(); return }
        guard cfg.preview.enabled, previewOn, !restarting, let key = pdfShownKey, !pdfView.isHidden,
              panel.isVisible, let d = pdfView.document, let p = pdfView.currentPage,
              let screen = previewScreen() else {
            if slidePreview.isVisible { slidePreview.hide() }
            previewKey = ""
            return
        }
        let idx = d.index(for: p)
        let black = !blackView.isHidden
        let titles = currentSlideInfo()?.info.titles ?? []
        let k = "\(ObjectIdentifier(d).hashValue)|\(idx)|\(d.pageCount)|\(black)|\(titles.count)|\(screen.visibleFrame)|\(screen.backingScaleFactor)"
        if k == previewKey && slidePreview.isVisible { return }
        previewKey = k
        slidePreview.show(doc: d, index: idx, titles: titles, name: pdfName(key), black: black, cfg: cfg.preview, on: screen)
    }

    func setPreviewOn(_ on: Bool) {
        guard cfg.preview.enabled else {
            infoHUD.show("幻灯片预览已在 config.json 里关闭（preview.enabled）", on: builtInScreen(), seconds: 4)
            return
        }
        previewOn = on
        previewKey = ""
        writeLog(on ? "幻灯片预览：显示" : "幻灯片预览：隐藏")
        var msg = on ? (deckMode ? "幻灯片预览：显示（\(deckApp?.name ?? "") 放映中、PDF 准备好了以后出现在屏幕角落）"
                                 : "幻灯片预览：显示（投影上是 PDF 时出现在屏幕角落）") : "幻灯片预览：隐藏"
        if let k = hotkeyLabels[.preview] { msg += "\n再按 \(k) " + (on ? "隐藏" : "显示") }
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
        if deckMode { deckAskPage() }
        previewTick()
    }
}
