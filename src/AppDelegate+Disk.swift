import Foundation

extension AppDelegate {

    // MARK: 磁盘剩余空间

    /// 磁盘剩余空间（GB，按 1000 算，和“访达”显示的一样）。用实际空闲的空间，不算系统“可清除”的部分
    func freeDiskGB() -> Double? {
        let url = FileManager.default.homeDirectoryForCurrentUser
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity else { return nil }
        return Double(v) / 1e9
    }

    func gbText(_ gb: Double) -> String {
        return gb < 10 ? String(format: "%.1f GB", gb) : String(format: "%.0f GB", gb)
    }

    var recordingFolderURL: URL? {
        let p = cfg.disk.recordingFolder
        return p.isEmpty ? nil : expandPath(p, base: baseDir)
    }

    /// 后台算 OBS 录像文件夹占了多少（只在空间偏低时算，算完更新提醒）
    func measureRecordingFolder() {
        guard let dir = recordingFolderURL, !recordingSizeBusy else { return }
        recordingSizeBusy = true
        DispatchQueue.global(qos: .utility).async {
            var total: Int64 = 0
            let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
            if let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) {
                for case let u as URL in e {
                    guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                    total += Int64(v.totalFileAllocatedSize ?? 0)
                }
            }
            DispatchQueue.main.async {
                self.recordingSizeBusy = false
                self.recordingFolderGB = Double(total) / 1e9
                writeLog("\(dir.path) 占用 \(self.gbText(Double(total) / 1e9))")
            }
        }
    }

    func diskMessage(_ free: Double) -> String {
        var where_ = "旧的 OBS 录像"
        if let dir = recordingFolderURL {
            let shown = dir.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
            where_ += "（\(shown)" + (recordingFolderGB.map { " 共 \(gbText($0))" } ?? "") + "）"
        }
        if diskLevel == 2 {
            return "🛑 磁盘只剩 \(gbText(free))！\n马上删除或搬走\(where_)。\n磁盘满了 macOS 会暂停 Presenter，OBS 也录不下去。"
        }
        return "⚠️ 磁盘只剩 \(gbText(free))（低于 \(gbText(cfg.disk.warnGB))）\n请清理\(where_)，每周新的录像约 10 GB。\n清理后这个提醒自动消失。"
    }

    /// 每分钟查一次磁盘剩余空间：偏低橙色提醒（每 15 分钟一次），严重红色提醒（每分钟一次）。只提醒，不删任何文件
    func checkDisk(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastDiskCheck) >= cfg.disk.checkSeconds else { return }
        lastDiskCheck = now
        guard let free = freeDiskGB() else { return }
        diskFreeGB = free
        let level = free < cfg.disk.criticalGB ? 2 : (free < cfg.disk.warnGB ? 1 : 0)
        let old = diskLevel
        diskLevel = level
        if level != old {
            if level == 0 {
                writeLog("磁盘剩余 \(gbText(free))：恢复正常")
            } else {
                writeLog("⚠️ 磁盘只剩 \(gbText(free))（低于 \(gbText(level == 2 ? cfg.disk.criticalGB : cfg.disk.warnGB))）")
                measureRecordingFolder()
            }
        }
        if level == 0 {
            diskWarnHUD.hide()
            diskCriticalHUD.hide()
            return
        }
        let again: TimeInterval = level == 2 ? 60 : 900
        if level > old || now.timeIntervalSince(lastDiskHUD) >= again {
            lastDiskHUD = now
            let hud = level == 2 ? diskCriticalHUD : diskWarnHUD
            (level == 2 ? diskWarnHUD : diskCriticalHUD).hide()
            hud.show(diskMessage(free), on: builtInScreen(), seconds: level == 2 ? 40 : 20)
        }
    }
}
