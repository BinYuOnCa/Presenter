import Foundation

extension AppDelegate {

    // MARK: Google Drive

    func setupGDrive() {
        let g = cfg.gdrive
        guard g.enabled, !noGDrive else { return }
        if g.folderId.isEmpty {
            let msg = "config-local.json 里 gdrive.folderId 还没填（Google Drive 文件夹 ID）"
            gdriveSetupProblem = msg
            problems.append(msg)
            return
        }
        var candidates: [URL] = []
        if !g.rclone.isEmpty { candidates.append(expandPath(g.rclone, base: baseDir)) }
        candidates.append(baseDir.appendingPathComponent("rclone"))
        candidates.append(baseDir.appendingPathComponent("bin/rclone"))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/rclone"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/rclone"))
        candidates.append(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("bin/rclone"))
        guard let exe = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            let msg = "找不到 rclone（请把 rclone 放在 Presenter 文件夹里）"
            gdriveSetupProblem = msg
            problems.append(msg)
            return
        }
        if g.serviceAccountFile.isEmpty {
            gdriveRemote = g.remote
            gdriveExtraArgs = []
        } else {
            // 服务账号：不需要 rclone config，直接用临时远程 :drive:
            let key = expandPath(g.serviceAccountFile, base: baseDir)
            guard FileManager.default.fileExists(atPath: key.path) else {
                let msg = "找不到服务账号密钥文件 \(key.path)（config-local.json 的 gdrive.serviceAccountFile）"
                gdriveSetupProblem = msg
                problems.append(msg)
                return
            }
            gdriveRemote = ":drive"     // 加上 ":" 后是 rclone 的临时远程 ":drive:"
            gdriveExtraArgs = ["--drive-service-account-file", key.path, "--drive-scope", "drive.readonly"]
        }
        gdriveExe = exe
        gdriveReady = true
        loadGDriveState()
    }

    /// 日志和菜单里显示的连接方式
    var gdriveAccountText: String {
        return gdriveRemote.hasPrefix(":") ? "服务账号 \(cfg.gdrive.serviceAccountFile)" : "远程 \(gdriveRemote)"
    }

    var gdriveStateURL: URL {
        return baseDir.appendingPathComponent("gdrive-state.json")
    }

    func loadGDriveState() {
        guard let d = try? Data(contentsOf: gdriveStateURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let r = try? dec.decode([String: GDriveRecord].self, from: d) { gdriveRecords = r }
    }

    func saveGDriveState() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        if let d = try? enc.encode(gdriveRecords) { try? d.write(to: gdriveStateURL, options: .atomic) }
    }

    /// 开始从 Google Drive 下载（正在下载时排队，等这一轮完成再做）
    func startGDriveFetch(_ keys: [String], force: Bool, reason: String, announce: Bool) {
        guard gdriveReady, let exe = gdriveExe else { return }
        let want = keys.filter { rules[$0] != nil }
        if want.isEmpty { return }
        if !gdriveBusyKeys.isEmpty {
            var p = gdrivePending ?? (keys: Set<String>(), force: false, reason: reason, announce: false)
            p.keys.formUnion(want)
            p.force = p.force || force
            p.announce = p.announce || announce
            gdrivePending = p
            return
        }
        gdriveBusyKeys = Set(want)
        for k in want { gdriveStatus[k] = "下载中…" }
        writeLog("Google Drive：\(reason)（\(want.joined(separator: "、"))）")
        let job = GDriveJob(exe: exe, remote: gdriveRemote, folderId: cfg.gdrive.folderId, keys: want,
                            rules: rules, dest: pdfFolderURL, known: gdriveRecords, force: force,
                            extraArgs: gdriveExtraArgs, fallbackRules: fallbackRules, fallbackLabel: fallbackLabel)
        gdriveQueue.async {
            let outcomes = runGDriveJob(job)
            DispatchQueue.main.async {
                self.gdriveFinished(outcomes, announce: announce)
            }
        }
    }

    func gdriveFinished(_ outcomes: [GDriveOutcome], announce: Bool) {
        gdriveBusyKeys.removeAll()
        var changed: [String] = []
        var problem = false
        for o in outcomes {
            gdriveStatus[o.key] = o.downloaded ? "\(o.message)（\(hms(Date()))）" : o.message
            if let r = o.record { gdriveRecords[o.key] = r }
            if o.downloaded { changed.append(o.key) }
            if !o.ok { problem = true }
            writeLog("Google Drive \(pdfName(o.key))：\(o.message)")
        }
        saveGDriveState()
        rescanNow()
        // 正在显示的 PDF 有了新版本（手动重新下载时）：重新载入，停在原来那一页
        if let k = pdfShownKey, changed.contains(k) { reloadShownPDFKeepingPage() }
        if announce || problem || !changed.isEmpty {
            let title = problem ? "Google Drive：有文件没取到（会用 PDF 文件夹里已有的文件）" : "Google Drive：PDF 已准备好"
            showHUD(title: title, note: nil, seconds: problem ? 10 : 6)
        }
        if let p = gdrivePending {
            gdrivePending = nil
            startGDriveFetch(Array(p.keys), force: p.force, reason: p.reason, announce: p.announce)
        }
    }

    /// 开场时正在下载这个 PDF，而且还没等够 waitSeconds
    func waitingForDownload(_ key: String) -> Bool {
        guard gdriveBusyKeys.contains(key), let u = gdriveWaitUntil[key] else { return false }
        return appNow() < u
    }

    /// 每个 PDF 开始前几分钟，再检查一次云端有没有更新（有更新才下载）
    func gdriveTick(_ now: Date) {
        guard gdriveReady, !testMode, cfg.gdrive.recheckBeforeMinutes > 0 else { return }
        let lead = cfg.gdrive.recheckBeforeMinutes * 60
        for (j, e) in timeline.enumerated() where isPDFShow(e.show) && !gdriveRechecked.contains(j) {
            let dt = e.at.timeIntervalSince(now)
            if dt <= lead {
                gdriveRechecked.insert(j)
                if dt > 0 {
                    startGDriveFetch([e.show], force: false, reason: "\(pdfName(e.show)) 开始前再检查一次", announce: false)
                    startTermsFetch()
                    startGlossaryLocalFetch()
                }
            }
        }
    }
}
