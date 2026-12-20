import Foundation
import PDFKit
import NaturalLanguage

// MARK: - 术语表：专有名词纠错 + 翻译前替换（本机识别用）
//
// 文件格式（glossary.csv、glossary-bible.csv、glossary-local.csv、terms-yyyymmdd.csv/.txt 都一样）：
//   中文,English,中文常被识别成,英文常被识别成,方向
//   - 第 3/4 列：识别错的写法，多个用 | 分开 → 识别出来后先改正（原文字幕也显示正确的字）
//   - 翻译前把中文术语换成英文（或反过来），译名就固定了
//   - 方向：空 = 双向；中→英 = 只在中文翻英文时替换；英→中 = 只在英文翻中文时替换
//   - “!”开头的行：这些词永远不改（自动纠正改错时用）
//   - 今日术语（terms 文件、今天 PDF 里出现的术语和名字）还会做“读音相同”的自动纠正

struct GlossaryEntry {
    var zh: String
    var en: String
    var zhVariants: [String]
    var enVariants: [String]
    var direction: Int          // 0 双向；1 只在中→英时替换；2 只在英→中时替换
}

struct GlossarySource {
    let name: String            // 文件名，或“PDF”
    let entries: [GlossaryEntry]
    let protected: [String]     // “!”开头的行：这些词永远不改
    let today: Bool             // 今日术语：优先，并参与“读音相同”的自动纠正
}

/// 一处纠正。how：表（术语表第 3/4 列写明的）| 拼音（和今日术语读音相同，已改）| 可能（读音相同但像普通词语，没改，只记下来）
struct CaptionFix {
    let from: String
    let to: String
    let how: String
}

/// 本机识别的一句（写进字幕记录）
struct CaptionRecord {
    let time: Date
    let language: String        // 识别语言
    let raw: String             // 识别原文
    let fixed: String           // 纠正后
    let fixes: [CaptionFix]
    let sent: String            // 送去翻译的文字（翻译前替换后）；没翻译时为空
    let translated: String
    let seconds: Double         // 翻译用时
}

/// 读文本文件：UTF-8（可带 BOM）、UTF-16、GB18030（Windows 版 Excel 存的 CSV）
func readTextFile(_ url: URL) -> String? {
    guard let d = try? Data(contentsOf: url) else { return nil }
    return decodeText(d)
}

func decodeText(_ d: Data) -> String? {
    var s: String?
    if d.count >= 2 && ((d[d.startIndex] == 0xFF && d[d.startIndex + 1] == 0xFE) || (d[d.startIndex] == 0xFE && d[d.startIndex + 1] == 0xFF)) {
        s = String(data: d, encoding: .utf16)
    } else if let u = String(data: d, encoding: .utf8) {
        s = u
    } else {
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        s = String(data: d, encoding: String.Encoding(rawValue: gb))
    }
    guard var t = s else { return nil }
    if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
    return t
}

/// 一行 → 各列（英文逗号、中文逗号、Tab 都算分隔；支持英文双引号）
func splitGlossaryLine(_ line: String) -> [String] {
    var cols: [String] = []
    var cur = ""
    var inQuote = false
    let chars = Array(line)
    var i = 0
    while i < chars.count {
        let c = chars[i]
        if inQuote {
            if c == "\"" {
                if i + 1 < chars.count && chars[i + 1] == "\"" {
                    cur.append("\"")
                    i += 1
                } else {
                    inQuote = false
                }
            } else {
                cur.append(c)
            }
        } else if c == "\"" {
            inQuote = true
        } else if c == "," || c == "，" || c == "\t" {
            cols.append(cur.trimmingCharacters(in: .whitespaces))
            cur = ""
        } else {
            cur.append(c)
        }
        i += 1
    }
    cols.append(cur.trimmingCharacters(in: .whitespaces))
    return cols
}

func splitVariants(_ s: String, extra: String) -> [String] {
    var seps: Set<Character> = ["|", "｜"]
    for c in extra { seps.insert(c) }
    return s.split(whereSeparator: { seps.contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
}

func glossaryDirection(_ s: String) -> Int {
    var t = s.lowercased()
    for ch in [" ", "-", ">", "→", "到", "—", "–"] { t = t.replacingOccurrences(of: ch, with: "") }
    if t.hasPrefix("中") || t.hasPrefix("zh") { return 1 }
    if t.hasPrefix("英") || t.hasPrefix("en") { return 2 }
    return 0
}

func parseGlossary(_ text: String, name: String) -> (entries: [GlossaryEntry], protected: [String], problems: [String]) {
    var entries: [GlossaryEntry] = []
    var protected: [String] = []
    var problems: [String] = []
    let hanLatin = try? NSRegularExpression(pattern: "^([\\p{Han}·]+)\\s+([A-Za-z].*)$", options: [])
    var n = 0
    for rawLine in text.components(separatedBy: .newlines) {
        n += 1
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        if line.hasPrefix("!") || line.hasPrefix("！") {
            for p in splitVariants(String(line.dropFirst()), extra: ",，、") where !p.isEmpty { protected.append(p) }
            continue
        }
        var cols = splitGlossaryLine(line)
        if cols.allSatisfy({ $0.isEmpty }) { continue }      // 只有逗号的行（Excel 常见）
        // Google 表格导出 csv 时，单元格里有逗号就整格加引号："# 说明, …"、"!以马内利,马内利"
        if cols[0].hasPrefix("#") { continue }
        if cols[0].hasPrefix("!") || cols[0].hasPrefix("！") {
            for c in cols {
                let s = (c.hasPrefix("!") || c.hasPrefix("！")) ? String(c.dropFirst()) : c
                for p in splitVariants(s, extra: ",，、") where !p.isEmpty { protected.append(p) }
            }
            continue
        }
        // 一行里只有“以利沙 Elisha”这样用空格隔开的（Google 文档里常这样写）
        if cols.count == 1, let re = hanLatin {
            let ns = cols[0] as NSString
            if let m = re.firstMatch(in: cols[0], options: [], range: NSRange(location: 0, length: ns.length)) {
                cols = [ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)]
            }
        }
        let zh = cols[0]
        let en = cols.count > 1 ? cols[1] : ""
        if zh == "中文" || zh.lowercased() == "chinese" { continue }   // 标题行
        if zh.isEmpty && en.isEmpty {
            problems.append("\(name) 第 \(n) 行：第 1、2 列都是空的")
            continue
        }
        let zv = cols.count > 2 ? splitVariants(cols[2], extra: "、").filter { !$0.isEmpty && $0 != zh } : []
        let ev = cols.count > 3 ? splitVariants(cols[3], extra: "").filter { !$0.isEmpty && $0.lowercased() != en.lowercased() } : []
        if zh.isEmpty && !zv.isEmpty { problems.append("\(name) 第 \(n) 行：写了中文误识别（第 3 列），但第 1 列中文是空的") }
        if en.isEmpty && !ev.isEmpty { problems.append("\(name) 第 \(n) 行：写了英文误识别（第 4 列），但第 2 列英文是空的") }
        let dir = cols.count > 4 ? glossaryDirection(cols[4]) : 0
        entries.append(GlossaryEntry(zh: zh, en: en, zhVariants: zv, enVariants: ev, direction: dir))
    }
    return (entries, protected, problems)
}

/// 汉字 → 不带声调的拼音（如 以 → yi）；不是汉字返回 nil
var pinyinCache: [Character: String] = [:]

func pinyinSyllable(_ c: Character) -> String? {
    if let s = pinyinCache[c] { return s.isEmpty ? nil : s }
    var r = ""
    let scalars = c.unicodeScalars
    if scalars.count == 1, let u = scalars.first, u.properties.isIdeographic,
       let marked = String(c).applyingTransform(.mandarinToLatin, reverse: false),
       let latin = marked.applyingTransform(.stripDiacritics, reverse: false) {
        r = latin.lowercased().trimmingCharacters(in: .whitespaces)
        if r == String(c) || r.contains(" ") { r = "" }
    }
    pinyinCache[c] = r
    return r.isEmpty ? nil : r
}

func pinyinKey(_ s: String) -> String? {
    var parts: [String] = []
    for c in s {
        guard let p = pinyinSyllable(c) else { return nil }
        parts.append(p)
    }
    return parts.isEmpty ? nil : parts.joined(separator: " ")
}

/// 一组词 → 正则（长的优先）；latin = 英文词，前后不能紧挨字母数字
func glossaryRegex(_ words: [String], latin: Bool, ignoreCase: Bool) -> NSRegularExpression? {
    let ws = Array(Set(words.filter { !$0.isEmpty })).sorted { a, b in
        a.count != b.count ? a.count > b.count : a < b
    }
    if ws.isEmpty { return nil }
    let alt = ws.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    let pattern = latin ? "(?<![A-Za-z0-9])(?:\(alt))(?![A-Za-z0-9])" : "(?:\(alt))"
    return try? NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
}

/// 按 re 找词，换成 lookup 的结果；和 block 找到的词重叠的不换
func glossaryReplace(_ text: String, _ re: NSRegularExpression?, blockedBy block: NSRegularExpression?,
                     _ lookup: (String) -> String?) -> (text: String, pairs: [(String, String)]) {
    guard let re = re, !text.isEmpty else { return (text, []) }
    let ns = text as NSString
    let full = NSRange(location: 0, length: ns.length)
    let blocked: [NSRange] = block?.matches(in: text, options: [], range: full).map { $0.range } ?? []
    var out = ""
    var pos = 0
    var pairs: [(String, String)] = []
    for m in re.matches(in: text, options: [], range: full) {
        let r = m.range
        if blocked.contains(where: { NSIntersectionRange($0, r).length > 0 }) { continue }
        let word = ns.substring(with: r)
        guard let rep = lookup(word), rep != word else { continue }
        out += ns.substring(with: NSRange(location: pos, length: r.location - pos))
        out += rep
        pos = r.location + r.length
        pairs.append((word, rep))
    }
    if pairs.isEmpty { return (text, []) }
    out += ns.substring(from: pos)
    return (out, pairs)
}

/// 中文里夹了英文词之后，整理空格（标点前后不要空格）
func tidyMixedSpaces(_ s: String) -> String {
    var t = s.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
    t = t.replacingOccurrences(of: " +([，。！？、：；,.!?:;）)”」』])", with: "$1", options: .regularExpression)
    t = t.replacingOccurrences(of: "([（(“「『，。！？、：；]) +", with: "$1", options: .regularExpression)
    return t.trimmingCharacters(in: .whitespaces)
}

/// 中文分词结果里由两个字以上组成的词（字的位置，左闭右开）
func chineseWordSpans(_ text: String) -> [(Int, Int)] {
    let tok = NLTokenizer(unit: .word)
    tok.string = text
    tok.setLanguage(.simplifiedChinese)
    var spans: [(Int, Int)] = []
    tok.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
        let a = text.distance(from: text.startIndex, to: range.lowerBound)
        let b = text.distance(from: text.startIndex, to: range.upperBound)
        if b - a > 1 { spans.append((a, b)) }
        return true
    }
    return spans
}

final class CaptionGlossary {
    let summary: String
    let todayTerms: [String]
    let problems: [String]
    let fuzzyCount: Int
    private let beforeTranslation: Bool
    private let zhFix: [String: String]
    private let enFix: [String: String]
    private let zh2en: [String: String]
    private let en2zhCase: [String: String]
    private let en2zhNoCase: [String: String]
    private let englishWords: Set<String>
    private let zhFixRE: NSRegularExpression?
    private let enFixRE: NSRegularExpression?
    private let zhBlockRE: NSRegularExpression?
    private let enBlockRE: NSRegularExpression?
    private let zh2enRE: NSRegularExpression?
    private let zh2enBlockRE: NSRegularExpression?
    private let en2zhCaseRE: NSRegularExpression?
    private let en2zhNoCaseRE: NSRegularExpression?
    private let en2zhBlockRE: NSRegularExpression?
    private let fuzzy: [Int: [String: String]]
    private let fuzzyLengths: [Int]
    private let protectedChars: [[Character]]

    static let numeralChars: Set<Character> = Set("一二三四五六七八九十百千万亿零两几")

    /// sources 按优先顺序排列：今日术语 → glossary-local.csv → glossary-bible.csv → glossary.csv
    init(sources: [GlossarySource], fuzzyMode: String, fuzzyMinLength: Int, beforeTranslation: Bool,
         problems: [String], summary: String) {
        var zhFix: [String: String] = [:]
        var enFix: [String: String] = [:]
        var zh2en: [String: String] = [:]
        var en2zhCase: [String: String] = [:]
        var en2zhNoCase: [String: String] = [:]
        var englishWords = Set<String>()
        var zTargets = Set<String>()
        var eTargets = Set<String>()
        var zhOnly = Set<String>()
        var enOnly = Set<String>()
        var protectedList: [String] = []
        var today: [String] = []
        var fz: [Int: [String: (term: String, prio: Int)]] = [:]
        for (prio, src) in sources.enumerated() {
            protectedList += src.protected
            for e in src.entries {
                let zh = e.zh
                let en = e.en
                if !zh.isEmpty {
                    for v in e.zhVariants where zhFix[v] == nil {
                        zhFix[v] = zh
                        zTargets.insert(zh)
                    }
                }
                if !en.isEmpty {
                    for w in en.lowercased().split(whereSeparator: { !$0.isLetter }) { englishWords.insert(String(w)) }
                    for v in e.enVariants where enFix[v.lowercased()] == nil {
                        enFix[v.lowercased()] = en
                        eTargets.insert(en)
                    }
                }
                if !zh.isEmpty && !en.isEmpty {
                    if e.direction != 2 && zh2en[zh] == nil { zh2en[zh] = en }
                    if e.direction != 1 {
                        if en.rangeOfCharacter(from: .uppercaseLetters) != nil {
                            if en2zhCase[en] == nil { en2zhCase[en] = zh }
                        } else if en2zhNoCase[en.lowercased()] == nil {
                            en2zhNoCase[en.lowercased()] = zh
                        }
                    }
                } else if !zh.isEmpty {
                    zhOnly.insert(zh)
                } else {
                    enOnly.insert(en)
                }
                if src.today && !zh.isEmpty && !today.contains(zh) { today.append(zh) }
                let useFuzzy = fuzzyMode == "all" || (fuzzyMode == "today" && src.today)
                if useFuzzy && zh.count >= fuzzyMinLength, let key = pinyinKey(zh) {
                    var table = fz[zh.count] ?? [:]
                    if let old = table[key] {
                        // 同一个文件里两个词读音一样：分不清，不自动纠正
                        if old.term != zh && old.prio == prio { table[key] = (term: "", prio: prio) }
                    } else {
                        table[key] = (term: zh, prio: prio)
                    }
                    fz[zh.count] = table
                }
            }
        }
        // 只有中文（或只有英文）的词：保护它不被拆开替换；但别的文件里给了译名的词不算
        zhOnly.subtract(zh2en.keys)
        enOnly = enOnly.filter { en2zhCase[$0] == nil && en2zhNoCase[$0.lowercased()] == nil }
        var fuzzy: [Int: [String: String]] = [:]
        var fuzzyCount = 0
        for (len, table) in fz {
            var t: [String: String] = [:]
            for (k, v) in table where !v.term.isEmpty {
                t[k] = v.term
                fuzzyCount += 1
            }
            if !t.isEmpty { fuzzy[len] = t }
        }
        self.summary = summary
        self.problems = problems
        self.todayTerms = today
        self.beforeTranslation = beforeTranslation
        self.zhFix = zhFix
        self.enFix = enFix
        self.zh2en = zh2en
        self.en2zhCase = en2zhCase
        self.en2zhNoCase = en2zhNoCase
        self.englishWords = englishWords
        self.fuzzy = fuzzy
        self.fuzzyCount = fuzzyCount
        self.fuzzyLengths = fuzzy.keys.sorted(by: >)
        self.protectedChars = protectedList.filter { !$0.isEmpty }.map { Array($0) }
        self.zhFixRE = glossaryRegex(Array(zhFix.keys), latin: false, ignoreCase: false)
        self.enFixRE = glossaryRegex(Array(enFix.keys), latin: true, ignoreCase: true)
        self.zhBlockRE = glossaryRegex(Array(zTargets) + protectedList, latin: false, ignoreCase: false)
        self.enBlockRE = glossaryRegex(Array(eTargets) + protectedList, latin: true, ignoreCase: true)
        self.zh2enRE = glossaryRegex(Array(zh2en.keys), latin: false, ignoreCase: false)
        self.zh2enBlockRE = glossaryRegex(Array(zhOnly) + protectedList, latin: false, ignoreCase: false)
        self.en2zhCaseRE = glossaryRegex(Array(en2zhCase.keys), latin: true, ignoreCase: false)
        self.en2zhNoCaseRE = glossaryRegex(Array(en2zhNoCase.keys), latin: true, ignoreCase: true)
        self.en2zhBlockRE = glossaryRegex(Array(enOnly) + protectedList, latin: true, ignoreCase: true)
    }

    /// 识别结果纠错：先按术语表第 3/4 列，再按今日术语的读音（只对中文）
    func correct(_ text: String, language: String, fuzzyOK: Bool = true) -> (text: String, fixes: [CaptionFix]) {
        var fixes: [CaptionFix] = []
        if language.hasPrefix("zh") {
            let r = glossaryReplace(text, zhFixRE, blockedBy: zhBlockRE) { self.zhFix[$0] }
            fixes += r.pairs.map { CaptionFix(from: $0.0, to: $0.1, how: "表") }
            let s = fuzzyOK ? fuzzyFix(r.text, fixes: &fixes) : r.text
            return (s, fixes)
        }
        let r = glossaryReplace(text, enFixRE, blockedBy: enBlockRE) { self.enFix[$0.lowercased()] }
        fixes += r.pairs.map { CaptionFix(from: $0.0, to: $0.1, how: "表") }
        return (r.text, fixes)
    }

    /// 翻译前：把术语换成目标语言的译名
    func prepareForTranslation(_ text: String, language: String) -> String {
        guard beforeTranslation else { return text }
        if language.hasPrefix("zh") {
            let r = glossaryReplace(text, zh2enRE, blockedBy: zh2enBlockRE) { w in self.zh2en[w].map { " \($0) " } }
            return r.pairs.isEmpty ? text : tidyMixedSpaces(r.text)
        }
        var s = glossaryReplace(text, en2zhCaseRE, blockedBy: en2zhBlockRE) { self.en2zhCase[$0] }.text
        s = glossaryReplace(s, en2zhNoCaseRE, blockedBy: en2zhBlockRE) { self.en2zhNoCase[$0.lowercased()] }.text
        return s
    }

    /// 这个英文名字的每个词都已经在术语表里（复查时用）
    func knowsEnglish(_ name: String) -> Bool {
        let words = name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        return !words.isEmpty && words.allSatisfy { englishWords.contains($0) }
    }

    /// 和今日术语读音相同（不看声调）的几个字 → 换成术语。看起来像普通词语的（如“哥哥他”“八十八”）不改，只记成“可能”
    private func fuzzyFix(_ text: String, fixes: inout [CaptionFix]) -> String {
        guard let shortest = fuzzyLengths.last else { return text }
        let chars = Array(text)
        let n = chars.count
        if n < shortest { return text }
        let syl = chars.map { pinyinSyllable($0) }
        var used = [Bool](repeating: false, count: n)
        for p in protectedChars where p.count <= n {
            var i = 0
            while i + p.count <= n {
                if Array(chars[i..<(i + p.count)]) == p {
                    for k in i..<(i + p.count) { used[k] = true }
                    i += p.count
                } else {
                    i += 1
                }
            }
        }
        var spans: [(Int, Int)]?
        var reps: [(start: Int, len: Int, term: String)] = []
        for len in fuzzyLengths where len <= n {
            guard let table = fuzzy[len] else { continue }
            var i = 0
            while i + len <= n {
                if used[i..<(i + len)].contains(true) {
                    i += 1
                    continue
                }
                var parts: [String] = []
                for k in i..<(i + len) {
                    guard let s = syl[k] else { break }
                    parts.append(s)
                }
                guard parts.count == len, let term = table[parts.joined(separator: " ")] else {
                    i += 1
                    continue
                }
                let window = String(chars[i..<(i + len)])
                if window != term {
                    if spans == nil { spans = chineseWordSpans(text) }
                    if CaptionGlossary.looksLikeWords(window, start: i, len: len, spans: spans ?? []) {
                        fixes.append(CaptionFix(from: window, to: term, how: "可能"))
                    } else {
                        reps.append((start: i, len: len, term: term))
                        fixes.append(CaptionFix(from: window, to: term, how: "拼音"))
                    }
                }
                for k in i..<(i + len) { used[k] = true }
                i += len
            }
        }
        if reps.isEmpty { return text }
        reps.sort { $0.start < $1.start }
        var out = ""
        var pos = 0
        for r in reps {
            out += String(chars[pos..<r.start])
            out += r.term
            pos = r.start + r.len
        }
        out += String(chars[pos..<n])
        return out
    }

    /// 这几个字像是普通词语：全是数字，或里面有一个更短的词（“哥哥他”里的“哥哥”），或有词跨过边界
    static func looksLikeWords(_ window: String, start: Int, len: Int, spans: [(Int, Int)]) -> Bool {
        if window.allSatisfy({ numeralChars.contains($0) }) { return true }
        let end = start + len
        for (a, b) in spans {
            if a >= start && b <= end && b - a < len { return true }
            if (a < start && b > start) || (a < end && b > end) { return true }
        }
        return false
    }
}

/// PDF 里的文字（找今天的专有名词用）
func extractPDFText(_ url: URL) -> String {
    guard let doc = PDFDocument(url: url) else { return "" }
    if doc.isLocked && !doc.unlock(withPassword: "") { return "" }
    // NFKC：PDF 取出的文字常有“⽂”“⼼”这种康熙部首字符（看起来一样，比对却对不上术语），变回普通的字
    return normalizePDFText(doc.string ?? "")
}

/// PDF 里“讲员：王约翰牧师”这类行里的名字
func pdfSpeakerNames(_ text: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: "(讲员|讲道|证道|讲台|主讲|讲者|主领|领会|领诗|领唱|司会|主席|司琴|伴奏|读经|启应|祷告|代祷|报告|翻译)\\s*[:：]\\s*([\\p{Han}·]{2,10})", options: []),
          let title = try? NSRegularExpression(pattern: "(牧师|传道人|传道|长老|执事|弟兄|姊妹|姐妹|师母|博士|老师|同工|教授|宣教士|主任|先生|女士)", options: []) else { return [] }
    let ns = text as NSString
    var out: [String] = []
    for m in re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
        let s = ns.substring(with: m.range(at: 2))
        let sn = s as NSString
        var name = s
        if let t = title.firstMatch(in: s, options: [], range: NSRange(location: 0, length: sn.length)) {
            name = sn.substring(to: t.range.location)
        } else if s.count > 4 {
            continue      // 没有称呼又太长：多半连着后面的字，不可靠
        }
        if name.count >= 2 && name.count <= 4 && !out.contains(name) { out.append(name) }
    }
    return out
}

/// 今天 PDF 里出现的术语（照术语表）和名字 → 今日术语
func findPDFTerms(_ texts: [String], in sources: [GlossarySource]) -> (entries: [GlossaryEntry], termCount: Int, nameCount: Int) {
    let all = texts.joined(separator: "\n")
    var seen = Set<String>()
    var out: [GlossaryEntry] = []
    var terms = 0
    for src in sources {
        for e in src.entries where e.zh.count >= 2 && !seen.contains(e.zh) && all.contains(e.zh) {
            seen.insert(e.zh)
            out.append(e)
            terms += 1
        }
    }
    var names = 0
    for name in pdfSpeakerNames(all) where !seen.contains(name) {
        seen.insert(name)
        out.append(GlossaryEntry(zh: name, en: "", zhVariants: [], enVariants: [], direction: 0))
        names += 1
    }
    return (out, terms, names)
}

/// 文件夹里符合规则的最新文件
func newestFile(in folders: [URL], matching re: NSRegularExpression) -> (url: URL, mod: Date)? {
    var best: (url: URL, mod: Date)?
    for dir in folders {
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                       options: []) else { continue }
        for u in items {
            let name = u.lastPathComponent
            guard re.firstMatch(in: name, options: [], range: NSRange(location: 0, length: (name as NSString).length)) != nil else { continue }
            let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
            if let b = best, b.mod >= mod { continue }
            best = (url: u, mod: mod)
        }
    }
    return best
}
