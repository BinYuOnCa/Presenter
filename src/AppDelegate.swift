import Cocoa
import WebKit
import PDFKit
import Carbon

// MARK: - 主程序

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, WKNavigationDelegate, WKScriptMessageHandler {

    // 启动参数
    var baseDir = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    var testMode = false
    var testCountdown: TimeInterval?
    var testPDFTime: TimeInterval?
    var atArg: HMSTime?
    var dirArg: String?
    var dateOverride: Date?
    var timeOffset: TimeInterval = 0   // --at 模拟时间用
    var holdArg: (index: Int, until: Date)?   // --hold：重新启动前的延长（菜单“重新启动”自动带上）

    // 设置
    var cfg = PresenterConfig()
    var problems: [String] = []
    var validEvents: [ValidEvent] = []
    var rules: [String: NSRegularExpression] = [:]
    var rulePatterns: [String: String] = [:]
    var fallbackRules: [String: NSRegularExpression] = [:]   // 今天不是星期天时：接下来那个星期天日期的规则
    var fallbackTermsRule: NSRegularExpression?
    var fallbackDate: String?

    // 状态
    var timeline: [TimelineEvent] = []
    var currentScene: Scene = .waiting
    var sceneIndex = -1
    var manual: Scene?
    var manualIndex = -1
    var holdIndex = -1          // 被延长的时间表项
    var holdUntil: Date?        // 延长到什么时候
    var applied = false
    var lateLaunch = false
    var quitPending = false
    var tickCount = 0
    var timer: Timer?
    var activity: NSObjectProtocol?

    // PDF
    let scanQueue = DispatchQueue(label: "local.presenter.scan")
    var scan = PDFScan()
    var scanInFlight = false
    var docCache: [String: CachedDoc] = [:]
    var badFiles = Set<String>()
    var pdfShownKey: String?
    var lastPages: [String: (index: Int, at: Date)] = [:]   // 关闭 PDF 时停在第几页（手动重新打开时回到这页）
    // 每页的标题和识别标记（后台读出）
    var slideInfo: [String: SlideInfo] = [:]
    var slideBusy = Set<String>()
    var slideWant: Bool?                // 按标记，上次应不应该识别（变了才动作）
    var slideStopAt: Date?              // 翻到“结束”页后，到这个时间才停
    var slideRange: (key: String, start: Int, end: Int)?   // 现在在哪一段识别范围里（往回翻到它前面时照样识别）
    var slideBackPage: Int?
    // 停在第几页（存到 page-state.json；Presenter 重开后回到这一页）
    var savedPages: [String: [String: Any]] = [:]
    var resumeTried = Set<String>()

    // 界面
    var panel: StagePanel!
    var container: StageContainer!
    var webView: WKWebView!
    var pdfView: PDFView!
    var blackView: NSView!
    var statusItem: NSStatusItem!
    var lastTitle = ""
    var noScreenWarn = false

    // 舞台页（欢迎页/时钟/倒计时）
    var pageLoaded = false
    var stageMode = "welcome"
    var stageTarget: Date?

    // 实时翻译
    var sourceView: WKWebView!          // 翻译网页（在其他画面后面运行）
    var captionView: WKWebView!         // 字幕条
    var captionSetupWindow: NSWindow?
    var captionToday = false
    var captionForced: Bool?            // --caption / --nocaption
    var captionOverride: Bool?          // 菜单/快捷键手动开关；nil = 自动
    var captionOverrideBase = false     // 手动开关时“自动”应该是什么状态；自动状态变了就恢复自动
    var captionMode = "text"
    var captionFrom: HMSTime?
    var captionTo: HMSTime?
    var captionVisible = false
    var captionPageLoaded = false
    let captionFeed = CaptionFeed()             // 滚动字幕的文字（投影和 OBS 共用）
    let kaleoMerger = SnapshotMerger()
    var projectorSent = (e: 0, a: 0, b: 0)      // 投影字幕条已经收到的进度
    var captionPushPending = false
    var captionServer: CaptionServer?
    var obsHidden = false               // ⌃⌥C：OBS 字幕手动关闭（只管直播画面，投影字幕条照旧）
    var obsLastPoll: Date?
    var sourceRequested = false
    var sourceState = "未载入"
    var sourceRetryAt: Date?
    var sourceOnTop = false
    var captionText = ""
    var captionTextAt: Date?
    var captionPath: String?
    var captionActivity = Date()
    var captionSource = "kaleo"         // kaleo | apple
    var captionSourceArg: String?       // --apple / --kaleo
    var inputArg: String?               // --input "设备名"（"" = 系统默认输入）
    var channelArg: Int?                // --channel 0/1/2
    var langArg: String?                // --lang zh / en
    var recognizer: LiveRecognizer?
    var appleLanguage = "zh-CN"
    var appleDisplay = "both"
    var appleOriginal = ""
    var appleTranslation = ""
    var appleStatus = "未启动"

    // 快捷键
    let hotKeys = HotKeyCenter()
    var hotkeyActions: [UInt32: HotAction] = [:]
    var hotkeyLabels: [HotAction: String] = [:]
    var hotkeyReport: [String] = []
    var hotkeyProblems = 0
    var obsSummary = ""

    // 提示框
    let infoHUD = HUD(background: NSColor(white: 0.08, alpha: 0.92), fontSize: 15)
    let warnHUD = HUD(background: NSColor(calibratedRed: 0.78, green: 0.33, blue: 0.0, alpha: 0.96), fontSize: 17)
    var launchHUDShown = false

    // 内建屏角落的幻灯片预览（⌃⌥V 显示/隐藏）
    let slidePreview = SlidePreview()
    var previewOn = true
    var previewKey = ""

    // 重新启动（菜单，或连按两下 ⌃⌥⇧R）
    var restartArmedUntil: Date?
    var restarting = false

    // 磁盘剩余空间（提醒框放低一点，不和延长提醒重叠）
    let diskWarnHUD = HUD(background: NSColor(calibratedRed: 0.78, green: 0.33, blue: 0.0, alpha: 0.96), fontSize: 17, topOffset: 170)
    let diskCriticalHUD = HUD(background: NSColor(calibratedRed: 0.75, green: 0.05, blue: 0.05, alpha: 0.97), fontSize: 19, topOffset: 170)
    var diskLevel = 0                   // 0 正常；1 偏低（< warnGB）；2 严重（< criticalGB）
    var diskFreeGB: Double?
    var lastDiskCheck = Date.distantPast
    var lastDiskHUD = Date.distantPast
    var recordingFolderGB: Double?
    var recordingSizeBusy = false

    // Google Drive
    let gdriveQueue = DispatchQueue(label: "local.presenter.gdrive")
    var noGDrive = false
    var gdriveExe: URL?
    var gdriveRemote = "gdrive"         // rclone 远程名字；用服务账号时是 ":drive"
    var gdriveExtraArgs: [String] = []  // 用服务账号时的 rclone 参数
    var gdriveReady = false
    var gdriveSetupProblem: String?
    var gdriveBusyKeys = Set<String>()
    var gdrivePending: (keys: Set<String>, force: Bool, reason: String, announce: Bool)?
    var gdriveStatus: [String: String] = [:]
    var gdriveRecords: [String: GDriveRecord] = [:]
    var gdriveWaitUntil: [String: Date] = [:]
    var gdriveRechecked = Set<Int>()
    var termsFetchBusy = false
    var glossaryLocalFetchBusy = false

    // 术语表 / 整句翻译 / 字幕记录
    var glossary: CaptionGlossary?
    var glossaryStamp = ""
    var glossaryLoaded = false
    var glossaryInfo = "术语表：未载入"
    var glossaryProblems: [String] = []
    var termsRule: NSRegularExpression?
    let textQueue = DispatchQueue(label: "local.presenter.pdftext")
    var pdfTexts: [String: (url: URL, mod: Date?, text: String)] = [:]
    var pdfTextBusy = Set<String>()
    var sentenceMode = true
    var highFidelity = true
    var transcriptHeaderPending = false
    var recognizerStartWhy = ""         // 这次为什么开始识别（写进字幕记录的开头行）
    var transcriptSegmentURL: URL?      // 这段识别写到哪个字幕记录文件（停止时在那里写结束行）
    var backgroundWhy = ""              // 后台识别是怎么打开的（手动 ⌃⌥M / 哪个标记页）
    var backgroundTranscribe = false    // ⌃⌥M：本机识别在后台一直运行并记录（不管字幕来源、是否显示）；启动时按设置打开
    var noBackgroundArg = false         // --nobackground：这次启动不打开后台识别
    let kaleoRecordMerger = SnapshotMerger()   // 记录用（和显示用的 kaleoMerger 分开）
    var kaleoPending = ""               // Kaleo 文字：还没写进文件的部分
    var kaleoPendingAt: Date?
    var kaleoTail = ""                  // Kaleo 网页最后几十个字（还可能改），停止时一起写进去
    var lastKaleoURL: URL?
    var transcriptRules: [TranscriptRule] = []
    var transcriptBookNames: [String: String] = [:]   // "日期|pdf1" → 书卷名（同一天固定下来，免得中途换文件）
    var lastTranscriptURL: URL?
    var hotkeyCombos: [UInt32: String] = [:]          // 快捷键编号 → ⌃⌥→ 这样的显示名
    var hotkeyDaysSeen: [String] = []                 // 这次运行中按过快捷键的日子（yyyyMMdd）
    var hotkeyDaysReported = Set<String>()

    // 重新读取设置（存盘后自动，或 ⌃⌥G）
    var fileCfg = PresenterConfig()     // 上次从设置文件读到的（加上启动参数），用来比对这次改了哪些
    var configProblems: [String] = []   // 上次读设置时发现的问题（重读时换成新的）
    var configStamp = ""                // 上次读取时设置文件的修改时间
    var configStampPending: String?     // 发现存盘了：等下一次检查确认写完
    var configFilesSeen = Set<String>() // 上次读取时有哪些设置文件

    // 上传记录到 Google Drive
    let uploadQueue = DispatchQueue(label: "local.presenter.upload")
    var uploadBusy = false
    var uploadRerun = false
    var uploadWaiters: [() -> Void] = []
    var uploadStatus = "还没上传过"
    var uploadArg = false               // --upload：不投影，只上传，传完退出
    var quitUploadDone = false
    var recordingFinished = false
    var reviewMode = false             // --review：只复查字幕记录，然后退出
    var reviewArg: String?
    var reviewBusy = false

    var pdfFolderURL: URL {
        return expandPath(cfg.pdfFolder, base: baseDir)
    }

    var extendStep: TimeInterval {
        return testMode ? 10 : cfg.extendMinutes * 60
    }

    var warnLead: TimeInterval {
        return testMode ? min(cfg.warnSeconds, 5) : cfg.warnSeconds
    }

    func appNow() -> Date {
        return Date().addingTimeInterval(timeOffset)
    }

    // MARK: 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        parseArgs()
        if let d = dirArg {
            baseDir = URL(fileURLWithPath: (d as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            let b = Bundle.main.bundleURL
            baseDir = b.pathExtension == "app" ? b.deletingLastPathComponent() : b
        }
        setupLog()
        writeLog("===== Presenter 启动" + (testMode ? "（测试模式）" : "") + " =====")
        writeLog("工作文件夹：\(baseDir.path)")

        let configProblemsFrom = problems.count
        loadConfig()
        if reviewMode {
            startReviewMode()
            return
        }
        if uploadArg {
            reviewMode = true           // 和复查一样：不投影，不统计快捷键
            startUploadMode()
            return
        }
        // 设置文件里的原样（applyEvents、validateCaption 会改 cfg）：以后重新读取设置时比对改了哪些
        var configSnapshot = cfg
        applyArgOverrides(&configSnapshot)
        applyEvents()
        compileRules()
        validateCaption()
        compileTranscriptRules()
        rememberConfig(configSnapshot, problemsFrom: configProblemsFrom)
        if let at = atArg {
            let target = dateOn(Calendar.current.startOfDay(for: Date()), at)
            timeOffset = target.timeIntervalSince(Date())
            writeLog("模拟时间：从 \(hms(target)) 开始（--at）")
        }
        computeCaptionDay()
        captionMode = cfg.caption.mode
        captionSource = captionSourceArg ?? cfg.caption.source
        applyArgOverrides(&cfg)
        appleLanguage = cfg.caption.apple.language
        appleDisplay = cfg.caption.apple.display
        sentenceMode = cfg.caption.apple.sentenceMode
        highFidelity = cfg.caption.apple.translationQuality != "fast"
        setupRecognizer()
        if captionSource == "apple" && recognizer == nil {
            problems.append("本机识别需要 macOS 26，并用 Xcode 26 编译；字幕来源已改用 Kaleo")
            captionSource = "kaleo"
        }
        // 后台识别并记录：caption.apple.backgroundTranscribe = true 时一启动就打开（默认关；--nobackground 这次不开）；
        // 当天 PDF 里有识别标记时，按幻灯片自动开关（slideTranscribeTick）
        backgroundTranscribe = cfg.caption.apple.backgroundTranscribe && !noBackgroundArg
            && recognizer != nil && cfg.caption.apple.saveTranscript
        if backgroundTranscribe { backgroundWhy = "启动时打开（backgroundTranscribe）" }
        loadSavedPages()

        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled, .latencyCritical],
            reason: "Presenter 定时投影")

        setupWindow()
        loadStage()
        setupStatusItem()

        hotKeyHandler = { [weak self] id in self?.handleHotKey(id) }
        setupHotkeys()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake(_:)),
                                                          name: NSWorkspace.didWakeNotification, object: nil)

        buildTimeline(appNow())
        if let h = holdArg, !testMode, h.index >= 0, h.index < timeline.count, h.until > appNow() {
            holdIndex = h.index
            holdUntil = h.until
            writeLog("重新启动前延长过：\(showLabel(timeline[h.index].show)) 保持到 \(hms(h.until))")
        }
        lateLaunch = !testMode && sceneForEvent(baseIndex(appNow())) == .quit
        setupGDrive()
        if gdriveReady && !lateLaunch {
            let lead = cfg.gdrive.recheckBeforeMinutes * 60 + 60
            for (j, e) in timeline.enumerated() where isPDFShow(e.show) && e.at.timeIntervalSince(appNow()) <= lead {
                gdriveRechecked.insert(j)
            }
            startGDriveFetch(pdfKeys(), force: false, reason: "启动时下载今天的 PDF", announce: true)
            startTermsFetch()
        }
        if !lateLaunch { startGlossaryLocalFetch() }
        startCaptionServer()
        logSummary()
        periodicChecks()
        if uploadReady && cfg.upload.onLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + cfg.upload.launchDelaySeconds) { [weak self] in
                self?.startUpload(reason: "启动后补传", wait: 300)
            }
        }

        let t = Timer(timeInterval: 0.05, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()

        // 启动提示：等第一次检查 PDF 文件夹完成后显示；最多等 2 秒
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.showLaunchHUD() }
    }

    /// 退出前要写完的记录（快捷键报告、Kaleo 最后几句、识别器里还没写的句子）。退出前上传时先做这一步，只做一次
    func finishRecording() {
        guard !recordingFinished else { return }
        recordingFinished = true
        applicationWillTerminateHotkeyReport()
        flushKaleo(final: true)
        stopRecognizer("Presenter 退出")
    }

    /// 退出前上传：先把记录写完，再上传（最多等 upload.quitWaitSeconds 秒），然后才真正退出
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 重新启动时不上传：直播中不要多等，重开后 launchDelaySeconds 秒会补传
        guard !quitUploadDone, !reviewMode, !restarting, uploadReady, cfg.upload.onQuit else { return .terminateNow }
        quitUploadDone = true
        finishRecording()
        let wait = cfg.upload.quitWaitSeconds
        infoHUD.show("正在上传记录到 Google Drive…（最多 \(Int(wait)) 秒，传完自动退出）", on: builtInScreen() ?? NSScreen.main, seconds: nil)
        var replied = false
        let done = {
            guard !replied else { return }
            replied = true
            writeLog("Presenter 退出")
            sender.reply(toApplicationShouldTerminate: true)
        }
        startUpload(reason: "退出前", wait: wait) { done() }
        // 保险：上传卡住了也照样退出（用 run loop 的 Timer，不用 DispatchQueue.main，原因见 startUpload）
        let guardTimer = Timer(timeInterval: wait + 10, repeats: false) { _ in
            if !replied { writeLog("⚠️ 上传超时，直接退出（没传完的下次启动时补传）") }
            done()
        }
        RunLoop.main.add(guardTimer, forMode: .common)
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        finishRecording()
        captionServer?.stop()
        hotKeys.unregisterAll()
        if let a = activity { ProcessInfo.processInfo.endActivity(a) }
        writeLog("===== Presenter 退出 =====")
    }

    // 程序已在运行时又被双击 / open：显示状态提示（新的启动参数不会生效）
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        writeLog("再次打开：程序已在运行，新的启动参数不会生效")
        var note = "要换成测试模式等其他参数，请先退出"
        if let q = hotkeyLabels[.quit] { note += "（\(q)）" }
        note += "再打开"
        showHUD(title: "Presenter 已经在运行", note: note, seconds: 8)
        return false
    }

    func parseArgs() {
        let args = Array(CommandLine.arguments.dropFirst())
        var i = 0
        func value() -> String? {
            i += 1
            return i < args.count ? args[i] : nil
        }
        while i < args.count {
            switch args[i] {
            case "--test":
                testMode = true
            case "--countdown":
                if let v = value(), let d = Double(v), d > 0 { testCountdown = d }
            case "--pdftime":
                if let v = value(), let d = Double(v), d > 0 { testPDFTime = d }
            case "--at":
                if let v = value() { atArg = parseHMS(v) }
            case "--dir":
                dirArg = value()
            case "--input":
                inputArg = value() ?? ""
            case "--channel":
                if let v = value(), let n = Int(v), n >= 0 { channelArg = n }
            case "--lang":
                if let v = value() { langArg = v.lowercased().hasPrefix("en") ? "en-US" : "zh-CN" }
            case "--upload":
                uploadArg = true
            case "--review":
                reviewMode = true
                if i + 1 < args.count, !args[i + 1].hasPrefix("--") { reviewArg = value() }
            case "--nobackground":
                noBackgroundArg = true
            case "--hold":
                // 重新启动时带来的“延长”：时间表第几项、延长到什么时候（Unix 秒）
                if let a = value(), let idx = Int(a), let b = value(), let ts = Double(b) { holdArg = (idx, Date(timeIntervalSince1970: ts)) }
            case "--apple":
                captionSourceArg = "apple"
            case "--kaleo":
                captionSourceArg = "kaleo"
            case "--caption":
                captionForced = true
            case "--nogdrive":
                noGDrive = true
            case "--nocaption":
                captionForced = false
            case "--date":
                if let v = value() {
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "en_US_POSIX")
                    f.dateFormat = "yyyyMMdd"
                    dateOverride = f.date(from: v)
                }
            default:
                break
            }
            i += 1
        }
    }

    func setupLog() {
        let url = baseDir.appendingPathComponent("presenter.log")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber, size.intValue > 2_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        logFileURL = url
    }

    /// 读一个 JSON 设置文件；没有文件返回空，格式错误记入 problems
    func readConfigFile(_ name: String) -> [String: Any]? {
        let url = baseDir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] else {
            problems.append("\(name) 格式有误，已忽略")
            writeLog("⚠️ \(name) 无法解析（检查逗号、引号），已忽略")
            return nil
        }
        return obj
    }

    /// 把 over 合并进 base（同名的子设置逐项合并，其余以 over 为准）
    func mergeConfig(_ base: [String: Any], _ over: [String: Any]) -> [String: Any] {
        var r = base
        for (k, v) in over where !k.hasPrefix("_") {
            if let b = r[k] as? [String: Any], let o = v as? [String: Any] {
                r[k] = mergeConfig(b, o)
            } else {
                r[k] = v
            }
        }
        return r
    }

    func loadConfig() {
        // config.json：放进仓库的公共设置；config-local.json：这台电脑/本教会自己的设置（不进仓库），同名项覆盖 config.json
        let pub = readConfigFile("config.json")
        let local = readConfigFile("config-local.json")
        if pub == nil { writeLog("没有找到（或无法读取）config.json，使用默认设置") }
        if local != nil { writeLog("已读取 config-local.json") }
        guard pub != nil || local != nil else { return }
        let obj = mergeConfig(pub ?? [:], local ?? [:])
        if let arr = obj["schedule"] as? [[String: Any]] {
            var specs: [EventSpec] = []
            for item in arr {
                let at = (item["at"] as? String) ?? ""
                let show = (item["show"] as? String) ?? ""
                if at.isEmpty && show.isEmpty { continue }
                specs.append(EventSpec(at: at, show: show))
            }
            cfg.events = specs
        }
        if let v = obj["pdfFolder"] as? String, !v.isEmpty { cfg.pdfFolder = v }
        if let v = obj["dateFormat"] as? String, !v.isEmpty { cfg.dateFormat = v }
        if let p = obj["pdfs"] as? [String: Any] {
            var pats: [String: String] = [:]
            for (k, v) in p where !k.hasPrefix("_") {
                if let s = v as? String, !s.isEmpty { pats[k] = s }
            }
            if !pats.isEmpty { cfg.pdfPatterns = pats }
        }
        if let v = obj["screenName"] as? String { cfg.screenName = v }
        if let names = obj["pdfNames"] as? [String: Any] {
            for (k, v) in names where !k.hasPrefix("_") {
                if let n = v as? String { pdfDisplayNames[k] = n.trimmingCharacters(in: .whitespaces) }
            }
        }
        if let e = obj["extend"] as? [String: Any] {
            if let v = e["minutes"] as? Double, v > 0 { cfg.extendMinutes = v }
            if let v = e["warnSeconds"] as? Double, v >= 0 { cfg.warnSeconds = v }
            if let v = e["warnFor"] as? [String] { cfg.warnFor = v }
        }
        if let g = obj["gdrive"] as? [String: Any] {
            if let v = g["enabled"] as? Bool { cfg.gdrive.enabled = v }
            if let v = g["rclone"] as? String { cfg.gdrive.rclone = v.trimmingCharacters(in: .whitespaces) }
            if let v = g["remote"] as? String, !v.isEmpty {
                cfg.gdrive.remote = v.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: "")
            }
            if let v = g["folderId"] as? String { cfg.gdrive.folderId = v.trimmingCharacters(in: .whitespaces) }
            if let v = g["serviceAccountFile"] as? String { cfg.gdrive.serviceAccountFile = v.trimmingCharacters(in: .whitespaces) }
            if let v = g["recheckBeforeMinutes"] as? Double, v >= 0 { cfg.gdrive.recheckBeforeMinutes = v }
            if let v = g["waitSeconds"] as? Double, v >= 0 { cfg.gdrive.waitSeconds = v }
        }
        if let c = obj["caption"] as? [String: Any] {
            if let v = c["url"] as? String { cfg.caption.url = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["when"] as? String { cfg.caption.when = v }
            if let v = c["showDuring"] as? [String] { cfg.caption.showDuring = v }
            if let v = c["from"] as? String { cfg.caption.from = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["to"] as? String { cfg.caption.to = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["heightPercent"] as? Double, v >= 5, v <= 50 { cfg.caption.heightPercent = v }
            if let v = c["lines"] as? Int, v >= 1, v <= 6 { cfg.caption.lines = v }
            if let v = c["mode"] as? String, v == "text" || v == "page" { cfg.caption.mode = v }
            if let v = c["source"] as? String, v == "kaleo" || v == "apple" { cfg.caption.source = v }
            if let a = c["apple"] as? [String: Any] {
                if let v = a["language"] as? String { cfg.caption.apple.language = v.lowercased().hasPrefix("en") ? "en-US" : "zh-CN" }
                if let v = a["translateTo"] as? String { cfg.caption.apple.translateTo = v.trimmingCharacters(in: .whitespaces) }
                if let v = a["inputDevice"] as? String { cfg.caption.apple.inputDevice = v.trimmingCharacters(in: .whitespaces) }
                if let v = a["channel"] as? Int, v >= 0, v <= 16 { cfg.caption.apple.channel = v }
                if let v = a["display"] as? String, ["both", "translation", "original"].contains(v) { cfg.caption.apple.display = v }
                if let v = a["clearAfterSeconds"] as? Double, v >= 0 { cfg.caption.apple.clearAfterSeconds = v }
                if let v = a["sentenceMode"] as? Bool { cfg.caption.apple.sentenceMode = v }
                if let v = a["sentenceMaxSeconds"] as? Double, v >= 1, v <= 30 { cfg.caption.apple.sentenceMaxSeconds = v }
                if let v = a["sentencePauseSeconds"] as? Double, v >= 0.3, v <= 10 { cfg.caption.apple.sentencePauseSeconds = v }
                if let v = a["translationQuality"] as? String { cfg.caption.apple.translationQuality = v.lowercased() == "fast" ? "fast" : "high" }
                if let v = a["saveTranscript"] as? Bool { cfg.caption.apple.saveTranscript = v }
                if let v = a["autoPunctuation"] as? String, ["zh", "all", "off"].contains(v) { cfg.caption.apple.autoPunctuation = v }
                if let v = a["pauseComma"] as? Double, v >= 0.1, v <= 3 { cfg.caption.apple.pauseComma = v }
                if let v = a["pausePeriod"] as? Double, v >= 0.2, v <= 5 { cfg.caption.apple.pausePeriod = v }
                if let v = a["backgroundTranscribe"] as? Bool { cfg.caption.apple.backgroundTranscribe = v }
                if let v = a["transcribeStart"] as? [String] { cfg.caption.apple.transcribeStart = v.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
                if let v = a["transcribeStop"] as? [String] { cfg.caption.apple.transcribeStop = v.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
                if let v = a["transcribeStopDelay"] as? Double, v >= 0, v <= 600 { cfg.caption.apple.transcribeStopDelay = v }
            }
            if let v = c["marginPercent"] as? Double, v >= 0, v <= 30 { cfg.caption.marginPercent = v }
            if let v = c["textSelector"] as? String { cfg.caption.textSelector = v.trimmingCharacters(in: .whitespaces) }
            if let v = c["color"] as? String, !v.isEmpty { cfg.caption.color = v }
            if let v = c["background"] as? String, !v.isEmpty { cfg.caption.background = v }
            if let v = c["overlay"] as? Bool { cfg.caption.overlay = v }
            if let v = c["pageZoom"] as? Double, v > 0 { cfg.caption.pageZoom = v }
            if let v = c["reloadIfStaleMinutes"] as? Double, v >= 0 { cfg.caption.reloadIfStaleMinutes = v }
        }
        if let u = obj["upload"] as? [String: Any] {
            if let v = u["enabled"] as? Bool { cfg.upload.enabled = v }
            if let v = u["url"] as? String { cfg.upload.url = v.trimmingCharacters(in: .whitespaces) }
            if let v = u["token"] as? String { cfg.upload.token = v.trimmingCharacters(in: .whitespaces) }
            if let v = u["onQuit"] as? Bool { cfg.upload.onQuit = v }
            if let v = u["onLaunch"] as? Bool { cfg.upload.onLaunch = v }
            if let v = u["quitWaitSeconds"] as? Double, v >= 5, v <= 600 { cfg.upload.quitWaitSeconds = v }
            if let v = u["launchDelaySeconds"] as? Double, v >= 0, v <= 3600 { cfg.upload.launchDelaySeconds = v }
            if let v = u["sinceDays"] as? Int, v >= 1, v <= 3650 { cfg.upload.sinceDays = v }
            if let v = u["label"] as? String { cfg.upload.label = v.trimmingCharacters(in: .whitespaces) }
        }
        if let o = obj["obs"] as? [String: Any] {
            if let v = o["enabled"] as? Bool { cfg.obs.enabled = v }
            if let v = o["port"] as? Int, v >= 1024, v <= 65535 { cfg.obs.port = v }
            if let v = o["visibility"] as? String, v == "same" || v == "auto" { cfg.obs.visibility = v }
            if let v = o["lines"] as? Int, v >= 1, v <= 6 { cfg.obs.lines = v }
            if let v = o["heightPercent"] as? Double, v >= 5, v <= 50 { cfg.obs.heightPercent = v }
            if let v = o["bottomPercent"] as? Double, v >= 0, v <= 50 { cfg.obs.bottomPercent = v }
            if let v = o["marginPercent"] as? Double, v >= 0, v <= 30 { cfg.obs.marginPercent = v }
            if let v = o["background"] as? String, !v.isEmpty { cfg.obs.background = v }
            if let v = o["color"] as? String, !v.isEmpty { cfg.obs.color = v }
        }
        if let p = obj["preview"] as? [String: Any] {
            if let v = p["enabled"] as? Bool { cfg.preview.enabled = v }
            if let v = p["position"] as? String, ["bottomLeft", "bottomRight", "topLeft", "topRight"].contains(v) { cfg.preview.position = v }
            if let v = p["widthPercent"] as? Double, v >= 8, v <= 50 { cfg.preview.widthPercent = v }
            if let v = p["heightPercent"] as? Double, v >= 20, v <= 100 { cfg.preview.heightPercent = v }
            if let v = p["showCurrent"] as? Bool { cfg.preview.showCurrent = v }
        }
        if let g = obj["glossary"] as? [String: Any] {
            if let v = g["enabled"] as? Bool { cfg.glossary.enabled = v }
            if let v = g["files"] as? [String] {
                cfg.glossary.files = v.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            if let v = g["beforeTranslation"] as? Bool { cfg.glossary.beforeTranslation = v }
            if let v = g["fuzzy"] as? String, ["today", "all", "off"].contains(v) { cfg.glossary.fuzzy = v }
            if let v = g["fuzzyMinLength"] as? Int, v >= 2, v <= 8 { cfg.glossary.fuzzyMinLength = v }
            if let v = g["pdfTerms"] as? Bool { cfg.glossary.pdfTerms = v }
            if let v = g["termsFile"] as? String, !v.isEmpty { cfg.glossary.termsFile = v }
            if let v = g["fromGoogleDrive"] as? Bool { cfg.glossary.fromGoogleDrive = v }
            if let v = g["localFromGoogleDrive"] as? Bool { cfg.glossary.localFromGoogleDrive = v }
        }
        if let t = obj["transcripts"] as? [String: Any] {
            if let v = t["files"] as? [[String: Any]] { cfg.transcriptRules = v }
            if let v = t["default"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty {
                cfg.transcriptDefault = v.trimmingCharacters(in: .whitespaces)
            }
        }
        if let v = obj["hotkeyStats"] as? Bool { cfg.hotkeyStats = v }
        if let v = obj["autoReloadConfig"] as? Bool { cfg.autoReloadConfig = v }
        if let d = obj["disk"] as? [String: Any] {
            if let v = d["warnGB"] as? Double, v >= 0 { cfg.disk.warnGB = v }
            if let v = d["criticalGB"] as? Double, v >= 0 { cfg.disk.criticalGB = v }
            if let v = d["checkSeconds"] as? Double, v >= 10 { cfg.disk.checkSeconds = v }
            if let v = d["recordingFolder"] as? String { cfg.disk.recordingFolder = v.trimmingCharacters(in: .whitespaces) }
        }
        if let v = obj["nextSundayOn"] as? [String] {
            cfg.nextSundayOn = []
            for d in v {
                if let w = parseWeekday(d), w != 1 {
                    cfg.nextSundayOn.insert(w)
                } else {
                    problems.append("nextSundayOn 里的“\(d)”不认识（写 mon … sat），已忽略")
                }
            }
        } else if let v = obj["nextSundayOn"] as? Bool, !v {
            cfg.nextSundayOn = []
        }
        if let hk = obj["hotkeys"] as? [String: Any] {
            for (k, v) in hk where !k.hasPrefix("_") {
                if let arr = v as? [String] {
                    cfg.hotkeys[k] = arr
                } else if let s = v as? String {
                    cfg.hotkeys[k] = s.isEmpty ? [] : [s]
                }
            }
        }
    }

    /// 检查时间表；有错就改用默认时间表。keepOnError（直播中重新读取设置时）：有错就什么都不改，返回 false
    @discardableResult
    func applyEvents(keepOnError: Bool = false) -> Bool {
        for k in Array(cfg.pdfPatterns.keys) where stageShows.contains(k) {
            problems.append("pdfs 里不能用“\(k)”这个名字，已忽略")
            cfg.pdfPatterns[k] = nil
        }
        var out: [ValidEvent] = []
        var err: String?
        for (i, e) in cfg.events.enumerated() {
            let n = i + 1
            guard let t = parseHMS(e.at) else {
                err = "时间表第 \(n) 项的时间“\(e.at)”格式不对（应为 HH:MM:SS）"
                break
            }
            if !stageShows.contains(e.show) && cfg.pdfPatterns[e.show] == nil {
                err = "时间表第 \(n) 项的“\(e.show)”不认识（可用 welcome、clock、countdown、quit 或 pdfs 里的名字）"
                break
            }
            if let last = out.last {
                if last.show == "quit" {
                    err = "quit 必须是时间表的最后一项"
                    break
                }
                if seconds(t) <= seconds(last.t) {
                    err = "时间表第 \(n) 项的时间没有比上一项晚"
                    break
                }
            }
            out.append(ValidEvent(t: t, show: e.show))
        }
        if err == nil {
            if out.isEmpty {
                err = "时间表是空的"
            } else if out.last?.show == "countdown" {
                err = "countdown 后面必须还有一项（倒计时到下一项开始为止）"
            }
        }
        if let e = err, keepOnError {
            problems.append(e + "，仍用原来的时间表")
            writeLog("⚠️ " + e + "，仍用原来的时间表")
            return false
        }
        if let e = err {
            problems.append(e + "，已改用默认时间表")
            writeLog("⚠️ " + e + "，已改用默认时间表")
            for (k, v) in defaultPDFPatterns where cfg.pdfPatterns[k] == nil { cfg.pdfPatterns[k] = v }
            out = defaultEventSpecs.compactMap { s in parseHMS(s.at).map { ValidEvent(t: $0, show: s.show) } }
        }
        validEvents = out
        return true
    }

    func validateCaption() {
        let known = stageShows.union(cfg.pdfPatterns.keys)
        for s in cfg.caption.showDuring where !known.contains(s) || s == "quit" {
            problems.append("caption.showDuring 里的“\(s)”不认识")
        }
        if !cfg.caption.from.isEmpty {
            if let t = parseHMS(cfg.caption.from) { captionFrom = t } else {
                problems.append("caption.from 的时间“\(cfg.caption.from)”格式不对（应为 HH:MM:SS），已忽略")
            }
        }
        if !cfg.caption.to.isEmpty {
            if let t = parseHMS(cfg.caption.to) { captionTo = t } else {
                problems.append("caption.to 的时间“\(cfg.caption.to)”格式不对（应为 HH:MM:SS），已忽略")
            }
        }
        if !["firstSunday", "sunday", "always", "never"].contains(cfg.caption.when) {
            problems.append("caption.when 只能是 firstSunday、sunday、always、never，已按 firstSunday 处理")
            cfg.caption.when = "firstSunday"
        }
    }

    /// 检查 transcripts.files（字幕记录按时段分文件），有错的项跳过
    func compileTranscriptRules() {
        transcriptRules = []
        for (i, item) in cfg.transcriptRules.enumerated() {
            let n = i + 1
            var r = TranscriptRule()
            var days: [String] = []
            if let v = item["days"] as? [String] { days = v } else if let v = item["days"] as? String { days = [v] }
            var bad: String?
            for d in days {
                if ["", "*", "all", "daily", "every"].contains(d.trimmingCharacters(in: .whitespaces).lowercased()) { r.days = []; break }
                if let w = parseWeekday(d) { r.days.insert(w) } else { bad = "days 里的“\(d)”不认识（写 sun、mon … sat）" }
            }
            let fromText = (item["from"] as? String) ?? ""
            let toText = (item["to"] as? String) ?? ""
            let name = ((item["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            if let f = parseHMS(fromText) { r.from = f } else { bad = bad ?? "from 的时间“\(fromText)”格式不对（应为 HH:MM）" }
            if let t = parseHMS(toText) { r.to = t } else { bad = bad ?? "to 的时间“\(toText)”格式不对（应为 HH:MM）" }
            if bad == nil && seconds(r.to) <= seconds(r.from) { bad = "to 必须比 from 晚" }
            if name.isEmpty { bad = bad ?? "没有写 name" }
            let ph = try? NSRegularExpression(pattern: "\\{([A-Za-z0-9_]+)\\}", options: [])
            let ns = name as NSString
            for m in ph?.matches(in: name, options: [], range: NSRange(location: 0, length: ns.length)) ?? [] {
                let k = ns.substring(with: m.range(at: 1))
                if k != "date" && k != "hour" && cfg.pdfPatterns[k] == nil {
                    bad = bad ?? "name 里的 {\(k)} 不认识（可用 {date}、{hour} 或 pdfs 里的名字）"
                }
            }
            if let b = bad {
                problems.append("transcripts.files 第 \(n) 项：\(b)，已忽略")
                writeLog("⚠️ transcripts.files 第 \(n) 项：\(b)，已忽略")
                continue
            }
            r.name = name
            let dayText = r.days.isEmpty ? "每天" : r.days.sorted().map { weekdayShort[$0 - 1] }.joined(separator: ",")
            r.text = "\(dayText) \(shortTime(dateOn(Date(), r.from)))-\(shortTime(dateOn(Date(), r.to))) → \(name).txt"
            transcriptRules.append(r)
        }
    }

    /// 今天要不要自动显示实时翻译
    func computeCaptionDay() {
        if let f = captionForced {
            captionToday = f
            return
        }
        let d = dateOverride ?? appNow()
        let c = Calendar.current.dateComponents([.weekday, .day], from: d)
        let isSunday = c.weekday == 1
        switch cfg.caption.when {
        case "always": captionToday = true
        case "never": captionToday = false
        case "sunday": captionToday = isSunday
        default: captionToday = isSunday && (c.day ?? 99) <= 7
        }
    }

    func pdfDateString() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = cfg.dateFormat
        return f.string(from: dateOverride ?? appNow())
    }

    /// 把 {date} 换成当天日期，编译成正则表达式
    func compileRules() {
        rules = [:]
        rulePatterns = [:]
        let date = NSRegularExpression.escapedPattern(for: pdfDateString())
        for (key, pattern) in cfg.pdfPatterns {
            let p = pattern.replacingOccurrences(of: "{date}", with: date)
            do {
                rules[key] = try NSRegularExpression(pattern: p, options: [])
                rulePatterns[key] = p
            } catch {
                problems.append("PDF 规则“\(key)”不是有效的正则表达式：\(pattern)")
            }
        }
        termsRule = nil
        if cfg.glossary.enabled {
            let p = cfg.glossary.termsFile.replacingOccurrences(of: "{date}", with: date)
            termsRule = try? NSRegularExpression(pattern: p, options: [.caseInsensitive])
            if termsRule == nil { problems.append("glossary.termsFile 不是有效的正则表达式：\(cfg.glossary.termsFile)") }
        }
        compileFallbackRules()
    }

    /// 今天是 nextSundayOn 里的日子（默认星期五、六）：再编译一套接下来那个星期天日期的规则，没有今天的文件时用。
    /// 星期一到四不做（离下个星期天还远，文件多半还没准备好）
    func compileFallbackRules() {
        fallbackRules = [:]
        fallbackTermsRule = nil
        fallbackDate = nil
        let cal = Calendar.current
        let today = dateOverride ?? appNow()
        let wd = cal.component(.weekday, from: today)     // 1 = 星期天 … 7 = 星期六
        guard wd != 1 else { return }
        guard cfg.nextSundayOn.contains(wd) else {
            writeLog("今天 \(weekdayShort[wd - 1]) 不在 nextSundayOn 里：只用今天日期的文件，不顺延到星期天")
            return
        }
        guard let sunday = cal.date(byAdding: .day, value: 8 - wd, to: today) else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = cfg.dateFormat
        let ds = f.string(from: sunday)
        fallbackDate = ds
        let date = NSRegularExpression.escapedPattern(for: ds)
        for (key, pattern) in cfg.pdfPatterns {
            fallbackRules[key] = try? NSRegularExpression(pattern: pattern.replacingOccurrences(of: "{date}", with: date), options: [])
        }
        if cfg.glossary.enabled {
            fallbackTermsRule = try? NSRegularExpression(pattern: cfg.glossary.termsFile.replacingOccurrences(of: "{date}", with: date),
                                                         options: [.caseInsensitive])
        }
        writeLog("今天 \(weekdayShort[wd - 1])（nextSundayOn）：没有今天日期的文件时，改用星期天 \(ds) 的文件")
    }

    var fallbackLabel: String {
        return "星期天 \(fallbackDate ?? "")"
    }

    func buildTimeline(_ now: Date) {
        if testMode {
            var t = Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970) + 1)
            timeline = []
            for e in validEvents {
                timeline.append(TimelineEvent(at: t, show: e.show))
                t = t.addingTimeInterval(testDuration(e.show))
            }
        } else {
            let day = Calendar.current.startOfDay(for: now)
            timeline = validEvents.map { TimelineEvent(at: dateOn(day, $0.t), show: $0.show) }
        }
        writeLog("时间表：" + timelineSummary(" → "))
    }

    func testDuration(_ show: String) -> TimeInterval {
        switch show {
        case "welcome": return 5
        case "clock": return 6
        case "countdown": return testCountdown ?? 10
        case "quit": return 0
        default: return testPDFTime ?? 15
        }
    }

    func timelineSummary(_ sep: String) -> String {
        return timeline.map { "\(shortTime($0.at)) \(showLabel($0.show))" }.joined(separator: sep)
    }

    /// 时间表里出现的 PDF 名称（按顺序，不重复）
    func pdfKeys() -> [String] {
        var keys: [String] = []
        for e in timeline where isPDFShow(e.show) && !keys.contains(e.show) { keys.append(e.show) }
        return keys
    }

    // MARK: 窗口

    func setupWindow() {
        let initial = NSRect(x: 0, y: 0, width: 1280, height: 720)
        panel = StagePanel(contentRect: initial, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .white
        panel.isOpaque = true
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.title = "Presenter"

        let c = StageContainer(frame: initial)
        c.wantsLayer = true
        c.layer?.backgroundColor = NSColor.white.cgColor
        c.autoresizesSubviews = false
        c.onResize = { [weak self] in self?.layoutContent() }
        panel.contentView = c
        container = c

        // 最底层：实时翻译网页。在其他画面后面运行，用来提取文字；“原网页”方式时移到字幕区显示
        let sc = WKWebViewConfiguration()
        sc.mediaTypesRequiringUserActionForPlayback = .all
        sc.applicationNameForUserAgent = "Version/17.4 Safari/605.1.15"
        let js = captionSourceJS.replacingOccurrences(of: "__SELECTOR__", with: jsString(cfg.caption.textSelector))
        sc.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        sc.userContentController.add(self, name: "presenter")
        sourceView = WKWebView(frame: c.bounds, configuration: sc)
        sourceView.navigationDelegate = self
        c.addSubview(sourceView)

        // 舞台页（欢迎页/时钟/倒计时）
        webView = WKWebView(frame: c.bounds, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = self
        c.addSubview(webView)

        // PDF
        pdfView = PDFView(frame: c.bounds)
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = false
        pdfView.displayBox = .cropBox
        pdfView.backgroundColor = .black
        pdfView.autoScales = true
        pdfView.isHidden = true
        c.addSubview(pdfView)

        // 字幕条
        captionView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        captionView.navigationDelegate = self
        if cfg.caption.background.lowercased() == "transparent" {
            // 透明背景：字直接显示在 PDF 上（需要关掉网页视图自己的白底）
            if captionView.responds(to: NSSelectorFromString("setDrawsBackground:"))
                || captionView.responds(to: NSSelectorFromString("_setDrawsBackground:")) {
                captionView.setValue(false, forKey: "drawsBackground")
            } else {
                problems.append("这台 Mac 不支持透明的字幕条背景，已改用黑色")
                cfg.caption.background = "#000000"
            }
        }
        captionView.isHidden = true
        c.addSubview(captionView)
        captionView.loadHTMLString(captionHTML, baseURL: nil)

        // 最上层：黑屏
        blackView = NSView(frame: c.bounds)
        blackView.wantsLayer = true
        blackView.layer?.backgroundColor = NSColor.black.cgColor
        blackView.isHidden = true
        c.addSubview(blackView)

        layoutContent()
    }

    /// 排版：有字幕条时，PDF/舞台页在上方，字幕条在下方
    func layoutContent() {
        guard let c = container, webView != nil, pdfView != nil, captionView != nil,
              sourceView != nil, blackView != nil else { return }
        let b = c.bounds
        let capH = captionVisible ? (b.height * CGFloat(cfg.caption.heightPercent) / 100).rounded() : 0
        let capRect = NSRect(x: 0, y: 0, width: b.width, height: capH)
        var mainRect = b
        if captionVisible && !cfg.caption.overlay {
            mainRect = NSRect(x: 0, y: capH, width: b.width, height: b.height - capH)
        }
        webView.frame = mainRect
        pdfView.frame = mainRect
        blackView.frame = b

        let pageOnTop = captionVisible && captionMode == "page" && captionSource == "kaleo"
        if pageOnTop != sourceOnTop {
            sourceOnTop = pageOnTop
            if pageOnTop {
                c.addSubview(sourceView, positioned: .below, relativeTo: blackView)
            } else {
                c.addSubview(sourceView, positioned: .below, relativeTo: webView)
            }
        }
        sourceView.frame = pageOnTop ? capRect : b
        captionView.frame = capRect
        captionView.isHidden = !(captionVisible && !pageOnTop)
        if pdfShownKey != nil {
            pdfView.autoScales = true
            pdfView.layoutDocumentView()
        }
    }

    func loadStage() {
        pageLoaded = false
        // stage-local.html（本教会自己的画面，不进仓库）优先，没有再用 stage.html
        let names = ["stage-local.html", "stage.html"]
        if let url = names.map({ baseDir.appendingPathComponent($0) })
                          .first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            writeLog("欢迎/时钟画面：\(url.lastPathComponent)")
            webView.loadFileURL(url, allowingReadAccessTo: baseDir)
        } else {
            writeLog("⚠️ 没找到 stage-local.html 或 stage.html，使用内置的简易页面")
            webView.loadHTMLString(fallbackStageHTML, baseURL: nil)
        }
    }

    func webView(_ wv: WKWebView, didFinish navigation: WKNavigation!) {
        if wv === sourceView {
            sourceState = "✅ 已载入"
            writeLog("实时翻译网页：已载入")
            applySourceMode()
        } else if wv === captionView {
            captionPageLoaded = true
            projectorSent = (e: 0, a: 0, b: 0)
            applyCaptionStyle()
            refreshCaptionDisplay()
        } else {
            pageLoaded = true
            pushStageMode()
        }
    }

    func webView(_ wv: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadError(wv, error)
    }

    func webView(_ wv: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadError(wv, error)
    }

    func handleLoadError(_ wv: WKWebView, _ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }  // 被新的载入取消，正常
        if wv === sourceView {
            sourceState = "⚠️ 载入失败：\(error.localizedDescription)"
            sourceRetryAt = appNow().addingTimeInterval(15)
            writeLog("⚠️ 实时翻译网页载入失败：\(error.localizedDescription)，15 秒后重试")
        } else if wv === captionView {
            writeLog("⚠️ 字幕条页面载入失败：\(error.localizedDescription)")
        } else {
            writeLog("⚠️ 舞台页加载失败：\(error.localizedDescription)")
        }
    }

    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        if wv === sourceView {
            loadSource("网页进程意外退出，重新载入")
        } else if wv === captionView {
            writeLog("⚠️ 字幕条进程意外退出，重新载入")
            captionPageLoaded = false
            captionView.loadHTMLString(captionHTML, baseURL: nil)
        } else {
            writeLog("⚠️ 舞台页进程意外退出，重新载入")
            loadStage()
        }
    }

    func pushStageMode() {
        guard pageLoaded else { return }
        var target: Int64 = 0
        if let t = stageTarget { target = Int64(t.timeIntervalSince1970 * 1000) }
        let offset = Int64(timeOffset * 1000)
        let js = "window.setMode && window.setMode('\(stageMode)', \(target), \(offset))"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func isBuiltIn(_ s: NSScreen) -> Bool {
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return CGDisplayIsBuiltin(n.uint32Value) != 0
    }

    func builtInScreen() -> NSScreen? {
        return NSScreen.screens.first(where: { isBuiltIn($0) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    func screenLabel(_ s: NSScreen) -> String {
        var label = "\(s.localizedName)（\(Int(s.frame.width))×\(Int(s.frame.height))"
        if isBuiltIn(s) { label += "，内建" }
        label += "）"
        return label
    }

    /// 投影屏：优先按 config 里的 screenName 匹配，否则取第一块非内建屏。
    /// 只有一块屏时不算投影屏（避免盖住 OBS）。
    func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard screens.count >= 2 else { return nil }
        let wanted = cfg.screenName.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty, let s = screens.first(where: { $0.localizedName.localizedCaseInsensitiveContains(wanted) }) {
            return s
        }
        return screens.first(where: { !isBuiltIn($0) })
    }

    func placePanel() {
        if let s = targetScreen() {
            panel.level = .screenSaver
            if panel.frame != s.frame { panel.setFrame(s.frame, display: true) }
        } else if testMode, let s = NSScreen.main ?? NSScreen.screens.first {
            // 测试且没有外接屏：在当前屏幕中间开一个小预览窗
            let f = s.visibleFrame
            let w = (f.width * 0.55).rounded()
            let h = (w * 9 / 16).rounded()
            panel.level = .floating
            panel.setFrame(NSRect(x: f.midX - w / 2, y: f.midY - h / 2, width: w, height: h), display: true)
        } else {
            panel.orderOut(nil)
            return
        }
        panel.orderFrontRegardless()
    }

    @objc func screensChanged(_ note: Notification) {
        writeLog("显示器变化：" + NSScreen.screens.map { screenLabel($0) }.joined(separator: "，"))
        if currentScene.isVisible { placePanel() } else { panel.orderOut(nil) }
        layoutContent()
        periodicChecks()
    }

    @objc func didWake(_ note: Notification) {
        writeLog("系统唤醒")
        if sourceRequested && captionSource == "kaleo" { loadSource("系统唤醒后重新载入") }
        if let r = recognizer, r.running, captionSource == "apple" || backgroundTranscribe { startRecognizer("系统唤醒后重新开始") }
        tick()
    }

    // MARK: 时间表

    /// 当前时间落在时间表第几项（-1 = 第一项之前）
    func autoIndex(_ now: Date) -> Int {
        var idx = -1
        for (i, e) in timeline.enumerated() {
            if e.at <= now { idx = i } else { break }
        }
        return idx
    }

    /// 考虑“延长”之后的当前项：延长期间停在被延长的那一项
    func baseIndex(_ now: Date) -> Int {
        var idx = autoIndex(now)
        if let u = holdUntil, now < u, idx > holdIndex { idx = holdIndex }
        return idx
    }

    /// 正在显示的是时间表第几项（手动切换时是手动对应的那项）
    func currentItemIndex(_ now: Date) -> Int {
        return manual != nil ? manualIndex : baseIndex(now)
    }

    /// 当前画面什么时候结束（考虑延长）
    func currentEnd(_ now: Date) -> Date? {
        let i = currentItemIndex(now)
        guard i >= 0, i + 1 < timeline.count else { return nil }
        var end = timeline[i + 1].at
        if let u = holdUntil, holdIndex == i, u > end { end = u }
        return end
    }

    func sceneForEvent(_ i: Int) -> Scene {
        guard i >= 0, i < timeline.count else { return .waiting }
        let e = timeline[i]
        switch e.show {
        case "welcome": return .welcome
        case "clock": return .clock
        case "countdown":
            let end = i + 1 < timeline.count ? timeline[i + 1].at : e.at.addingTimeInterval(90)
            return .countdown(end)
        case "quit": return .quit
        default: return .pdf(e.show)
        }
    }

    /// 倒计时长度：时间表里倒计时那一项到下一项的间隔（默认 90 秒）
    func countdownLength(at i: Int) -> TimeInterval {
        if i >= 0, i + 1 < timeline.count, timeline[i].show == "countdown" {
            return timeline[i + 1].at.timeIntervalSince(timeline[i].at)
        }
        if let j = timeline.indices.first(where: { timeline[$0].show == "countdown" }), j + 1 < timeline.count {
            return timeline[j + 1].at.timeIntervalSince(timeline[j].at)
        }
        return 90
    }

    func sceneFor(show: String, index k: Int, now: Date) -> Scene {
        switch show {
        case "welcome": return .welcome
        case "clock": return .clock
        case "countdown": return .countdown(now.addingTimeInterval(countdownLength(at: k)))
        case "quit": return .quit
        default: return .pdf(show)
        }
    }

    /// 手动切换对应时间表的哪一项：当前项就是它 → 当前项；否则 → 后面第一次出现它的那项；
    /// 都没有 → 当前项。手动切换在这一项结束时自动失效，恢复按时间表。
    func manualIndexFor(_ show: String, now: Date) -> Int {
        let cur = baseIndex(now)
        if cur >= 0, cur < timeline.count, timeline[cur].show == show { return cur }
        if let j = timeline.indices.first(where: { $0 > cur && timeline[$0].show == show }) { return j }
        return max(cur, 0)
    }

    func setManual(_ show: String) {
        let now = appNow()
        holdUntil = nil
        holdIndex = -1
        let k = manualIndexFor(show, now: now)
        manual = sceneFor(show: show, index: k, now: now)
        manualIndex = k
        var until = "一直保持"
        if k + 1 < timeline.count { until = "保持到 \(shortTime(timeline[k + 1].at))" }
        writeLog("手动：\(showLabel(show))（\(until)，之后恢复按时间表）")
        tick()
    }

    /// ⌃⌥P：当前时段的 PDF；不在 PDF 时段 → 下一个 PDF；都过了 → 最后一个 PDF
    func pdfNowShow() -> String? {
        let cur = baseIndex(appNow())
        if cur >= 0, cur < timeline.count, isPDFShow(timeline[cur].show) { return timeline[cur].show }
        if let j = timeline.indices.first(where: { $0 > cur && isPDFShow(timeline[$0].show) }) { return timeline[j].show }
        return timeline.last(where: { isPDFShow($0.show) })?.show
    }

    /// ⌃⌥E：当前画面延长一段时间（可连按）
    func extendCurrent() {
        let now = appNow()
        switch currentScene {
        case .countdown:
            infoHUD.show("倒计时不能延长（它按时间表结束）", on: builtInScreen(), seconds: 3)
            return
        case .waiting, .quit:
            infoHUD.show("现在没有可延长的画面", on: builtInScreen(), seconds: 3)
            return
        default:
            break
        }
        let i = currentItemIndex(now)
        guard i >= 0, let end = currentEnd(now) else {
            infoHUD.show("当前画面是时间表的最后一项，不需要延长", on: builtInScreen(), seconds: 3)
            return
        }
        let newEnd = max(end, now).addingTimeInterval(extendStep)
        holdIndex = i
        holdUntil = newEnd
        writeLog("延长：\(currentScene.label) 保持到 \(hms(newEnd))")
        warnHUD.hide()
        var msg = "已延长：\(currentScene.label) 保持到 \(hms(newEnd))"
        var tips: [String] = []
        if let e = hotkeyLabels[.extend] { tips.append("再按 \(e) 继续延长") }
        if let r = hotkeyLabels[.auto] { tips.append("取消延长：\(r)") }
        if !tips.isEmpty { msg += "\n" + tips.joined(separator: "　·　") }
        infoHUD.show(msg, on: builtInScreen(), seconds: 6)
        tick()
    }

    @objc func tick() {
        let now = appNow()
        tickCount &+= 1
        if tickCount % 40 == 0 { periodicChecks() }  // 约每 2 秒
        if tickCount % 10 == 0 {                     // 约每 0.5 秒：记下停在第几页；按幻灯片标记开关后台识别
            savePageIfChanged()
            slideTranscribeTick(now)
        }

        if let u = holdUntil, now >= u {
            holdUntil = nil
            holdIndex = -1
            writeLog("延长时间到，恢复按时间表")
        }
        let idx = baseIndex(now)
        if manual != nil, idx > manualIndex {
            manual = nil
            writeLog("手动切换到期，恢复按时间表")
        }
        // 手动倒计时结束 → 时间表里倒计时后面那一项
        if case .countdown(let t)? = manual, now >= t {
            let k = manualIndex + 1
            if k < timeline.count {
                manual = sceneFor(show: timeline[k].show, index: k, now: now)
                manualIndex = k
            } else {
                manual = nil
            }
        }

        let desired: Scene
        let desiredIndex: Int
        if let m = manual {
            desired = m
            desiredIndex = manualIndex
        } else {
            desired = sceneForEvent(idx)
            desiredIndex = idx
        }

        if !applied || desired != currentScene {
            apply(desired, index: desiredIndex)
            applied = true
        }
        updateCaptionVisibility(now)

        // PDF 时间到了但文件缺失/打不开：每 2 秒重试
        if case .pdf(let key) = currentScene, pdfShownKey == nil, tickCount % 40 == 0, !waitingForDownload(key) {
            if showPDF(key) { writeLog("\(pdfName(key))：文件已找到，开始显示") }
        }

        if tickCount % 20 == 0 {
            gdriveTick(now)
            preloadUpcoming(now)
            captionTick(now)
        }
        if tickCount % 10 == 0 { checkEndWarning(now) }
        previewTick()
        updateStatusTitle(now)
    }

    func apply(_ s: Scene, index: Int) {
        let old = currentScene
        currentScene = s
        sceneIndex = index
        writeLog("切换：\(old.label) → \(s.label)" + (manual == nil ? "" : "（手动）"))
        warnHUD.hide()
        switch s {
        case .waiting:
            closePDF()
            panel.orderOut(nil)
        case .quit:
            closePDF()
            panel.orderOut(nil)
            scheduleQuit()
        case .welcome:
            showStage("welcome", target: nil)
        case .clock:
            showStage("clock", target: nil)
        case .countdown(let t):
            showStage("countdown", target: t)
        case .pdf(let key):
            if pdfShownKey != key { closePDF() }
            // 刚启动就在 PDF 时段（例如直播中重新启动）：不等下载，先显示 PDF 文件夹里已有的（回到原来那页）；
            // 下载到新版本后 gdriveFinished 会换上，停在同一页。只有到点切换到 PDF 时才等下载
            let launching = !applied
            if gdriveBusyKeys.contains(key) && cfg.gdrive.waitSeconds > 0 && !launching {
                // 正在从 Google Drive 下载最新版：先显示前一个画面，下载完马上显示（最多等 waitSeconds 秒）
                gdriveWaitUntil[key] = appNow().addingTimeInterval(cfg.gdrive.waitSeconds)
                writeLog("\(pdfName(key))：正在从 Google Drive 下载，最多等 \(Int(cfg.gdrive.waitSeconds)) 秒")
                showFallback(forIndex: index)
            } else if !showPDF(key, restore: manual != nil) {
                writeLog("⚠️ \(pdfName(key))：找不到或打不开 PDF，先显示前一个画面，每 2 秒重试")
                showFallback(forIndex: index)
            }
        }
    }

    func showStage(_ mode: String, target: Date?) {
        closePDF()
        stageMode = mode
        stageTarget = target
        pushStageMode()
        placePanel()
    }

    /// PDF 缺失时显示的画面：前一项是时钟 → 时钟；是倒计时 → 结束语（如“敬拜马上开始!”）；其他 → 欢迎页
    func showFallback(forIndex i: Int) {
        let prev = (i >= 1 && i - 1 < timeline.count) ? timeline[i - 1].show : "welcome"
        switch prev {
        case "clock": showStage("clock", target: nil)
        case "countdown": showStage("countdown", target: appNow())
        default: showStage("welcome", target: nil)
        }
    }

    func scheduleQuit() {
        if quitPending { return }
        quitPending = true
        let delay: TimeInterval = lateLaunch ? 10 : 1
        if lateLaunch {
            writeLog("启动时今天的时间表已结束，\(Int(delay)) 秒后退出")
        } else {
            writeLog("到达退出时间，Presenter 退出")
        }
        // 用 Timer，不用 DispatchQueue.main.asyncAfter：退出前上传要等（terminateLater），
        // 在主队列 block 里调用 terminate 会把主队列一直占着，等待期间别的主队列任务都轮不到
        Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
            NSApp.terminate(nil)
        }
    }

    /// PDF 结束前在内建屏上方提醒，可以按 ⌃⌥E 延长
    func checkEndWarning(_ now: Date) {
        guard warnLead > 0, case .pdf(let key) = currentScene, warnApplies(key),
              let end = currentEnd(now) else {
            warnHUD.hide()
            return
        }
        let left = end.timeIntervalSince(now)
        guard left > 0, left <= warnLead else {
            warnHUD.hide()
            return
        }
        let j = autoIndex(end)
        let nextShow = (j >= 0 && j < timeline.count) ? timeline[j].show : "welcome"
        let action = nextShow == "quit" ? "Presenter 将退出" : "切换到\(showLabel(nextShow))"
        var lines = ["⏰ \(Int(ceil(left))) 秒后（\(hms(end))）关闭\(pdfName(key))，\(action)"]
        if let e = hotkeyLabels[.extend] {
            lines.append("需要延长请按 \(e)（每按一次 +\(durationText(extendStep))）；不操作就按时切换")
        } else {
            lines.append("需要延长：菜单栏图标 › 延长当前画面")
        }
        if holdUntil != nil, let r = hotkeyLabels[.auto] {
            lines.append("（已延长过；取消延长：\(r)）")
        }
        warnHUD.show(lines.joined(separator: "\n"), on: builtInScreen(), seconds: nil)
    }

    func warnApplies(_ key: String) -> Bool {
        if let list = cfg.warnFor { return list.contains(key) }
        return true
    }

    // MARK: PDF

    func requestScan() {
        if scanInFlight { return }
        scanInFlight = true
        let folder = pdfFolderURL
        let date = pdfDateString()
        let r = rules
        let tr = termsRule
        let fr = fallbackRules
        let ftr = fallbackTermsRule
        let base = baseDir
        let files = glossaryFileURLs()
        // 在后台线程读文件夹：第一次读“下载”时系统会弹权限请求，不会卡住画面
        scanQueue.async {
            let result = scanEverything(folder: folder, date: date, rules: r, termsRule: tr,
                                        fallbackRules: fr, fallbackTermsRule: ftr, baseDir: base, glossaryFiles: files)
            DispatchQueue.main.async {
                self.scanFinished(result)
            }
        }
    }

    func rescanNow() {
        scanFinished(scanEverything(folder: pdfFolderURL, date: pdfDateString(), rules: rules, termsRule: termsRule,
                                    fallbackRules: fallbackRules, fallbackTermsRule: fallbackTermsRule,
                                    baseDir: baseDir, glossaryFiles: glossaryFileURLs()))
    }

    func scanFinished(_ r: PDFScan) {
        let old = scan
        scan = r
        scanInFlight = false
        if r.readable != old.readable || (!old.checked && !r.readable) {
            if r.readable {
                writeLog("PDF 文件夹可以读取：\(pdfFolderURL.path)")
            } else {
                writeLog("⚠️ PDF 文件夹无法读取：\(r.error)")
            }
        }
        for key in pdfKeys() where old.matches[key] != r.matches[key] || !old.checked {
            if let u = r.matches[key] {
                writeLog("\(pdfName(key))：✅ \(u.lastPathComponent)" + (r.fallback.contains(key) ? "（没有今天的，用\(fallbackLabel)的）" : ""))
            } else if r.readable {
                writeLog("\(pdfName(key))：⚠️ 还没有符合规则的文件（\(rulePatterns[key] ?? "?")）")
            }
        }
        if r.unused != old.unused && !r.unused.isEmpty {
            writeLog("注意：含今天日期但不符合规则（不会使用）：" + r.unused.joined(separator: "、"))
        }
        // 正处在 PDF 时段但还没显示（例如程序晚开、文件刚放进来）：马上再试
        if case .pdf(let key) = currentScene, pdfShownKey == nil, !waitingForDownload(key), showPDF(key) {
            writeLog("\(pdfName(key))：文件已找到，开始显示")
        }
        // 术语表、今日术语文件改过 → 重新载入；今天的 PDF 换了 → 重新找 PDF 里的术语
        if r.glossaryStamp != glossaryStamp || !glossaryLoaded {
            let first = !glossaryLoaded
            glossaryStamp = r.glossaryStamp
            rebuildGlossary(first ? "载入" : "文件有变化，重新载入", announce: !first)
        }
        updatePDFTexts()
        updateSlideInfo()
        if !launchHUDShown { showLaunchHUD() }
    }

    func pdfURL(for key: String) -> URL? {
        if let u = scan.matches[key] { return u }
        if testMode {
            let u = baseDir.appendingPathComponent("pdf/sample.pdf")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    /// 载入 PDF（文件没变就用已载入的）
    func loadDoc(_ key: String) -> PDFDocument? {
        guard let url = pdfURL(for: key) else { return nil }
        let mod = modDate(url)
        if let c = docCache[key], c.url == url, c.mod == mod { return c.doc }
        let tag = url.path + "|" + String(mod?.timeIntervalSince1970 ?? 0)
        if badFiles.contains(tag) { return nil }
        guard let doc = PDFDocument(url: url) else {
            writeLog("⚠️ 无法打开 PDF：\(url.path)")
            badFiles.insert(tag)
            return nil
        }
        if doc.isLocked && !doc.unlock(withPassword: "") {
            writeLog("⚠️ PDF 有密码，无法打开：\(url.path)")
            badFiles.insert(tag)
            return nil
        }
        guard doc.pageCount > 0 else {
            writeLog("⚠️ PDF 没有页面：\(url.path)")
            badFiles.insert(tag)
            return nil
        }
        docCache[key] = CachedDoc(url: url, mod: mod, doc: doc)
        writeLog("已载入\(pdfName(key))：\(url.lastPathComponent)（\(doc.pageCount) 页）")
        return doc
    }

    /// 显示 PDF 第一页；restore = 手动重新打开时，回到 15 分钟内关闭时的那一页
    func showPDF(_ key: String, restore: Bool = false) -> Bool {
        guard let doc = loadDoc(key) else { return false }
        if pdfView.document !== doc { pdfView.document = doc }
        var target = 0
        var resumed = false
        if restore, let lp = lastPages[key], appNow().timeIntervalSince(lp.at) < 900 {
            target = max(0, min(lp.index, doc.pageCount - 1))
        } else if !resumeTried.contains(key) {
            // 这次启动后第一次显示这个 PDF：Presenter 重开前（3 小时内）正停在这个文件的第几页，就回到那页
            resumeTried.insert(key)
            if let p = resumePage(key, doc: doc) {
                target = p
                resumed = true
            }
        }
        if let pg = doc.page(at: target) { pdfView.go(to: pg) }
        if resumed {
            writeLog("\(pdfName(key))：Presenter 重开前停在第 \(target + 1) 页，回到这一页")
            infoHUD.show("\(pdfName(key))：回到第 \(target + 1) / \(doc.pageCount) 页（重开前停在这里）\n要从头开始：菜单 › 跳到… › 第 1 页",
                         on: builtInScreen(), seconds: 8)
        } else if target > 0 {
            writeLog("\(pdfName(key))：回到刚才的第 \(target + 1) 页")
        }
        pdfView.isHidden = false
        pdfShownKey = key
        placePanel()
        pdfView.autoScales = true
        pdfView.layoutDocumentView()
        hidePDFScrollers()
        return true
    }

    /// 关闭正在显示的 PDF
    func closePDF() {
        pdfView.isHidden = true
        guard let k = pdfShownKey else { return }
        if let d = pdfView.document, let p = pdfView.currentPage {
            lastPages[k] = (index: d.index(for: p), at: appNow())
        }
        pdfView.document = nil
        docCache[k] = nil
        pdfShownKey = nil
        writeLog("关闭\(pdfName(k))")
    }

    /// 下一项是 PDF 且 2 分钟内开始：提前载入，切换时立刻显示
    func preloadUpcoming(_ now: Date) {
        let j = currentItemIndex(now) + 1
        guard j >= 0, j < timeline.count, isPDFShow(timeline[j].show) else { return }
        guard timeline[j].at.timeIntervalSince(now) < 120 else { return }
        _ = loadDoc(timeline[j].show)
    }

    func hidePDFScrollers() {
        if let sv = pdfView.documentView?.enclosingScrollView {
            sv.hasVerticalScroller = false
            sv.hasHorizontalScroller = false
        }
    }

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

    // MARK: 实时翻译

    func shouldShowCaption(_ now: Date) -> Bool {
        guard currentScene.isVisible else { return false }
        if let o = captionOverride { return o }
        return captionAutoVisible(now)
    }

    /// 按日期、画面和时段，现在应不应该自动显示
    func captionAutoVisible(_ now: Date) -> Bool {
        return captionToday && cfg.caption.showDuring.contains(currentScene.key) && captionInWindow(now)
    }

    /// 在 caption.from ~ caption.to 时段内（测试模式的时间表是压缩的，不看时段）
    func captionInWindow(_ now: Date) -> Bool {
        if testMode { return true }
        let day = Calendar.current.startOfDay(for: now)
        if let f = captionFrom, now < dateOn(day, f) { return false }
        if let t = captionTo, now >= dateOn(day, t) { return false }
        return true
    }

    /// 下一次自动显示实时翻译的时间（画面开始时间和 from 时间取较晚的）
    func nextCaptionStart(_ now: Date) -> Date? {
        let day = Calendar.current.startOfDay(for: now)
        var start: Date?
        if cfg.caption.showDuring.contains(currentScene.key) {
            start = now
        } else {
            let idx = currentItemIndex(now)
            if let j = timeline.indices.first(where: { $0 > idx && cfg.caption.showDuring.contains(timeline[$0].show) }) {
                start = timeline[j].at
            }
        }
        guard var s = start else { return nil }
        if !testMode {
            if let f = captionFrom, dateOn(day, f) > s { s = dateOn(day, f) }
            if let t = captionTo, s >= dateOn(day, t) { return nil }
        }
        return s
    }

    /// 现在或 2 分钟内要显示实时翻译 → 需要载入网页
    func captionNeededSoon(_ now: Date) -> Bool {
        if shouldShowCaption(now) || captionOverride == true { return true }
        if captionOverride == false || !captionToday { return false }
        guard let start = nextCaptionStart(now) else { return false }
        return start.timeIntervalSince(now) < 120
    }

    func updateCaptionVisibility(_ now: Date) {
        // 手动开关只管到下一个自动开关点（例如 10:40 自动打开、画面结束自动关闭），之后恢复自动
        if captionOverride != nil && captionAutoVisible(now) != captionOverrideBase {
            captionOverride = nil
            writeLog("实时翻译：到了自动开关的时间，恢复自动")
        }
        let show = shouldShowCaption(now)
        guard show != captionVisible else { return }
        captionVisible = show
        writeLog(show ? "显示实时翻译" : "隐藏实时翻译")
        layoutContent()
        if show { applySourceMode() }
    }

    func captionTick(_ now: Date) {
        guard !recordingFinished else { return }     // 正在退出（退出前上传时）：识别已经停了，不要再打开
        let needed = captionNeededSoon(now)
        if captionSource == "apple" {
            guard let r = recognizer else { return }
            if needed || backgroundTranscribe {
                if !r.running {
                    if let retry = r.retryAt, Date() < retry { return }
                    startRecognizer(needed ? "要显示本机识别字幕" : "后台识别（\(backgroundWhy)）")
                }
                r.clearIfIdle(after: cfg.caption.apple.clearAfterSeconds)
            } else if r.running {
                stopRecognizer("现在不需要显示字幕" + (backgroundWhy.isEmpty ? "" : "，后台识别已关（\(backgroundWhy)）"))
            }
            return
        }
        // 字幕来源是 Kaleo：后台识别开着时，本机识别照样在后台运行（只记录，不显示），Kaleo 网页也一直载入
        if let r = recognizer {
            if backgroundTranscribe {
                if !r.running, r.retryAt.map({ Date() >= $0 }) ?? true { startRecognizer("后台识别（\(backgroundWhy)）") }
                r.clearIfIdle(after: cfg.caption.apple.clearAfterSeconds)
            } else if r.running {
                stopRecognizer("后台识别已关（\(backgroundWhy)）")
            }
        }
        if let at = kaleoPendingAt, now.timeIntervalSince(at) > 20 { flushKaleo() }
        guard needed || backgroundTranscribe else { return }
        if !sourceRequested {
            loadSource("开始载入")
        } else if let r = sourceRetryAt, now >= r {
            loadSource("重试")
        } else if captionVisible, captionPath != nil, cfg.caption.reloadIfStaleMinutes > 0,
                  now.timeIntervalSince(captionActivity) > cfg.caption.reloadIfStaleMinutes * 60 {
            loadSource("文字超过 \(durationText(cfg.caption.reloadIfStaleMinutes * 60)) 没有更新，重新载入")
        }
    }

    func loadSource(_ why: String) {
        sourceRequested = true
        sourceRetryAt = nil
        captionPath = nil
        captionActivity = appNow()
        guard let url = URL(string: cfg.caption.url), url.scheme == "https" || url.scheme == "http" else {
            sourceState = "⚠️ 网址无效：\(cfg.caption.url)"
            writeLog("⚠️ 实时翻译网址无效：\(cfg.caption.url)")
            return
        }
        sourceState = "载入中…"
        writeLog("实时翻译网页：\(why)（\(url.absoluteString)）")
        sourceView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "presenter", let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        if type == "text" {
            let t = (body["text"] as? String) ?? ""
            if t != captionText {
                captionText = t
                if !t.isEmpty {
                    captionTextAt = appNow()
                    captionActivity = appNow()
                }
                kaleoCaption(t)
                recordKaleo(t)
            }
        } else if type == "status" {
            let path = (body["path"] as? String) ?? ""
            if path != (captionPath ?? "") {
                captionPath = path.isEmpty ? nil : path
                let order = (body["newestFirst"] as? Bool) == true ? "新内容在顶部" : "新内容在底部"
                writeLog("实时翻译：文字区域 = \(path)（\(order)）")
            }
        }
    }

    /// Kaleo 网页的最新文字（滑动窗口）→ 接到滚动字幕后面
    func kaleoCaption(_ t: String) {
        guard captionSource == "kaleo" else { return }
        let m = kaleoMerger.merge(t)
        captionFeed.b.append(m.append)
        captionFeed.b.setTail(m.tail)
        scheduleCaptionPush()
    }

    /// 本机识别的字幕变化 → 滚动字幕（英文段落之间加空格，中文不加）
    func appleCaption(_ ev: CaptionEvent) {
        guard captionSource == "apple" else { return }
        let origEnglish = !appleLanguage.hasPrefix("zh")
        switch ev {
        case .clear:
            captionFeed.reset()
        case .committed(let s):
            captionFeed.a.append(spaced(s, after: captionFeed.a, english: origEnglish))
            captionFeed.a.setTail("")
        case .volatile(let s):
            captionFeed.a.setTail(s.isEmpty ? "" : spaced(s, after: captionFeed.a, english: origEnglish))
        case .translation(let s):
            captionFeed.b.append(spaced(s, after: captionFeed.b, english: appleTargetFor(appleLanguage).hasPrefix("en")))
        }
        scheduleCaptionPush()
    }

    func spaced(_ s: String, after st: CaptionStream, english: Bool) -> String {
        guard english, st.hasCommitted, let f = s.first, !f.isWhitespace, !",.;:!?".contains(f) else { return s }
        return " " + s
    }

    /// 字幕显示方式：single（Kaleo）| both | original | translation
    func captionModeFor(_ display: String) -> String {
        if captionSource != "apple" { return "single" }
        if appleTargetFor(appleLanguage).isEmpty || recognizer?.translationProblem != nil { return "original" }
        switch display {
        case "original": return "original"
        case "translation": return "translation"
        default: return "both"
        }
    }

    /// 字幕有变化：这一轮事件处理完后推给投影字幕条（同一轮里多次变化只推一次）
    func scheduleCaptionPush() {
        if captionPushPending { return }
        captionPushPending = true
        DispatchQueue.main.async {
            self.captionPushPending = false
            self.pushCaptionToProjector()
        }
    }

    func pushCaptionToProjector() {
        guard captionPageLoaded else { return }
        let d = captionFeed.delta(epoch: projectorSent.e, a: projectorSent.a, b: projectorSent.b,
                                  mode: captionModeFor(appleDisplay), visible: true)
        projectorSent = (e: captionFeed.epoch, a: captionFeed.a.lastId, b: captionFeed.b.lastId)
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: []),
              let json = String(data: data, encoding: .utf8) else { return }
        captionView.evaluateJavaScript("window.capApply && window.capApply(\(json))", completionHandler: nil)
    }

    /// 把当前字幕来源的文字显示到字幕条
    func refreshCaptionDisplay() {
        scheduleCaptionPush()
    }

    // MARK: OBS 字幕叠加

    func startCaptionServer() {
        guard cfg.obs.enabled, captionServer == nil else { return }
        let server = CaptionServer(port: UInt16(cfg.obs.port))
        server.handler = { [weak self] path, query in
            guard let self = self else { return (status: 404, type: "text/plain", body: Data()) }
            return self.handleOBSRequest(path, query)
        }
        captionServer = server
        server.start()
    }

    func handleOBSRequest(_ path: String, _ q: [String: String]) -> (status: Int, type: String, body: Data) {
        switch path {
        case "/", "/caption", "/caption.html":
            return (status: 200, type: "text/html; charset=utf-8", body: Data(obsCaptionHTML(cfg.obs).utf8))
        case "/state":
            obsLastPoll = Date()
            var d = captionFeed.delta(epoch: Int(q["e"] ?? "") ?? -1, a: Int(q["a"] ?? "") ?? 0, b: Int(q["b"] ?? "") ?? 0,
                                      mode: captionModeFor(appleDisplay), visible: obsVisible())
            d["style"] = obsStyleTag(cfg.obs)
            let data = (try? JSONSerialization.data(withJSONObject: d, options: [])) ?? Data("{}".utf8)
            return (status: 200, type: "application/json; charset=utf-8", body: data)
        default:
            return (status: 404, type: "text/plain; charset=utf-8", body: Data("not found".utf8))
        }
    }

    /// OBS 上要不要显示：same = 跟投影字幕条一样；auto = 字幕时段内（或手动打开时）一直显示
    func obsVisible() -> Bool {
        if obsHidden { return false }
        if cfg.obs.visibility == "auto" {
            return captionVisible || captionAutoVisible(appNow())
        }
        return captionVisible
    }

    func obsStatusText() -> String {
        guard cfg.obs.enabled else { return "OBS 字幕叠加：已关闭（config.json 的 obs.enabled）" }
        guard let s = captionServer else { return "OBS 字幕叠加：未启动" }
        var t = "OBS 字幕叠加：\(s.state)"
        if let last = obsLastPoll {
            t += Date().timeIntervalSince(last) < 5 ? "（OBS 已连接）" : "（OBS \(durationText(Date().timeIntervalSince(last))) 前连接过）"
        } else {
            t += "（OBS 还没连接）"
        }
        if obsHidden { t += "　·　🚫 手动关闭中" }
        return t
    }

    /// ⌃⌥C：只关掉 / 恢复直播画面（OBS）上的字幕，投影上的字幕条不受影响。一直有效，到再按一次（或重开 Presenter）为止
    func setOBSHidden(_ hidden: Bool) {
        guard cfg.obs.enabled else {
            infoHUD.show("OBS 字幕叠加没有打开（config.json 的 obs.enabled）", on: builtInScreen(), seconds: 4)
            return
        }
        obsHidden = hidden
        writeLog(hidden ? "OBS 字幕：手动关闭（投影字幕条照旧）" : "OBS 字幕：恢复")
        var msg: String
        if hidden {
            msg = "OBS 字幕：已关闭（直播画面上不显示，投影照旧）"
        } else {
            msg = "OBS 字幕：已恢复" + (obsVisible() ? "，直播画面上显示中" : "（现在没有字幕；字幕出现时直播画面上也会显示）")
        }
        if let k = hotkeyLabels[.obsCaption] { msg += "\n再按 \(k) " + (hidden ? "恢复" : "关闭") }
        infoHUD.show(msg, on: builtInScreen(), seconds: 4)
    }

    /// 本机识别：要翻成哪种语言（空 = 不翻译）
    func appleTargetFor(_ lang: String) -> String {
        let t = cfg.caption.apple.translateTo.lowercased()
        if t == "auto" || t.isEmpty { return lang.hasPrefix("zh") ? "en-US" : "zh-CN" }
        if t == "none" { return "" }
        let target = t.hasPrefix("en") ? "en-US" : "zh-CN"
        return target == lang ? "" : target
    }

    func setupRecognizer() {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let r = LiveCaptionEngine()
            r.onUpdate = { [weak self] original, translated in
                guard let self = self else { return }
                self.appleOriginal = original
                self.appleTranslation = translated
            }
            r.onCaption = { [weak self] ev in self?.appleCaption(ev) }
            r.autoPunctuation = cfg.caption.apple.autoPunctuation
            r.pauseComma = cfg.caption.apple.pauseComma
            r.pausePeriod = cfg.caption.apple.pausePeriod
            r.onStatus = { [weak self] status in
                self?.appleStatus = status
                writeLog("本机识别：\(status)")
            }
            r.onRecord = { [weak self] rec in self?.handleRecord(rec) }
            r.sentenceMode = sentenceMode
            r.sentenceMaxSeconds = cfg.caption.apple.sentenceMaxSeconds
            r.sentencePause = cfg.caption.apple.sentencePauseSeconds
            r.highFidelity = highFidelity
            r.glossary = glossary
            recognizer = r
        }
        #endif
        if recognizer == nil {
            appleStatus = "⚠️ 本机识别需要 macOS 26，并用 Xcode 26 编译"
        }
    }

    func startRecognizer(_ why: String) {
        guard let r = recognizer else { return }
        appleOriginal = ""
        appleTranslation = ""
        if captionSource == "apple" {       // 字幕来源是 Kaleo 时只在后台记录，不动正在显示的 Kaleo 字幕
            captionFeed.reset()
            refreshCaptionDisplay()
        }
        writeLog("本机识别：开始 · \(why)（\(languageName(appleLanguage))，输入 \(cfg.caption.apple.inputDevice)）")
        recognizerStartWhy = why
        transcriptHeaderPending = true
        r.start(language: appleLanguage, target: appleTargetFor(appleLanguage),
                device: cfg.caption.apple.inputDevice, channel: cfg.caption.apple.channel)
    }

    /// 停止本机识别：写日志；这段识别已经写过字幕记录的，在那个文件里写一行结束（复查时一眼看出什么时候停的）
    func stopRecognizer(_ why: String) {
        guard let r = recognizer, r.running else { return }
        r.stop()
        writeLog("本机识别：停止 · \(why)")
        if let url = transcriptSegmentURL {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            appendTranscript("\n===== \(f.string(from: Date())) 本机识别停止：\(why) =====\n", to: url)
            transcriptSegmentURL = nil
        }
    }

    func captionSourceText() -> String {
        if captionSource == "apple" {
            let t = appleTargetFor(appleLanguage)
            return "本机识别（\(languageName(appleLanguage))" + (t.isEmpty ? "" : " → \(languageName(t))") + "）"
        }
        return "Kaleo 网页"
    }

    func setCaptionSource(_ src: String) {
        guard src != captionSource else { return }
        if src == "apple" && recognizer == nil {
            infoHUD.show("本机识别不可用：\(appleStatus)", on: builtInScreen(), seconds: 5)
            return
        }
        captionSource = src
        writeLog("字幕来源：\(captionSourceText())")
        infoHUD.show("字幕来源：\(captionSourceText())", on: builtInScreen(), seconds: 3)
        captionFeed.reset()
        kaleoMerger.reset()
        if src == "kaleo" {
            if !backgroundTranscribe { stopRecognizer("字幕来源换成 Kaleo") }
            kaleoRecordMerger.reset()
            kaleoTail = ""
            if !captionText.isEmpty { kaleoCaption(captionText) }
        } else {
            flushKaleo(final: true)
        }
        layoutContent()
        refreshCaptionDisplay()
        captionTick(appNow())
    }

    func setAppleLanguage(_ lang: String) {
        guard lang != appleLanguage else { return }
        appleLanguage = lang
        let msg = "本机识别语言：\(languageName(lang))" + (appleTargetFor(lang).isEmpty ? "" : "，翻成\(languageName(appleTargetFor(lang)))")
        writeLog(msg)
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
        if let r = recognizer, r.running { startRecognizer("切换语言") }
    }

    func setAppleDisplay(_ d: String) {
        appleDisplay = d
        if recognizer?.running == true { transcriptHeaderPending = true }
        let name = d == "original" ? "只显示原文" : (d == "translation" ? "只显示译文" : "原文 + 译文")
        writeLog("本机识别字幕显示：\(name)")
        var msg = "字幕显示：\(name)"
        if captionSource != "apple" { msg += "\n（只对本机识别有效；现在的字幕来源是 Kaleo）" }
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
        refreshCaptionDisplay()
    }

    func applyCaptionStyle() {
        guard captionPageLoaded else { return }
        let c = cfg.caption
        let js = "window.capStyle && window.capStyle({fg:\(jsString(c.color)),bg:\(jsString(c.background)),lines:\(c.lines),"
            + "ph:\(jsString("实时翻译 · Live Translation")),margin:\(c.marginPercent)})"
        captionView.evaluateJavaScript(js, completionHandler: nil)
    }

    func applySourceMode() {
        guard sourceRequested else { return }
        let js = "window.__presenterSetMode && window.__presenterSetMode(\(jsString(captionMode)), \(cfg.caption.pageZoom))"
        sourceView.evaluateJavaScript(js, completionHandler: nil)
    }

    func setCaptionOverride(_ v: Bool?) {
        captionOverride = v
        captionOverrideBase = captionAutoVisible(appNow())
        let text = v == nil ? "自动" : (v == true ? "显示（手动）" : "隐藏（手动）")
        writeLog("实时翻译：\(text)")
        var hint = ""
        if let k = hotkeyLabels[.caption], v != nil { hint = "\n再按 \(k) " + (v == true ? "隐藏" : "显示") }
        infoHUD.show("实时翻译：\(text)\(hint)", on: builtInScreen(), seconds: 3)
        if v == true && !sourceRequested && captionSource == "kaleo" { loadSource("手动打开") }
        tick()
        captionTick(appNow())
    }

    func setCaptionMode(_ m: String) {
        guard m != captionMode else { return }
        captionMode = m
        writeLog("实时翻译显示方式：\(m == "page" ? "原网页" : "提取文字")")
        applySourceMode()
        layoutContent()
    }

    /// 打开一个可以点击的翻译网页窗口（首次需要选语言等设置时用；和投影里的网页共用设置）
    func openCaptionSetupWindow() {
        guard let url = URL(string: cfg.caption.url) else { return }
        let w: NSWindow
        if let existing = captionSetupWindow {
            w = existing
        } else {
            let frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
            w = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = "实时翻译网页（设置用；关闭后在菜单里选“重新载入翻译网页”）"
            let c = WKWebViewConfiguration()
            c.mediaTypesRequiringUserActionForPlayback = .all
            c.applicationNameForUserAgent = "Version/17.4 Safari/605.1.15"
            let wv = WKWebView(frame: frame, configuration: c)
            wv.autoresizingMask = [.width, .height]
            w.contentView = wv
            captionSetupWindow = w
        }
        (w.contentView as? WKWebView)?.load(URLRequest(url: url))
        if let s = builtInScreen() {
            let vf = s.visibleFrame
            w.setFrameOrigin(NSPoint(x: vf.midX - w.frame.width / 2, y: vf.midY - w.frame.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// 保存翻译网页的结构、截图和提取情况（发给开发者调整文字提取用）
    func dumpCaptionPage() {
        guard sourceRequested else {
            infoHUD.show("翻译网页还没有载入：先在菜单里选“显示”或“重新载入翻译网页”", on: builtInScreen(), seconds: 5)
            return
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = f.string(from: Date())
        let htmlURL = baseDir.appendingPathComponent("caption-dump-\(stamp).html")
        let infoURL = baseDir.appendingPathComponent("caption-dump-\(stamp).txt")
        let pngURL = baseDir.appendingPathComponent("caption-dump-\(stamp).png")
        let js = "window.__presenterDump ? window.__presenterDump() : JSON.stringify({html: document.documentElement.outerHTML})"
        sourceView.evaluateJavaScript(js) { [weak self] result, error in
            guard let self = self else { return }
            var info = "时间：\(stamp)\n设置的网址：\(self.cfg.caption.url)\n显示方式：\(self.captionMode)\n网页状态：\(self.sourceState)\n"
            if let s = result as? String, let d = s.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: d, options: [])) as? [String: Any] {
                if let html = obj["html"] as? String {
                    try? html.write(to: htmlURL, atomically: true, encoding: .utf8)
                }
                info += "当前网址：\(obj["url"] as? String ?? "")\n"
                info += "文字区域：\(obj["path"] as? String ?? "")\n"
                info += "新内容在顶部：\(obj["newestFirst"] as? Bool ?? false)\n"
                info += "选择器：\(obj["selector"] as? String ?? "")\n"
                info += "提取到的文字：\(obj["sample"] as? String ?? "")\n"
            } else {
                info += "⚠️ 读取网页失败：\(error?.localizedDescription ?? "未知原因")\n"
            }
            try? info.write(to: infoURL, atomically: true, encoding: .utf8)
            self.sourceView.takeSnapshot(with: nil) { image, _ in
                if let img = image, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: pngURL)
                }
                writeLog("已保存翻译网页结构：caption-dump-\(stamp).html / .txt / .png")
                self.infoHUD.show("已保存到 Presenter 文件夹：caption-dump-\(stamp).html / .txt / .png", on: self.builtInScreen(), seconds: 6)
            }
        }
    }

    func setSentenceMode(_ on: Bool) {
        sentenceMode = on
        recognizer?.sentenceMode = on
        if recognizer?.running == true { transcriptHeaderPending = true }
        let msg = on ? "整句翻译：开（一句说完再翻，译文晚一两秒出来，更准）" : "整句翻译：关（每段马上翻）"
        writeLog(msg)
        var m = msg
        if captionSource != "apple" { m += "\n（只对本机识别有效；现在的字幕来源是 Kaleo）" }
        infoHUD.show(m, on: builtInScreen(), seconds: 3)
    }

    func setHighFidelity(_ on: Bool) {
        guard on != highFidelity else { return }
        highFidelity = on
        recognizer?.highFidelity = on
        if recognizer?.running == true { transcriptHeaderPending = true }
        let msg = on ? "翻译质量：高保真（Apple Intelligence 可用时用它，否则自动用普通模型）" : "翻译质量：快速"
        writeLog(msg)
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
    }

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

    // MARK: 字幕记录

    var transcriptFolder: URL {
        return baseDir.appendingPathComponent("transcripts", isDirectory: true)
    }

    func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f.string(from: d)
    }

    /// 这个时刻的字幕记录文件：按 transcripts.files 的时段取名，都不符合时用 transcripts.default
    func transcriptURL(for d: Date) -> URL {
        let c = Calendar.current.dateComponents([.weekday, .hour, .minute, .second], from: d)
        let secs = (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
        var pattern = cfg.transcriptDefault
        for r in transcriptRules where (r.days.isEmpty || r.days.contains(c.weekday ?? 0))
            && secs >= seconds(r.from) && secs < seconds(r.to) {
            pattern = r.name
            break
        }
        let day = dayString(d)
        var name = pattern.replacingOccurrences(of: "{date}", with: day)
            .replacingOccurrences(of: "{hour}", with: pad2(c.hour ?? 0))
        for key in cfg.pdfPatterns.keys where name.contains("{\(key)}") {
            name = name.replacingOccurrences(of: "{\(key)}", with: transcriptBookName(key, day: day))
        }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        if name.isEmpty || name.hasPrefix(".") { name = "transcript_\(day)" + name }
        if !name.lowercased().hasSuffix(".txt") { name += ".txt" }
        return transcriptFolder.appendingPathComponent(name)
    }

    /// PDF 文件名去掉日期和扩展名，例如 Genesis-20261122.pdf → Genesis；找不到 PDF 时用 pdfNames 里的名字
    func transcriptBookName(_ key: String, day: String) -> String {
        let cacheKey = day + "|" + key
        if let n = transcriptBookNames[cacheKey] { return n }
        guard let url = pdfURL(for: key) else { return pdfName(key) }
        var base = url.deletingPathExtension().lastPathComponent
        for ds in [pdfDateString(), fallbackDate ?? "", day] where !ds.isEmpty {
            base = base.replacingOccurrences(of: ds, with: "")
        }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: "-_ .·"))
        let n = base.isEmpty ? pdfName(key) : base
        transcriptBookNames[cacheKey] = n
        return n
    }

    func appendTranscript(_ s: String, to url: URL) {
        guard cfg.caption.apple.saveTranscript else { return }
        try? FileManager.default.createDirectory(at: transcriptFolder, withIntermediateDirectories: true, attributes: nil)
        appendToFile(Data(s.utf8), url)
    }

    func handleRecord(_ r: CaptionRecord) {
        guard cfg.caption.apple.saveTranscript else { return }
        let url = transcriptURL(for: appNow())
        // 换了文件（进入另一个时段）时，新文件开头也写上设置，复查时每个文件都能单独读
        if transcriptHeaderPending || url != lastTranscriptURL {
            transcriptHeaderPending = false
            if url != lastTranscriptURL { writeLog("字幕记录写入 transcripts/\(url.lastPathComponent)") }
            lastTranscriptURL = url
            transcriptSegmentURL = url
            appendTranscript(transcriptHeader(), to: url)
        }
        appendTranscript(transcriptBlock(r), to: url)
    }

    // MARK: 幻灯片标记、停在第几页

    /// 今天的 PDF 有新文件：后台读出每页的标题和识别标记
    func updateSlideInfo() {
        for key in pdfKeys() {
            guard let u = scan.matches[key] else { continue }
            let mod = scan.mods[key]
            if let old = slideInfo[key], old.url == u, old.mod == mod { continue }
            if slideBusy.contains(key) { continue }
            slideBusy.insert(key)
            let start = cfg.caption.apple.transcribeStart
            let stop = cfg.caption.apple.transcribeStop
            textQueue.async {
                let info = readSlides(u, mod: mod, start: start, stop: stop)
                DispatchQueue.main.async {
                    self.slideBusy.remove(key)
                    self.slideInfo[key] = info
                    self.slideWant = nil            // 标记可能变了：下次按现在的页重新判断
                    self.logSlideMarks(key, info)
                }
            }
        }
    }

    func logSlideMarks(_ key: String, _ info: SlideInfo) {
        for i in info.both {
            writeLog("\(pdfName(key))：第 \(i + 1) 页同时有识别开始和结束的词（多半是聚会程序页），不算标记")
        }
        guard info.hasMarks else {
            writeLog("\(pdfName(key))：没有识别标记")
            return
        }
        let list = info.marks.keys.sorted().map { i -> String in
            let m = info.marks[i]!
            return "第 \(i + 1) 页\(m.on ? "开始" : "结束")（\(m.word)）"
        }
        writeLog("\(pdfName(key))：识别标记 " + list.joined(separator: "、") + " → 后台识别 \(info.rangesText)")
    }

    /// 今天的 PDF 里有没有识别标记（有才按幻灯片自动开关）
    var hasSlideMarks: Bool {
        return pdfKeys().contains { k in
            guard let i = slideInfo[k], let u = scan.matches[k] else { return false }
            return i.url == u && i.hasMarks
        }
    }

    /// 正在显示的 PDF 那一页的识别标记信息（当前文件的）
    func currentSlideInfo() -> (key: String, info: SlideInfo, page: Int)? {
        guard let key = pdfShownKey, !pdfView.isHidden, let d = pdfView.document, let p = pdfView.currentPage,
              let c = docCache[key], c.doc === d, let info = slideInfo[key], info.url == c.url, info.mod == c.mod else { return nil }
        return (key, info, d.index(for: p))
    }

    /// 按幻灯片标记开关后台识别：翻进识别范围马上开；往前翻到“结束”页、或 PDF 结束（换到欢迎页等）后再过
    /// transcribeStopDelay 秒关（这期间翻回来就不关）。从识别范围里往回翻到开始页之前（回看经文、上一首诗歌）：照样识别，不关。
    /// 只在“该不该识别”变了的时候动作，所以中间用 ⌃⌥M 手动开关的，到下一次跨过标记前都照手动的
    func slideTranscribeTick(_ now: Date) {
        guard hasSlideMarks, recognizer != nil, !recordingFinished, !noBackgroundArg, cfg.caption.apple.saveTranscript else { return }
        var want = false
        var why = ""
        if let c = currentSlideInfo(), c.page < c.info.on.count {
            if c.info.on[c.page] {
                want = true
                // 记下现在在哪一段识别范围里（往回翻时用）
                var a = c.page
                while a > 0 && c.info.on[a - 1] { a -= 1 }
                var b = c.page
                while b + 1 < c.info.on.count && c.info.on[b + 1] { b += 1 }
                slideRange = (c.key, a, b)
            } else if let r = slideRange, r.key == c.key, c.page < r.start {
                // 从识别范围里往回翻：讲员多半还在讲，照样识别
                want = true
                if slideWant == true && slideBackPage != c.page {
                    writeLog("按幻灯片标记：往回翻到第 \(c.page + 1) 页（识别范围第 \(r.start + 1)–\(r.end + 1) 页之前），继续识别")
                }
                slideBackPage = c.page
            } else {
                slideRange = nil
            }
            // 找出是哪个标记让它开/关的（最近的前面一个标记）
            if let i = c.info.marks.keys.filter({ $0 <= c.page }).max(), let m = c.info.marks[i] {
                why = "\(pdfName(c.key)) 第 \(i + 1) 页：\(m.word)"
            }
        } else {
            why = "现在没有显示 PDF"
            slideRange = nil
        }
        if want && slideStopAt != nil {
            // 翻到结束页后，在关闭前又翻回来了（例如多按了一下）
            slideStopAt = nil
            writeLog("按幻灯片标记：又翻回识别范围，继续识别")
        }
        if want != slideWant {
            let first = slideWant == nil
            slideWant = want
            if want {
                slideStopAt = nil
                if !backgroundTranscribe { setBackgroundTranscribe(true, why: why) }
            } else if backgroundTranscribe && !first {
                // 刚启动、或标记刚读出来时不在范围里：什么都不做（不关掉手动打开的）
                slideStopAt = now.addingTimeInterval(cfg.caption.apple.transcribeStopDelay)
                writeLog("按幻灯片标记：\(why)，\(Int(cfg.caption.apple.transcribeStopDelay)) 秒后停止后台识别")
            }
        }
        if let t = slideStopAt, now >= t {
            slideStopAt = nil
            if backgroundTranscribe { setBackgroundTranscribe(false, why: why) }
        }
    }

    var pageStateURL: URL {
        return baseDir.appendingPathComponent("page-state.json")
    }

    func loadSavedPages() {
        guard let d = try? Data(contentsOf: pageStateURL),
              let o = (try? JSONSerialization.jsonObject(with: d, options: [])) as? [String: [String: Any]] else { return }
        savedPages = o
    }

    /// 翻页了就记下来（哪个文件、第几页、什么时候、是不是测试模式）
    func savePageIfChanged() {
        guard let key = pdfShownKey, let d = pdfView.document, let p = pdfView.currentPage,
              let c = docCache[key], c.doc === d else { return }
        let idx = d.index(for: p)
        let modValue = c.mod?.timeIntervalSince1970 ?? 0
        if let s = savedPages[key], (s["page"] as? Int) == idx, (s["file"] as? String) == c.url.lastPathComponent,
           (s["mod"] as? Double) == modValue, (s["test"] as? Bool) == testMode { return }
        savedPages[key] = ["file": c.url.lastPathComponent, "mod": modValue,
                           "page": idx, "at": Date().timeIntervalSince1970, "test": testMode]
        if let data = try? JSONSerialization.data(withJSONObject: savedPages, options: [.prettyPrinted]) {
            try? data.write(to: pageStateURL, options: .atomic)
        }
    }

    /// 重开前停在第几页：同一个文件、3 小时内、同是正式或同是测试模式才算；第 1 页不用回
    func resumePage(_ key: String, doc: PDFDocument) -> Int? {
        guard let s = savedPages[key], let c = docCache[key], let page = s["page"] as? Int, page > 0,
              (s["file"] as? String) == c.url.lastPathComponent,
              abs(((s["mod"] as? Double) ?? -1) - (c.mod?.timeIntervalSince1970 ?? 0)) < 1,
              (s["test"] as? Bool) == testMode,
              let at = s["at"] as? Double, Date().timeIntervalSince1970 - at < 3 * 3600 else { return nil }
        return min(page, doc.pageCount - 1)
    }

    /// 菜单“跳到…”：点哪页就跳到哪页
    @objc func menuJumpToPage(_ sender: NSMenuItem) {
        guard let i = sender.representedObject as? Int, pdfShownKey != nil, let d = pdfView.document,
              let pg = d.page(at: i) else { return }
        pdfView.go(to: pg)
        writeLog("菜单：跳到第 \(i + 1) 页")
    }

    /// “跳到…”子菜单：正在显示的 PDF 每一页（页码、标题、识别标记）
    func addJumpMenu(_ menu: NSMenu) {
        guard let key = pdfShownKey, !pdfView.isHidden, let d = pdfView.document else { return }
        let cur = pdfView.currentPage.map { d.index(for: $0) } ?? -1
        let info = currentSlideInfo()?.info
        let item = NSMenuItem(title: "跳到…（\(pdfName(key))，现在第 \(cur + 1) / \(d.pageCount) 页）", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for i in 0..<d.pageCount {
            var t = "\(i + 1)"
            if let title = info?.titles[safe: i], !title.isEmpty { t += "　" + title }
            if let m = info?.marks[i] { t += m.on ? "　🎙识别开始" : "　⏹识别结束" }
            let it = NSMenuItem(title: t, action: #selector(menuJumpToPage(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = i
            it.state = i == cur ? .on : .off
            sub.addItem(it)
        }
        item.submenu = sub
        menu.addItem(item)
    }

    // MARK: 后台识别并记录（⌃⌥M）

    /// 开：本机识别一直在后台运行，识别结果照常写进字幕记录；字幕来源是 Kaleo 时，Kaleo 网页的文字也记进 *_Kaleo.txt。
    /// 不管实时翻译显示没显示、字幕来源是哪个。关：恢复原来的做法（只在要显示本机识别字幕时识别）
    /// why：按幻灯片标记自动开关时的原因（显示在提示里）；nil = 手动（⌃⌥M、菜单）
    func setBackgroundTranscribe(_ on: Bool, why: String? = nil) {
        slideStopAt = nil
        if on && recognizer == nil {
            infoHUD.show("后台识别不可用：\(appleStatus)", on: builtInScreen(), seconds: 5)
            return
        }
        if on && !cfg.caption.apple.saveTranscript {
            infoHUD.show("后台识别：config.json 的 caption.apple.saveTranscript 是 false，识别结果不会保存", on: builtInScreen(), seconds: 6)
        }
        backgroundTranscribe = on
        backgroundWhy = why ?? "手动"
        var msg = "后台识别并记录：" + (on ? "开" : "关") + (why.map { "（\($0)）" } ?? "（手动）")
        if on {
            msg += captionSource == "kaleo" ? "\n本机识别记到 transcripts/，Kaleo 文字记到 *_Kaleo.txt" : "\n本机识别记到 transcripts/"
        } else {
            flushKaleo(final: true)
        }
        if let k = hotkeyLabels[.transcribe] { msg += "\n再按 \(k) " + (on ? "关闭" : "打开") }
        writeLog(msg.replacingOccurrences(of: "\n", with: "；"))
        infoHUD.show(msg, on: builtInScreen(), seconds: 4)
        if recognizer?.running == true { transcriptHeaderPending = true }
        captionTick(appNow())
    }

    /// Kaleo 的字幕记录文件：和本机识别同名，后面加 _Kaleo（例如 Worship_20261122_Kaleo.txt）
    func kaleoTranscriptURL(for d: Date) -> URL {
        let u = transcriptURL(for: d)
        let base = u.deletingPathExtension().lastPathComponent
        return u.deletingLastPathComponent().appendingPathComponent(base + "_Kaleo.txt")
    }

    /// Kaleo 网页的最新文字（滑动窗口）→ 定下来的部分攒起来，一句说完或攒多了再写进文件
    func recordKaleo(_ snap: String) {
        guard backgroundTranscribe, captionSource == "kaleo", cfg.caption.apple.saveTranscript else { return }
        let m = kaleoRecordMerger.merge(snap)
        kaleoTail = m.tail
        guard !m.append.isEmpty else { return }
        if kaleoPending.isEmpty { kaleoPendingAt = appNow() }
        kaleoPending += m.append
        let t = kaleoPending.trimmingCharacters(in: .whitespaces)
        if t.count >= 300 || (t.count >= 60 && ".?!。？！".contains(t.last ?? " ")) { flushKaleo() }
    }

    /// 把攒着的 Kaleo 文字写进文件；final = 停止记录时，连最后还可能改的几十个字也写进去
    func flushKaleo(final: Bool = false) {
        var text = kaleoPending
        if final {
            text += kaleoTail
            kaleoTail = ""
            kaleoRecordMerger.reset()
        }
        let at = kaleoPendingAt ?? appNow()
        kaleoPending = ""
        kaleoPendingAt = nil
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, cfg.caption.apple.saveTranscript else { return }
        let url = kaleoTranscriptURL(for: at)
        if url != lastKaleoURL {
            lastKaleoURL = url
            writeLog("Kaleo 文字记录写入 transcripts/\(url.lastPathComponent)")
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            appendTranscript("\n===== \(f.string(from: Date())) Kaleo 网页文字（后台识别时同时记录；本机识别的结果在同名不带 _Kaleo 的文件里）=====\n\n", to: url)
        }
        appendTranscript("[\(hms(at))]\nKaleo：\(t)\n\n", to: url)
    }

    func transcriptHeader() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let t = appleTargetFor(appleLanguage)
        var s = "\n===== \(f.string(from: Date())) 本机识别"
        if !recognizerStartWhy.isEmpty { s += "（\(recognizerStartWhy)）" }
        s += "：\(languageName(appleLanguage))"
        s += t.isEmpty ? "，不翻译" : " → \(languageName(t))"
        s += "（\(appleLanguage)→\(t)）"
        s += " · 整句翻译" + (sentenceMode ? "开" : "关")
        s += " · 翻译" + (highFidelity ? "高保真" : "快速")
        if testMode { s += " · 测试模式" }
        s += " =====\n" + transcriptParams() + "\n\(glossaryInfo)\n"
        if let g = glossary, !g.todayTerms.isEmpty { s += "今日术语：" + g.todayTerms.joined(separator: "、") + "\n" }
        return s + "\n"
    }

    /// 当时生效的识别参数，一行 key=value（名字同 config.json 的 caption.apple / glossary），
    /// 以后可以对照不同讲员的语速调整。断句、标点的数值取识别器里正在用的值
    func transcriptParams() -> String {
        func num(_ d: Double) -> String {
            return d == d.rounded() ? String(Int(d)) : String(format: "%g", d)
        }
        func str(_ v: String) -> String {
            return v.isEmpty || v.contains(" ") ? "\"\(v)\"" : v
        }
        let a = cfg.caption.apple
        let r = recognizer
        var p: [String] = []
        p.append("source=\(captionSource)")
        p.append("language=\(appleLanguage)")
        p.append("translateTo=\(a.translateTo)")
        p.append("display=\(appleDisplay)")
        p.append("inputDevice=\(str(a.inputDevice))")
        p.append("channel=\(a.channel)")
        p.append("clearAfterSeconds=\(num(a.clearAfterSeconds))")
        p.append("sentenceMode=\(r?.sentenceMode ?? sentenceMode)")
        p.append("sentenceMaxSeconds=\(num(r?.sentenceMaxSeconds ?? a.sentenceMaxSeconds))")
        p.append("sentencePauseSeconds=\(num(r?.sentencePause ?? a.sentencePauseSeconds))")
        p.append("translationQuality=\((r?.highFidelity ?? highFidelity) ? "high" : "fast")")
        p.append("autoPunctuation=\(r?.autoPunctuation ?? a.autoPunctuation)")
        p.append("pauseComma=\(num(r?.pauseComma ?? a.pauseComma))")
        p.append("pausePeriod=\(num(r?.pausePeriod ?? a.pausePeriod))")
        p.append("glossary=\(cfg.glossary.enabled)")
        p.append("beforeTranslation=\(cfg.glossary.beforeTranslation)")
        p.append("fuzzy=\(cfg.glossary.fuzzy)")
        p.append("fuzzyMinLength=\(cfg.glossary.fuzzyMinLength)")
        p.append("captionLines=\(cfg.caption.lines)")
        p.append("background=\(backgroundTranscribe)")
        return "参数：" + p.joined(separator: "  ")
    }

    /// 一句的记录：原 = 识别原文；改 = 纠正后（Tab 后面是改了什么）；送 = 送去翻译的文字（术语已换成译名）；译 = 译文
    func transcriptBlock(_ r: CaptionRecord) -> String {
        var s = "[\(hms(r.time))]\n原：\(r.raw)\n"
        let applied = r.fixes.filter { $0.how != "可能" }
        let maybe = r.fixes.filter { $0.how == "可能" }
        if r.fixed != r.raw || !maybe.isEmpty {
            var notes = applied.map { "\($0.from)→\($0.to)" + ($0.how == "拼音" ? "（读音）" : "") }
            notes += maybe.map { "可能是 \($0.from)→\($0.to)？" }
            s += "改：\(r.fixed)"
            if !notes.isEmpty { s += "\t【" + notes.joined(separator: "；") + "】" }
            s += "\n"
        }
        if !r.sent.isEmpty && r.sent != r.fixed { s += "送：\(r.sent)\n" }
        if !r.translated.isEmpty { s += "译：\(r.translated)\n" }
        return s + "\n"
    }

    /// transcripts 文件夹里的字幕记录（不含 review- 复查报告），带文件名里的日期
    func transcriptFiles() -> [(url: URL, day: String, mod: Date)] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: transcriptFolder.path),
              let re = try? NSRegularExpression(pattern: "(20[0-9]{6})", options: []) else { return [] }
        var out: [(url: URL, day: String, mod: Date)] = []
        // *_Kaleo.txt 是 Kaleo 网页的文字，格式不同，不参加复查
        for n in names where n.lowercased().hasSuffix(".txt") && !n.hasPrefix("review-") && !n.hasPrefix(".")
            && !n.hasPrefix("asrtest-") && !n.hasSuffix("_Kaleo.txt") {
            let ns = n as NSString
            guard let m = re.firstMatch(in: n, options: [], range: NSRange(location: 0, length: ns.length)) else { continue }
            let u = transcriptFolder.appendingPathComponent(n)
            out.append((u, ns.substring(with: m.range(at: 1)), modDate(u) ?? .distantPast))
        }
        return out
    }

    /// 某一天的所有字幕记录，按时间先后（最后修改时间）排列
    func transcripts(on day: String) -> [URL] {
        return transcriptFiles().filter { $0.day == day }.sorted { $0.mod < $1.mod }.map { $0.url }
    }

    /// 最近一次有字幕记录的那一天
    func newestTranscriptDay() -> String? {
        return transcriptFiles().max { $0.mod < $1.mod }?.day
    }

    // MARK: 字幕记录复查

    /// open Presenter.app --args --review [20261115 | 文件]：不投影，只复查字幕记录，打开结果后退出
    func startReviewMode() {
        writeLog("复查模式（--review）")
        highFidelity = cfg.caption.apple.translationQuality != "fast"
        var files: [URL] = []
        var missing = "（transcripts 文件夹是空的）"
        if let a = reviewArg?.trimmingCharacters(in: .whitespaces), !a.isEmpty {
            if a.count == 8, Int(a) != nil {
                files = transcripts(on: a)
                missing = "：\(a) 这一天没有"
            } else {
                let f = expandPath(a, base: baseDir)
                if FileManager.default.fileExists(atPath: f.path) { files = [f] }
                missing = "：\(f.path)"
            }
        } else if let d = newestTranscriptDay() {
            files = transcripts(on: d)
        }
        guard !files.isEmpty else {
            let msg = "没有找到字幕记录" + missing
            writeLog("⚠️ " + msg)
            infoHUD.show("Presenter 复查：\(msg)", on: builtInScreen() ?? NSScreen.main, seconds: 8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { NSApp.terminate(nil) }
            return
        }
        runReview(files) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { NSApp.terminate(nil) }
        }
    }

    /// 复查用的术语表：今天的记录用现在的术语表；其他日子的记录用那天的今日术语文件和 PDF（还在的话）
    func glossaryForReview(day: String?) -> CaptionGlossary {
        if day == nil || day == dayString(Date()), let g = glossary { return g }
        var termsURL: URL?
        var texts: [String] = []
        if let d = day {
            let p = DateFormatter()
            p.locale = Locale(identifier: "en_US_POSIX")
            p.dateFormat = "yyyyMMdd"
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = cfg.dateFormat
            if let date = p.date(from: d) {
                let ds = NSRegularExpression.escapedPattern(for: f.string(from: date))
                if cfg.glossary.enabled,
                   let re = try? NSRegularExpression(pattern: cfg.glossary.termsFile.replacingOccurrences(of: "{date}", with: ds),
                                                     options: [.caseInsensitive]) {
                    termsURL = newestFile(in: [pdfFolderURL, baseDir], matching: re)?.url
                }
                if cfg.glossary.pdfTerms {
                    for (_, pattern) in cfg.pdfPatterns {
                        guard let re = try? NSRegularExpression(pattern: pattern.replacingOccurrences(of: "{date}", with: ds), options: []),
                              let u = newestFile(in: [pdfFolderURL], matching: re)?.url else { continue }
                        texts.append(extractPDFText(u))
                    }
                }
            }
        }
        return buildGlossary(terms: termsURL, pdfTexts: texts)
    }

    @MainActor
    func makeReviewTranslator(from source: String, to target: String) async -> ReviewTranslate? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let r = await TranslatorFactory.make(source: source, target: target, high: highFidelity)
            if let session = r.session {
                return { text in
                    do {
                        return try await session.translate(text).targetText
                    } catch {
                        return nil
                    }
                }
            }
        }
        #endif
        return nil
    }

    /// 复查一个或几个字幕记录文件（同一天分成几个文件时合在一起），结果存成 review-日期.txt
    func runReview(_ files: [URL], done: (() -> Void)? = nil) {
        guard !reviewBusy else {
            infoHUD.show("正在复查，请稍候…", on: builtInScreen() ?? NSScreen.main, seconds: 3)
            return
        }
        var items: [TranscriptItem] = []
        for file in files {
            guard let text = readTextFile(file) else {
                infoHUD.show("无法读取 \(file.lastPathComponent)", on: builtInScreen() ?? NSScreen.main, seconds: 6)
                done?()
                return
            }
            items += parseTranscript(text)
        }
        guard let first = files.first else { done?(); return }
        reviewBusy = true
        let name = files.map { $0.lastPathComponent }.joined(separator: "、")
        var day: String?
        if let re = try? NSRegularExpression(pattern: "(20[0-9]{6})", options: []),
           let m = re.firstMatch(in: first.lastPathComponent, options: [], range: NSRange(location: 0, length: (first.lastPathComponent as NSString).length)) {
            day = (first.lastPathComponent as NSString).substring(with: m.range(at: 1))
        }
        let g = glossaryForReview(day: day)
        infoHUD.show("正在复查 \(name)（\(items.count) 句）…\n有变化的句子要重新翻译，可能要一两分钟", on: builtInScreen() ?? NSScreen.main, seconds: nil)
        Task { @MainActor in
            let report = await self.makeReview(items: items, glossary: g, fileLabel: name)
            let outName = day.map { "review-\($0).txt" } ?? "review-" + first.lastPathComponent
            let out = first.deletingLastPathComponent().appendingPathComponent(outName)
            do {
                try report.write(to: out, atomically: true, encoding: .utf8)
                writeLog("复查完成：\(out.path)")
                self.infoHUD.show("复查完成：\(out.lastPathComponent)\n（已用 TextEdit 打开）", on: self.builtInScreen() ?? NSScreen.main, seconds: 5)
                self.openInTextEdit(out)
            } catch {
                writeLog("⚠️ 无法保存复查结果：\(error.localizedDescription)")
                self.infoHUD.show("⚠️ 无法保存复查结果：\(error.localizedDescription)", on: self.builtInScreen() ?? NSScreen.main, seconds: 8)
            }
            self.reviewBusy = false
            done?()
        }
    }

    /// 生成复查报告：没认出的名字、自动纠正了什么、用现在的术语表重新处理后有变化的句子
    @MainActor
    func makeReview(items: [TranscriptItem], glossary g: CaptionGlossary, fileLabel: String) async -> String {
        var translators: [String: ReviewTranslate] = [:]
        var noTranslator = Set<String>()
        var changed: [String] = []
        var fixStats: [String: (count: Int, example: String)] = [:]
        var fixOrder: [String] = []
        var maybeStats: [String: (count: Int, example: String)] = [:]
        var maybeOrder: [String] = []
        var names: [String: (count: Int, example: String)] = [:]
        var nameOrder: [String] = []
        var translatedCount = 0
        var retranslated = 0
        let stop: Set<String> = ["god", "jesus", "christ", "lord", "holy spirit", "bible", "amen", "father", "spirit", "sunday"]
        for it in items {
            let c = g.correct(it.raw, language: it.language)
            for f in c.fixes {
                let key = "\(f.from) → \(f.to)"
                let ex = "[\(it.time)] \(it.raw)"
                if f.how == "可能" {
                    if let v = maybeStats[key] { maybeStats[key] = (v.count + 1, v.example) } else { maybeStats[key] = (1, ex); maybeOrder.append(key) }
                } else {
                    let k = key + (f.how == "拼音" ? "（读音相同）" : "（术语表）")
                    if let v = fixStats[k] { fixStats[k] = (v.count + 1, v.example) } else { fixStats[k] = (1, ex); fixOrder.append(k) }
                }
            }
            let oldFixed = it.fixed.isEmpty ? it.raw : it.fixed
            var newTranslated = it.translated
            if !it.target.isEmpty && !it.translated.isEmpty {
                translatedCount += 1
                let newSent = g.prepareForTranslation(c.text, language: it.language)
                let oldSent = it.sent.isEmpty ? oldFixed : it.sent
                if newSent != oldSent {
                    let k = it.language + "→" + it.target
                    if translators[k] == nil && !noTranslator.contains(k) {
                        if let tr = await makeReviewTranslator(from: it.language, to: it.target) {
                            translators[k] = tr
                        } else {
                            noTranslator.insert(k)
                        }
                    }
                    if let tr = translators[k], let t = await tr(newSent) {
                        newTranslated = t.trimmingCharacters(in: .whitespacesAndNewlines)
                        retranslated += 1
                    }
                    var block = "[\(it.time)]\n  原：\(it.raw)\n"
                    if c.text != oldFixed { block += "  旧改：\(oldFixed)\n  新改：\(c.text)\n" }
                    block += "  新送：\(newSent)\n  旧译：\(it.translated)\n  新译：\(newTranslated == it.translated ? "（没有重新翻译）" : newTranslated)\n"
                    changed.append(block)
                }
            } else if c.text != oldFixed {
                changed.append("[\(it.time)]\n  原：\(it.raw)\n  旧改：\(oldFixed)\n  新改：\(c.text)\n")
            }
            // 英文里的人名、地名：普通话讲道看译文，英文讲道看原文
            let english = it.language.hasPrefix("en") ? c.text : newTranslated
            if !english.isEmpty {
                for n in englishNameCandidates(english) where !g.knowsEnglish(n) && !stop.contains(n.lowercased()) {
                    let other = it.language.hasPrefix("en") ? newTranslated : c.text
                    let ex = "[\(it.time)] \(other)\n        \(english)"
                    if let v = names[n] { names[n] = (v.count + 1, v.example) } else { names[n] = (1, ex); nameOrder.append(n) }
                }
            }
        }

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        var r = "Presenter 字幕复查\n"
        r += "字幕记录：\(fileLabel)（\(items.count) 句，其中翻译了 \(translatedCount) 句）\n"
        r += "复查时间：\(f.string(from: Date()))\n"
        r += "\(g.summary)\n"
        if !g.todayTerms.isEmpty { r += "今日术语：" + g.todayTerms.joined(separator: "、") + "\n" }
        r += """

        怎么用（详见 README “提高翻译质量”一节）：
          1. 看“一”：译文里没认出的名字 → 在 glossary-local.csv 加一行：中文,English
          2. 看“二”：确认自动纠正没有改错。
             “可能听错”里确实是听错的 → 把错的写法加到那个词的第 3 列（多个用 | 分开）
             改错了的 → 在 glossary-local.csv 加一行：!那几个字（以后不再改）
          3. 保存 glossary-local.csv，再复查一次，看“三”里新的结果对不对

        """
        r += "\n一、译文里的人名、地名（还不在术语表里，按出现次数）\n"
        let sortedNames = nameOrder.sorted { (names[$0]?.count ?? 0) > (names[$1]?.count ?? 0) }
        if sortedNames.isEmpty { r += "  （没有）\n" }
        for n in sortedNames.prefix(80) {
            guard let v = names[n] else { continue }
            let pinyin = n.split(separator: " ").allSatisfy { isPinyinLike(String($0)) }
            r += "  \(n) ×\(v.count)" + (pinyin ? "（像拼音：多半是没认出的中文名字）" : "") + "\n"
            r += "     例：\(v.example)\n"
        }
        r += "\n二、自动纠正\n  已改：\n"
        if fixOrder.isEmpty { r += "    （没有）\n" }
        for k in fixOrder {
            guard let v = fixStats[k] else { continue }
            r += "    \(k) ×\(v.count)\n       例：\(v.example)\n"
        }
        r += "  可能听错（和今日术语读音相同，但看起来像普通词语，没有改）：\n"
        if maybeOrder.isEmpty { r += "    （没有）\n" }
        for k in maybeOrder {
            guard let v = maybeStats[k] else { continue }
            r += "    \(k)？ ×\(v.count)\n       例：\(v.example)\n"
        }
        r += "\n三、用现在的术语表重新处理，结果有变化的句子（\(changed.count) 句，重新翻译了 \(retranslated) 句）\n"
        if !noTranslator.isEmpty { r += "  （本机翻译现在不可用，没有重新翻译）\n" }
        if changed.isEmpty { r += "  （没有变化）\n" }
        for b in changed.prefix(300) { r += b + "\n" }
        if changed.count > 300 { r += "  ……还有 \(changed.count - 300) 句没有列出\n" }
        return r
    }

    // MARK: 快捷键

    func setupHotkeys() {
        let obs = loadOBSBindings()
        obsSummary = obs.files == 0
            ? "OBS 快捷键：没找到 OBS 设置文件（请人工核对）"
            : "OBS 快捷键：已读取 \(obs.bindings.count) 个绑定并自动避开"
        hotKeys.install()
        var nextID: UInt32 = 1
        for action in HotAction.allCases {
            let combos = cfg.hotkeys[action.rawValue] ?? []
            if combos.isEmpty { continue }
            var shown: [String] = []
            for raw in combos {
                switch parseCombo(raw) {
                case .fail(let msg):
                    hotkeyProblems += 1
                    shown.append("⚠️“\(raw)”\(msg)")
                case .ok(let c):
                    if obs.bindings.contains(c.obs) {
                        hotkeyProblems += 1
                        shown.append("⚠️\(c.display) 与 OBS 快捷键相同，未启用")
                        continue
                    }
                    let st = hotKeys.register(c, id: nextID)
                    if st == 0 {
                        hotkeyActions[nextID] = action
                        hotkeyCombos[nextID] = c.display
                        nextID += 1
                        shown.append(c.display)
                        if hotkeyLabels[action] == nil { hotkeyLabels[action] = c.display }
                    } else if st == OSStatus(eventHotKeyExistsErr) {
                        hotkeyProblems += 1
                        shown.append("⚠️\(c.display) 已被其他程序占用")
                    } else {
                        hotkeyProblems += 1
                        shown.append("⚠️\(c.display) 注册失败（\(st)）")
                    }
                }
            }
            hotkeyReport.append(action.title + "：" + shown.joined(separator: "  "))
        }
        for k in cfg.hotkeys.keys.sorted() where HotAction(rawValue: k) == nil {
            hotkeyProblems += 1
            hotkeyReport.append("⚠️ config.json 里有不认识的动作“\(k)”")
        }
    }

    func handleHotKey(_ id: UInt32) {
        guard let action = hotkeyActions[id] else { return }
        recordHotkey(action, combo: hotkeyCombos[id] ?? "")
        run(action)
    }

    // MARK: 快捷键使用统计

    var hotkeyUsageURL: URL {
        return baseDir.appendingPathComponent("hotkey-usage.csv")
    }

    var hotkeyMode: String {
        return testMode ? "test" : "live"
    }

    /// 每按一次快捷键记一行到 hotkey-usage.csv（所有日子都在这一个文件里，方便以后用 Excel 统计）
    func recordHotkey(_ action: HotAction, combo: String) {
        guard cfg.hotkeyStats else { return }
        let now = appNow()
        let day = dayString(now)
        // 跨过午夜：先给前一天写报告
        for d in hotkeyDaysSeen where d != day && !hotkeyDaysReported.contains(d) { reportHotkeyUsage(day: d) }
        if !hotkeyDaysSeen.contains(day) { hotkeyDaysSeen.append(day) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd,HH:mm:ss"
        let name = action.title.replacingOccurrences(of: ",", with: "，")
        var line = "\(f.string(from: now)),\(action.rawValue),\(combo.replacingOccurrences(of: ",", with: " ")),\(name),\(hotkeyMode)\n"
        let url = hotkeyUsageURL
        if !FileManager.default.fileExists(atPath: url.path) { line = "date,time,action,key,name,mode\n" + line }
        appendToFile(Data(line.utf8), url)
    }

    /// 在日志里写某一天的快捷键使用报告：每 5 分钟一格，各快捷键次数，再加总计。
    /// 读的是 hotkey-usage.csv，所以同一天重开过 Presenter 的话，报告是全天累计。
    func reportHotkeyUsage(day: String) {
        hotkeyDaysReported.insert(day)
        let dayDash = day.count == 8
            ? "\(day.prefix(4))-\(day.dropFirst(4).prefix(2))-\(day.suffix(2))" : day
        var events: [(sec: Int, action: String, key: String)] = []
        if let text = readTextFile(hotkeyUsageURL) {
            for line in text.components(separatedBy: .newlines) {
                let p = line.components(separatedBy: ",")
                guard p.count >= 6, p[0] == dayDash, p[5] == hotkeyMode,
                      let t = parseHMS(p[1]) else { continue }
                events.append((seconds(t), p[2], p[3]))
            }
        }
        writeLog(hotkeyUsageReport(day: dayDash, events: events, test: testMode))
    }

    func applicationWillTerminateHotkeyReport() {
        guard cfg.hotkeyStats, !reviewMode else { return }
        var days = hotkeyDaysSeen
        let today = dayString(appNow())
        if !days.contains(today) { days.append(today) }
        for d in days where !hotkeyDaysReported.contains(d) { reportHotkeyUsage(day: d) }
    }

    func run(_ action: HotAction) {
        let pdfOn = pdfShownKey != nil && !pdfView.isHidden
        switch action {
        case .next:
            if pdfOn, pdfView.canGoToNextPage { pdfView.goToNextPage(nil) }
        case .prev:
            if pdfOn, pdfView.canGoToPreviousPage { pdfView.goToPreviousPage(nil) }
        case .first:
            if pdfOn { pdfView.goToFirstPage(nil) }
        case .last:
            if pdfOn { pdfView.goToLastPage(nil) }
        case .black:
            blackView.isHidden = !blackView.isHidden
            writeLog(blackView.isHidden ? "取消黑屏" : "黑屏")
        case .extend:
            extendCurrent()
            return
        case .caption:
            setCaptionOverride(!captionVisible)
            return
        case .captionSource:
            setCaptionSource(captionSource == "apple" ? "kaleo" : "apple")
            return
        case .showOriginal, .showTranslation, .showBoth:
            let mode = action == .showOriginal ? "original" : (action == .showTranslation ? "translation" : "both")
            setAppleDisplay(mode)
            return
        case .sentenceMode:
            setSentenceMode(!sentenceMode)
            return
        case .transcribe:
            setBackgroundTranscribe(!backgroundTranscribe)
            return
        case .obsCaption:
            setOBSHidden(!obsHidden)
            return
        case .preview:
            setPreviewOn(!previewOn)
            return
        case .reloadConfig:
            reloadConfig("快捷键")
            return
        case .restart:
            // 防止误按：4 秒内连按两下才重开
            if let t = restartArmedUntil, Date() < t {
                restartArmedUntil = nil
                restartApp("快捷键")
            } else {
                restartArmedUntil = Date().addingTimeInterval(4)
                let k = hotkeyLabels[.restart] ?? "快捷键"
                infoHUD.show("要重新启动 Presenter 吗？4 秒内再按一次 \(k)\n重开后投影回到现在这一页（约 5 秒）", on: builtInScreen(), seconds: 4)
            }
            return
        case .captionLanguage:
            if captionSource != "apple" {
                infoHUD.show("现在的字幕来源是 Kaleo；先按 \(hotkeyLabels[.captionSource] ?? "菜单") 切换到本机识别", on: builtInScreen(), seconds: 4)
            } else {
                setAppleLanguage(appleLanguage.hasPrefix("zh") ? "en-US" : "zh-CN")
            }
            return
        case .pdfNow:
            if let s = pdfNowShow() { setManual(s) }
            return
        case .welcomeNow:
            setManual("welcome")
            return
        case .clockNow:
            setManual("clock")
            return
        case .countdownNow:
            setManual("countdown")
            return
        case .auto:
            let had = manual != nil || holdUntil != nil
            manual = nil
            holdUntil = nil
            holdIndex = -1
            writeLog("恢复按时间表（取消延长和手动切换）")
            if had { infoHUD.show("已恢复按时间表", on: builtInScreen(), seconds: 3) }
        case .quit:
            NSApp.terminate(nil)
            return
        }
        tick()
    }

    // MARK: 内建屏幻灯片预览（⌃⌥V）

    /// 预览放在哪块屏：内建屏（不是投影屏时）；没有内建屏（Mac mini）就用投影屏以外的另一块
    func previewScreen() -> NSScreen? {
        let target = targetScreen()
        if let b = NSScreen.screens.first(where: { isBuiltIn($0) }), b != target { return b }
        return NSScreen.screens.first(where: { $0 != target })
    }

    /// 每次 tick 调用：投影上正在显示 PDF 就更新预览（页码、黑屏、标题、屏幕有变化才重画），否则隐藏
    func previewTick() {
        guard cfg.preview.enabled, previewOn, !restarting, let key = pdfShownKey, !pdfView.isHidden,
              panel.isVisible, let d = pdfView.document, let p = pdfView.currentPage,
              let screen = previewScreen() else {
            if slidePreview.isVisible { slidePreview.hide() }
            previewKey = ""
            return
        }
        let idx = d.index(for: p)
        let black = !blackView.isHidden
        let titles = currentSlideInfo()?.info.titles ?? []
        let k = "\(ObjectIdentifier(d).hashValue)|\(idx)|\(d.pageCount)|\(black)|\(titles.count)|\(screen.visibleFrame)|\(screen.backingScaleFactor)"
        if k == previewKey && slidePreview.isVisible { return }
        previewKey = k
        slidePreview.show(doc: d, index: idx, titles: titles, name: pdfName(key), black: black, cfg: cfg.preview, on: screen)
    }

    func setPreviewOn(_ on: Bool) {
        guard cfg.preview.enabled else {
            infoHUD.show("幻灯片预览已在 config.json 里关闭（preview.enabled）", on: builtInScreen(), seconds: 4)
            return
        }
        previewOn = on
        previewKey = ""
        writeLog(on ? "幻灯片预览：显示" : "幻灯片预览：隐藏")
        var msg = on ? "幻灯片预览：显示（投影上是 PDF 时出现在屏幕角落）" : "幻灯片预览：隐藏"
        if let k = hotkeyLabels[.preview] { msg += "\n再按 \(k) " + (on ? "隐藏" : "显示") }
        infoHUD.show(msg, on: builtInScreen(), seconds: 3)
        previewTick()
    }

    // MARK: 重新读取设置（直播中改了 config-local.json，不用重开 Presenter）

    let configFileNames = ["config.json", "config-local.json"]

    /// 两个设置文件的修改时间和大小（变了 = 有人存盘了）
    func configFilesStamp() -> String {
        return configFileNames.map { n -> String in
            guard let a = try? FileManager.default.attributesOfItem(atPath: baseDir.appendingPathComponent(n).path) else { return "-" }
            let m = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(m)/\((a[.size] as? NSNumber)?.intValue ?? 0)"
        }.joined(separator: "|")
    }

    /// 启动参数 --input / --channel / --lang 优先于设置文件
    func applyArgOverrides(_ c: inout PresenterConfig) {
        if let v = inputArg { c.caption.apple.inputDevice = v.trimmingCharacters(in: .whitespaces) }
        if let v = channelArg { c.caption.apple.channel = v }
        if let v = langArg { c.caption.apple.language = v }
    }

    /// 读设置之后记下：文件的样子（下次比对改了什么）、读设置时发现的问题、文件修改时间
    func rememberConfig(_ snapshot: PresenterConfig, problemsFrom p0: Int) {
        fileCfg = snapshot
        configProblems = p0 < problems.count ? Array(problems[p0...]) : []
        configStamp = configFilesStamp()
        configStampPending = nil
        configFilesSeen = Set(configFileNames.filter { FileManager.default.fileExists(atPath: baseDir.appendingPathComponent($0).path) })
    }

    /// 每 2 秒（periodicChecks）：设置文件存盘了 → 下一次检查时修改时间没再变（确认写完）→ 重新读取
    func checkConfigFiles() {
        guard !reviewMode, !restarting, !recordingFinished else { return }
        let s = configFilesStamp()
        if s == configStamp {
            configStampPending = nil
            return
        }
        guard s == configStampPending else {
            configStampPending = s
            return
        }
        configStampPending = nil
        if cfg.autoReloadConfig {
            reloadConfig("设置文件存盘了，自动")
        } else {
            configStamp = s
            let k = hotkeyLabels[.reloadConfig].map { "按 \($0)" } ?? "菜单 › 工具 › 重新读取设置"
            writeLog("设置文件改了（autoReloadConfig 是 false，没有自动读）")
            infoHUD.show("设置文件改了：\(k) 生效", on: builtInScreen(), seconds: 6)
        }
    }

    /// 设置文件能不能读：nil = 没问题（或没有这个文件）；否则是给人看的原因
    func configFileError(_ name: String) -> String? {
        let url = baseDir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return configFilesSeen.contains(name) ? "\(name) 不见了（被删掉或改了名字）" : nil
        }
        guard let data = try? Data(contentsOf: url) else { return "\(name) 读不出来" }
        do {
            if try JSONSerialization.jsonObject(with: data, options: []) is [String: Any] { return nil }
            return "\(name) 最外层不是 { … }"
        } catch {
            var msg = "\(name) 格式有误"
            let d = ((error as NSError).userInfo["NSDebugDescription"] as? String) ?? ""
            if let r = d.range(of: "line [0-9]+", options: .regularExpression) {
                msg += "（第 \(d[r].dropFirst(5)) 行附近）"
            }
            return msg
        }
    }

    @objc func menuReloadConfig() { reloadConfig("菜单") }

    /// 重新读取 config.json + config-local.json，和上次读到的比对，改了的设置马上生效；
    /// 只有少数几项（字幕条透明背景、caption.textSelector）要重新启动才生效。
    /// 文件格式有误（或 config-local.json 不见了）就什么都不改，仍用原来的设置
    func reloadConfig(_ why: String) {
        configStamp = configFilesStamp()
        configStampPending = nil
        let errs = configFileNames.compactMap { configFileError($0) }
        if !errs.isEmpty {
            writeLog("⚠️ 重新读取设置（\(why)）：" + errs.joined(separator: "；") + "。没有生效，仍用原来的设置")
            infoHUD.show("⚠️ 设置没有生效，仍用原来的设置\n" + errs.joined(separator: "\n")
                         + "\n常见原因：引号要英文直引号 \"，每项之间要逗号，最后一项后面不要逗号\n改好存盘后自动再读", on: builtInScreen(), seconds: 12)
            return
        }
        writeLog("===== 重新读取设置（\(why)）=====")
        let old = fileCfg               // 上次从文件读到的
        let eff = cfg                   // 正在用的（含菜单里临时改的）
        let oldNames = pdfDisplayNames
        let oldValid = validEvents
        let oldRules = rulePatterns
        let oldTerms = termsRule?.pattern
        let oldFallback = fallbackDate
        problems.removeAll { configProblems.contains($0) }
        let p0 = problems.count
        let problemsBefore = Set(problems)
        var notes: [String] = []        // 其他提示
        cfg = PresenterConfig()
        pdfDisplayNames = defaultPDFDisplayNames
        loadConfig()
        applyArgOverrides(&cfg)
        let new = cfg
        if !applyEvents(keepOnError: true) {
            cfg.events = eff.events
            cfg.pdfPatterns = eff.pdfPatterns
            notes.append("时间表有错（见下面），仍用原来的时间表")
        }
        compileRules()
        captionFrom = nil
        captionTo = nil
        validateCaption()
        computeCaptionDay()
        compileTranscriptRules()
        rememberConfig(new, problemsFrom: p0)     // Google Drive 的问题不算（只在 gdrive 改了时重新检查）

        var done: [String] = []         // 已生效
        var restart: [String] = []      // 要重新启动才生效
        let ap = new.caption.apple, oap = old.caption.apple

        // 菜单里临时改的，文件里这一项没改：照旧
        if new.obs.visibility == old.obs.visibility { cfg.obs.visibility = eff.obs.visibility }
        // 字幕条透明背景要在建窗口时设：透明 ↔ 不透明要重开
        let newClear = new.caption.background.lowercased() == "transparent"
        if newClear != (old.caption.background.lowercased() == "transparent") {
            cfg.caption.background = eff.caption.background
            restart.append("caption.background（透明 ↔ 不透明）")
        } else if newClear {
            cfg.caption.background = eff.caption.background     // 透明（或这台 Mac 不支持透明时换成的黑色）照旧
        }
        if new.caption.textSelector != old.caption.textSelector { restart.append("caption.textSelector") }

        // 时间表、PDF 文件名规则、日期格式、PDF 文件夹、今日术语文件规则
        let fileRulesChanged = new.pdfPatterns != old.pdfPatterns || new.dateFormat != old.dateFormat
            || new.nextSundayOn != old.nextSundayOn || new.pdfFolder != old.pdfFolder
            || new.glossary.enabled != old.glossary.enabled || new.glossary.termsFile != old.glossary.termsFile
        if fileRulesChanged {
            if rulePatterns != oldRules || termsRule?.pattern != oldTerms || fallbackDate != oldFallback || new.pdfFolder != old.pdfFolder {
                done.append("PDF 文件夹 / 文件名规则")
            }
        }
        let validKey: ([ValidEvent]) -> [String] = { $0.map { "\(seconds($0.t)) \($0.show)" } }
        if validKey(validEvents) != validKey(oldValid) {
            if let w = rebuildTimelineForReload(oldValid: oldValid, eff: eff) {
                notes.append(w)
            } else {
                done.append("时间表")
            }
        }
        if pdfDisplayNames != oldNames { done.append("pdfNames") }
        if new.extendMinutes != old.extendMinutes || new.warnSeconds != old.warnSeconds || new.warnFor != old.warnFor {
            done.append("extend")
        }

        // Google Drive 下载
        if new.gdrive != old.gdrive {
            let g = new.gdrive, og = old.gdrive
            if g.enabled != og.enabled || g.rclone != og.rclone || g.remote != og.remote
                || g.folderId != og.folderId || g.serviceAccountFile != og.serviceAccountFile {
                problems.removeAll { $0 == gdriveSetupProblem }
                gdriveReady = false
                gdriveSetupProblem = nil
                gdriveExe = nil
                setupGDrive()
            }
            done.append("gdrive")
        }
        if fileRulesChanged || new.gdrive != old.gdrive {
            rescanNow()
            if gdriveReady {
                startGDriveFetch(pdfKeys(), force: false, reason: "设置改了，重新检查", announce: false)
                startTermsFetch()
            }
            // 正在显示的 PDF 换成了别的文件：换上（停在同一页）
            if let k = pdfShownKey, let u = scan.matches[k], docCache[k]?.url != u { reloadShownPDFKeepingPage() }
        }

        // 字幕显示时段
        if new.caption.when != old.caption.when || new.caption.showDuring != old.caption.showDuring
            || new.caption.from != old.caption.from || new.caption.to != old.caption.to {
            done.append("字幕时段（caption.when / showDuring / from / to）")
        }
        // 字幕条样式
        let c = new.caption, oc = old.caption
        if c.heightPercent != oc.heightPercent || c.overlay != oc.overlay {
            layoutContent()
            done.append("字幕条大小 / 位置")
        }
        if c.color != oc.color || c.background != oc.background || c.lines != oc.lines || c.marginPercent != oc.marginPercent {
            applyCaptionStyle()
            done.append("字幕条颜色 / 行数 / 留白")
        }
        if c.mode != oc.mode { setCaptionMode(c.mode); done.append("caption.mode") }
        if c.pageZoom != oc.pageZoom { applySourceMode(); done.append("caption.pageZoom") }
        if c.url != oc.url {
            if sourceRequested { loadSource("设置里的网址改了") }
            done.append("caption.url")
        }
        if c.reloadIfStaleMinutes != oc.reloadIfStaleMinutes || ap.clearAfterSeconds != oap.clearAfterSeconds { done.append("caption 其他") }
        if c.source != oc.source {
            setCaptionSource(c.source)
            if captionSource == c.source { done.append("caption.source") } else { notes.append("本机识别不可用，字幕来源仍是 Kaleo") }
        }

        // 本机识别
        var restartRecognizer = false
        if ap.language != oap.language {
            appleLanguage = ap.language
            restartRecognizer = true
            done.append("识别语言 \(languageName(ap.language))")
        }
        if ap.translateTo != oap.translateTo { restartRecognizer = true; done.append("translateTo") }
        if ap.inputDevice != oap.inputDevice || ap.channel != oap.channel {
            restartRecognizer = true
            done.append("音频输入 \(ap.inputDevice.isEmpty ? "系统默认" : ap.inputDevice)" + (ap.channel > 0 ? " 第 \(ap.channel) 路" : ""))
        }
        if ap.display != oap.display {
            appleDisplay = ap.display
            if recognizer?.running == true { transcriptHeaderPending = true }
            refreshCaptionDisplay()
            done.append("字幕显示原文/译文")
        }
        if ap.sentenceMode != oap.sentenceMode {
            sentenceMode = ap.sentenceMode
            recognizer?.sentenceMode = ap.sentenceMode
            done.append("整句翻译")
        }
        if ap.translationQuality != oap.translationQuality {
            highFidelity = ap.translationQuality != "fast"
            recognizer?.highFidelity = highFidelity
            done.append("翻译质量")
        }
        if ap.sentenceMaxSeconds != oap.sentenceMaxSeconds || ap.sentencePauseSeconds != oap.sentencePauseSeconds
            || ap.autoPunctuation != oap.autoPunctuation || ap.pauseComma != oap.pauseComma || ap.pausePeriod != oap.pausePeriod {
            if let r = recognizer {
                r.sentenceMaxSeconds = ap.sentenceMaxSeconds
                r.sentencePause = ap.sentencePauseSeconds
                r.autoPunctuation = ap.autoPunctuation
                r.pauseComma = ap.pauseComma
                r.pausePeriod = ap.pausePeriod
            }
            done.append("整句 / 补标点的秒数")
        }
        if ap.transcribeStart != oap.transcribeStart || ap.transcribeStop != oap.transcribeStop {
            slideInfo = [:]
            slideWant = nil
            updateSlideInfo()
            done.append("识别开始/结束标记")
        }
        if ap.transcribeStopDelay != oap.transcribeStopDelay || ap.saveTranscript != oap.saveTranscript { done.append("识别记录设置") }
        if ap.backgroundTranscribe != oap.backgroundTranscribe {
            notes.append("backgroundTranscribe 只在启动时用；现在要开/关后台识别请按 \(hotkeyLabels[.transcribe] ?? "菜单")")
        }
        if restartRecognizer, let r = recognizer, r.running { startRecognizer("设置改了") }

        // OBS 字幕
        let o = new.obs, oo = old.obs
        if o.enabled != oo.enabled || o.port != oo.port {
            captionServer?.stop()
            captionServer = nil
            startCaptionServer()
            done.append(o.enabled ? "OBS 字幕页 http://127.0.0.1:\(o.port)/caption" + (o.port != oo.port ? "（端口改了：OBS 里的网址也要改）" : "") : "OBS 字幕页已关")
        }
        if o.lines != oo.lines || o.heightPercent != oo.heightPercent || o.bottomPercent != oo.bottomPercent
            || o.marginPercent != oo.marginPercent || o.background != oo.background || o.color != oo.color {
            done.append("OBS 字幕样式（OBS 里的网页几秒内自动刷新）")
        }
        if o.visibility != oo.visibility { done.append("obs.visibility") }

        // 其他
        if new.preview != old.preview {
            previewKey = ""
            previewTick()
            done.append("幻灯片预览")
        }
        if new.glossary != old.glossary {
            rebuildGlossary("设置改了")
            done.append("术语表设置")
        }
        if !transcriptRulesEqual(new.transcriptRules, old.transcriptRules) || new.transcriptDefault != old.transcriptDefault {
            done.append("字幕记录分文件（下一段识别开始用）")
        }
        if new.hotkeys != old.hotkeys {
            hotKeys.unregisterAll()
            hotkeyActions = [:]
            hotkeyCombos = [:]
            hotkeyLabels = [:]
            hotkeyReport = []
            hotkeyProblems = 0
            setupHotkeys()
            done.append("快捷键" + (hotkeyProblems > 0 ? "（有 ⚠️，见菜单“快捷键”）" : ""))
        }
        if new.screenName != old.screenName {
            if currentScene.isVisible { placePanel() }
            layoutContent()
            done.append("screenName")
        }
        if new.disk != old.disk {
            checkDisk(force: true)
            done.append("磁盘提醒")
        }
        if new.upload != old.upload { done.append("upload") }
        if new.hotkeyStats != old.hotkeyStats { done.append("hotkeyStats") }
        if new.autoReloadConfig != old.autoReloadConfig {
            done.append("autoReloadConfig = \(new.autoReloadConfig)")
        }

        let newProblems = problems.filter { !problemsBefore.contains($0) }
        writeLog("重新读取设置：" + (done.isEmpty ? "没有要改的设置" : "已生效 " + done.joined(separator: "、")))
        for r in restart { writeLog("⚠️ 要重新启动 Presenter 才生效：\(r)") }
        for n in notes { writeLog("⚠️ " + n) }
        for p in newProblems { writeLog("⚠️ " + p) }

        var lines: [String] = []
        if done.isEmpty && restart.isEmpty && notes.isEmpty {
            lines.append("设置已重新读取：没有要改的设置")
        } else if !done.isEmpty {
            lines.append("✅ 设置已生效：" + done.joined(separator: "、"))
        } else {
            lines.append("设置已重新读取")
        }
        if !restart.isEmpty {
            lines.append("⚠️ 要重新启动 Presenter 才生效：" + restart.joined(separator: "、")
                         + (hotkeyLabels[.restart].map { "（4 秒内连按两下 \($0)）" } ?? ""))
        }
        lines += notes.map { "⚠️ " + $0 }
        lines += newProblems.prefix(5).map { "⚠️ " + $0 }
        infoHUD.show(lines.joined(separator: "\n"), on: builtInScreen(), seconds: restart.isEmpty && notes.isEmpty && newProblems.isEmpty ? 5 : 10)
        tick()
    }

    func transcriptRulesEqual(_ a: [[String: Any]], _ b: [[String: Any]]) -> Bool {
        func text(_ x: [[String: Any]]) -> Data? {
            return try? JSONSerialization.data(withJSONObject: x, options: [.sortedKeys])
        }
        return text(a) == text(b)
    }

    /// 时间表改了：按新时间表重排今天的时间。延长、手动切换尽量保留（同一个画面）；
    /// 新时间表里退出时间已经过了的，不换（免得 Presenter 马上退出），返回提示
    func rebuildTimelineForReload(oldValid: [ValidEvent], eff: PresenterConfig) -> String? {
        let now = appNow()
        let oldTimeline = timeline
        let oldHold = (index: holdIndex, until: holdUntil)
        let oldManual = (scene: manual, index: manualIndex)
        let oldChecked = gdriveRechecked
        func tag(_ e: TimelineEvent) -> String { return "\(e.show)@\(e.at.timeIntervalSince1970)" }
        let holdShow = holdUntil != nil && holdIndex >= 0 && holdIndex < oldTimeline.count ? oldTimeline[holdIndex].show : nil
        let manualShow = manual != nil && manualIndex >= 0 && manualIndex < oldTimeline.count ? oldTimeline[manualIndex].show : nil
        let checkedTags = Set(oldChecked.compactMap { $0 < oldTimeline.count ? tag(oldTimeline[$0]) : nil })

        // 测试模式的时间表从启动时排起：照原来的起点重排
        if testMode, let first = oldTimeline.first {
            buildTimeline(first.at.addingTimeInterval(-1.5))
        } else {
            buildTimeline(now)
        }
        if let hs = holdShow {
            if let j = timeline.indices.last(where: { timeline[$0].show == hs && timeline[$0].at <= now }) {
                holdIndex = j
            } else {
                holdIndex = -1
                holdUntil = nil
                writeLog("新时间表里找不到延长中的“\(showLabel(hs))”，取消延长")
            }
        }
        if let ms = manualShow { manualIndex = manualIndexFor(ms, now: now) }
        gdriveRechecked = Set(timeline.indices.filter { checkedTags.contains(tag(timeline[$0])) })

        let wasQuit: Bool = { if case .quit = currentScene { return true }; return false }()
        if !wasQuit, sceneForEvent(baseIndex(now)) == .quit {
            validEvents = oldValid
            timeline = oldTimeline
            holdIndex = oldHold.index
            holdUntil = oldHold.until
            manual = oldManual.scene
            manualIndex = oldManual.index
            gdriveRechecked = oldChecked
            cfg.events = eff.events
            let msg = "新时间表的退出时间已经过了：时间表没有改（免得 Presenter 马上退出）"
            writeLog("⚠️ " + msg + "；仍用 " + timelineSummary(" → "))
            return msg
        }
        return nil
    }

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
            if !a.hasPrefix("-psn_") { args.append(a) }
            i += 1
        }
        if atArg != nil { args += ["--at", hms(appNow())] }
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

    // MARK: 菜单栏

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        statusItem.button?.title = "⏱"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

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

    func periodicChecks() {
        requestScan()
        checkDisk()
        checkConfigFiles()
        let noScreen = !testMode && targetScreen() == nil
        if noScreen != noScreenWarn {
            noScreenWarn = noScreen
            if noScreen {
                writeLog("⚠️ 没检测到外接投影屏（请用“扩展”模式，不要镜像）")
            } else if let s = targetScreen() {
                writeLog("投影屏：\(screenLabel(s))")
            }
        }
    }

    /// 现在及以后要用到的 PDF 有没有缺
    func upcomingPDFMissing() -> Bool {
        guard scan.checked else { return false }
        let from = max(sceneIndex, 0)
        for i in timeline.indices where i >= from && isPDFShow(timeline[i].show) {
            if pdfURL(for: timeline[i].show) == nil { return true }
        }
        return false
    }

    var hasWarning: Bool {
        if hotkeyProblems > 0 || !problems.isEmpty || noScreenWarn || diskLevel > 0 { return true }
        if gdriveStatus.values.contains(where: { $0.hasPrefix("⚠️") }) { return true }
        if scan.checked && !scan.readable { return true }
        return upcomingPDFMissing()
    }

    func updateStatusTitle(_ now: Date) {
        var t: String
        switch currentScene {
        case .waiting:
            if let next = timeline.first(where: { $0.at > now }) {
                t = "⏱" + shortTime(next.at)
            } else {
                t = "⏱"
            }
        case .welcome:
            t = "👋欢迎页"
        case .clock:
            t = "🕐时钟"
        case .countdown(let target):
            let left = max(0, Int(ceil(target.timeIntervalSince(now))))
            t = "⏳\(left / 60):" + pad2(left % 60)
        case .pdf:
            if pdfShownKey != nil, let doc = pdfView.document, let page = pdfView.currentPage {
                t = "📄\(doc.index(for: page) + 1)/\(doc.pageCount)"
            } else {
                t = "📄缺PDF"
            }
        case .quit:
            t = "⏱结束"
        }
        if let u = holdUntil { t += "→" + shortTime(u) }
        if captionVisible { t += captionSource == "apple" ? "🎙" : "💬" }
        if obsHidden { t += "🚫" }                   // OBS 字幕手动关闭中
        if !blackView.isHidden { t = "⬛" + t }
        if hasWarning { t = "⚠️" + t }
        if t != lastTitle {
            statusItem.button?.title = t
            lastTitle = t
        }
    }

    func folderStatus() -> String {
        if scan.permissionDenied {
            return "⚠️ 没有权限读取“下载”文件夹：系统设置 › 隐私与安全性 › 文件和文件夹 › Presenter，打开“下载文件夹”，然后重新打开 Presenter"
        }
        return "⚠️ PDF 文件夹无法读取：\(scan.error)"
    }

    func pdfStatus(_ key: String) -> String {
        if let u = scan.matches[key] {
            var s = "✅ \(u.lastPathComponent)"
            if let n = scan.counts[key], n > 1 { s += "（有 \(n) 个符合，用最新的）" }
            return s
        }
        if testMode, pdfURL(for: key) != nil { return "（测试）用 pdf/sample.pdf 代替" }
        if !scan.checked { return "检查中…" }
        if !scan.readable { return "⚠️ 无法读取文件夹" }
        return "⚠️ 找不到（规则 \(rulePatterns[key] ?? cfg.pdfPatterns[key] ?? "?")）"
    }

    /// 主菜单里的一行 PDF 摘要，例如“pdf1 ✅ · pdf2 ⚠️”
    func pdfSummary() -> String {
        if scan.checked && !scan.readable { return "⚠️ 无法读取 PDF 文件夹" }
        let parts = pdfKeys().map { key -> String in
            if pdfURL(for: key) != nil { return "\(pdfName(key)) ✅" }
            if gdriveBusyKeys.contains(key) { return "\(pdfName(key)) 下载中…" }
            return scan.checked ? "\(pdfName(key)) ⚠️ 缺" : "\(pdfName(key)) 检查中…"
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    func captionDuringText() -> String {
        var t = cfg.caption.showDuring.map { showLabel($0) }.joined(separator: "、")
        if let f = captionFrom, let e = captionTo {
            t += "（\(f.h):\(pad2(f.m))–\(e.h):\(pad2(e.m))）"
        } else if let f = captionFrom {
            t += "（\(f.h):\(pad2(f.m)) 起）"
        } else if let e = captionTo {
            t += "（到 \(e.h):\(pad2(e.m))）"
        }
        return t
    }

    func captionDayText() -> String {
        if let f = captionForced {
            return f ? "今天：启动参数要求显示（--caption），\(captionDuringText()) 时显示" : "今天：启动参数要求不显示（--nocaption）"
        }
        switch cfg.caption.when {
        case "always": return "设置为每天：\(captionDuringText()) 时自动显示"
        case "never": return "设置为不自动显示（可手动打开）"
        case "sunday":
            return captionToday ? "今天是星期天：\(captionDuringText()) 时自动显示" : "今天不是星期天：不自动显示（可手动打开）"
        default:
            return captionToday ? "今天是本月第一个星期天：\(captionDuringText()) 时自动显示"
                                : "今天不是本月第一个星期天：不自动显示（可手动打开）"
        }
    }

    func captionTextStatus() -> String {
        if let at = captionTextAt { return "文字：✅ 最近更新 \(hms(at))" }
        if sourceRequested { return "文字：等待中（开始翻译后出现）" }
        return "文字：—"
    }

    /// 启动提示框和“再次打开”提示框里的状态
    func statusLines() -> [String] {
        var lines: [String] = []
        lines.append("时间表：" + timelineSummary(" · "))
        lines.append("当前：\(currentScene.label)" + (manual == nil ? "" : "（手动）"))
        if scan.checked && !scan.readable { lines.append(folderStatus()) }
        for key in pdfKeys() { lines.append("\(pdfName(key))：\(pdfStatus(key))") }
        if gdriveReady {
            for key in pdfKeys() { lines.append("Google Drive \(pdfName(key))：\(gdriveStatus[key] ?? "—")") }
        }
        if !scan.unused.isEmpty {
            lines.append("注意：这些 PDF 含今天日期但不符合规则，不会使用：" + scan.unused.prefix(3).joined(separator: "、"))
        }
        if let sc = targetScreen() {
            lines.append("投影屏：✅ \(screenLabel(sc))")
        } else if testMode {
            lines.append("投影屏：未检测到（测试模式在本屏中间小窗预览）")
        } else {
            lines.append("投影屏：⚠️ 未检测到，接上投影（扩展模式）后才会显示")
        }
        if captionToday {
            lines.append("实时翻译：✅ 今天在 \(captionDuringText()) 时显示在投影下方（来源：\(captionSourceText())）")
        } else if let t = hotkeyLabels[.caption] {
            lines.append("实时翻译：今天不自动显示（需要时按 \(t)）")
        }
        if captionSource == "apple" && cfg.glossary.enabled { lines.append(glossaryInfo) }
        if backgroundTranscribe {
            var s = "后台识别：✅ 开，本机识别结果记到 transcripts/" + (captionSource == "kaleo" ? "（Kaleo 文字另存 *_Kaleo.txt）" : "")
            if let k = hotkeyLabels[.transcribe] { s += "　·　关闭：\(k)" }
            lines.append(s)
        }
        if captionToday && cfg.obs.enabled { lines.append(obsStatusText()) }
        if hotkeyProblems > 0 { lines.append("快捷键：⚠️ 有冲突，详见菜单栏图标") }
        for p in problems { lines.append("⚠️ \(p)") }
        var control = "控制：点菜单栏图标"
        if let e = hotkeyLabels[.extend] { control += "　·　延长当前画面：\(e)" }
        if let r = hotkeyLabels[.restart] { control += "　·　重新启动：连按两下 \(r)" }
        if let q = hotkeyLabels[.quit] { control += "　·　退出：\(q)" }
        lines.append(control)
        return lines
    }

    func addInfo(_ menu: NSMenu, _ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    func addAction(_ menu: NSMenu, _ action: HotAction?, _ title: String, _ selector: Selector,
                   on: Bool = false, object: Any? = nil) {
        var text = title
        if let a = action, let label = hotkeyLabels[a] { text += "      " + label }
        let item = NSMenuItem(title: text, action: selector, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        item.representedObject = object
        menu.addItem(item)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addInfo(menu, "时间表" + (testMode ? "（测试）" : "") + "：")
        for (i, e) in timeline.enumerated() {
            let mark = i == sceneIndex ? "▶ " : "　 "
            var line = "\(mark)\(shortTime(e.at))  \(showLabel(e.show))"
            if let u = holdUntil, holdIndex == i { line += "（已延长到 \(shortTime(u))）" }
            addInfo(menu, line)
        }
        addInfo(menu, "当前：\(currentScene.label)" + (manual == nil ? "（自动）" : "（手动）"))
        menu.addItem(NSMenuItem.separator())

        // PDF：主菜单只放一行摘要和“重新下载”，其余放进“PDF 文件”二级菜单
        addInfo(menu, "PDF：" + pdfSummary())
        let gdOn = cfg.gdrive.enabled && !noGDrive
        if gdOn && gdriveReady {
            addAction(menu, nil, gdriveBusyKeys.isEmpty ? "从 Google Drive 重新下载" : "正在从 Google Drive 下载…（点击可排队再下载一次）",
                      #selector(menuGDriveFetch))
        }
        let pdfItem = NSMenuItem(title: "PDF 文件", action: nil, keyEquivalent: "")
        let pm = NSMenu()
        addInfo(pm, "PDF 文件夹：\(pdfFolderURL.path)")
        if scan.checked && !scan.readable { addInfo(pm, folderStatus()) }
        for key in pdfKeys() { addInfo(pm, "\(pdfName(key))：\(pdfStatus(key))") }
        if !scan.unused.isEmpty {
            addInfo(pm, "注意：含今天日期但不符合规则（不会使用）：")
            for name in scan.unused.prefix(6) { addInfo(pm, "　　\(name)") }
        }
        if gdOn {
            pm.addItem(NSMenuItem.separator())
            if gdriveReady {
                addInfo(pm, "Google Drive 文件夹：\(cfg.gdrive.folderId)")
                for key in pdfKeys() { addInfo(pm, "　\(pdfName(key))：\(gdriveStatus[key] ?? "—")") }
            } else {
                addInfo(pm, "Google Drive：⚠️ \(gdriveSetupProblem ?? "没有启用")")
            }
        }
        pm.addItem(NSMenuItem.separator())
        addAction(pm, nil, "重新检查 PDF / 重新载入当前 PDF", #selector(menuReload))
        addAction(pm, nil, "打开 PDF 文件夹", #selector(menuOpenPDFFolder))
        if gdOn && gdriveReady {
            addAction(pm, nil, "在浏览器打开 Google Drive 文件夹", #selector(menuGDriveOpen))
        }
        pdfItem.submenu = pm
        menu.addItem(pdfItem)
        addJumpMenu(menu)
        if let sc = targetScreen() {
            addInfo(menu, "投影屏：✅ \(screenLabel(sc))")
        } else {
            addInfo(menu, testMode ? "投影屏：未检测到（测试模式用小窗预览）" : "投影屏：⚠️ 未检测到（需要“扩展”模式，不要镜像）")
        }
        for p in problems { addInfo(menu, "⚠️ \(p)") }
        if let free = diskFreeGB {
            addInfo(menu, (diskLevel > 0 ? "磁盘：⚠️ 只剩 " : "磁盘：✅ 剩余 ") + gbText(free)
                    + (diskLevel > 0 ? "（低于 \(gbText(diskLevel == 2 ? cfg.disk.criticalGB : cfg.disk.warnGB))，请清理旧的 OBS 录像）" : ""))
        }
        menu.addItem(NSMenuItem.separator())

        addAction(menu, .extend, "延长当前画面 +\(durationText(extendStep))", #selector(menuExtend))
        // 手动切换（到时间表的下一个时间点自动恢复）
        var seen: [String] = []
        for e in timeline where e.show != "quit" && !seen.contains(e.show) {
            seen.append(e.show)
            var title = "显示 \(showLabel(e.show))"
            var action: HotAction?
            var on = false
            switch e.show {
            case "welcome":
                action = .welcomeNow
                on = manual == .welcome
            case "clock":
                action = .clockNow
                on = manual == .clock
            case "countdown":
                title = "开始倒计时（\(Int(countdownLength(at: -1))) 秒）"
                action = .countdownNow
                if case .countdown? = manual { on = true }
            default:
                on = manual == .pdf(e.show)
            }
            addAction(menu, action, title, #selector(menuShow(_:)), on: on, object: e.show)
        }
        addAction(menu, .pdfNow, "立即显示 PDF（当前或下一个）", #selector(menuPDFNow))
        addAction(menu, .auto, "恢复按时间表（取消延长和手动切换）", #selector(menuAuto),
                  on: manual == nil && holdUntil == nil)
        addAction(menu, .black, "黑屏", #selector(menuBlack), on: !blackView.isHidden)
        if cfg.preview.enabled {
            addAction(menu, .preview, "幻灯片预览（本机屏幕角落：上一页 / 投影中 / 下一页）", #selector(menuPreviewToggle), on: previewOn)
        }
        addInfo(menu, "（手动切换到下一个时间点自动恢复按时间表）")
        menu.addItem(NSMenuItem.separator())

        // 实时翻译
        let capItem = NSMenuItem(title: "实时翻译" + (captionVisible ? "（显示中）" : ""), action: nil, keyEquivalent: "")
        let cm = NSMenu()
        addInfo(cm, captionDayText())
        cm.addItem(NSMenuItem.separator())
        addInfo(cm, "字幕来源：")
        addAction(cm, nil, "Kaleo 网页", #selector(menuSourceKaleo), on: captionSource == "kaleo")
        addAction(cm, nil, "本机识别 + 翻译（Apple）", #selector(menuSourceApple), on: captionSource == "apple")
        addAction(cm, .captionSource, "切换字幕来源", #selector(menuSourceToggle))
        cm.addItem(NSMenuItem.separator())
        addAction(cm, .caption, "显示/隐藏（切换）", #selector(menuCaptionToggle))
        addAction(cm, nil, "自动（按日期和时间表）", #selector(menuCaptionAuto), on: captionOverride == nil)
        addAction(cm, nil, "显示", #selector(menuCaptionOn), on: captionOverride == true)
        addAction(cm, nil, "隐藏", #selector(menuCaptionOff), on: captionOverride == false)
        addInfo(cm, "（手动显示/隐藏到下一个自动开关时间为止）")
        cm.addItem(NSMenuItem.separator())
        // 本机识别
        addInfo(cm, "本机识别：\(appleStatus)")
        if let p = recognizer?.translationProblem { addInfo(cm, "翻译：⚠️ \(p)") }
        addAction(cm, nil, "识别普通话（翻成英语）", #selector(menuAppleZh), on: appleLanguage.hasPrefix("zh"))
        addAction(cm, nil, "识别英语（翻成中文）", #selector(menuAppleEn), on: appleLanguage.hasPrefix("en"))
        addAction(cm, .captionLanguage, "切换识别语言", #selector(menuAppleLangToggle))
        addAction(cm, .showBoth, "显示：原文 + 译文", #selector(menuAppleBoth), on: appleDisplay == "both")
        addAction(cm, .showTranslation, "显示：只显示译文", #selector(menuAppleTranslation), on: appleDisplay == "translation")
        addAction(cm, .showOriginal, "显示：只显示原文", #selector(menuAppleOriginal), on: appleDisplay == "original")
        addAction(cm, .sentenceMode, "整句翻译（一句说完再翻，更准）", #selector(menuSentenceToggle), on: sentenceMode)
        addAction(cm, .transcribe, "后台识别并记录（不管字幕来源和是否显示）", #selector(menuTranscribeToggle), on: backgroundTranscribe)
        if hasSlideMarks {
            for k in pdfKeys() {
                if let i = slideInfo[k], i.hasMarks { addInfo(cm, "　按幻灯片标记自动开关：\(pdfName(k)) \(i.rangesText)") }
            }
            if let t = slideStopAt { addInfo(cm, "　\(Int(max(0, t.timeIntervalSinceNow))) 秒后停止后台识别") }
        } else {
            addInfo(cm, "　今天的 PDF 里没有识别标记（不自动开关）")
        }
        addAction(cm, nil, "翻译质量：高保真（Apple Intelligence 可用时）", #selector(menuQualityHigh), on: highFidelity)
        addAction(cm, nil, "翻译质量：快速", #selector(menuQualityFast), on: !highFidelity)
        if let st = recognizer?.translationStats, !st.isEmpty { addInfo(cm, st) }
        // 术语表和字幕记录
        let gItem = NSMenuItem(title: "术语表和字幕记录" + (glossaryProblems.isEmpty ? "" : " ⚠️"), action: nil, keyEquivalent: "")
        let gm = NSMenu()
        addInfo(gm, glossaryInfo)
        if let g = glossary, !g.todayTerms.isEmpty {
            let shown = g.todayTerms.prefix(12).joined(separator: "、")
            addInfo(gm, "今日术语：" + shown + (g.todayTerms.count > 12 ? " 等 \(g.todayTerms.count) 个" : ""))
        }
        if gdriveReady && cfg.glossary.fromGoogleDrive, let st = gdriveStatus["terms"] { addInfo(gm, "Google Drive 今日术语：\(st)") }
        if uploadReady && cfg.glossary.localFromGoogleDrive, let st = gdriveStatus["glossaryLocal"] {
            addInfo(gm, "Google Drive 教会术语表：\(st)")
        }
        if !glossaryProblems.isEmpty { addInfo(gm, "⚠️ 术语表有 \(glossaryProblems.count) 行看不懂（详见日志）") }
        addAction(gm, nil, "打开教会术语表 glossary-local.csv", #selector(menuOpenGlossary))
        if let t = scan.terms { addAction(gm, nil, "打开今日术语 \(t.lastPathComponent)", #selector(menuOpenTerms)) }
        addAction(gm, nil, "重新载入术语表", #selector(menuReloadGlossary))
        gm.addItem(NSMenuItem.separator())
        addAction(gm, nil, "打开今天的字幕记录", #selector(menuOpenTranscript))
        addAction(gm, nil, reviewBusy ? "正在复查…" : "复查最近一天的字幕记录（生成 review 文件）", #selector(menuReview))
        addAction(gm, nil, "打开字幕记录文件夹", #selector(menuOpenTranscriptFolder))
        gItem.submenu = gm
        cm.addItem(gItem)
        addInfo(cm, "音频输入：\(cfg.caption.apple.inputDevice.isEmpty ? "系统默认输入" : cfg.caption.apple.inputDevice)"
                + (cfg.caption.apple.channel > 0 ? "，第 \(cfg.caption.apple.channel) 路" : ""))
        if let names = recognizer?.inputNames(), !names.isEmpty {
            addInfo(cm, "这台 Mac 的音频输入：" + names.joined(separator: "、"))
        }
        cm.addItem(NSMenuItem.separator())
        // OBS
        addInfo(cm, obsStatusText())
        if cfg.obs.enabled && captionServer != nil {
            addAction(cm, nil, "复制 OBS 字幕网址（浏览器来源用）", #selector(menuCopyOBSURL))
            addAction(cm, nil, "在浏览器里预览 OBS 字幕页", #selector(menuOpenOBSPage))
            addAction(cm, nil, "OBS 字幕：跟投影字幕条一起显示/隐藏", #selector(menuOBSSame), on: cfg.obs.visibility == "same")
            addAction(cm, nil, "OBS 字幕：字幕时段内一直显示（投影上隐藏也显示）", #selector(menuOBSAuto), on: cfg.obs.visibility == "auto")
            addAction(cm, .obsCaption, "OBS 字幕：手动关闭（只关直播画面，投影照旧）", #selector(menuOBSHiddenToggle), on: obsHidden)
        }
        cm.addItem(NSMenuItem.separator())
        // Kaleo
        addInfo(cm, "Kaleo 网页：" + (sourceRequested ? sourceState : "未载入（需要时自动载入）"))
        addInfo(cm, captionTextStatus())
        if let p = captionPath { addInfo(cm, "文字区域：\(p)") }
        addAction(cm, nil, "显示方式：提取文字（大字）", #selector(menuCaptionText), on: captionMode == "text")
        addAction(cm, nil, "显示方式：原网页", #selector(menuCaptionPage), on: captionMode == "page")
        cm.addItem(NSMenuItem.separator())
        addAction(cm, nil, "重新载入翻译网页", #selector(menuCaptionReload))
        addAction(cm, nil, "打开可点击的翻译网页窗口（首次设置用）", #selector(menuCaptionSetup))
        addAction(cm, nil, "保存网页结构和截图（发给开发者调整用）", #selector(menuCaptionDump))
        capItem.submenu = cm
        menu.addItem(capItem)
        menu.addItem(NSMenuItem.separator())

        let tools = NSMenuItem(title: "工具", action: nil, keyEquivalent: "")
        let tm = NSMenu()
        addAction(tm, nil, "打开 Presenter 文件夹", #selector(menuOpenBase))
        addAction(tm, nil, "查看日志", #selector(menuOpenLog))
        addAction(tm, .reloadConfig, "重新读取设置（config-local.json，不用重开）", #selector(menuReloadConfig))
        addInfo(tm, cfg.autoReloadConfig ? "　改了设置文件存盘后会自动重新读取" : "　自动重新读取已关（autoReloadConfig）")
        tm.addItem(NSMenuItem.separator())
        if uploadReady {
            addAction(tm, nil, uploadBusy ? "正在上传记录到 Google Drive…" : "上传记录到 Google Drive（现在）", #selector(menuUploadNow))
            addInfo(tm, "上次上传：\(uploadStatus)")
        } else {
            addInfo(tm, "上传记录到 Google Drive：没有设置（config-local.json 的 upload.url / token）")
        }
        tools.submenu = tm
        menu.addItem(tools)

        let hk = NSMenuItem(title: hotkeyProblems > 0 ? "快捷键 ⚠️" : "快捷键", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for line in hotkeyReport { sub.addItem(NSMenuItem(title: line, action: nil, keyEquivalent: "")) }
        sub.addItem(NSMenuItem.separator())
        sub.addItem(NSMenuItem(title: obsSummary, action: nil, keyEquivalent: ""))
        sub.addItem(NSMenuItem(title: "修改：在 config-local.json 里改 hotkeys，存盘后自动生效", action: nil, keyEquivalent: ""))
        hk.submenu = sub
        menu.addItem(hk)
        menu.addItem(NSMenuItem.separator())

        addAction(menu, .restart, "重新启动 Presenter（投影回到现在这页）", #selector(menuRestart))
        let quit = NSMenuItem(title: "退出 Presenter", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc func menuShow(_ sender: NSMenuItem) {
        guard let show = sender.representedObject as? String else { return }
        setManual(show)
    }
    @objc func menuExtend() { run(.extend) }
    @objc func menuPDFNow() { run(.pdfNow) }
    @objc func menuAuto() { run(.auto) }
    @objc func menuBlack() { run(.black) }
    @objc func menuCaptionToggle() { run(.caption) }
    @objc func menuTranscribeToggle() { setBackgroundTranscribe(!backgroundTranscribe) }
    @objc func menuSourceKaleo() { setCaptionSource("kaleo") }
    @objc func menuSourceApple() { setCaptionSource("apple") }
    @objc func menuSourceToggle() { run(.captionSource) }
    @objc func menuAppleZh() { setAppleLanguage("zh-CN") }
    @objc func menuAppleEn() { setAppleLanguage("en-US") }
    @objc func menuAppleLangToggle() { run(.captionLanguage) }
    @objc func menuAppleBoth() { setAppleDisplay("both") }
    @objc func menuAppleTranslation() { setAppleDisplay("translation") }
    @objc func menuAppleOriginal() { setAppleDisplay("original") }
    @objc func menuSentenceToggle() { run(.sentenceMode) }
    @objc func menuQualityHigh() { setHighFidelity(true) }
    @objc func menuQualityFast() { setHighFidelity(false) }
    @objc func menuOpenGlossary() {
        let url = glossaryFileURLs().first ?? baseDir.appendingPathComponent("glossary-local.csv")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? "中文,English,中文常被识别成,英文常被识别成,方向\n".write(to: url, atomically: true, encoding: .utf8)
        }
        openInTextEdit(url)
    }
    @objc func menuOpenTerms() {
        if let t = scan.terms { openInTextEdit(t) }
    }
    @objc func menuReloadGlossary() {
        rescanNow()
        rebuildGlossary("手动重新载入", announce: true)
    }
    @objc func menuOpenTranscript() {
        // 正在写的那个文件；没有就打开今天最近写的那个
        if let url = lastTranscriptURL ?? transcripts(on: dayString(appNow())).last,
           FileManager.default.fileExists(atPath: url.path) {
            openInTextEdit(url)
        } else {
            infoHUD.show("今天还没有字幕记录（本机识别开始后才有）", on: builtInScreen(), seconds: 4)
        }
    }
    @objc func menuReview() {
        if let d = newestTranscriptDay() {
            runReview(transcripts(on: d))
        } else {
            infoHUD.show("还没有字幕记录（本机识别开始后才有）", on: builtInScreen(), seconds: 4)
        }
    }
    @objc func menuOpenTranscriptFolder() {
        try? FileManager.default.createDirectory(at: transcriptFolder, withIntermediateDirectories: true, attributes: nil)
        _ = NSWorkspace.shared.open(transcriptFolder)
    }
    @objc func menuCaptionAuto() { setCaptionOverride(nil) }
    @objc func menuCaptionOn() { setCaptionOverride(true) }
    @objc func menuCaptionOff() { setCaptionOverride(false) }
    @objc func menuCaptionText() { setCaptionMode("text") }
    @objc func menuCaptionPage() { setCaptionMode("page") }
    @objc func menuCaptionReload() { loadSource("手动重新载入") }
    @objc func menuCaptionSetup() { openCaptionSetupWindow() }
    @objc func menuCaptionDump() { dumpCaptionPage() }
    @objc func menuCopyOBSURL() {
        guard let s = captionServer else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s.url, forType: .string)
        infoHUD.show("已复制：\(s.url)\n在 OBS 里：来源 › + › 浏览器，粘贴到“URL”", on: builtInScreen(), seconds: 5)
    }
    @objc func menuOpenOBSPage() {
        guard let s = captionServer, let u = URL(string: s.url) else { return }
        _ = NSWorkspace.shared.open(u)
    }
    @objc func menuOBSSame() {
        cfg.obs.visibility = "same"
        infoHUD.show("OBS 字幕：跟投影字幕条一起显示/隐藏", on: builtInScreen(), seconds: 3)
    }
    @objc func menuOBSAuto() {
        cfg.obs.visibility = "auto"
        infoHUD.show("OBS 字幕：字幕时段内一直显示（投影上按 ⌃⌥T 隐藏时也显示）", on: builtInScreen(), seconds: 3)
    }
    @objc func menuReload() {
        rescanNow()
        if pdfShownKey == nil { tick() } else { reloadShownPDFKeepingPage() }
    }
    @objc func menuGDriveFetch() {
        startGDriveFetch(pdfKeys(), force: true, reason: "手动重新下载", announce: true)
        startTermsFetch()
        startGlossaryLocalFetch()
    }
    @objc func menuGDriveOpen() {
        if let u = URL(string: "https://drive.google.com/drive/folders/\(cfg.gdrive.folderId)") { NSWorkspace.shared.open(u) }
    }

    /// 重新载入正在显示的 PDF（文件更新了），停在原来那一页
    func reloadShownPDFKeepingPage() {
        guard let k = pdfShownKey else { return }
        var index = 0
        if let d = pdfView.document, let p = pdfView.currentPage { index = d.index(for: p) }
        docCache[k] = nil
        badFiles.removeAll()
        guard let doc = loadDoc(k) else { return }
        pdfView.document = doc
        if let p = doc.page(at: min(index, doc.pageCount - 1)) { pdfView.go(to: p) }
        pdfView.autoScales = true
        hidePDFScrollers()
    }
    @objc func menuOpenPDFFolder() { _ = NSWorkspace.shared.open(pdfFolderURL) }
    @objc func menuOpenBase() { _ = NSWorkspace.shared.open(baseDir) }
    @objc func menuOpenLog() {
        if let u = logFileURL { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }
    @objc func menuQuit() { NSApp.terminate(nil) }

    // MARK: 状态提示框

    func showLaunchHUD() {
        if launchHUDShown { return }
        launchHUDShown = true
        var title = "Presenter 已启动" + (testMode ? "（测试模式）" : "")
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
        writeLog("PDF 文件夹：\(pdfFolderURL.path)")
        for key in pdfKeys() { writeLog("\(pdfName(key)) 规则：\(rulePatterns[key] ?? "（无效）")") }
        writeLog("延长：每次 +\(durationText(extendStep))；PDF 结束前 \(durationText(warnLead)) 提醒")
        writeLog("实时翻译：\(captionDayText())；网址 \(cfg.caption.url)；显示方式 \(captionMode)")
        writeLog("字幕来源：\(captionSourceText())；本机识别：\(recognizer == nil ? appleStatus : "可用")；音频输入 \(cfg.caption.apple.inputDevice)")
        if let names = recognizer?.inputNames() { writeLog("这台 Mac 的音频输入：" + names.joined(separator: "、")) }
        if gdriveReady, let exe = gdriveExe {
            writeLog("Google Drive：rclone = \(exe.path)；\(gdriveAccountText)；文件夹 \(cfg.gdrive.folderId)；下载到 \(pdfFolderURL.path)")
        }
        writeLog("本机识别：整句翻译\(sentenceMode ? "开" : "关")（最多等 \(cfg.caption.apple.sentenceMaxSeconds) 秒，停顿 \(cfg.caption.apple.sentencePauseSeconds) 秒算一句）；翻译\(highFidelity ? "高保真" : "快速")；字幕记录\(cfg.caption.apple.saveTranscript ? "保存到 transcripts 文件夹" : "不保存")")
        if cfg.caption.apple.saveTranscript {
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
            ? "投影上是 PDF 时显示在本机屏幕 \(cfg.preview.position)（宽 \(Int(cfg.preview.widthPercent))%，最高 \(Int(cfg.preview.heightPercent))%）"
              + (previewScreen().map { "，\(screenLabel($0))" } ?? "")
            : "关（preview.enabled）"))
        for line in hotkeyReport { writeLog("快捷键 " + line) }
        writeLog(obsSummary)
        for p in problems { writeLog("⚠️ " + p) }
    }
}
