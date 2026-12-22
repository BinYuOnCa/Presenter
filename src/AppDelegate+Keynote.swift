import Cocoa
import UniformTypeIdentifiers

extension AppDelegate {

    // MARK: Keynote 模式（--keynote）
    //
    // 投影上是 Keynote 的“播放 › 在窗口中播放幻灯片”（一定要勾上：Keynote 的全屏放映会占住两块屏，焦点一离开就退出放映）。
    // Presenter 用 AppleScript 打开文件、开始/停止放映、翻页、读页号、导出预览 PDF；
    // 用“辅助功能”权限把放映窗口设成全屏（没有权限时提示操作员点绿色按钮）。实验记录见 tools/keynote-spike/README.md。
    // 和 Slides 模式共用的部分（字幕条、黑屏、预览、快捷键分派）在 AppDelegate+Deck.swift

    /// 要打开的文件：启动参数 --keynote 文件 优先，其次 keynote.file；都没有 = 控制 Keynote 最前面的文件
    var keynoteTargetFile: String? {
        let raw = (keynoteFileArg ?? cfg.keynote.file).trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        return expandPath(raw, base: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? baseDir).path
    }

    /// 启动时：打开文件（或接管 Keynote 最前面的文件）。不自动开始放映：操作员按 ⌃⌥F
    func startKeynote() {
        keynote = KeynoteRemote()
        cleanDeckCache()
        writeLog("Keynote 模式：" + (keynoteTargetFile.map { "打开 \($0)" } ?? "没指定文件，控制 Keynote 最前面的文件"))
        if keynoteTargetFile == nil && keynote?.isRunning != true {
            writeLog("Keynote：还没开；在 Keynote 里打开要放的文件后自动接管")
            return
        }
        keynoteAttach(why: "启动", mayStop: false)
    }

    /// 打开文件 / 接管最前面的文件。mayStop：Keynote 正在放映时可不可以停掉它（启动时不可以：⌃⌥⇧R 重新启动不能打断放映）
    func keynoteAttach(why: String, mayStop: Bool, path: String? = nil) {
        guard let k = keynote, !keynoteAttaching else { return }
        var file = path ?? keynoteTargetFile
        if let f = file, !FileManager.default.fileExists(atPath: f) {
            // 没写扩展名（Finder 默认不显示 .key）：只有一个同名文件就用它，有好几个要写清楚
            let found = (f as NSString).pathExtension.isEmpty
                ? ["key", "pptx", "ppt"].map { f + "." + $0 }.filter { FileManager.default.fileExists(atPath: $0) } : []
            if found.count == 1 {
                writeLog("Keynote：\(f) 没写扩展名，用 \((found[0] as NSString).lastPathComponent)")
                file = found[0]
            } else {
                let names = found.map { ($0 as NSString).lastPathComponent }.joined(separator: "、")
                let msg = found.isEmpty ? "找不到文件 \(f)" : "\((f as NSString).lastPathComponent) 有好几个：\(names)，要写上扩展名"
                writeLog("⚠️ Keynote：\(msg)（\(why)）")
                keynoteProblem = msg
                infoHUD.show(found.isEmpty
                    ? "⚠️ 找不到要放的文件：\n\(f)\n检查 keynote.file（config-local.json），或用菜单“打开 Keynote 文件…”"
                    : "⚠️ 同名的文件有好几个：\(names)\n文件名要写上扩展名，或用菜单“打开 Keynote 文件…”", on: builtInScreen(), seconds: 8)
                return
            }
        }
        keynoteAttaching = true
        keynoteStatus = nil
        let done: (Result<String, KeynoteError>) -> Void = { [weak self] r in
            guard let self = self else { return }
            self.keynoteAttaching = false
            switch r {
            case .success(let note):
                self.keynoteProblem = ""
                writeLog("Keynote：控制“\(k.docName ?? "?")”" + (note.isEmpty || file == nil ? "" : "（\(note)）"))
                if k.attachedOther, let f = file {
                    let want = (f as NSString).lastPathComponent
                    self.warnHUD.show("⚠️ Keynote 正在放映“\(k.docName ?? "?")”，不是 \(want)\n先控制正在放的（没打断放映）\n要换成 \(want)：菜单 › 打开 Keynote 文件…（会停止放映）", on: self.builtInScreen(), seconds: 10)
                }
                self.keynotePoll()
            case .failure(let e):
                // 没指定文件时每 3 秒自动试一次：一样的错误只写一次日志
                if file != nil || e.text != self.keynoteProblem {
                    writeLog("⚠️ Keynote：" + (file == nil ? "找不到可以控制的文件" : "打开文件失败") + "（\(why)）：\(e.text)（\(e.code)）")
                }
                self.keynoteProblem = e.text
                if file != nil || e.code == -1743 {
                    self.infoHUD.show("⚠️ Keynote 没能打开文件：\(e.text)\n菜单 › 打开 Keynote 文件… 再试", on: self.builtInScreen(), seconds: 8)
                }
            }
        }
        if let f = file {
            writeLog("Keynote：打开 \(f)（\(why)" + (mayStop ? "" : "；正在放映的不打断") + "）")
            k.open(f, mayStop: mayStop, done)
            // 第八轮 16:19 有一次 30 秒没回音，操作员看不到发生了什么：8 秒还没打开就提示
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self = self, self.keynoteAttaching else { return }
                writeLog("Keynote：8 秒了还没打开 \((f as NSString).lastPathComponent)，继续等（最多 2 分钟）")
                self.infoHUD.show("Keynote 还在打开 \((f as NSString).lastPathComponent)…\nPPTX 第一次转换要久一点；Keynote 弹着对话框的话，先在 Keynote 里点掉", on: self.builtInScreen(), seconds: 8)
            }
        } else {
            k.attachFront(done)
        }
    }

    /// 每秒一次（翻页后 0.3、1.5 秒也问）：在不在放映、第几页、有没有全屏；没指定文件时等操作员在 Keynote 里打开文件
    func keynotePoll() {
        guard keynoteMode, let k = keynote, !keynoteAsking, !keynoteAttaching else { return }
        guard k.isRunning else {
            if keynoteStatus != nil || keynoteProblem.isEmpty {
                writeLog("⚠️ Keynote：Keynote 没开（或退出了）")
                keynoteProblem = "Keynote 没开"
            }
            keynoteStatus = nil
            deckPageChanged(nil)
            return
        }
        if k.docName == nil {
            // 没指定文件：Keynote 开着就接管最前面的文件（3 秒试一次）；指定了文件但没打开：等菜单重试，不自动反复打开
            if keynoteTargetFile == nil && tickCount % 60 == 0 { keynoteAttach(why: "自动", mayStop: false) }
            return
        }
        keynoteAsking = true
        k.status { [weak self] r in
            guard let self = self else { return }
            self.keynoteAsking = false
            switch r {
            case .success(let st):
                let old = self.keynoteStatus
                self.keynoteStatus = st
                self.keynoteProblem = ""
                if old == nil {
                    let sk = st.total - st.shownTotal
                    writeLog("Keynote：“\(k.docName ?? "?")”共 \(st.total) 页" + (sk > 0 ? "（跳过 \(sk) 页）" : "")
                             + (st.playing ? "，正在放映" : "，没在放映") + (st.modified ? "，改过没存" : ""))
                } else if old!.playing != st.playing {
                    writeLog("Keynote：" + (st.playing ? "开始放映" + (st.slide > 0 ? "（第 \(st.slide) 张）" : "") : "停止放映"))
                }
                if st.playing != (old?.playing ?? false) {
                    self.keynoteNotFullSince = nil
                    self.keynoteNotFullWarned = false
                    if !st.playing, old != nil, self.deckPDF == nil || self.deckPDF?.pageCount != st.shownTotal {
                        self.keynoteExportIfIdle(why: "停止放映后")
                    }
                }
                self.deckPreviewCheck()
                self.keynoteCheckFullscreen(st)
                self.deckPageChanged(st.playing ? st.shownIndex.map { (index: $0, total: st.shownTotal) } : nil)
            case .failure(let e):
                if e.text != self.keynoteProblem {
                    writeLog("⚠️ Keynote：问不到状态：\(e.text)（\(e.code)）")
                    self.keynoteProblem = e.text
                }
                self.keynoteStatus = nil
                if e.code == 1003 && self.keynoteTargetFile == nil { k.forget() }   // 文件关掉了：换接管最前面的文件
                self.deckPageChanged(nil)
            }
        }
    }

    /// 放映中、投影屏上没有铺满的 Keynote 窗口超过 5 秒 → 提醒一次（菜单栏图标一直显示警告）
    func keynoteCheckFullscreen(_ st: KeynoteStatus) {
        guard st.playing, let screen = targetScreen(), let k = keynote else {
            keynoteNotFullSince = nil
            return
        }
        if k.coversScreen(screen) {
            if keynoteNotFullWarned { writeLog("Keynote：放映已全屏在投影屏上") }
            keynoteNotFullSince = nil
            keynoteNotFullWarned = false
            return
        }
        let since = keynoteNotFullSince ?? Date()
        keynoteNotFullSince = since
        guard !keynoteNotFullWarned, !keynoteFullscreening, Date().timeIntervalSince(since) >= 5 else { return }
        keynoteNotFullWarned = true
        writeLog("⚠️ Keynote：放映 5 秒了，投影屏上还没有全屏的放映窗口")
        let key = hotkeyLabels[.slidesFullscreen].map { "按 \($0) 移到投影屏并全屏，或" } ?? ""
        warnHUD.show("⚠️ Keynote 的放映没有全屏在投影屏上\n\(key)点一下放映窗口左上角的绿色按钮", on: builtInScreen(), seconds: 8)
    }

    // MARK: 快捷键

    /// Keynote 模式的翻页、全屏快捷键（AppDelegate+Deck.swift 的 runInDeckMode 分派过来）
    func keynoteHotkey(_ action: HotAction) {
        switch action {
        case .next: keynoteTurn(.next, "下一页")
        case .prev: keynoteTurn(.prev, "上一页")
        case .first: keynoteTurn(.first, "回到第一页")
        case .last: keynoteTurn(.last, "到最后一页")
        case .slidesFullscreen: keynoteFullscreen(why: "快捷键", announce: true)
        default: break
        }
    }

    /// 翻页送给 Keynote；送不到时在内建屏提示（直播中要马上知道）
    func keynoteTurn(_ t: KeynoteRemote.Turn, _ label: String) {
        guard let k = keynote, k.docName != nil else {
            infoHUD.show("⚠️ \(label)：还没连上 Keynote 的文件（\(keynote?.state ?? "")）", on: builtInScreen(), seconds: 5)
            return
        }
        if k.exporting {
            infoHUD.show("正在生成预览 PDF：\(label)要等它完成（几秒）", on: builtInScreen(), seconds: 3)
        }
        k.turn(t) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success:
                // 预览马上跟上；换页效果播完页号才变，1.5 秒后再问一次
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.keynotePoll() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.keynotePoll() }
            case .failure(let e):
                writeLog("⚠️ Keynote：\(label)失败：\(e.text)（\(e.code)）")
                if e.code == 1004 {
                    let key = self.hotkeyLabels[.slidesFullscreen].map { "按 \($0) " } ?? "用菜单"
                    self.infoHUD.show("Keynote 没在放映：\(key)开始放映", on: self.builtInScreen(), seconds: 5)
                } else {
                    self.infoHUD.show("⚠️ \(label)没有送到 Keynote：\(e.text)", on: self.builtInScreen(), seconds: 6)
                }
            }
        }
    }

    // MARK: 开始放映、移到投影屏、全屏

    /// ⌃⌥F：没在放映就开始放映（第一次从第一页，停过以后接着停下的那页；KeynoteRemote.start）；放映窗口移到投影屏并全屏（已经全屏在投影屏上的不动）。
    /// announce：按快捷键、点菜单时在内建屏提示结果（失败、要人动手时总是提示）
    func keynoteFullscreen(why: String, announce: Bool) {
        guard let k = keynote, k.docName != nil else {
            infoHUD.show("⚠️ 还没连上 Keynote 的文件：\(keynote?.state ?? "")\n菜单 › 打开 Keynote 文件…", on: builtInScreen(), seconds: 6)
            return
        }
        guard !keynoteFullscreening else { return }
        keynoteFullscreening = true
        let screen = targetScreen()
        writeLog("Keynote：开始放映" + (screen == nil ? "（没有投影屏，不移动）" : "并移到投影屏全屏") + "（\(why)）")
        if k.exporting { infoHUD.show("正在生成预览 PDF，完成后马上开始放映…", on: builtInScreen(), seconds: 3) }
        k.start { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .failure(let e):
                self.keynoteFullscreening = false
                writeLog("⚠️ Keynote：没能开始放映：\(e.text)（\(e.code)）")
                self.infoHUD.show("⚠️ Keynote 没能开始放映：\(e.text)", on: self.builtInScreen(), seconds: 6)
            case .success(let msg):
                writeLog("Keynote：\(msg)")
                guard let s = screen else {
                    self.keynoteFullscreening = false
                    if announce { self.infoHUD.show("Keynote：\(msg)\n没检测到投影屏（要“扩展”模式，不要镜像）：放映窗口没有移动", on: self.builtInScreen(), seconds: 5) }
                    return
                }
                // 刚开始放映：等放映窗口出现
                let wait = msg == "已经在放映" ? 0.0 : 1.2
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.keynotePlace(on: s, announce: announce) }
            }
        }
    }

    private func keynotePlace(on screen: NSScreen, announce: Bool) {
        guard let k = keynote else { keynoteFullscreening = false; return }
        if k.coversScreen(screen) {
            keynoteFullscreening = false
            writeLog("Keynote：已经在投影屏上全屏，不动")
            if announce { infoHUD.show("Keynote 已经在投影屏上全屏放映", on: builtInScreen(), seconds: 3) }
            return
        }
        k.moveToScreen(screen) { [weak self] r in
            guard let self = self else { return }
            if case .failure(let e) = r {
                self.keynoteFullscreening = false
                writeLog("⚠️ Keynote：放映窗口没能移到投影屏：\(e.text)（\(e.code)）")
                self.infoHUD.show("⚠️ 放映窗口没能移到投影屏：\(e.text)\n把窗口拖到投影屏，点绿色按钮全屏", on: self.builtInScreen(), seconds: 8)
                return
            }
            guard accessibilityTrusted(prompt: !self.keynoteAXPrompted) else {
                self.keynoteAXPrompted = true
                self.keynoteFullscreening = false
                writeLog("Keynote：放映窗口已移到投影屏；没有“辅助功能”权限，不能自动全屏")
                self.infoHUD.show("放映窗口已移到投影屏，但不能自动全屏（Presenter 没有“辅助功能”权限）：\n"
                                  + "请点一下放映窗口左上角的绿色按钮。\n"
                                  + "想自动全屏：系统设置 › 隐私与安全性 › 辅助功能 › 打开 Presenter", on: self.builtInScreen(), seconds: 10)
                return
            }
            // 等窗口移好
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                k.fullScreen(on: screen) { [weak self] r in
                    guard let self = self else { return }
                    switch r {
                    case .failure(let e):
                        self.keynoteFullscreening = false
                        writeLog("⚠️ Keynote：没能自动全屏：\(e.text)")
                        self.infoHUD.show("⚠️ 没能自动全屏：\(e.text)\n请点一下放映窗口左上角的绿色按钮", on: self.builtInScreen(), seconds: 8)
                    case .success(let msg):
                        writeLog("Keynote：\(msg)")
                        // 全屏动画约 1 秒：2 秒后确认
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                            guard let self = self else { return }
                            self.keynoteFullscreening = false
                            let ok = k.coversScreen(screen)
                            writeLog(ok ? "Keynote：✅ 放映已全屏在投影屏上" : "⚠️ Keynote：设了全屏，但投影屏上没看到铺满的放映窗口")
                            if ok && announce {
                                self.infoHUD.show("✅ Keynote 已在投影屏上全屏放映\n焦点现在在 Keynote：要操作 OBS 先点一下 OBS", on: self.builtInScreen(), seconds: 4)
                            } else if !ok {
                                self.infoHUD.show("⚠️ 投影屏上没看到全屏的放映窗口\n请点一下放映窗口左上角的绿色按钮", on: self.builtInScreen(), seconds: 8)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 状态

    var keynoteWarning: Bool {
        guard keynoteMode else { return false }
        if keynoteStatus == nil { return true }
        if let since = keynoteNotFullSince, Date().timeIntervalSince(since) >= 5 { return true }
        return false
    }

    /// 菜单、启动提示里的一行
    func keynoteStatusText() -> String {
        guard let k = keynote else { return "Keynote：还没启动" }
        if keynoteAttaching { return "Keynote：正在打开文件…（PPTX 要先转换，几秒到几十秒）" }
        guard let st = keynoteStatus else { return "Keynote：⚠️ " + (keynoteProblem.isEmpty ? k.state : keynoteProblem) }
        var t = "Keynote：✅ “\(k.docName ?? "?")”"
        if st.playing {
            t += "，放映中第 \(st.shownIndex.map(String.init) ?? "?")/\(st.shownTotal) 页"
            if let s = targetScreen() { t += k.coversScreen(s) ? "（投影屏全屏）" : "（⚠️ 投影屏上没有全屏）" }
        } else {
            t += "，共 \(st.shownTotal) 页，没在放映" + (hotkeyLabels[.slidesFullscreen].map { "（\($0) 开始）" } ?? "")
        }
        if st.modified { t += "，改过没存" }
        return t
    }

    func keynoteAccessText() -> String {
        return accessibilityTrusted(prompt: false)
            ? "自动全屏：✅ 有“辅助功能”权限"
            : "自动全屏：⚠️ 没有“辅助功能”权限（要点放映窗口的绿色按钮）：系统设置 › 隐私与安全性 › 辅助功能 › 打开 Presenter"
    }

    func logKeynoteSummary() {
        let c = cfg.keynote
        writeLog("Keynote 模式：文件 " + (keynoteTargetFile ?? "没指定（控制 Keynote 最前面的文件）")
                 + (keynoteFileArg != nil ? "（--keynote）" : "")
                 + "；\(keynoteAccessText())"
                 + "；字幕条高 \(Int(deckStripPercent))%（启动时隐藏）；字幕记录 \(c.transcriptName).txt"
                 + "；内建屏预览" + (cfg.preview.enabled ? "（导出的 PDF 存在 slides-cache/）" : "已关闭（preview.enabled）"))
    }

    // MARK: 菜单

    func addKeynoteInfoMenu(_ menu: NSMenu) {
        addInfo(menu, "Keynote 模式" + (testMode ? "（测试）" : "") + "：没有时间表，不会自动切换画面或退出")
        addInfo(menu, keynoteStatusText())
        if let f = keynote?.filePath { addInfo(menu, "文件：" + (f.count > 90 ? "…" + String(f.suffix(90)) : f)) }
        if keynote?.attachedOther == true, let f = keynoteTargetFile {
            addInfo(menu, "⚠️ 启动时 Keynote 正在放映别的文件，控制的是正在放的；要换成 \((f as NSString).lastPathComponent) 用下面“打开 Keynote 文件…”")
        }
        addInfo(menu, keynoteAccessText())
        if cfg.preview.enabled { addInfo(menu, deckPreviewStatusText()) }
    }

    func addKeynoteActionMenu(_ menu: NSMenu) {
        addAction(menu, .slidesFullscreen, "开始放映（第一次从第一页，停过接着停下的那页），移到投影屏并全屏", #selector(menuKeynoteFullscreen))
        addAction(menu, .first, "回到第一页", #selector(menuKeynoteFirst))
        addAction(menu, .black, "黑屏", #selector(menuBlack), on: !blackView.isHidden)
        addAction(menu, nil, "停止放映", #selector(menuKeynoteStop))
        addAction(menu, nil, "打开 Keynote 文件…（换一个文件）", #selector(menuKeynoteOpenFile))
        if cfg.preview.enabled {
            addAction(menu, .preview, "幻灯片预览（本机屏幕角落：上一页 / 投影中 / 下一页）", #selector(menuPreviewToggle), on: previewOn)
            addAction(menu, nil, "重新生成预览（Keynote 里改过以后）", #selector(menuDeckPreviewRefresh))
        }
        let keys = [hotkeyLabels[.next], hotkeyLabels[.prev]].compactMap { $0 }
        if !keys.isEmpty { addInfo(menu, "（翻页：\(keys.joined(separator: " / "))，焦点在哪个程序都可以）") }
    }

    @objc func menuKeynoteFullscreen() { keynoteFullscreen(why: "菜单", announce: true) }
    @objc func menuKeynoteFirst() { keynoteTurn(.first, "回到第一页") }

    @objc func menuKeynoteStop() {
        guard let k = keynote, k.docName != nil else {
            infoHUD.show("⚠️ 还没连上 Keynote 的文件（\(keynote?.state ?? "")）\n要停止放映：在 Keynote 的放映窗口里按 Esc", on: builtInScreen(), seconds: 5)
            return
        }
        k.stop { [weak self] r in
            switch r {
            case .success(let msg): writeLog("Keynote：\(msg)（菜单）")
            case .failure(let e):
                writeLog("⚠️ Keynote：停止放映失败：\(e.text)")
                self?.infoHUD.show("⚠️ 没能停止放映：\(e.text)", on: self?.builtInScreen(), seconds: 5)
            }
        }
    }

    /// 换一个文件：没改过的其他文件都关掉；正在放映时先确认（会停止放映）
    @objc func menuKeynoteOpenFile() {
        guard keynote != nil else { return }
        let p = NSOpenPanel()
        p.title = "选要在 Keynote 里放映的文件"
        p.message = "PowerPoint（.pptx）或 Keynote（.key）。Keynote 里没改过的其他文件会被关掉"
        p.allowedContentTypes = ["pptx", "ppt", "key"].compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = false
        if let f = keynote?.filePath { p.directoryURL = URL(fileURLWithPath: f).deletingLastPathComponent() }
        else { p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        if keynoteStatus?.playing == true {
            let a = NSAlert()
            a.messageText = "Keynote 正在放映"
            a.informativeText = "打开“\(url.lastPathComponent)”会停止现在的放映，并关掉没改过的其他文件。\n打开后按 \(hotkeyLabels[.slidesFullscreen] ?? "菜单里的“开始放映”") 开始放映。"
            a.addButton(withTitle: "停止放映并打开")
            a.addButton(withTitle: "取消")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        keynoteFileArg = url.path       // 之后 ⌃⌥⇧R 重新启动也用这个文件（restartApp 带过去）
        keynoteAttach(why: "菜单", mayStop: true, path: url.path)
    }
}
