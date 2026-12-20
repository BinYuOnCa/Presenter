import Foundation
import PDFKit

// MARK: - 幻灯片：每页的标题、识别开始/结束标记

/// CJK 部首补充区（U+2E80–U+2EFF）的字：PDF 取出的文字里会混进“⻜”（U+2EDC）这种，看起来和“飞”一样，
/// 但 NFKC 不会把它们变回普通的字，所以用这张表换（只收会被当成整字用的）
let cjkRadicalSupplement: [UInt32: String] = [0x2E8C: "小", 0x2E8D: "小", 0x2E97: "心", 0x2E9D: "月", 0x2E9F: "母", 0x2EA0: "民", 0x2EA7: "牛", 0x2EA9: "王", 0x2EAB: "目", 0x2EAC: "示", 0x2EAE: "竹", 0x2EB6: "羊", 0x2EB7: "羊", 0x2EBB: "聿", 0x2EBC: "月", 0x2EBD: "臼", 0x2EC1: "虎", 0x2EC4: "西", 0x2EC5: "见", 0x2EC6: "角", 0x2EC7: "角", 0x2EC9: "贝", 0x2ECA: "足", 0x2ECB: "车", 0x2ED1: "長", 0x2ED3: "长", 0x2ED4: "门", 0x2ED5: "阜", 0x2ED7: "雨", 0x2ED8: "青", 0x2ED9: "韦", 0x2EDA: "页", 0x2EDB: "风", 0x2EDC: "飞", 0x2EDD: "食", 0x2EE1: "首", 0x2EE2: "马", 0x2EE3: "骨", 0x2EE4: "鬼", 0x2EE5: "鱼", 0x2EE6: "鸟", 0x2EE7: "卤", 0x2EE8: "麦", 0x2EE9: "黄", 0x2EEA: "黾", 0x2EEC: "齐", 0x2EEE: "齿", 0x2EF0: "龙", 0x2EF3: "龟"]

/// PDF 取出的文字变回普通的字：NFKC（康熙部首“⽂”“⼼”→“文”“心”、全角→半角）+ 部首补充区（“⻜”→“飞”）
func normalizePDFText(_ s: String) -> String {
    let t = s.precomposedStringWithCompatibilityMapping
    guard t.unicodeScalars.contains(where: { $0.value >= 0x2E80 && $0.value <= 0x2EFF }) else { return t }
    var out = ""
    out.reserveCapacity(t.count)
    for u in t.unicodeScalars {
        if let r = cjkRadicalSupplement[u.value] { out += r } else { out.unicodeScalars.append(u) }
    }
    return out
}

/// 比对用：兼容字符规范化（PDF 取出的文字常有“⽂”“⼼”这种康熙部首字符，NFKC 后变回“文”“心”；全角也变半角）、
/// 繁体→简体、小写，只留文字和数字（PDF 取文字时常丢掉括号等标点，所以标点、空白都不比）
func slideNorm(_ s: String) -> String {
    var t = normalizePDFText(s)
    t = t.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? t
    return String(t.lowercased().filter { $0.isLetter || $0.isNumber })
}

struct SlideInfo {
    let url: URL
    let mod: Date?
    var titles: [String] = []                               // 每页第一行文字（“跳到…”菜单用）
    var marks: [Int: (on: Bool, word: String)] = [:]        // 页序号（从 0 算）→ 开始 / 结束标记
    var both: [Int] = []                                    // 同时有开始词和结束词（多半是聚会程序页），不算标记
    var on: [Bool] = []                                     // 每一页在不在识别范围里

    var hasMarks: Bool { return !marks.isEmpty }

    /// 识别范围，例如“第 23–40 页、第 45 页起到最后”
    var rangesText: String {
        var parts: [String] = []
        var i = 0
        while i < on.count {
            guard on[i] else { i += 1; continue }
            var j = i
            while j + 1 < on.count && on[j + 1] { j += 1 }
            if j == on.count - 1 {
                parts.append("第 \(i + 1) 页起到最后")      // 后面没有“结束”标记
            } else {
                parts.append(i == j ? "第 \(i + 1) 页" : "第 \(i + 1)–\(j + 1) 页")
            }
            i = j + 1
        }
        return parts.isEmpty ? "（没有）" : parts.joined(separator: "、")
    }
}

/// 读 PDF 每一页的文字（在后台线程运行）：标题 + 识别标记
func readSlides(_ url: URL, mod: Date?, start: [String], stop: [String]) -> SlideInfo {
    var info = SlideInfo(url: url, mod: mod)
    guard let doc = PDFDocument(url: url), !(doc.isLocked && !doc.unlock(withPassword: "")) else { return info }
    let startN = start.map { (word: $0, n: slideNorm($0)) }.filter { !$0.n.isEmpty }
    let stopN = stop.map { (word: $0, n: slideNorm($0)) }.filter { !$0.n.isEmpty }
    let markerWords = Set((start + stop).filter { $0.hasPrefix("#") })     // 标题里去掉 #识别开始# 这种专门的标记
    var state = false
    for i in 0..<doc.pageCount {
        let text = normalizePDFText(doc.page(at: i)?.string ?? "")
        // 标题：第一行文字（不算 #…# 标记）
        var title = ""
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            var l = String(line).trimmingCharacters(in: .whitespaces)
            for w in markerWords { l = l.replacingOccurrences(of: w, with: "") }
            l = l.trimmingCharacters(in: .whitespaces)
            if !l.isEmpty { title = l; break }
        }
        info.titles.append(title.count > 30 ? String(title.prefix(30)) + "…" : title)
        let n = slideNorm(text)
        let s = startN.first { n.contains($0.n) }
        let e = stopN.first { n.contains($0.n) }
        if s != nil && e != nil {
            info.both.append(i)
        } else if let s = s {
            info.marks[i] = (true, s.word)
            state = true
        } else if let e = e {
            info.marks[i] = (false, e.word)
            state = false
        }
        info.on.append(state)
    }
    return info
}
