import Cocoa

extension AppDelegate {

    // MARK: 重新启动（菜单 / 连按两下 ⌃⌥⇧R）

    /// 退出再用同样的启动参数打开（测试模式仍是测试模式）。重开后 PDF 回到现在这页（page-state.json）。
    /// 退出前不上传（重开 60 秒后会补传），免得直播中多等。由一个小 shell 等这个进程退出（8 秒没退出就强制结束）后再打开
    func restartApp(_ why: String) {
        guard !restarting else { return }
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else {
            infoHUD.show("不是从 Presenter.app 运行的，无法自动重开；请在终端运行 ./presenter.sh restart", on: builtInScreen(), seconds: 6)
            return
        }
        restarting = true
        savePageIfChanged()
        var args: [String] = []
        let raw = Array(CommandLine.arguments.dropFirst())
        var i = 0
        while i < raw.count {
            let a = raw[i]
            if a == "--at" {
                i += 2                      // 模拟时间：换成现在的模拟时间，接着走
                continue
            }
            if a == "--hold" {
                i += 3                      // 上次重开带来的延长：下面按现在的重新算
                continue
            }
            if a == "--keynote" {
                // Keynote 模式：下面换成现在控制的文件（菜单里换过文件的话用新的）
                i += (i + 1 < raw.count && !raw[i + 1].hasPrefix("--")) ? 2 : 1
                continue
            }
            if !a.hasPrefix("-psn_") { args.append(a) }
            i += 1
        }
        if atArg != nil { args += ["--at", hms(appNow())] }
        if keynoteMode {
            args.append("--keynote")
            if let f = keynote?.filePath ?? keynoteFileArg { args.append(f) }
        }
        // 延长过的（例如 12:15 的退出已推迟）：带过去，免得重开后按时间表直接退出。测试模式的时间表每次从头算，不带
        if !testMode, let u = holdUntil, u > appNow(), holdIndex >= 0 {
            args += ["--hold", String(holdIndex), String(Int(u.timeIntervalSince1970))]
        }
        let script = """
        pid="$1"; app="$2"; shift 2
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 80 ]; do sleep 0.1; i=$((i+1)); done
        if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null; sleep 1; fi
        exec /usr/bin/open -g "$app" --args "$@"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "presenter-restart", String(ProcessInfo.processInfo.processIdentifier), app.path] + args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            restarting = false
            writeLog("⚠️ 重新启动失败：\(error.localizedDescription)")
            infoHUD.show("⚠️ 重新启动失败：\(error.localizedDescription)\n请在终端运行 ./presenter.sh restart", on: builtInScreen(), seconds: 8)
            return
        }
        writeLog("重新启动 Presenter（\(why)）" + (args.isEmpty ? "" : "，启动参数：\(args.joined(separator: " "))"))
        slidePreview.hide()
        infoHUD.show("正在重新启动 Presenter…\n几秒后投影回到现在这一页", on: builtInScreen(), seconds: nil)
        // 用 Timer（理由同 scheduleQuit）；稍等一下让提示框画出来
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in NSApp.terminate(nil) }
    }

    @objc func menuRestart() { restartApp("菜单") }
    @objc func menuPreviewToggle() { setPreviewOn(!previewOn) }
    @objc func menuOBSHiddenToggle() { setOBSHidden(!obsHidden) }
}
