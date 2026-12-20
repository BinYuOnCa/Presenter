import Foundation
import PDFKit

// MARK: - 在 PDF 文件夹里找当天的文件（在后台线程运行）

struct PDFScan {
    var checked = false
    var readable = true
    var permissionDenied = false
    var error = ""
    var matches: [String: URL] = [:]
    var counts: [String: Int] = [:]
    var unused: [String] = []   // 含当天日期、但不符合任何规则的 PDF
    var mods: [String: Date] = [:]
    var terms: URL?             // 今日术语文件（terms-yyyymmdd.csv/txt）
    var fallback = Set<String>()    // 没有今天的文件、改用了接下来那个星期天的 PDF
    var termsFallback = false       // 今日术语文件也是改用星期天的
    var glossaryStamp = ""      // 术语表文件和今日术语文件的修改时间（变了就重新载入）
}

/// fallbackRules / fallbackTermsRule：没有今天的文件时改用的规则（今天不是星期天时 = 接下来那个星期天的日期）
func scanPDFFolder(_ folder: URL, date: String, rules: [String: NSRegularExpression],
                   termsRule: NSRegularExpression? = nil,
                   fallbackRules: [String: NSRegularExpression] = [:],
                   fallbackTermsRule: NSRegularExpression? = nil) -> PDFScan {
    var r = PDFScan()
    r.checked = true
    let items: [URL]
    do {
        items = try FileManager.default.contentsOfDirectory(at: folder,
                                                            includingPropertiesForKeys: [.contentModificationDateKey],
                                                            options: [])
    } catch {
        let ns = error as NSError
        let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        let posix: Int? = (underlying?.domain == NSPOSIXErrorDomain) ? underlying?.code : nil
        r.readable = false
        if ns.code == CocoaError.Code.fileReadNoSuchFile.rawValue || ns.code == CocoaError.Code.fileNoSuchFile.rawValue {
            r.error = "文件夹不存在：\(folder.path)"
        } else if ns.code == CocoaError.Code.fileReadNoPermission.rawValue || posix == Int(EPERM) || posix == Int(EACCES) {
            r.permissionDenied = true
            r.error = "没有权限读取 \(folder.path)"
        } else {
            r.error = ns.localizedDescription
        }
        return r
    }
    var best: [String: (url: URL, mod: Date)] = [:]
    var bestTerms: (url: URL, mod: Date)?
    var fbBest: [String: (url: URL, mod: Date)] = [:]
    var fbTerms: (url: URL, mod: Date)?
    for u in items {
        let name = u.lastPathComponent
        let range = NSRange(location: 0, length: (name as NSString).length)
        func modOf() -> Date {
            return (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
        }
        if let tr = termsRule, tr.firstMatch(in: name, options: [], range: range) != nil {
            let mod = modOf()
            if bestTerms == nil || mod > bestTerms!.mod { bestTerms = (url: u, mod: mod) }
            continue
        }
        if let tr = fallbackTermsRule, tr.firstMatch(in: name, options: [], range: range) != nil {
            let mod = modOf()
            if fbTerms == nil || mod > fbTerms!.mod { fbTerms = (url: u, mod: mod) }
            continue
        }
        for (key, re) in fallbackRules where re.firstMatch(in: name, options: [], range: range) != nil {
            let mod = modOf()
            if let b = fbBest[key], b.mod >= mod { continue }
            fbBest[key] = (url: u, mod: mod)
        }
        var matched = false
        for (key, re) in rules where re.firstMatch(in: name, options: [], range: range) != nil {
            matched = true
            r.counts[key, default: 0] += 1
            let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
            if let b = best[key], b.mod >= mod { continue }
            best[key] = (url: u, mod: mod)
        }
        if !matched && name.lowercased().hasSuffix(".pdf") && name.contains(date) {
            r.unused.append(name)
        }
    }
    for (k, v) in fbBest where best[k] == nil {
        best[k] = v
        r.fallback.insert(k)
    }
    for (k, v) in best {
        r.matches[k] = v.url
        r.mods[k] = v.mod
    }
    r.terms = bestTerms?.url ?? fbTerms?.url
    r.termsFallback = bestTerms == nil && fbTerms != nil
    r.unused.sort()
    return r
}

/// 后台检查：PDF 文件夹 + 今日术语文件 + 术语表文件有没有改过
func scanEverything(folder: URL, date: String, rules: [String: NSRegularExpression], termsRule: NSRegularExpression?,
                    fallbackRules: [String: NSRegularExpression] = [:], fallbackTermsRule: NSRegularExpression? = nil,
                    baseDir: URL, glossaryFiles: [URL]) -> PDFScan {
    var r = scanPDFFolder(folder, date: date, rules: rules, termsRule: termsRule,
                          fallbackRules: fallbackRules, fallbackTermsRule: fallbackTermsRule)
    var stamp: [String] = []
    for u in glossaryFiles { stamp.append(u.lastPathComponent + "@" + String(modDate(u)?.timeIntervalSince1970 ?? 0)) }
    if baseDir.standardizedFileURL != folder.standardizedFileURL {
        if let tr = termsRule, let b = newestFile(in: [baseDir], matching: tr) {
            let current = r.terms.flatMap { modDate($0) } ?? Date.distantPast
            if r.terms == nil || r.termsFallback || b.mod > current {
                r.terms = b.url
                r.termsFallback = false
            }
        }
        if r.terms == nil, let tr = fallbackTermsRule, let b = newestFile(in: [baseDir], matching: tr) {
            r.terms = b.url
            r.termsFallback = true
        }
    }
    if let t = r.terms { stamp.append(t.path + "@" + String(modDate(t)?.timeIntervalSince1970 ?? 0)) }
    r.glossaryStamp = stamp.joined(separator: "|")
    return r
}

struct CachedDoc {
    let url: URL
    let mod: Date?
    let doc: PDFDocument
}
