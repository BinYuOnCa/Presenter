import Cocoa

extension AppDelegate {

    // MARK: 术语表

    func rulePatternsTerms() -> String {
        return termsRule?.pattern ?? "（无）"
    }

    func glossaryFileURLs() -> [URL] {
        guard cfg.glossary.enabled else { return [] }
        return cfg.glossary.files.map { expandPath($0, base: baseDir) }
    }

    /// 读术语表文件 + 今日术语文件 + 今天 PDF 里的术语，建立新的术语表
    func buildGlossary(terms: URL?, pdfTexts texts: [String]) -> CaptionGlossary {
        var problems: [String] = []
        var fileSources: [GlossarySource] = []
        var parts: [String] = []
        for url in glossaryFileURLs() {
            let name = url.lastPathComponent
            guard FileManager.default.fileExists(atPath: url.path) else {
                parts.append("\(name) 没有")
                continue
            }
            guard let text = readTextFile(url) else {
                problems.append("无法读取 \(name)")
                continue
            }
            let p = parseGlossary(text, name: name)
            problems += p.problems
            fileSources.append(GlossarySource(name: name, entries: p.entries, protected: p.protected, today: false))
            parts.append("\(name) \(p.entries.count) 条")
        }
        var sources: [GlossarySource] = []
        var todayParts: [String] = []
        if let t = terms {
            if let text = readTextFile(t) {
                let p = parseGlossary(text, name: t.lastPathComponent)
                problems += p.problems
                sources.append(GlossarySource(name: t.lastPathComponent, entries: p.entries, protected: p.protected, today: true))
                todayParts.append("\(t.lastPathComponent) \(p.entries.count) 条")
            } else {
                problems.append("无法读取 \(t.lastPathComponent)")
            }
        }
        if cfg.glossary.pdfTerms && !texts.isEmpty {
            let found = findPDFTerms(texts, in: sources + fileSources)
            if !found.entries.isEmpty {
                sources.append(GlossarySource(name: "PDF", entries: found.entries, protected: [], today: true))
                todayParts.append("PDF 里 \(found.termCount) 个术语" + (found.nameCount > 0 ? "、\(found.nameCount) 个名字" : ""))
            }
        }
        sources += fileSources
        var summary = "术语表：" + (parts.isEmpty ? "没有" : parts.joined(separator: "，"))
        summary += "；今日术语：" + (todayParts.isEmpty ? "没有" : todayParts.joined(separator: "，"))
        return CaptionGlossary(sources: sources, fuzzyMode: cfg.glossary.fuzzy, fuzzyMinLength: cfg.glossary.fuzzyMinLength,
                               beforeTranslation: cfg.glossary.beforeTranslation, problems: problems, summary: summary)
    }

    func rebuildGlossary(_ why: String, announce: Bool = false) {
        glossaryLoaded = true
        guard cfg.glossary.enabled else {
            glossary = nil
            recognizer?.glossary = nil
            glossaryInfo = "术语表：已关闭（config.json 的 glossary.enabled）"
            return
        }
        let texts = pdfKeys().compactMap { pdfTexts[$0]?.text }
        let g = buildGlossary(terms: scan.terms, pdfTexts: texts)
        glossary = g
        recognizer?.glossary = g
        glossaryInfo = g.summary
        if recognizer?.running == true { transcriptHeaderPending = true }
        writeLog("术语表（\(why)）：\(g.summary)")
        if !g.todayTerms.isEmpty { writeLog("今日术语：" + g.todayTerms.prefix(60).joined(separator: "、")) }
        for p in g.problems.filter({ !glossaryProblems.contains($0) }).prefix(10) { writeLog("⚠️ 术语表：\(p)") }
        glossaryProblems = g.problems
        if announce {
            var msg = "术语表已重新载入（下一句开始生效）\n\(g.summary)"
            if !g.problems.isEmpty { msg += "\n⚠️ 有 \(g.problems.count) 行看不懂，详见日志" }
            infoHUD.show(msg, on: builtInScreen(), seconds: 5)
        }
    }

    /// 今天的 PDF 有新文件：后台读出文字，找里面的术语和名字
    func updatePDFTexts() {
        guard cfg.glossary.enabled, cfg.glossary.pdfTerms else { return }
        for key in pdfKeys() {
            guard let u = scan.matches[key] else { continue }
            let mod = scan.mods[key]
            if let old = pdfTexts[key], old.url == u, old.mod == mod { continue }
            if pdfTextBusy.contains(key) { continue }
            pdfTextBusy.insert(key)
            textQueue.async {
                let text = extractPDFText(u)
                DispatchQueue.main.async {
                    self.pdfTextBusy.remove(key)
                    self.pdfTexts[key] = (url: u, mod: mod, text: text)
                    writeLog("\(pdfName(key))：读出 PDF 文字 \(text.count) 字（找今天的专有名词用）")
                    self.rebuildGlossary("\(pdfName(key)) 的 PDF")
                }
            }
        }
    }

    /// 从 Google Drive 文件夹下载今日术语（terms-yyyymmdd：Google 表格、Google 文档或 csv/txt 文件），存到下载文件夹
    func startTermsFetch() {
        guard gdriveReady, let exe = gdriveExe, cfg.glossary.enabled, cfg.glossary.fromGoogleDrive,
              let re = termsRule, !termsFetchBusy else { return }
        termsFetchBusy = true
        let job = GDriveJob(exe: exe, remote: gdriveRemote, folderId: cfg.gdrive.folderId, keys: ["terms"],
                            rules: ["terms": re], dest: pdfFolderURL, known: gdriveRecords, force: false,
                            exportFormats: "csv,txt", wantPDF: false, isOptional: true, extraArgs: gdriveExtraArgs,
                            fallbackRules: fallbackTermsRule.map { ["terms": $0] } ?? [:], fallbackLabel: fallbackLabel)
        gdriveQueue.async {
            let outcomes = runGDriveJob(job)
            DispatchQueue.main.async {
                self.termsFetchBusy = false
                for o in outcomes {
                    self.gdriveStatus["terms"] = o.message
                    if let r = o.record { self.gdriveRecords["terms"] = r }
                    if o.downloaded || !o.ok { writeLog("Google Drive 今日术语：\(o.message)") }
                }
                self.saveGDriveState()
                self.rescanNow()
            }
        }
    }

    /// 本机的教会术语表（Presenter 文件夹里的 glossary-local.csv）
    var glossaryLocalURL: URL {
        return baseDir.appendingPathComponent("glossary-local.csv")
    }

    /// 从上传用的 Google Drive 文件夹（经 Apps Script 网页应用，和上传记录同一个网址、暗号）下载教会术语表：
    /// 文件夹最上层的 Google 表格 glossary-local，或上传的 glossary-local.csv，有两个时用最新的。
    /// 云端没变就只回“没变”；下载的先检查，合格才替换 glossary-local.csv（旧的先备份到 backups/）。
    func startGlossaryLocalFetch() {
        guard uploadReady, let url = uploadURL, cfg.glossary.enabled, cfg.glossary.localFromGoogleDrive,
              !glossaryLocalFetchBusy else { return }
        glossaryLocalFetchBusy = true
        let previous = gdriveRecords["glossaryLocal"]
        var body: [String: Any] = ["token": cfg.upload.token, "action": "read", "name": "glossary-local"]
        if let p = previous, FileManager.default.fileExists(atPath: glossaryLocalURL.path) { body["known"] = p.modTime }
        uploadQueue.async {
            let conf = URLSessionConfiguration.ephemeral
            conf.timeoutIntervalForRequest = 30
            conf.timeoutIntervalForResource = 60
            let session = URLSession(configuration: conf)
            let (obj, err) = postToScript(session: session, url: url, body: body)
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async {
                self.glossaryLocalFetchBusy = false
                let msg: String
                if let e = err {
                    msg = e == "not readable" || e == "bad request"
                        ? "⚠️ Apps Script 还是旧版本：把 tools/presenter-upload.gs 贴进去，部署新版本，再运行一次 authorize"
                        : "⚠️ 无法下载：\(e)"
                    writeLog("Google Drive 教会术语表：\(msg)")
                } else if let o = obj, o["found"] as? Bool == true {
                    let version = (o["version"] as? String) ?? ""
                    if o["unchanged"] as? Bool == true {
                        msg = "✅ 已是最新"
                    } else if let b64 = o["data"] as? String, let data = Data(base64Encoded: b64) {
                        let r = self.installGlossaryLocal(data, previous: previous)
                        msg = r.message
                        writeLog("Google Drive 教会术语表（\(o["name"] as? String ?? "glossary-local")）：\(msg)")
                        if r.ok {
                            // 记替换的时间：以后本机文件比它新 = 有人在本机改过
                            self.gdriveRecords["glossaryLocal"] = GDriveRecord(name: (o["name"] as? String) ?? "glossary-local",
                                                                               modTime: version, downloaded: Date())
                            self.saveGDriveState()
                            self.rescanNow()
                        }
                    } else {
                        msg = "⚠️ 返回的内容不完整"
                        writeLog("Google Drive 教会术语表：\(msg)")
                    }
                } else {
                    msg = "云端没有（可选）"
                }
                self.gdriveStatus["glossaryLocal"] = msg
            }
        }
    }

    /// 检查下载的教会术语表，合格就备份旧的、替换 glossary-local.csv
    func installGlossaryLocal(_ data: Data, previous: GDriveRecord?) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        let target = glossaryLocalURL
        guard let text = decodeText(data) else {
            return (false, "⚠️ 下载的文件读不出来，本机的没有替换")
        }
        let p = parseGlossary(text, name: "云端 glossary-local")
        if p.entries.isEmpty {
            return (false, "⚠️ 云端表格里没有术语，本机的没有替换（检查 A 列中文、B 列英文）")
        }
        if p.problems.count > p.entries.count {
            return (false, "⚠️ 云端表格看不懂的行（\(p.problems.count)）比术语（\(p.entries.count)）还多，本机的没有替换")
        }
        if let old = try? Data(contentsOf: target), old == data {
            return (true, "✅ 和本机的一样（\(p.entries.count) 条）")
        }
        var notes: [String] = []
        if fm.fileExists(atPath: target.path) {
            if let prev = previous, let mod = modDate(target), mod > prev.downloaded.addingTimeInterval(2) {
                notes.append("⚠️ 本机的在上次下载后被改过，已一起备份")
            } else if previous == nil {
                notes.append("第一次从云端更新")
            }
            guard let backup = backupGlossaryLocal() else {
                return (false, "⚠️ 无法备份本机的 glossary-local.csv，没有替换")
            }
            notes.append("旧的备份为 backups/\(backup)")
        }
        do {
            try data.write(to: target, options: .atomic)
        } catch {
            return (false, "⚠️ 无法写入 glossary-local.csv：\(error.localizedDescription)")
        }
        var msg = "✅ 已更新 glossary-local.csv（\(p.entries.count) 条"
        if !p.problems.isEmpty { msg += "，\(p.problems.count) 行看不懂" }
        msg += "）"
        if !notes.isEmpty { msg += "；" + notes.joined(separator: "；") }
        return (true, msg)
    }

    /// 把 glossary-local.csv 复制到 backups/glossary-local-yyyyMMdd-HHmmss.csv，只留最近 10 份；返回备份的文件名
    func backupGlossaryLocal() -> String? {
        let fm = FileManager.default
        let dir = baseDir.appendingPathComponent("backups", isDirectory: true)
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil) } catch { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let name = "glossary-local-\(f.string(from: Date())).csv"
        let dest = dir.appendingPathComponent(name)
        try? fm.removeItem(at: dest)
        do { try fm.copyItem(at: glossaryLocalURL, to: dest) } catch { return nil }
        if let names = try? fm.contentsOfDirectory(atPath: dir.path) {
            let olds = names.filter { $0.hasPrefix("glossary-local-") && $0.hasSuffix(".csv") }.sorted()
            for n in olds.dropLast(10) { try? fm.removeItem(at: dir.appendingPathComponent(n)) }
        }
        return name
    }

    /// 用 TextEdit 打开（csv 用 Numbers 打开再保存会变成 .numbers）
    func openInTextEdit(_ url: URL) {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            _ = NSWorkspace.shared.open(url)
        }
    }
}
