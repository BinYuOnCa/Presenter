import Cocoa

/// 放映模式用哪个程序放映
enum DeckApp {
    case googleSlides   // --slides：专用 Chrome 放映 Google Slides（AppDelegate+Slides.swift）
    case keynote        // --keynote：Keynote 的“在窗口中播放”（AppDelegate+Keynote.swift）

    var name: String { self == .googleSlides ? "Google Slides" : "Keynote" }
}

extension AppDelegate {

    // MARK: 放映模式（Google Slides / Keynote）共用
    //
    // 投影上是别的程序在放映；Presenter 没有时间表（不会到点切换或退出），只做：
    // 投影屏下方的字幕条（⌃⌥T 显示/隐藏，启动时隐藏，识别一直准备好）、翻页快捷键转给放映的程序、黑屏、内建屏预览。
    // 字幕来源、语言、显示原文/译文、OBS 字幕、术语表、字幕记录、上传都和平时一样

    var deckMode: Bool { deckApp != nil }
    var slidesMode: Bool { deckApp == .googleSlides }
    var keynoteMode: Bool { deckApp == .keynote }
    /// “Google Slides 模式” / “Keynote 模式”
    var deckModeName: String { (deckApp?.name ?? "放映") + " 模式" }

    /// 字幕条占投影屏高度的百分比
    var deckStripPercent: Double {
        let p = keynoteMode ? cfg.keynote.captionHeightPercent : cfg.slides.captionHeightPercent
        return p > 0 ? p : cfg.caption.heightPercent
    }

    /// 放映的标题：Slides 标题 / Keynote 文件名；还不知道时 nil
    var deckTitle: String? { keynoteMode ? keynote?.docName : slides?.deckTitle }

    func startDeck() {
        if keynoteMode { startKeynote() } else { startSlides() }
    }

    /// 放映模式下的快捷键：翻页、全屏转给放映的程序；时间表、PDF 相关的不可用。返回 true = 已处理
    func runInDeckMode(_ action: HotAction) -> Bool {
        switch action {
        case .next, .prev, .first, .last, .slidesFullscreen:
            if keynoteMode { keynoteHotkey(action) } else { slidesHotkey(action) }
        case .extend, .auto, .pdfNow, .welcomeNow, .clockNow, .countdownNow:
            infoHUD.show("\(deckModeName)没有时间表和 PDF：“\(action.title)”不可用", on: builtInScreen(), seconds: 4)
        default:
            return false
        }
        return true
    }

    /// 投影窗口只占投影屏下方的字幕条（黑屏时整屏）；字幕隐藏又不黑屏时收起，不挡放映。
    /// 测试模式没有投影屏时放在本屏下方
    func placeDeckPanel() {
        let black = !blackView.isHidden
        guard black || captionVisible,
              let s = targetScreen() ?? (testMode ? NSScreen.main ?? NSScreen.screens.first : nil) else {
            panel.orderOut(nil)
            return
        }
        let f = s.frame
        let h = (f.height * CGFloat(deckStripPercent) / 100).rounded()
        let rect = black ? f : NSRect(x: f.minX, y: f.minY, width: f.width, height: h)
        panel.level = .screenSaver
        if panel.frame != rect { panel.setFrame(rect, display: true) }
        panel.orderFrontRegardless()
    }

    /// 字幕记录文件名里的 {slides} / {keynote}：放映的标题（去掉文件名里不能用的字符，最长 60 个字）
    func deckFileTitle() -> String {
        let fallback = deckApp?.name ?? "Slides"
        var t = deckTitle ?? fallback
        for ch in ["/", ":", "\\", "?", "*", "\"", "<", ">", "|"] { t = t.replacingOccurrences(of: ch, with: "-") }
        t = t.trimmingCharacters(in: .whitespaces)
        if t.count > 60 { t = String(t.prefix(60)).trimmingCharacters(in: .whitespaces) }
        return t.isEmpty ? fallback : t
    }

    /// 字幕记录文件名的样式（放映模式不按时段分文件，换了放映的文件就换记录文件）
    var deckTranscriptName: String { keynoteMode ? cfg.keynote.transcriptName : cfg.slides.transcriptName }

    /// 菜单栏图标要不要显示警告
    var deckWarning: Bool { keynoteMode ? keynoteWarning : slidesWarning }

    /// 菜单、启动提示里的一行：连上没有、控制的是哪份
    func deckStatusText() -> String { keynoteMode ? keynoteStatusText() : slidesStatusText() }

    func logDeckSummary() {
        if keynoteMode { logKeynoteSummary() } else { logSlidesSummary() }
    }

    func addDeckInfoMenu(_ menu: NSMenu) {
        if keynoteMode { addKeynoteInfoMenu(menu) } else { addSlidesInfoMenu(menu) }
    }

    func addDeckActionMenu(_ menu: NSMenu) {
        if keynoteMode { addKeynoteActionMenu(menu) } else { addSlidesActionMenu(menu) }
    }
}
