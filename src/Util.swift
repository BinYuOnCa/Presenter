import Foundation

// MARK: - 小工具

typealias HMSTime = (h: Int, m: Int, s: Int)

func pad2(_ n: Int) -> String {
    return n < 10 ? "0\(n)" : "\(n)"
}

func hms(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: d)
    return "\(pad2(c.hour ?? 0)):\(pad2(c.minute ?? 0)):\(pad2(c.second ?? 0))"
}

/// 9:10、10:28:30 这样的短格式（秒为 0 时省略）
func shortTime(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: d)
    let h = c.hour ?? 0
    let m = c.minute ?? 0
    let s = c.second ?? 0
    return s == 0 ? "\(h):\(pad2(m))" : "\(h):\(pad2(m)):\(pad2(s))"
}

func durationText(_ s: TimeInterval) -> String {
    if s < 60 { return "\(Int(s.rounded())) 秒" }
    let m = s / 60
    if m == m.rounded() { return "\(Int(m)) 分钟" }
    return String(format: "%.1f 分钟", m)
}

func parseHMS(_ text: String) -> HMSTime? {
    let parts = text.split(separator: ":").map { Int(String($0).trimmingCharacters(in: .whitespaces)) }
    guard parts.count == 2 || parts.count == 3 else { return nil }
    guard let h = parts[0], let m = parts[1] else { return nil }
    var s = 0
    if parts.count == 3 {
        guard let v = parts[2] else { return nil }
        s = v
    }
    guard (0..<24).contains(h), (0..<60).contains(m), (0..<60).contains(s) else { return nil }
    return (h: h, m: m, s: s)
}

func seconds(_ t: HMSTime) -> Int {
    return t.h * 3600 + t.m * 60 + t.s
}

func dateOn(_ day: Date, _ t: HMSTime) -> Date {
    return Calendar.current.date(bySettingHour: t.h, minute: t.m, second: t.s, of: day) ?? day
}

func expandPath(_ p: String, base: URL) -> URL {
    let e = (p as NSString).expandingTildeInPath
    if e.hasPrefix("/") { return URL(fileURLWithPath: e).standardizedFileURL }
    return base.appendingPathComponent(e).standardizedFileURL
}

func modDate(_ url: URL) -> Date? {
    return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
}

/// 把字符串变成 JavaScript 字符串字面量（带引号）
func jsString(_ s: String) -> String {
    guard let d = try? JSONSerialization.data(withJSONObject: [s], options: []),
          let a = String(data: d, encoding: .utf8), a.count >= 2 else { return "\"\"" }
    return String(a.dropFirst().dropLast())
        .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
}

extension Array {
    subscript(safe i: Int) -> Element? {
        return i >= 0 && i < count ? self[i] : nil
    }
}
