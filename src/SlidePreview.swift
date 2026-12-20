import Cocoa
import PDFKit

// MARK: - 内建屏角落的幻灯片预览（上一页 / 投影中 / 下一页；不抢焦点、鼠标穿透）

final class SlidePreview {
    private var panel: NSPanel?
    private var slots: [(label: NSTextField, image: NSImageView)] = []
    private weak var cacheDoc: PDFDocument?
    private var cache: [Int: NSImage] = [:]
    private var cacheSize = NSSize.zero

    var isVisible: Bool { return panel?.isVisible ?? false }

    func hide() {
        panel?.orderOut(nil)
    }

    /// doc / index：投影上的 PDF 和第几页（从 0 算）；titles：每页标题（可能还没读出来）
    func show(doc: PDFDocument, index: Int, titles: [String], name: String, black: Bool,
              cfg: PreviewConfig, on screen: NSScreen) {
        let count = doc.pageCount
        guard count > 0, let page = doc.page(at: max(0, min(index, count - 1))) else { return }
        let n = cfg.showCurrent ? 3 : 2
        let pad: CGFloat = 6
        let labelH: CGFloat = 15
        // 页面比例（16:9 的幻灯片 → 0.5625），按 PDF 的旋转方向
        var box = page.bounds(for: .cropBox).size
        if page.rotation % 180 != 0 { box = NSSize(width: box.height, height: box.width) }
        let ratio = box.width > 0 && box.height > 0 ? box.height / box.width : 0.5625
        let vf = screen.visibleFrame
        let maxW = (vf.width * CGFloat(cfg.widthPercent) / 100).rounded()
        let maxH = (vf.height * CGFloat(cfg.heightPercent) / 100).rounded()
        var imgW = maxW - pad * 2
        var imgH = (imgW * ratio).rounded()
        let fixedH = pad + CGFloat(n) * (labelH + 2 + pad)
        if fixedH + CGFloat(n) * imgH > maxH {
            imgH = max(40, ((maxH - fixedH) / CGFloat(n)).rounded(.down))
            imgW = (imgH / ratio).rounded()
        }
        let w = imgW + pad * 2
        let h = fixedH + CGFloat(n) * imgH
        let x: CGFloat = cfg.position.hasSuffix("Right") ? vf.maxX - w - 8 : vf.minX + 8
        let y: CGFloat = cfg.position.hasPrefix("top") ? vf.maxY - h - 8 : vf.minY + 8
        let frame = NSRect(x: x, y: y, width: w, height: h)

        let p = makePanel(n)
        if p.frame != frame { p.setFrame(frame, display: false) }
        // 缩略图：按屏幕像素画，换了文件或大小就重画
        let scale = screen.backingScaleFactor
        let px = NSSize(width: imgW * scale, height: imgH * scale)
        if cacheDoc !== doc || cacheSize != px {
            cache = [:]
            cacheDoc = doc
            cacheSize = px
        }
        for k in cache.keys where abs(k - index) > 3 { cache[k] = nil }
        func thumb(_ i: Int) -> NSImage? {
            guard i >= 0, i < count else { return nil }
            if let im = cache[i] { return im }
            guard let pg = doc.page(at: i) else { return nil }
            let im = pg.thumbnail(of: px, for: .cropBox)
            cache[i] = im
            return im
        }
        func title(_ i: Int) -> String {
            guard let t = titles[safe: i], !t.isEmpty else { return "" }
            return "  " + t
        }
        var rows: [(text: String, image: NSImage?, current: Bool)] = []
        rows.append((index > 0 ? "上一页 \(index)/\(count)\(title(index - 1))" : "上一页：（已是第一页）", thumb(index - 1), false))
        if cfg.showCurrent {
            rows.append(("投影中 \(index + 1)/\(count) · \(name)" + (black ? " · ⬛黑屏中" : ""), thumb(index), true))
        }
        rows.append((index + 1 < count ? "下一页 \(index + 2)/\(count)\(title(index + 1))" : "下一页：（已是最后一页）", thumb(index + 1), false))

        // 从上往下排：每一格上面一行字，下面缩略图
        var top = h - pad
        for (i, r) in rows.enumerated() where i < slots.count {
            let s = slots[i]
            s.label.stringValue = r.text
            s.label.textColor = r.current ? NSColor(calibratedRed: 1, green: 0.45, blue: 0.4, alpha: 1) : NSColor(white: 0.85, alpha: 1)
            s.label.frame = NSRect(x: pad, y: top - labelH, width: imgW, height: labelH)
            top -= labelH + 2
            s.image.frame = NSRect(x: pad, y: top - imgH, width: imgW, height: imgH)
            s.image.image = r.image
            s.image.alphaValue = r.current && black ? 0.35 : 1
            s.image.layer?.borderWidth = r.current ? 3 : 1
            s.image.layer?.borderColor = r.current ? NSColor.systemRed.cgColor : NSColor(white: 0.4, alpha: 1).cgColor
            top -= imgH + pad
        }
        if !p.isVisible { p.orderFrontRegardless() }
    }

    private func makePanel(_ n: Int) -> NSPanel {
        if let p = panel, slots.count == n { return p }
        panel?.orderOut(nil)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 500),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.animationBehavior = .none
        let bg = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 500))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.92).cgColor
        bg.layer?.cornerRadius = 10
        bg.autoresizingMask = [.width, .height]
        slots = []
        for _ in 0..<n {
            let l = NSTextField(labelWithString: "")
            l.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            l.lineBreakMode = .byTruncatingTail
            l.maximumNumberOfLines = 1
            let iv = NSImageView(frame: .zero)
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.wantsLayer = true
            iv.layer?.backgroundColor = NSColor.black.cgColor
            bg.addSubview(l)
            bg.addSubview(iv)
            slots.append((l, iv))
        }
        p.contentView = bg
        panel = p
        return p
    }
}
