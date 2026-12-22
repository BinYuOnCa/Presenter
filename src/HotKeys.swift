import Foundation
import Carbon

// MARK: - 快捷键解析

enum HotAction: String, CaseIterable {
    case next, prev, first, last, black, extend, auto, caption, captionSource, captionLanguage
    case showOriginal, showTranslation, showBoth, sentenceMode, transcribe, obsCaption
    case pdfNow, welcomeNow, clockNow, countdownNow, preview, restart, reloadConfig, slidesFullscreen, quit

    var title: String {
        switch self {
        case .next: return "下一页"
        case .prev: return "上一页"
        case .first: return "第一页"
        case .last: return "最后一页"
        case .black: return "黑屏开/关"
        case .extend: return "延长当前画面"
        case .auto: return "恢复按时间表（取消延长/手动切换）"
        case .caption: return "实时翻译 显示/隐藏"
        case .captionSource: return "字幕来源 Kaleo ↔ 本机识别"
        case .captionLanguage: return "本机识别语言 普通话 ↔ 英语"
        case .showOriginal: return "本机识别 只显示原文"
        case .showTranslation: return "本机识别 只显示译文"
        case .showBoth: return "本机识别 原文 + 译文"
        case .sentenceMode: return "本机识别 整句翻译 开/关"
        case .transcribe: return "后台识别并记录 开/关（不管字幕来源和是否显示）"
        case .obsCaption: return "OBS 字幕 关闭/恢复（只管直播画面，不管投影）"
        case .pdfNow: return "立即显示 PDF（当前或下一个）"
        case .welcomeNow: return "立即显示欢迎页"
        case .clockNow: return "立即显示时钟"
        case .countdownNow: return "立即开始倒计时"
        case .preview: return "内建屏幻灯片预览 显示/隐藏"
        case .restart: return "重新启动 Presenter（连按两下；回到原来那页）"
        case .reloadConfig: return "重新读取设置（config-local.json / config.json，不用重开）"
        case .slidesFullscreen: return "放映模式：Slides 的 Chrome / Keynote 的放映移到投影屏并全屏（Keynote 没在放映时先开始放映：第一次从第一页，停过接着停下的那页）"
        case .quit: return "退出 Presenter"
        }
    }
}

/// 快捷键使用报告（写进日志）：每 5 分钟一格（只列有按键的格），每列一个快捷键动作，最后是总计。
/// events：一天里的按键（当天第几秒、动作名 next/prev…、按键 ⌃⌥→ 等）
func hotkeyUsageReport(day: String, events: [(sec: Int, action: String, key: String)], test: Bool) -> String {
    let head = "===== 快捷键使用报告 \(day)" + (test ? "（测试模式）" : "")
    if events.isEmpty { return head + "：今天没有按快捷键 =====" }
    let box = 300
    let known = HotAction.allCases.map { $0.rawValue }
    let used = Set(events.map { $0.action })
    let cols = known.filter { used.contains($0) } + used.subtracting(known).sorted()
    var boxes: [Int: [String: Int]] = [:]
    var total: [String: Int] = [:]
    var keys: [String: Int] = [:]
    for e in events {
        boxes[e.sec / box, default: [:]][e.action, default: 0] += 1
        total[e.action, default: 0] += 1
        if !e.key.isEmpty { keys[e.key, default: 0] += 1 }
    }
    func clock(_ s: Int) -> String { return "\(pad2(s / 3600 % 24)):\(pad2(s % 3600 / 60))" }
    func cell(_ s: String, _ w: Int) -> String { return String(repeating: " ", count: max(0, w - s.count)) + s }
    let labelW = 11   // "09:15-09:20"
    let widths = cols.map { max($0.count, String(total[$0] ?? 0).count) }
    let totalW = max(5, String(events.count).count)
    func row(_ label: String, _ sum: Int, _ counts: [String: Int]) -> String {
        var s = label.padding(toLength: labelW, withPad: " ", startingAt: 0) + "  " + cell(String(sum), totalW)
        for (i, c) in cols.enumerated() { s += "  " + cell(counts[c].map(String.init) ?? "-", widths[i]) }
        return s
    }
    var lines = [head + "（共 \(events.count) 次，每 5 分钟一格）====="]
    var header = "time".padding(toLength: labelW, withPad: " ", startingAt: 0) + "  " + cell("total", totalW)
    for (i, c) in cols.enumerated() { header += "  " + cell(c, widths[i]) }
    lines.append(header)
    for b in boxes.keys.sorted() {
        let counts = boxes[b] ?? [:]
        lines.append(row(clock(b * box) + "-" + clock((b + 1) * box), counts.values.reduce(0, +), counts))
    }
    lines.append(row("total", events.count, total))
    let titles = Dictionary(uniqueKeysWithValues: HotAction.allCases.map { ($0.rawValue, $0.title) })
    lines.append("动作：" + cols.map { "\($0) = \(titles[$0] ?? $0)" }.joined(separator: "；"))
    if !keys.isEmpty {
        lines.append("按键：" + keys.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.key) \($0.value) 次" }.joined(separator: "；"))
    }
    lines.append("===== 快捷键使用报告结束（明细在 hotkey-usage.csv）=====")
    return lines.joined(separator: "\n")
}

let keyCodes: [String: Int] = [
    "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
    "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
    "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
    "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
    "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
    "z": kVK_ANSI_Z,
    "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
    "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
    "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
    "space": kVK_Space, "return": kVK_Return, "tab": kVK_Tab, "escape": kVK_Escape,
    "delete": kVK_Delete,
    "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "home": kVK_Home, "end": kVK_End,
    "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5,
    "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10,
    "f11": kVK_F11, "f12": kVK_F12, "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15,
    "f16": kVK_F16, "f17": kVK_F17, "f18": kVK_F18, "f19": kVK_F19, "f20": kVK_F20,
    "comma": kVK_ANSI_Comma, "period": kVK_ANSI_Period, "slash": kVK_ANSI_Slash,
    "minus": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal, "semicolon": kVK_ANSI_Semicolon,
    "quote": kVK_ANSI_Quote, "backslash": kVK_ANSI_Backslash, "grave": kVK_ANSI_Grave,
    "leftbracket": kVK_ANSI_LeftBracket, "rightbracket": kVK_ANSI_RightBracket,
]

let keyAliases: [String: String] = [
    "pgup": "pageup", "pgdn": "pagedown", "esc": "escape", "enter": "return",
    "←": "left", "→": "right", "↑": "up", "↓": "down",
    "bracketleft": "leftbracket", "bracketright": "rightbracket",
    "apostrophe": "quote", "backspace": "delete",
]

// 不带 ctrl/cmd 也允许注册的键（翻页笔常用 PageUp/PageDown）
let bareAllowedKeys: Set<String> = {
    var s: Set<String> = ["pageup", "pagedown", "home", "end"]
    for i in 1...20 { s.insert("f\(i)") }
    return s
}()

func keyLabel(_ k: String) -> String {
    switch k {
    case "left": return "←"
    case "right": return "→"
    case "up": return "↑"
    case "down": return "↓"
    case "space": return "Space"
    case "escape": return "Esc"
    case "return": return "↩"
    case "tab": return "Tab"
    case "delete": return "⌫"
    case "pageup": return "PgUp"
    case "pagedown": return "PgDn"
    case "home": return "Home"
    case "end": return "End"
    default: return k.uppercased()
    }
}

struct OBSBinding: Hashable {
    let key: String
    let ctrl: Bool
    let alt: Bool
    let shift: Bool
    let cmd: Bool
}

struct KeyCombo {
    let key: String
    let keyCode: UInt32
    let ctrl: Bool
    let alt: Bool
    let shift: Bool
    let cmd: Bool

    var modifiers: UInt32 {
        var m: UInt32 = 0
        if ctrl { m |= UInt32(controlKey) }
        if alt { m |= UInt32(optionKey) }
        if shift { m |= UInt32(shiftKey) }
        if cmd { m |= UInt32(cmdKey) }
        return m
    }

    var display: String {
        var s = ""
        if ctrl { s += "⌃" }
        if alt { s += "⌥" }
        if shift { s += "⇧" }
        if cmd { s += "⌘" }
        s += keyLabel(key)
        return s
    }

    var obs: OBSBinding {
        return OBSBinding(key: key, ctrl: ctrl, alt: alt, shift: shift, cmd: cmd)
    }
}

enum ComboParse {
    case ok(KeyCombo)
    case fail(String)
}

func parseCombo(_ raw: String) -> ComboParse {
    let tokens = raw.lowercased()
        .split(separator: "+")
        .map { String($0).trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    guard let last = tokens.last else { return .fail("空的快捷键") }
    var ctrl = false
    var alt = false
    var shift = false
    var cmd = false
    for t in tokens.dropLast() {
        switch t {
        case "ctrl", "control", "⌃": ctrl = true
        case "alt", "opt", "option", "⌥": alt = true
        case "shift", "⇧": shift = true
        case "cmd", "command", "⌘": cmd = true
        default: return .fail("不认识的修饰键“\(t)”")
        }
    }
    let key = keyAliases[last] ?? last
    guard let code = keyCodes[key] else { return .fail("不认识的按键“\(last)”") }
    if !ctrl && !cmd {
        if alt { return .fail("macOS 15 起不允许只用 ⌥ 或 ⌥⇧ 的全局快捷键，请加上 ctrl 或 cmd") }
        if !bareAllowedKeys.contains(key) { return .fail("不带 ctrl/cmd 的普通键会影响正常打字，已忽略") }
    }
    return .ok(KeyCombo(key: key, keyCode: UInt32(code), ctrl: ctrl, alt: alt, shift: shift, cmd: cmd))
}

// MARK: - 读取 OBS 的快捷键，避免冲突

func normalizeOBSKey(_ name: String) -> String {
    let n = name.lowercased()
    switch n {
    case "bracketleft": return "leftbracket"
    case "bracketright": return "rightbracket"
    case "apostrophe": return "quote"
    case "enter": return "return"
    case "backspace": return "delete"
    default: return n
    }
}

func loadOBSBindings() -> (bindings: Set<OBSBinding>, files: Int) {
    let fm = FileManager.default
    let root = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/obs-studio")
    var files: [URL] = [root.appendingPathComponent("global.ini"), root.appendingPathComponent("user.ini")]
    if let dirs = try? fm.contentsOfDirectory(at: root.appendingPathComponent("basic/profiles"), includingPropertiesForKeys: nil) {
        for d in dirs { files.append(d.appendingPathComponent("basic.ini")) }
    }
    if let items = try? fm.contentsOfDirectory(at: root.appendingPathComponent("basic/scenes"), includingPropertiesForKeys: nil) {
        for f in items where f.pathExtension.lowercased() == "json" { files.append(f) }
    }
    var result = Set<OBSBinding>()
    var scanned = 0
    let pattern = "\\{[^{}]*\"key\"\\s*:\\s*\"OBS_KEY_([A-Za-z0-9_]+)\"[^{}]*\\}"
    guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return (result, 0) }
    for f in files {
        guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
        scanned += 1
        let ns = text as NSString
        for m in re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            let obj = ns.substring(with: m.range)
            let key = normalizeOBSKey(ns.substring(with: m.range(at: 1)))
            func flag(_ name: String) -> Bool {
                return obj.range(of: "\"\(name)\"\\s*:\\s*true", options: .regularExpression) != nil
            }
            result.insert(OBSBinding(key: key, ctrl: flag("control"), alt: flag("alt"), shift: flag("shift"), cmd: flag("command")))
        }
    }
    return (result, scanned)
}

// MARK: - 全局快捷键（Carbon 热键，无需任何权限）

var hotKeyHandler: ((UInt32) -> Void)?

final class HotKeyCenter {
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    func install() {
        if installed { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
            var hkID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, .init(MemoryLayout<EventHotKeyID>.size), nil, &hkID)
            if err == 0 {
                let id = hkID.id
                DispatchQueue.main.async { hotKeyHandler?(id) }
            }
            return 0
        }, 1, &spec, nil, nil)
        if status != 0 { writeLog("⚠️ 安装快捷键处理器失败：\(status)") }
    }

    func register(_ combo: KeyCombo, id: UInt32) -> OSStatus {
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x5052_4553), id: id)  // 'PRES'
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == 0, let r = ref { refs.append(r) }
        return status
    }

    func unregisterAll() {
        for r in refs { _ = UnregisterEventHotKey(r) }
        refs.removeAll()
    }
}
