import Cocoa

// MARK: - 投影窗口

final class StagePanel: NSPanel {
    override var canBecomeKey: Bool { return false }
    override var canBecomeMain: Bool { return false }
    // 不让系统把窗口挤到菜单栏下面
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { return frameRect }
}

/// 投影窗口的内容区：尺寸变化时重新排版（PDF 区 / 字幕条）
final class StageContainer: NSView {
    var onResize: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onResize?()
    }
}

// MARK: - 内建屏上方的提示框（不抢焦点、鼠标穿透）

final class HUD {
    private var panel: NSPanel?
    private var label: NSTextField?
    private var timer: Timer?
    private var lastText = ""
    private let background: NSColor
    private let font: NSFont
    private let topOffset: CGFloat

    /// topOffset：离屏幕上边多远（几个提示框同时出现时错开）
    init(background: NSColor, fontSize: CGFloat, topOffset: CGFloat = 30) {
        self.background = background
        self.font = NSFont.systemFont(ofSize: fontSize)
        self.topOffset = topOffset
    }

    var isVisible: Bool {
        return panel?.isVisible ?? false
    }

    func show(_ text: String, on screen: NSScreen?, seconds: TimeInterval?) {
        guard let screen = screen else { return }
        if seconds == nil && text == lastText && isVisible { return }
        lastText = text
        let vf = screen.visibleFrame
        let maxWidth = max(420, min(1150, vf.width - 120))
        let rect = (text as NSString).boundingRect(with: NSSize(width: maxWidth, height: 4000),
                                                   options: [.usesLineFragmentOrigin],
                                                   attributes: [.font: font], context: nil)
        let pad: CGFloat = 20
        let labelSize = NSSize(width: ceil(rect.width) + 10, height: ceil(rect.height) + 6)
        let size = NSSize(width: labelSize.width + pad * 2, height: labelSize.height + pad * 2)
        let frame = NSRect(x: (vf.midX - size.width / 2).rounded(), y: (vf.maxY - size.height - topOffset).rounded(),
                           width: size.width, height: size.height)
        let p: NSPanel
        let l: NSTextField
        if let existing = panel, let existingLabel = label {
            p = existing
            l = existingLabel
        } else {
            p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            p.ignoresMouseEvents = true
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.animationBehavior = .none
            let bg = NSView(frame: NSRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.layer?.backgroundColor = background.cgColor
            bg.layer?.cornerRadius = 14
            bg.autoresizingMask = [.width, .height]
            l = NSTextField(wrappingLabelWithString: "")
            l.font = font
            l.textColor = .white
            bg.addSubview(l)
            p.contentView = bg
            panel = p
            label = l
        }
        l.stringValue = text
        p.setFrame(frame, display: false)
        l.frame = NSRect(x: pad, y: pad, width: labelSize.width, height: labelSize.height)
        p.contentView?.needsDisplay = true
        p.orderFrontRegardless()
        timer?.invalidate()
        timer = nil
        if let s = seconds {
            let t = Timer(timeInterval: s, repeats: false) { [weak self] _ in
                self?.hide()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        lastText = ""
        panel?.orderOut(nil)
    }
}

// MARK: - 能用 ⌘V 粘贴的输入框（Presenter 没有主菜单，系统的 ⌘V/⌘C/⌘X/⌘A 到不了输入框）

final class PasteableTextField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased() {
            let action: Selector?
            switch key {
            case "v": action = #selector(NSText.paste(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "x": action = #selector(NSText.cut(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            default: action = nil
            }
            if let a = action, NSApp.sendAction(a, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}
