import Cocoa

extension AppDelegate {

    // MARK: 上传记录到 Google Drive

    var uploadURL: URL? {
        guard let u = URL(string: cfg.upload.url), u.scheme == "https", u.host != nil else { return nil }
        return u
    }

    /// 填了网址和暗号才上传
    var uploadReady: Bool {
        return cfg.upload.enabled && uploadURL != nil && !cfg.upload.token.isEmpty
    }

    var uploadStateURL: URL {
        return baseDir.appendingPathComponent("upload-state.json")
    }

    /// Drive 里的日期文件夹名：2026-11-22，后面加这台电脑的名字（upload.label）；测试模式再加“测试”
    func uploadFolder(day: String) -> String {
        var s = day
        let label = cfg.upload.label ?? (Host.current().localizedName ?? "")
        if !label.isEmpty { s += " " + label }
        if testMode { s += " 测试" }
        return s
    }

    /// 要上传的文件：transcripts/ 里最近 sinceDays 天的 .txt，presenter.log 里每天的那一部分，
    /// 以及最近 sinceDays 天改过的其他 *.log 和 hotkey-usage.csv（整份）
    func uploadItems() -> [UploadItem] {
        var items: [UploadItem] = []
        let cutoff = Date().addingTimeInterval(-Double(cfg.upload.sinceDays) * 86400)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let dayRE = try? NSRegularExpression(pattern: "(20[0-9]{2})([01][0-9])([0-3][0-9])", options: [])
        let fm = FileManager.default
        if let names = try? fm.contentsOfDirectory(atPath: transcriptFolder.path) {
            for n in names.sorted() where n.lowercased().hasSuffix(".txt") && !n.hasPrefix(".") {
                let u = transcriptFolder.appendingPathComponent(n)
                guard let mod = modDate(u), mod >= cutoff, let data = try? Data(contentsOf: u) else { continue }
                var day = df.string(from: mod)
                let ns = n as NSString
                if let m = dayRE?.firstMatch(in: n, options: [], range: NSRange(location: 0, length: ns.length)) {
                    day = "\(ns.substring(with: m.range(at: 1)))-\(ns.substring(with: m.range(at: 2)))-\(ns.substring(with: m.range(at: 3)))"
                }
                items.append(UploadItem(key: "transcripts/" + n, folder: uploadFolder(day: day), name: n, data: data))
            }
        }
        if let url = logFileURL, let text = readTextFile(url) {
            let cutDay = df.string(from: cutoff)
            for part in splitLogByDay(text) where part.day >= cutDay {
                let compact = part.day.replacingOccurrences(of: "-", with: "")
                items.append(UploadItem(key: "log/" + part.day, folder: uploadFolder(day: part.day),
                                        name: "presenter-\(compact).log", data: Data(part.text.utf8)))
            }
        }
        // 其他日志整份上传到“日志”文件夹：Presenter 文件夹里除 presenter.log 以外的 *.log（cron.log 等，以后新加的也算）和 hotkey-usage.csv
        if let names = try? fm.contentsOfDirectory(atPath: baseDir.path) {
            let logName = logFileURL?.lastPathComponent ?? "presenter.log"
            let wholeFiles = names.sorted().filter { n in
                !n.hasPrefix(".") && n != logName && (n.lowercased().hasSuffix(".log") || n == hotkeyUsageURL.lastPathComponent)
            }
            for n in wholeFiles {
                let u = baseDir.appendingPathComponent(n)
                guard let mod = modDate(u), mod >= cutoff, let data = try? Data(contentsOf: u) else { continue }
                if data.count > 20_000_000 {
                    writeLog("上传：\(n) 太大（\(data.count / 1_000_000) MB），这次不传")
                    continue
                }
                items.append(UploadItem(key: "file/" + n, folder: uploadFolder(day: "日志"), name: n, data: data))
            }
        }
        return items
    }

    /// 开始上传（在后台线程）。正在上传时，等这一轮完了再传一轮；done 在全部传完后（主线程）调用
    func startUpload(reason: String, wait: TimeInterval, done: (() -> Void)? = nil) {
        guard uploadReady, let url = uploadURL else {
            done?()
            return
        }
        if let d = done { uploadWaiters.append(d) }
        if uploadBusy {
            uploadRerun = true
            return
        }
        uploadBusy = true
        let items = uploadItems()
        var known: [String: String] = [:]
        if let d = try? Data(contentsOf: uploadStateURL),
           let obj = (try? JSONSerialization.jsonObject(with: d, options: [])) as? [String: String] {
            known = obj
        }
        let token = cfg.upload.token
        let deadline = Date().addingTimeInterval(wait)
        let stateURL = uploadStateURL
        writeLog("上传记录（\(reason)）：检查 \(items.count) 个文件 → \(url.host ?? "")")
        uploadQueue.async {
            let r = runUpload(url: url, token: token, items: items, known: known, deadline: deadline)
            if let d = try? JSONSerialization.data(withJSONObject: r.state, options: [.prettyPrinted, .sortedKeys]) {
                try? d.write(to: stateURL, options: .atomic)
            }
            // 不用 DispatchQueue.main：到点自动退出时 NSApp.terminate 是在一个主队列 block 里调用的，
            // 等待上传（terminateLater）期间主队列一直被占着，排进去的 block 永远轮不到 → 卡住不退出。
            // RunLoop.main.perform 走 run loop，等待期间也会执行。
            RunLoop.main.perform(inModes: [.common]) { self.uploadFinished(r, reason: reason, wait: wait) }
        }
    }

    func uploadFinished(_ r: UploadOutcome, reason: String, wait: TimeInterval) {
        uploadBusy = false
        var s = "\(hms(Date())) "
        if r.failed.isEmpty && r.notTried == 0 {
            s += r.uploaded.isEmpty ? "✅ 没有新文件（\(r.unchanged) 个已是最新）" : "✅ 上传 \(r.uploaded.count) 个，\(r.unchanged) 个没变"
        } else {
            s += "⚠️ 上传 \(r.uploaded.count) 个"
            if !r.failed.isEmpty { s += "，失败 \(r.failed.count) 个（\(r.failed[0].error)）" }
            if r.notTried > 0 { s += "，\(r.notTried) 个没来得及传（下次补传）" }
        }
        uploadStatus = s
        writeLog("上传记录（\(reason)）：\(s)" + (r.uploaded.isEmpty ? "" : "：" + r.uploaded.prefix(10).joined(separator: "、")))
        if uploadRerun {
            uploadRerun = false
            startUpload(reason: reason + "（再一轮）", wait: wait)
            return
        }
        let waiters = uploadWaiters
        uploadWaiters = []
        for w in waiters { w() }
    }

    /// --upload（presenter.sh upload）：不投影，只上传，传完退出
    func startUploadMode() {
        let screen = builtInScreen() ?? NSScreen.main
        writeLog("只上传记录（--upload）")
        guard uploadReady else {
            let msg = "上传记录：config-local.json 里还没填 upload.url 和 upload.token（或 upload.enabled 是 false）"
            writeLog("⚠️ " + msg)
            infoHUD.show(msg, on: screen, seconds: 8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { NSApp.terminate(nil) }
            return
        }
        infoHUD.show("正在上传记录到 Google Drive…", on: screen, seconds: nil)
        startUpload(reason: "手动（--upload）", wait: 600) { [weak self] in
            guard let self = self else { return }
            self.infoHUD.show("上传记录：\(self.uploadStatus)", on: screen, seconds: 5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { NSApp.terminate(nil) }
        }
    }

    @objc func menuUploadNow() {
        guard uploadReady else {
            infoHUD.show("上传记录：config-local.json 里还没填 upload.url 和 upload.token", on: builtInScreen(), seconds: 5)
            return
        }
        infoHUD.show("正在上传记录到 Google Drive…", on: builtInScreen(), seconds: 3)
        startUpload(reason: "手动", wait: 300) { [weak self] in
            guard let self = self else { return }
            self.infoHUD.show("上传记录：\(self.uploadStatus)", on: self.builtInScreen(), seconds: 5)
        }
    }
}
