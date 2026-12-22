import Foundation

// MARK: - 设置与时间表

struct EventSpec: Equatable {
    var at: String
    var show: String
}

struct ValidEvent {
    var t: HMSTime
    var show: String
}

struct TimelineEvent {
    var at: Date
    var show: String
}

let defaultEventSpecs: [EventSpec] = [
    EventSpec(at: "09:10:00", show: "welcome"),
    EventSpec(at: "09:12:00", show: "pdf1"),
    EventSpec(at: "10:18:00", show: "welcome"),
    EventSpec(at: "10:21:00", show: "clock"),
    EventSpec(at: "10:28:30", show: "countdown"),
    EventSpec(at: "10:30:00", show: "pdf2"),
    EventSpec(at: "12:15:00", show: "quit"),
]

let defaultPDFPatterns: [String: String] = [
    "pdf1": "^[A-Z][a-z]+-{date}\\.pdf$",
    "pdf2": "^{date}\\.pdf$",
]

let defaultHotkeys: [String: [String]] = [
    "next": ["ctrl+alt+right", "ctrl+alt+down"],
    "prev": ["ctrl+alt+left", "ctrl+alt+up"],
    "first": ["ctrl+alt+1"],
    "black": ["ctrl+alt+b"],
    "extend": ["ctrl+alt+e"],
    "auto": ["ctrl+alt+r"],
    "caption": ["ctrl+alt+t"],
    "captionSource": ["ctrl+alt+s"],
    "captionLanguage": ["ctrl+alt+l"],
    "showOriginal": ["ctrl+alt+o"],
    "showTranslation": ["ctrl+alt+y"],
    "showBoth": ["ctrl+alt+a"],
    "sentenceMode": ["ctrl+alt+j"],
    "transcribe": ["ctrl+alt+m"],
    "pdfNow": ["ctrl+alt+p"],
    "obsCaption": ["ctrl+alt+c"],
    "preview": ["ctrl+alt+v"],
    "restart": ["ctrl+alt+shift+r"],
    "reloadConfig": ["ctrl+alt+g"],
    "slidesFullscreen": ["ctrl+alt+f"],
    "quit": ["ctrl+alt+escape"],
]

/// 舞台页画面（其余名字都是 PDF）
let stageShows: Set<String> = ["welcome", "clock", "countdown", "quit"]

func isPDFShow(_ show: String) -> Bool {
    return !stageShows.contains(show)
}

/// PDF 在菜单和提示里显示的名字（config.json 的 pdfNames）
let defaultPDFDisplayNames: [String: String] = ["pdf1": "主日学", "pdf2": "敬拜"]
var pdfDisplayNames = defaultPDFDisplayNames

func pdfName(_ key: String) -> String {
    if let n = pdfDisplayNames[key], !n.isEmpty { return n }
    return key
}

func showLabel(_ show: String) -> String {
    switch show {
    case "welcome": return "欢迎页"
    case "clock": return "时钟"
    case "countdown": return "倒计时"
    case "quit": return "退出"
    default: return pdfName(show)
    }
}

struct AppleCaptionConfig: Equatable {
    var language = "zh-CN"              // 识别语言：zh-CN（普通话）或 en-US（英语）
    var translateTo = "auto"            // auto = 翻成另一种；none = 不翻译
    var inputDevice = ""                // 音频输入设备名字（包含即可）；空 = 系统默认输入
    var channel = 0                     // 0 = 混合所有输入；1、2 = 只用第几路输入
    var display = "both"                // both（原文 + 译文）| translation | original
    var clearAfterSeconds: Double = 15
    var sentenceMode = true             // 整句翻译：一句说完再翻（⌃⌥J 切换）
    var sentenceMaxSeconds: Double = 7  // 整句翻译最多等几秒
    var sentencePauseSeconds: Double = 1.2   // 停顿几秒算一句说完
    var translationQuality = "high"     // high（高保真，Apple Intelligence 可用时）| fast
    var saveTranscript = true           // 把识别和翻译存到 transcripts/（文件名见 transcripts 设置）
    var autoPunctuation = "zh"          // 按停顿补标点：zh（只对普通话）| all | off
    var pauseComma: Double = 0.3        // 停顿几秒补逗号
    var pausePeriod: Double = 0.8       // 停顿几秒补句号
    var backgroundTranscribe = false    // 启动时就打开“后台识别并记录”（⌃⌥M 随时开关）
    // 按幻灯片自动开关后台识别：PDF 某一页的文字里有这些词 = 从这页开始识别 / 到这页停止识别
    // （比对时不看空格、全角半角、繁简体）。当天 PDF 里没有这些词就不自动开关
    var transcribeStart: [String] = ["#识别开始#", "请会众打开圣经", "本周背诵经文"]
    var transcribeStop: [String] = ["#识别结束#", "完全的奉献(生 459-1/4)", "赞美之泉 (领1-91) 让赞美飞揚", "回应诗歌"]
    var transcribeStopDelay: Double = 10    // 翻到“结束”那页后再识别几秒才停（别切掉最后一句；这期间翻回来就不停）
}

struct GlossaryConfig: Equatable {
    var enabled = true
    var files: [String] = ["glossary-local.csv", "glossary-bible.csv", "glossary.csv"]   // 前面的优先
    var beforeTranslation = true        // 翻译前把术语换成译名
    var fuzzy = "today"                 // 读音相同的自动纠正：today（只对今日术语）| all | off
    var fuzzyMinLength = 3              // 几个字以上的词才做读音纠正
    var pdfTerms = true                 // 今天 PDF 里出现的术语和名字算今日术语
    var termsFile = "^terms-{date}\\.(csv|txt)$"   // 今日术语文件（在 Presenter 文件夹或下载文件夹）
    var fromGoogleDrive = true          // 也从 Google Drive 文件夹下载今日术语文件
    var localFromGoogleDrive = true     // 从 Google Drive 文件夹下载教会术语表（Google 表格 glossary-local），替换本机的 glossary-local.csv
}

struct CaptionConfig: Equatable {
    var source = "kaleo"                // kaleo（Kaleo 网页）| apple（本机识别 + 翻译）
    var apple = AppleCaptionConfig()
    var url = ""                        // Kaleo 翻译网页，在 config-local.json 的 caption.url 里填
    var when = "firstSunday"            // firstSunday | sunday | always | never
    var showDuring: [String] = ["pdf2"]
    var from = "10:40:00"               // 几点开始自动显示（空 = 画面一开始就显示）
    var to = ""                         // 几点停止自动显示（空 = 一直到画面结束）
    var heightPercent: Double = 20
    var lines = 3
    var mode = "text"                   // text（提取文字显示大字）| page（显示原网页）
    var textSelector = ""
    var color = "#ffffff"
    var background = "#000000"
    var overlay = true                  // true = 叠加在 PDF 下部（PDF 保持全屏）；false = PDF 缩到上方 4/5
    var pageZoom: Double = 1.5
    var reloadIfStaleMinutes: Double = 10
    var marginPercent: Double = 10      // 字幕左右各留白多少（占屏幕宽度的百分比）
}

/// OBS 字幕叠加：Presenter 在本机提供一个网页，OBS 用“浏览器”来源加到所有场景上
struct OBSCaptionConfig: Equatable {
    var enabled = true
    var port = 8765
    var visibility = "same"             // same = 跟投影字幕条一起显示/隐藏；auto = 字幕时段内一直显示（投影上手动隐藏也照样显示）
    var lines = 3                       // 原文 + 译文时：原文 1 行、译文 2 行
    var heightPercent: Double = 15      // 占视频高度的百分比
    var bottomPercent: Double = 4       // 离视频底边多远
    var marginPercent: Double = 10      // 左右各留白多少
    var background = "rgba(0,0,0,0.55)"
    var color = "#ffffff"
}

/// 内建屏上的幻灯片预览（直播操作用）：投影上正在显示 PDF 时，在 Mac 自己的屏幕角落显示上一页、当前页、下一页
struct PreviewConfig: Equatable {
    var enabled = true                  // false = 不显示（⌃⌥V 也打不开）
    var position = "bottomLeft"         // bottomLeft | bottomRight | topLeft | topRight
    var widthPercent: Double = 20       // 占内建屏宽度的百分比
    var heightPercent: Double = 67      // 占内建屏高度（不含菜单栏和程序坞）的最大百分比；放不下时自动缩小
    var showCurrent = true              // 中间也显示投影上的当前页（红框）
}

/// sun / Sunday / 周日 / 星期天 / 礼拜六 … → 1（星期天）… 7（星期六）；不认识返回 nil
func parseWeekday(_ text: String) -> Int? {
    let names: [String: Int] = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7,
                                "日": 1, "天": 1, "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7]
    var k = text.trimmingCharacters(in: .whitespaces).lowercased()
    for p in ["星期", "周", "礼拜"] where k.hasPrefix(p) { k = String(k.dropFirst(p.count)) }
    if k.isEmpty { return nil }
    return names[String(k.prefix(3))] ?? names[k]
}

let weekdayShort = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

/// 字幕记录按时段分文件：days 空 = 每天；from/to 为 HH:MM[:SS]（含 from，不含 to）
struct TranscriptRule {
    var days: Set<Int> = []             // 1 = 星期天 … 7 = 星期六（Calendar 的 weekday）
    var from: HMSTime = (0, 0, 0)
    var to: HMSTime = (0, 0, 0)
    var name = ""
    var text = ""                       // 日志里显示的原样设置
}

let defaultTranscriptRules: [[String: Any]] = [
    ["days": ["sun"], "from": "09:15", "to": "10:25", "name": "{pdf1}_{date}"],
    ["days": ["sun"], "from": "10:30", "to": "12:10", "name": "Worship_{date}"],
]
let defaultTranscriptName = "transcript_{date}_{hour}"

struct PresenterConfig {
    var events: [EventSpec] = defaultEventSpecs
    var transcriptRules: [[String: Any]] = defaultTranscriptRules
    var transcriptDefault = defaultTranscriptName
    var autoReloadConfig = true         // 直播中改了 config-local.json / config.json：存盘后自动重新读取（⌃⌥G 随时手动重读）
    var hotkeyStats = true              // 记录每次按快捷键（hotkey-usage.csv），退出前在日志里写报告
    var nextSundayOn: Set<Int> = [6, 7] // 这几天（默认星期五、六）没有今天的文件时，改用接下来那个星期天的文件；空 = 不顺延
    var pdfFolder = "~/Downloads"
    var dateFormat = "yyyyMMdd"
    var pdfPatterns: [String: String] = defaultPDFPatterns
    var screenName = ""
    var hotkeys: [String: [String]] = defaultHotkeys
    var extendMinutes: Double = 2
    var warnSeconds: Double = 60
    var warnFor: [String]?              // nil = 所有 PDF
    var caption = CaptionConfig()
    var gdrive = GDriveConfig()
    var glossary = GlossaryConfig()
    var obs = OBSCaptionConfig()
    var preview = PreviewConfig()
    var upload = UploadConfig()
    var disk = DiskConfig()
    var slides = SlidesConfig()
    var keynote = KeynoteConfig()
}

/// Keynote 模式（--keynote）：投影上是 Keynote 的“在窗口中播放”，Presenter 只显示字幕条，用 AppleScript 翻页
struct KeynoteConfig: Equatable {
    var file = ""                       // 启动时打开哪个文件（.pptx / .key；启动参数 --keynote 文件 优先）；空 = 控制 Keynote 最前面的文件。本机的写在 config-local.json
    var captionHeightPercent: Double = 0    // 字幕条占投影屏高度的百分比；0 = 用 caption.heightPercent
    var transcriptName = "{keynote}_{date}" // 字幕记录文件名：{keynote} = 文件名，{date} = 日期，{hour} = 几点
}

/// Google Slides 模式（--slides）：投影上是专用 Chrome 放映 Google Slides，Presenter 只显示字幕条，翻页快捷键转给 Chrome
struct SlidesConfig: Equatable {
    var url = ""                        // 默认打开哪份 Slides（启动参数 --slides 网址 优先）；本机的写在 config-local.json
    var present = true                  // true = 打开放映网址（…/present），一打开就是放映画面；false = 打开原网址，自己点“幻灯片放映”
    var chrome = "/Applications/Google Chrome.app"
    var profile = "~/Library/Application Support/Presenter/chrome-profile"   // 专用 Chrome 的配置文件夹（登录 Google 一次以后记住）
    var port = 9222                     // Chrome 远程调试端口（只在本机）
    var fullscreenOnLaunch = true       // 连上 Chrome 后自动移到投影屏并全屏（已经在投影屏全屏的不动）
    var captionHeightPercent: Double = 0    // 字幕条占投影屏高度的百分比（盖在 Slides 下部）；0 = 用 caption.heightPercent
    var transcriptName = "{slides}_{date}"  // 字幕记录文件名：{slides} = Slides 标题，{date} = 日期，{hour} = 几点
}

/// 磁盘剩余空间提醒：磁盘满了 macOS 会暂停 Presenter（2026-11-29 直播时发生过），OBS 也录不下去
struct DiskConfig: Equatable {
    var warnGB: Double = 15             // 低于这个数：内建屏橙色提醒（每 15 分钟再提醒一次）
    var criticalGB: Double = 5          // 低于这个数：红色提醒（每分钟一次）
    var checkSeconds: Double = 60       // 多久检查一次
    var recordingFolder = "~/Movies"    // OBS 录像所在的文件夹（提醒里显示它占了多少）；空 = 不显示
}

enum Scene: Equatable {
    case waiting
    case welcome
    case clock
    case countdown(Date)   // 倒计时结束时刻
    case pdf(String)       // PDF 名称（config 里 pdfs 的键）
    case slides            // 放映模式（Google Slides / Keynote）：别的程序放映，Presenter 只显示字幕条
    case quit

    var isVisible: Bool {
        switch self {
        case .welcome, .clock, .countdown, .pdf, .slides: return true
        case .waiting, .quit: return false
        }
    }

    var label: String {
        switch self {
        case .waiting: return "等待"
        case .welcome: return "欢迎页"
        case .clock: return "时钟"
        case .countdown: return "倒计时"
        case .pdf(let k): return pdfName(k)
        case .slides: return "放映（Slides / Keynote）"
        case .quit: return "退出"
        }
    }

    /// 与时间表里 show 对应的名字
    var key: String {
        switch self {
        case .welcome: return "welcome"
        case .clock: return "clock"
        case .countdown: return "countdown"
        case .pdf(let k): return k
        case .slides: return "slides"
        case .waiting, .quit: return ""
        }
    }
}
