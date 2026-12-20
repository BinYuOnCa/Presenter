import Foundation

// MARK: - Google Drive（用 rclone 把当天的 Google Slides 导出成 PDF，存到 PDF 文件夹）

struct GDriveConfig: Equatable {
    var enabled = false
    var rclone = ""                     // 空 = 自动找（Presenter 文件夹里的 rclone 优先）
    var remote = "gdrive"               // rclone config 里起的名字（没有用服务账号时）
    var folderId = ""                   // Google Drive 文件夹网址里 folders/ 后面那一串
    var serviceAccountFile = ""         // Google 服务账号的 JSON 密钥文件；填了就不用 rclone config
    var recheckBeforeMinutes: Double = 4
    var waitSeconds: Double = 60
}

struct GDriveRecord: Codable {
    var name: String
    var modTime: String
    var downloaded: Date
}

struct GDriveJob {
    let exe: URL
    let remote: String
    let folderId: String
    let keys: [String]
    let rules: [String: NSRegularExpression]
    let dest: URL
    let known: [String: GDriveRecord]
    let force: Bool
    var exportFormats = "pdf"           // Google 文档导出成什么格式（今日术语用 csv,txt）
    var wantPDF = true                  // 下载后检查是不是 PDF
    var isOptional = false              // 云端没有也不算问题（今日术语）
    var extraArgs: [String] = []        // 额外的 rclone 参数（服务账号）
    var fallbackRules: [String: NSRegularExpression] = [:]   // 云端没有今天的文件时，改找这个日期的（接下来的星期天）
    var fallbackLabel = ""              // 例如“星期天 20261122”
}

struct GDriveOutcome {
    let key: String
    let ok: Bool
    let downloaded: Bool
    let record: GDriveRecord?
    let message: String
}

struct ProcResult {
    let status: Int32
    let out: Data
    let err: String
    let timedOut: Bool

    var errorSummary: String {
        if timedOut { return "超时" }
        let lines = err.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("Dangling shortcut") }
        if let last = lines.last { return String(last.prefix(200)) }
        return "rclone 退出码 \(status)"
    }
}

/// 运行一个命令（在后台线程调用）。输出写到临时文件，避免管道写满卡住
func runProcess(_ exe: URL, _ args: [String], timeout: TimeInterval) -> ProcResult {
    let fm = FileManager.default
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    let outURL = tmp.appendingPathComponent("presenter-\(UUID().uuidString).out")
    let errURL = tmp.appendingPathComponent("presenter-\(UUID().uuidString).err")
    fm.createFile(atPath: outURL.path, contents: nil)
    fm.createFile(atPath: errURL.path, contents: nil)
    defer {
        try? fm.removeItem(at: outURL)
        try? fm.removeItem(at: errURL)
    }
    guard let outH = try? FileHandle(forWritingTo: outURL), let errH = try? FileHandle(forWritingTo: errURL) else {
        return ProcResult(status: -1, out: Data(), err: "无法创建临时文件", timedOut: false)
    }
    let p = Process()
    p.executableURL = exe
    p.arguments = args
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = outH
    p.standardError = errH
    do {
        try p.run()
    } catch {
        try? outH.close()
        try? errH.close()
        return ProcResult(status: -1, out: Data(), err: "无法运行 \(exe.path)：\(error.localizedDescription)", timedOut: false)
    }
    let deadline = Date().addingTimeInterval(timeout)
    var timedOut = false
    while p.isRunning {
        if Date() > deadline {
            timedOut = true
            p.terminate()
            break
        }
        Thread.sleep(forTimeInterval: 0.1)
    }
    p.waitUntilExit()
    try? outH.close()
    try? errH.close()
    let out = (try? Data(contentsOf: outURL)) ?? Data()
    let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
    return ProcResult(status: p.terminationStatus, out: out, err: err, timedOut: timedOut)
}

/// rclone 的时间（如 2026-11-14T22:31:05.123456789-05:00）→ Date（去掉小数部分再解析）
func parseRcloneTime(_ s: String) -> Date? {
    let cleaned = s.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: cleaned)
}

func isPDFFile(_ url: URL) -> Bool {
    guard let h = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? h.close() }
    guard let head = try? h.read(upToCount: 5) else { return false }
    return head.count == 5 && String(data: head, encoding: .ascii) == "%PDF-"
}

/// 在 Google Drive 文件夹里找今天的 Slides，导出成 PDF 下载（在后台线程运行）
func runGDriveJob(_ job: GDriveJob) -> [GDriveOutcome] {
    let common = ["--drive-root-folder-id", job.folderId, "--drive-export-formats", job.exportFormats] + job.extraArgs
    var entries: [[String: Any]] = []
    var listErr: String?
    for attempt in 1...3 {
        let r = runProcess(job.exe, ["lsjson", job.remote + ":", "--files-only"] + common, timeout: 60)
        if r.status == 0, !r.timedOut,
           let arr = (try? JSONSerialization.jsonObject(with: r.out, options: [])) as? [[String: Any]] {
            entries = arr
            listErr = nil
            break
        }
        listErr = r.errorSummary
        writeLog("⚠️ Google Drive 列文件失败（第 \(attempt) 次）：\(r.errorSummary)")
        if attempt < 3 { Thread.sleep(forTimeInterval: 10) }
    }
    if let e = listErr {
        return job.keys.map {
            GDriveOutcome(key: $0, ok: false, downloaded: false, record: nil, message: "⚠️ 无法连接 Google Drive：\(e)")
        }
    }
    let fm = FileManager.default
    let tmpDir = job.dest.appendingPathComponent(".presenter-download", isDirectory: true)
    var outcomes: [GDriveOutcome] = []
    for key in job.keys {
        guard let re = job.rules[key] else { continue }
        /// 云端符合规则的文件里最新的那个
        func newest(_ re: NSRegularExpression) -> (name: String, mod: String, count: Int) {
            var bestName = ""
            var bestMod = ""
            var bestDate = Date.distantPast
            var count = 0
            for e in entries {
                guard let name = e["Name"] as? String else { continue }
                let range = NSRange(location: 0, length: (name as NSString).length)
                guard re.firstMatch(in: name, options: [], range: range) != nil else { continue }
                count += 1
                let mod = (e["ModTime"] as? String) ?? ""
                let d = parseRcloneTime(mod) ?? Date.distantPast
                if bestName.isEmpty || d > bestDate {
                    bestName = name
                    bestMod = mod
                    bestDate = d
                }
            }
            return (bestName, bestMod, count)
        }
        var (bestName, bestMod, count) = newest(re)
        var usedFallback = false
        // 今天不是星期天、云端也没有今天的文件：改用接下来那个星期天的
        if bestName.isEmpty, let fre = job.fallbackRules[key] {
            (bestName, bestMod, count) = newest(fre)
            usedFallback = !bestName.isEmpty
        }
        if bestName.isEmpty {
            var msg = job.isOptional ? "云端没有（可选）" : "⚠️ 云端文件夹里没有今天的文件"
            if job.fallbackRules[key] != nil { msg += "，也没有\(job.fallbackLabel)的" }
            outcomes.append(GDriveOutcome(key: key, ok: job.isOptional, downloaded: false, record: nil, message: msg))
            continue
        }
        let note = usedFallback ? "（今天没有，用\(job.fallbackLabel)的）" : ""
        let target = job.dest.appendingPathComponent(bestName)
        if !job.force, let k = job.known[key], k.name == bestName, k.modTime == bestMod, fm.fileExists(atPath: target.path) {
            outcomes.append(GDriveOutcome(key: key, ok: true, downloaded: false, record: k,
                                          message: "✅ 已是最新：\(bestName)\(note)"))
            continue
        }
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true, attributes: nil)
        let tmpFile = tmpDir.appendingPathComponent(bestName)
        var err = ""
        var done = false
        for attempt in 1...2 {
            try? fm.removeItem(at: tmpFile)
            let r = runProcess(job.exe, ["copyto", job.remote + ":" + bestName, tmpFile.path] + common, timeout: 240)
            let valid = job.wantPDF ? isPDFFile(tmpFile) : ((try? Data(contentsOf: tmpFile))?.isEmpty == false)
            if r.status == 0, !r.timedOut, valid {
                done = true
                break
            }
            err = (r.status == 0 && !r.timedOut) ? (job.wantPDF ? "下载的文件不是有效的 PDF" : "下载的文件是空的") : r.errorSummary
            writeLog("⚠️ 下载 \(bestName) 失败（第 \(attempt) 次）：\(err)")
            if attempt < 2 { Thread.sleep(forTimeInterval: 10) }
        }
        if !done {
            outcomes.append(GDriveOutcome(key: key, ok: false, downloaded: false, record: nil, message: "⚠️ 下载失败：\(err)"))
            continue
        }
        do {
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: tmpFile)
            } else {
                try fm.moveItem(at: tmpFile, to: target)
            }
        } catch {
            outcomes.append(GDriveOutcome(key: key, ok: false, downloaded: false, record: nil,
                                          message: "⚠️ 无法存到 PDF 文件夹：\(error.localizedDescription)"))
            continue
        }
        var msg = "✅ 已下载：\(bestName)\(note)"
        if count > 1 { msg += "（云端有 \(count) 个符合，用最新的）" }
        let rec = GDriveRecord(name: bestName, modTime: bestMod, downloaded: Date())
        outcomes.append(GDriveOutcome(key: key, ok: true, downloaded: true, record: rec, message: msg))
    }
    return outcomes
}
