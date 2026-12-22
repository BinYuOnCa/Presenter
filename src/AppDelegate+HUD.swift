import Cocoa

extension AppDelegate {

    // MARK: 状态提示框

    func showLaunchHUD() {
        if launchHUDShown { return }
        launchHUDShown = true
        var title = "Presenter 已启动" + (deckMode ? "：\(deckModeName)" : "") + (testMode ? "（测试模式）" : "")
        var note: String?
        if lateLaunch {
            title = "今天的时间表已结束，Presenter 将在几秒后退出"
            note = "彩排请用：open Presenter.app --args --test（或 --at 10:28:00）"
        } else if let at = atArg {
            note = "模拟时间：从 \(pad2(at.h)):\(pad2(at.m)):\(pad2(at.s)) 开始"
        }
        showHUD(title: title, note: note, seconds: lateLaunch ? 9 : 7)
    }

    func showHUD(title: String, note: String?, seconds: TimeInterval) {
        var lines: [String] = [title]
        if let n = note { lines.append(n) }
        lines.append(contentsOf: statusLines())
        infoHUD.show(lines.joined(separator: "\n"), on: builtInScreen(), seconds: seconds)
    }

    func logSummary() {
        writeLog("显示器：" + NSScreen.screens.map { screenLabel($0) }.joined(separator: "，"))
        writeLog("磁盘剩余：" + (freeDiskGB().map { gbText($0) } ?? "未知")
                 + "（低于 \(gbText(cfg.disk.warnGB)) 橙色提醒，低于 \(gbText(cfg.disk.criticalGB)) 红色提醒）")
        if let s = targetScreen() {
            writeLog("投影屏：\(screenLabel(s))")
        }
        if deckMode {
            logDeckSummary()
        } else {
            writeLog("PDF 文件夹：\(pdfFolderURL.path)")
            for key in pdfKeys() { writeLog("\(pdfName(key)) 规则：\(rulePatterns[key] ?? "（无效）")") }
            writeLog("延长：每次 +\(durationText(extendStep))；PDF 结束前 \(durationText(warnLead)) 提醒")
        }
        writeLog("实时翻译：\(captionDayText())；网址 \(cfg.caption.url)；显示方式 \(captionMode)")
        writeLog("字幕来源：\(captionSourceText())；本机识别：\(recognizer == nil ? appleStatus : "可用")；音频输入 \(cfg.caption.apple.inputDevice)")
        if let names = recognizer?.inputNames() { writeLog("这台 Mac 的音频输入：" + names.joined(separator: "、")) }
        if gdriveReady, let exe = gdriveExe {
            writeLog("Google Drive：rclone = \(exe.path)；\(gdriveAccountText)；文件夹 \(cfg.gdrive.folderId)；下载到 \(pdfFolderURL.path)")
        }
        writeLog("本机识别：整句翻译\(sentenceMode ? "开" : "关")（最多等 \(cfg.caption.apple.sentenceMaxSeconds) 秒，停顿 \(cfg.caption.apple.sentencePauseSeconds) 秒算一句）；翻译\(highFidelity ? "高保真" : "快速")；字幕记录\(cfg.caption.apple.saveTranscript ? "保存到 transcripts 文件夹" : "不保存")")
        if cfg.caption.apple.saveTranscript && deckMode {
            writeLog("字幕记录：transcripts/\(deckTranscriptName).txt（\(deckModeName)不按时段分文件）")
        } else if cfg.caption.apple.saveTranscript {
            for r in transcriptRules { writeLog("字幕记录分文件：\(r.text)") }
            writeLog("字幕记录分文件：其他时间 → \(cfg.transcriptDefault).txt")
        }
        writeLog("快捷键统计：" + (cfg.hotkeyStats ? "记到 hotkey-usage.csv，退出前在日志里写报告" : "关"))
        writeLog("设置文件：" + (cfg.autoReloadConfig ? "config.json / config-local.json 存盘后自动重新读取" : "不自动重新读取（autoReloadConfig）")
                 + (hotkeyLabels[.reloadConfig].map { "；\($0) 手动重读" } ?? ""))
        if uploadReady {
            var s = "上传记录到 Google Drive：\(uploadURL?.host ?? "")；"
            s += [cfg.upload.onQuit ? "退出前（最多 \(Int(cfg.upload.quitWaitSeconds)) 秒）" : nil,
                  cfg.upload.onLaunch ? "启动 \(Int(cfg.upload.launchDelaySeconds)) 秒后补传" : nil].compactMap { $0 }.joined(separator: "、")
            s += "；最近 \(cfg.upload.sinceDays) 天；文件夹“\(uploadFolder(day: "日期"))”"
            writeLog(s)
        } else {
            writeLog("上传记录到 Google Drive：" + (cfg.upload.enabled ? "没有设置（config-local.json 的 upload.url / token）" : "关"))
        }
        var bg = "后台识别并记录：" + (backgroundTranscribe ? "开（启动时自动打开）" : "关")
        if !backgroundTranscribe && cfg.caption.apple.backgroundTranscribe {
            bg += noBackgroundArg ? "（--nobackground）" : (recognizer == nil ? "（本机识别不可用）" : "（saveTranscript 是 false）")
        }
        writeLog(bg)
        writeLog("按幻灯片标记自动开关后台识别" + (noBackgroundArg ? "（这次不用：--nobackground）" : "") + "：开始 "
                 + cfg.caption.apple.transcribeStart.joined(separator: "、") + "；结束 " + cfg.caption.apple.transcribeStop.joined(separator: "、")
                 + "（结束页后 \(Int(cfg.caption.apple.transcribeStopDelay)) 秒关闭）")
        writeLog("本机识别补标点：" + (cfg.caption.apple.autoPunctuation == "off" ? "关" :
                 "\(cfg.caption.apple.autoPunctuation == "all" ? "普通话和英语" : "普通话")，停顿 \(cfg.caption.apple.pauseComma) 秒补逗号、\(cfg.caption.apple.pausePeriod) 秒补句号"))
        writeLog("字幕左右留白 \(cfg.caption.marginPercent)%；" + (cfg.obs.enabled ? "OBS 字幕页 http://127.0.0.1:\(cfg.obs.port)/caption（\(cfg.obs.visibility == "auto" ? "字幕时段内一直显示" : "跟投影字幕条一起显示/隐藏")）" : "OBS 字幕叠加已关闭"))
        writeLog(cfg.glossary.enabled
                 ? "术语表：\(cfg.glossary.files.joined(separator: "、"))；读音纠正 \(cfg.glossary.fuzzy)（\(cfg.glossary.fuzzyMinLength) 字以上）；今日术语文件 \(rulePatternsTerms())"
                 : "术语表：已关闭")
        writeLog("幻灯片预览：" + (cfg.preview.enabled
            ? (deckMode ? "\(deckApp?.name ?? "") 放映中、PDF 准备好以后" : "投影上是 PDF 时") + "显示在本机屏幕 \(cfg.preview.position)（宽 \(Int(cfg.preview.widthPercent))%，最高 \(Int(cfg.preview.heightPercent))%）"
              + (previewScreen().map { "，\(screenLabel($0))" } ?? "")
            : "关（preview.enabled）"))
        for line in hotkeyReport { writeLog("快捷键 " + line) }
        writeLog(obsSummary)
        for p in problems { writeLog("⚠️ " + p) }
    }
}
