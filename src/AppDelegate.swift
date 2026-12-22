import Cocoa
import WebKit
import PDFKit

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

    // 放映模式（--slides / --keynote）：投影上是别的程序在放映，Presenter 只显示字幕条、转发翻页键，没有时间表
    // （deckMode / slidesMode / keynoteMode 在 AppDelegate+Deck.swift）
    var deckApp: DeckApp?               // nil = 平时的时间表模式
    // Google Slides 模式（--slides）：投影上是专用 Chrome 放映
    var slidesURLArg: String?           // --slides 后面的网址（优先于 slides.url）
    var slides: SlidesChrome?
    var slidesFullscreenDone = false    // 启动后（和菜单“重新连接”后）自动移到投影屏并全屏：只做一次
    // Keynote 模式（--keynote）：投影上是 Keynote 的“在窗口中播放”，Presenter 用 AppleScript 控制（AppDelegate+Keynote.swift）
    var keynoteFileArg: String?         // --keynote 后面的文件（优先于 keynote.file）
    var keynote: KeynoteRemote?
    var keynoteStatus: KeynoteStatus?   // 每秒问一次：在不在放映、第几页、哪些页跳过
    var keynoteAsking = false
    var keynoteAttaching = false        // 正在打开文件 / 找 Keynote 最前面的文件
    var keynoteWasPlaying = false
    var keynoteNotFullSince: Date?      // 放映中、投影屏上没有全屏的 Keynote 窗口：从什么时候开始
    var keynoteNotFullWarned = false    // 这一场放映已经提醒过“没有全屏”
    var keynoteAXPrompted = false       // 这次运行已经请系统问过“辅助功能”权限
    var keynoteFullscreening = false    // 正在开始放映、移到投影屏、全屏（这期间不提醒“没有全屏”）
    var keynoteProblem = ""             // 上次问状态的错误（变了才写日志）
    // 放映模式的内建屏预览（AppDelegate+DeckPreview.swift）
    var deckPDF: PDFDocument?           // 整份幻灯片的 PDF（Slides 从 Google 下载、Keynote 导出，存在 slides-cache/）
    var deckPDFKey = ""                 // deckPDF 是哪份（Slides 文件 ID / keynote-文件名）
    var deckPDFInfo = ""                // 菜单里显示的预览 PDF 状态
    var deckPDFLoading = false
    var deckPDFRetried: Set<String> = []   // 页数对不上时自动重新下载过的（每份只自动一次）
    var deckPage: (index: Int, total: Int)?   // 放映现在第几页（从 1 算，不算跳过的页）、共几页
    var deckPageAsking = false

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
    let configFileNames = ["config.json", "config-local.json"]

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
}
