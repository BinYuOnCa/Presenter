import Foundation
#if compiler(>=6.2)
import Speech
import Translation
import AVFoundation
import CoreAudio
import AudioToolbox
#endif

// MARK: - 本机实时字幕：Apple 语音识别 + Apple 翻译（需要 macOS 26，并用 Xcode 26 编译）

func languageName(_ id: String) -> String {
    if id.hasPrefix("zh") { return "普通话" }
    if id.hasPrefix("en") { return "英语" }
    return id
}

/// 本机识别的统一接口。具体实现只在 Xcode 26（Swift 6.2）编译、macOS 26 上运行时才有
protocol LiveRecognizer: AnyObject {
    var running: Bool { get }
    var retryAt: Date? { get }
    var statusText: String { get }
    var translationProblem: String? { get }
    var translationStats: String { get }
    var glossary: CaptionGlossary? { get set }
    var sentenceMode: Bool { get set }          // 整句翻译：一句说完再翻
    var sentenceMaxSeconds: Double { get set }  // 整句翻译最多等几秒
    var sentencePause: Double { get set }       // 停顿几秒算一句说完
    var highFidelity: Bool { get set }          // 高保真翻译（macOS 26.4，Apple Intelligence 可用时）
    var onUpdate: ((String, String) -> Void)? { get set }   // 原文、译文
    var onStatus: ((String) -> Void)? { get set }
    var onRecord: ((CaptionRecord) -> Void)? { get set }    // 每一句（写字幕记录）
    var onCaption: ((CaptionEvent) -> Void)? { get set }    // 字幕变化（滚动字幕用）
    var autoPunctuation: String { get set }     // 按停顿补标点：zh | all | off
    var pauseComma: Double { get set }          // 停顿几秒补逗号
    var pausePeriod: Double { get set }         // 停顿几秒补句号
    func start(language: String, target: String, device: String, channel: Int)
    func stop()
    func clearIfIdle(after seconds: TimeInterval)
    func inputNames() -> [String]
}

#if compiler(>=6.2)

struct LiveCaptionError: LocalizedError {
    let message: String
    var errorDescription: String? { return message }
}

/// 转换音频时，每段音频只交给转换器一次
final class OnceFlag {
    var used = false
}

/// 音频线程记下“安静”的时段（秒，从开始识别算起，和识别结果里的时间对得上），用来按停顿补标点。
/// 安静的标准随现场音量自动调整：取最近约半分钟音量的低处和高处的中间
final class PauseTracker {
    private let lock = NSLock()
    private var seconds: Double = 0
    private var silences: [(start: Double, end: Double)] = []
    private var quietSince: Double?
    private var levels: [Float] = []
    private var threshold: Float = -200

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        seconds = 0
        silences = []
        quietSince = nil
        levels = []
        threshold = -200
    }

    /// 音频线程：每一段送进识别器的声音
    func feed(_ buf: AVAudioPCMBuffer) {
        let n = Int(buf.frameLength)
        let sr = buf.format.sampleRate
        guard n > 0, sr > 0 else { return }
        var sum: Double = 0
        if let f = buf.floatChannelData {
            let ch = f[0]
            for i in 0..<n {
                let v = Double(ch[i])
                sum += v * v
            }
        } else if let d = buf.int16ChannelData {
            let ch = d[0]
            for i in 0..<n {
                let v = Double(ch[i]) / 32768.0
                sum += v * v
            }
        }
        let rms = (sum / Double(n)).squareRoot()
        let db = Float(20 * log10(max(rms, 1e-7)))
        lock.lock()
        defer { lock.unlock() }
        let t0 = seconds
        seconds += Double(n) / sr
        levels.append(db)
        if levels.count > 400 { levels.removeFirst(levels.count - 400) }
        if levels.count >= 30 {
            let sorted = levels.sorted()
            let low = max(sorted[sorted.count / 10], -80)
            let high = sorted[sorted.count * 7 / 10]
            threshold = high - low >= 12 ? (low + high) / 2 : -200    // 音量高低差不多（一直在放音乐等）：不判断停顿
        }
        if db < threshold {
            if quietSince == nil { quietSince = t0 }
        } else if let q = quietSince {
            silences.append((start: q, end: t0))
            if silences.count > 400 { silences.removeFirst(silences.count - 400) }
            quietSince = nil
        }
    }

    /// 和 [from, to] 重叠的安静时段（正在安静的算到现在）
    func quiet(from: Double, to: Double) -> [(start: Double, end: Double)] {
        lock.lock()
        defer { lock.unlock() }
        var out = silences.filter { $0.end > from && $0.start < to }
        if let q = quietSince, q < to { out.append((start: q, end: seconds)) }
        return out
    }

    var now: Double {
        lock.lock()
        defer { lock.unlock() }
        return seconds
    }
}

/// 建立 Apple 翻译会话（本机识别和字幕复查共用）
@available(macOS 26.0, *)
enum TranslatorFactory {
    static func translationID(_ id: String) -> String {
        if id.hasPrefix("zh") { return "zh-Hans" }
        if id.hasPrefix("en") { return "en" }
        return id
    }

    /// high = 高保真：macOS 26.4 起可用，Apple Intelligence 可用时用它的模型，否则自动用普通模型
    @MainActor
    static func make(source: String, target: String, high: Bool) async -> (session: TranslationSession?, problem: String?) {
        let src = Locale.Language(identifier: translationID(source))
        let dst = Locale.Language(identifier: translationID(target))
        let status = await LanguageAvailability().status(from: src, to: dst)
        switch status {
        case .installed:
            #if compiler(>=6.3)
            if high {
                if #available(macOS 26.4, *) {
                    return (TranslationSession(installedSource: src, target: dst, preferredStrategy: .highFidelity), nil)
                }
            }
            #endif
            return (TranslationSession(installedSource: src, target: dst), nil)
        case .supported:
            return (nil, "翻译语言还没下载：系统设置 › 通用 › 语言与地区 › 翻译语言，下载中文（普通话）和英语")
        case .unsupported:
            return (nil, "不支持\(languageName(source))到\(languageName(target))的翻译")
        @unknown default:
            return (nil, "无法确定翻译语言的状态")
        }
    }
}

@available(macOS 26.0, *)
final class LiveCaptionEngine: LiveRecognizer {
    private(set) var running = false
    private(set) var retryAt: Date?
    private(set) var statusText = "未启动"
    private(set) var translationProblem: String?
    private(set) var translationStats = ""
    var glossary: CaptionGlossary?
    var sentenceMode = true
    var sentenceMaxSeconds: Double = 7
    var sentencePause: Double = 1.2
    var highFidelity = true {
        didSet {
            guard highFidelity != oldValue, running, !target.isEmpty else { return }
            Task { @MainActor in await self.setUpTranslator() }
        }
    }
    var onUpdate: ((String, String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onRecord: ((CaptionRecord) -> Void)?
    var onCaption: ((CaptionEvent) -> Void)?
    var autoPunctuation = "zh"
    var pauseComma: Double = 0.3
    var pausePeriod: Double = 0.8

    private let pauses = PauseTracker()
    private var lastFinalEnd: Double = -1       // 上一段原文最后一个词结束的时间（秒）
    private var lastFinalText = ""
    private var timingLogged = false

    /// 等着翻译的一句
    private struct PendingUnit {
        let time: Date
        let raw: String
        let fixed: String
        let fixes: [CaptionFix]
        let sent: String
    }

    private var buffer: [String] = []           // 整句翻译：还没送去翻译的识别段落（原文）
    private var bufferStart = Date()
    private var lastFinal = Date()
    private var flushScheduled = false
    private var pendingUnits: [PendingUnit] = []
    private var durations: [Double] = []
    private var translatedCount = 0

    private var generation = 0
    private var language = "zh-CN"
    private var target = ""
    private var startTask: Task<Void, Never>?
    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var translator: TranslationSession?
    private var configObserver: NSObjectProtocol?
    private var analyzerFormat: AVAudioFormat?
    private var channel = 0
    private var audioRestarts: [Date] = []

    private var finals: [String] = []
    private var translations: [String] = []
    private var volatileText = ""
    private var translating = false
    private var lastActivity = Date()

    func start(language: String, target: String, device: String, channel: Int) {
        stop()
        generation += 1
        let gen = generation
        self.language = language
        self.target = target
        self.channel = channel
        audioRestarts = []
        running = true
        retryAt = nil
        translationProblem = nil
        finals = []
        translations = []
        volatileText = ""
        lastActivity = Date()
        lastFinalEnd = -1
        lastFinalText = ""
        timingLogged = false
        onCaption?(.clear)
        publish()
        setStatus("启动中…")
        startTask = Task { @MainActor in
            do {
                try await self.run(gen: gen, device: device, channel: channel)
            } catch {
                self.fail(error.localizedDescription, gen: gen, retryAfter: 30)
            }
        }
    }

    func stop() {
        flushOnStop()
        generation += 1
        let wasRunning = running
        running = false
        flushScheduled = false
        startTask?.cancel()
        startTask = nil
        if let o = configObserver {
            NotificationCenter.default.removeObserver(o)
            configObserver = nil
        }
        if let e = engine {
            e.inputNode.removeTap(onBus: 0)
            e.stop()
        }
        engine = nil
        analyzerFormat = nil
        continuation?.finish()
        continuation = nil
        if let a = analyzer {
            Task { await a.cancelAndFinishNow() }
        }
        analyzer = nil
        translator = nil
        translating = false
        if wasRunning { setStatus("已停止") }
    }

    /// 停止时：还没翻译的句子也记进字幕记录
    private func flushOnStop() {
        if !buffer.isEmpty {
            let raw = Self.join(buffer, zh: language.hasPrefix("zh"))
            let c = glossary?.correct(raw, language: language) ?? (text: raw, fixes: [CaptionFix]())
            onRecord?(CaptionRecord(time: bufferStart, language: language, raw: raw, fixed: c.text, fixes: c.fixes,
                                    sent: "", translated: "", seconds: 0))
            buffer = []
        }
        for u in pendingUnits { record(u, translated: "", seconds: 0) }
        pendingUnits = []
    }

    private func fail(_ message: String, gen: Int, retryAfter: TimeInterval) {
        guard gen == generation else { return }
        stop()
        retryAt = Date().addingTimeInterval(retryAfter)
        setStatus("⚠️ \(message)")
    }

    func inputNames() -> [String] {
        return Self.inputDevices().map { $0.name }
    }

    func clearIfIdle(after seconds: TimeInterval) {
        guard seconds > 0, running else { return }
        let hasText = !finals.isEmpty || !translations.isEmpty || !volatileText.isEmpty
        if hasText && Date().timeIntervalSince(lastActivity) > seconds {
            finals = []
            translations = []
            volatileText = ""
            lastFinalText = ""
            onCaption?(.clear)
            publish()
        }
    }

    @MainActor
    private func run(gen: Int, device: String, channel: Int) async throws {
        // 1. 权限（第一次会弹出询问）
        guard await Self.requestMicrophone() else {
            throw LiveCaptionError(message: "没有麦克风权限：系统设置 › 隐私与安全性 › 麦克风，打开 Presenter")
        }
        if !(await Self.requestSpeechAuthorization()) {
            writeLog("⚠️ 本机识别：没有“语音识别”权限，可能无法识别（系统设置 › 隐私与安全性 › 语音识别）")
        }
        guard gen == generation else { return }

        // 2. 识别模型
        guard SpeechTranscriber.isAvailable else {
            throw LiveCaptionError(message: "这台 Mac 不支持本机语音识别")
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw LiveCaptionError(message: "本机识别不支持\(languageName(language))")
        }
        // 带每个词的时间（按停顿补标点用）
        let transcriber = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        let installed = await SpeechTranscriber.installedLocales
        let isInstalled = installed.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            if !isInstalled { setStatus("正在下载\(languageName(language))识别模型…（第一次需要几分钟）") }
            try await request.downloadAndInstall()
        }
        guard gen == generation else { return }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw LiveCaptionError(message: "识别模型没有可用的音频格式")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        guard gen == generation else {
            cont.finish()
            await analyzer.cancelAndFinishNow()
            return
        }
        self.analyzer = analyzer
        self.continuation = cont
        self.analyzerFormat = format

        // 3. 翻译
        await setUpTranslator()
        guard gen == generation else { return }

        // 4. 音频输入
        pauses.reset()
        let engine = AVAudioEngine()
        let picked = Self.selectInput(engine: engine, wanted: device)
        try startAudio(engine)
        self.engine = engine
        // 切换输入设备、刚启动时，系统常会发“音频设置有变化”的通知：引擎还在运行就不管，停了就原地重新接上
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self?.audioConfigChanged(gen: gen)
            }
        }

        var st = "✅ 正在识别\(languageName(language))"
        if !target.isEmpty { st += "，翻成\(languageName(target))" }
        st += "（\(picked.name)）"
        if !picked.ok { st = "⚠️ 找不到“\(device)”，" + st }
        if let p = translationProblem { st += "；⚠️ \(p)" }
        setStatus(st)

        // 5. 结果
        for try await result in transcriber.results {
            if gen != generation { return }
            if result.isFinal {
                handle(punctuated(result.text), isFinal: true)
            } else {
                handle(String(result.text.characters), isFinal: false)
            }
        }
        if gen == generation {
            throw LiveCaptionError(message: "识别意外结束，稍后自动重新开始")
        }
    }

    /// 装上音频“水龙头”并启动引擎（按当前的输入格式）
    private func startAudio(_ e: AVAudioEngine) throws {
        guard let format = analyzerFormat, let cont = continuation else {
            throw LiveCaptionError(message: "识别器还没准备好")
        }
        e.inputNode.removeTap(onBus: 0)
        let inFormat = e.inputNode.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw LiveCaptionError(message: "音频输入不可用")
        }
        guard let converter = AVAudioConverter(from: inFormat, to: format) else {
            throw LiveCaptionError(message: "无法转换音频格式")
        }
        Self.configure(converter, channel: channel, inputChannels: inFormat.channelCount)
        e.inputNode.installTap(onBus: 0, bufferSize: 4096, format: inFormat,
                               block: Self.makeTap(converter: converter, format: format, continuation: cont, pauses: pauses))
        e.prepare()
        try e.start()
    }

    private func audioConfigChanged(gen: Int) {
        guard gen == generation, let e = engine else { return }
        if e.isRunning {
            writeLog("本机识别：音频设置有变化，引擎仍在运行，继续")
            return
        }
        let now = Date()
        audioRestarts = audioRestarts.filter { now.timeIntervalSince($0) < 30 }
        if audioRestarts.count >= 3 {
            fail("音频设备一直在变化，30 秒后重新开始", gen: gen, retryAfter: 30)
            return
        }
        audioRestarts.append(now)
        do {
            try startAudio(e)
            writeLog("本机识别：音频设置有变化，已重新接上音频")
        } catch {
            fail("音频设备有变化：\(error.localizedDescription)", gen: gen, retryAfter: 5)
        }
    }

    private func handle(_ text: String, isFinal: Bool) {
        lastActivity = Date()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isFinal {
            volatileText = ""
            if !t.isEmpty {
                let shown = glossary?.correct(t, language: language).text ?? t
                onCaption?(.committed(shown))
                finals.append(shown)
                if finals.count > 30 { finals.removeFirst(finals.count - 30) }
                if buffer.isEmpty { bufferStart = Date() }
                buffer.append(t)
                lastFinal = Date()
                checkFlush()
            }
        } else {
            // 还在变的文字：只按术语表改（读音纠正等这一段定下来再做）
            volatileText = glossary?.correct(t, language: language, fuzzyOK: false).text ?? t
        }
        onCaption?(.volatile(volatileText))
        publish()
    }

    /// 按停顿补标点：识别结果里有每个词的时间，再对照音频里安静的时段，
    /// 词与词之间停顿超过 pauseComma 秒补逗号，超过 pausePeriod 秒补句号（英文 , .）。已有标点的地方不补
    private func punctuated(_ text: AttributedString) -> String {
        let plain = String(text.characters)
        let zh = language.hasPrefix("zh")
        guard autoPunctuation == "all" || (autoPunctuation == "zh" && zh) else { return plain }
        var pieces: [(s: String, a: Double, b: Double)] = []
        for run in text.runs {
            let piece = String(text[run.range].characters)
            if let r = run.audioTimeRange {
                pieces.append((s: piece, a: r.start.seconds, b: r.end.seconds))
            } else if pieces.isEmpty {
                pieces.append((s: piece, a: -1, b: -1))
            } else {
                pieces[pieces.count - 1].s += piece
            }
        }
        let comma = zh ? "，" : ","
        let period = zh ? "。" : "."
        let timedIdx = pieces.indices.filter { pieces[$0].a >= 0 && pieces[$0].b >= pieces[$0].a }
        guard let fi = timedIdx.first, let li = timedIdx.last else {
            // 没有时间信息：只在两段之间补逗号
            if !timingLogged {
                timingLogged = true
                writeLog("本机识别：识别结果没有词的时间，只在每段之间补逗号")
            }
            var out = plain
            if zh && !lastFinalText.isEmpty && !Self.endsWithPunct(lastFinalText) && !Self.startsWithPunct(plain) {
                out = comma + plain
            }
            lastFinalText = out
            return out
        }
        if !timingLogged {
            timingLogged = true
            writeLog(String(format: "本机识别：按停顿补标点（这段的词在 %.1f–%.1f 秒，音频已到 %.1f 秒）",
                            pieces[fi].a, pieces[li].b, pauses.now))
        }
        // 可以补标点的位置：-1 = 这段开头（和上一段之间），i = 第 i 个词后面；值 = (时间, 停顿秒数)
        var bounds: [Int: (t: Double, p: Double)] = [:]
        let first = pieces[fi]
        if lastFinalEnd >= 0, !lastFinalText.isEmpty, !Self.endsWithPunct(lastFinalText), !Self.startsWithPunct(plain) {
            bounds[-1] = (t: (lastFinalEnd + first.a) / 2, p: max(0, first.a - lastFinalEnd))
        }
        for j in 0..<max(0, timedIdx.count - 1) {
            let i = timedIdx[j]
            let k = timedIdx[j + 1]
            guard k == i + 1 else { continue }
            bounds[i] = (t: (pieces[i].b + pieces[k].a) / 2, p: max(0, pieces[k].a - pieces[i].b))
        }
        // 每段安静的时间算给离它最近的那个位置（停顿常被算进前一个或后一个词的时长里）
        if !bounds.isEmpty {
            for q in pauses.quiet(from: first.a - 3, to: pieces[li].b) {
                let d = q.end - q.start
                guard d >= pauseComma else { continue }
                var best: Int?
                var bestDist = Double.greatestFiniteMagnitude
                for (key, v) in bounds {
                    let dist = (v.t >= q.start - 0.05 && v.t <= q.end + 0.05) ? 0 : min(abs(v.t - q.start), abs(v.t - q.end))
                    if dist < bestDist {
                        bestDist = dist
                        best = key
                    }
                }
                if let key = best, bestDist <= 0.25, let v = bounds[key] {
                    bounds[key] = (t: v.t, p: max(v.p, d))
                }
            }
        }
        let commaAt = pauseComma
        let periodAt = pausePeriod
        func mark(_ p: Double) -> String {
            return p >= periodAt ? period : (p >= commaAt ? comma : "")
        }
        var out = ""
        if let v = bounds[-1] {
            let m = mark(v.p)
            out += m
            if !zh && !m.isEmpty && !(plain.first?.isWhitespace ?? false) { out += " " }
        }
        for i in pieces.indices {
            out += pieces[i].s
            guard let v = bounds[i], i + 1 < pieces.count, !Self.endsWithPunct(out),
                  !Self.startsWithPunct(pieces[i + 1].s) else { continue }
            let m = mark(v.p)
            if m.isEmpty { continue }
            // 英文：标点紧跟单词，放在空格前面
            let trimmed = out.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let spaces = String(out.dropFirst(trimmed.count))
            out = trimmed + m + spaces
        }
        lastFinalEnd = pieces[li].b
        lastFinalText = out
        return out
    }

    /// 整句翻译：一句说完（句号、问号…）、停顿、或等太久，就把攒着的几段一起送去翻译。不是整句模式就每段马上送
    private func checkFlush() {
        guard !buffer.isEmpty else { return }
        let joined = Self.join(buffer, zh: language.hasPrefix("zh"))
        let now = Date()
        let paused = volatileText.isEmpty && now.timeIntervalSince(lastFinal) >= sentencePause
        let tooLong = now.timeIntervalSince(bufferStart) >= sentenceMaxSeconds
        if !sentenceMode || Self.endsSentence(joined) || paused {
            flushBuffer()
            return
        }
        if tooLong {
            // 太长还没有句号：在最后一个逗号处断开，前面送去翻译，后面留着接下一段
            if let cut = Self.clauseBreak(joined) {
                let rest = String(joined.dropFirst(cut)).trimmingCharacters(in: .whitespaces)
                buffer = [String(joined.prefix(cut))]
                flushBuffer()
                if !rest.isEmpty {
                    buffer = [rest]
                    bufferStart = Date()
                }
            } else {
                flushBuffer()
            }
            return
        }
        if !flushScheduled {
            flushScheduled = true
            let gen = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self = self, gen == self.generation else { return }
                self.flushScheduled = false
                self.checkFlush()
            }
        }
    }

    private func flushBuffer() {
        guard !buffer.isEmpty else { return }
        var raw = Self.join(buffer, zh: language.hasPrefix("zh"))
        let time = bufferStart
        buffer = []
        // 段首补的标点（属于上一句的结尾）不送去翻译
        while let f = raw.first, Self.punctuationChars.contains(f) || f == " " { raw.removeFirst() }
        guard !raw.isEmpty else { return }
        let c = glossary?.correct(raw, language: language) ?? (text: raw, fixes: [CaptionFix]())
        guard translator != nil else {
            onRecord?(CaptionRecord(time: time, language: language, raw: raw, fixed: c.text, fixes: c.fixes,
                                    sent: "", translated: "", seconds: 0))
            return
        }
        let sent = glossary?.prepareForTranslation(c.text, language: language) ?? c.text
        pendingUnits.append(PendingUnit(time: time, raw: raw, fixed: c.text, fixes: c.fixes, sent: sent))
        while pendingUnits.count > 6 {
            writeLog("⚠️ 本机翻译跟不上，跳过一句")
            record(pendingUnits.removeFirst(), translated: "", seconds: 0)
        }
        if !translating { pumpTranslations() }
    }

    private func record(_ u: PendingUnit, translated: String, seconds: Double) {
        onRecord?(CaptionRecord(time: u.time, language: language, raw: u.raw, fixed: u.fixed, fixes: u.fixes,
                                sent: u.sent, translated: translated, seconds: seconds))
    }

    @MainActor
    private func setUpTranslator() async {
        guard !target.isEmpty else {
            translator = nil
            translationProblem = nil
            return
        }
        let r = await TranslatorFactory.make(source: language, target: target, high: highFidelity)
        translator = r.session
        translationProblem = r.problem
        if let p = r.problem {
            writeLog("⚠️ 本机翻译：\(p)")
        } else {
            writeLog("本机翻译：\(languageName(language)) → \(languageName(target))，" + (highFidelity ? "高保真（Apple Intelligence 可用时用它）" : "快速"))
        }
        if !pendingUnits.isEmpty && !translating { pumpTranslations() }
    }

    private func pumpTranslations() {
        guard let tr = translator, !pendingUnits.isEmpty else {
            translating = false
            return
        }
        translating = true
        let unit = pendingUnits.removeFirst()
        let gen = generation
        Task { @MainActor in
            let t0 = Date()
            var out = ""
            do {
                out = try await tr.translate(unit.sent).targetText
            } catch {
                if self.translationProblem == nil {
                    self.translationProblem = "翻译出错：\(error.localizedDescription)"
                    writeLog("⚠️ 本机翻译出错：\(error.localizedDescription)")
                }
            }
            let secs = Date().timeIntervalSince(t0)
            let t = out.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.record(unit, translated: t, seconds: secs)
            guard gen == self.generation else { return }
            if !t.isEmpty {
                self.noteDuration(secs)
                self.onCaption?(.translation(t))
                self.translations.append(t)
                if self.translations.count > 30 { self.translations.removeFirst(self.translations.count - 30) }
                self.publish()
            }
            self.pumpTranslations()
        }
    }

    private func noteDuration(_ s: Double) {
        durations.append(s)
        if durations.count > 20 { durations.removeFirst(durations.count - 20) }
        let avg = durations.reduce(0, +) / Double(durations.count)
        translationStats = String(format: "翻译平均 %.2f 秒/句（最近 %ld 句）", avg, durations.count)
        translatedCount += 1
        if translatedCount % 25 == 0 { writeLog("本机翻译：\(translationStats)") }
    }

    private func publish() {
        var parts = finals
        if !volatileText.isEmpty { parts.append(volatileText) }
        let original = Self.tail(parts, zh: language.hasPrefix("zh"), max: 240)
        let translated = Self.tail(translations, zh: target.hasPrefix("zh"), max: 400)
        onUpdate?(original, translated)
    }

    private func setStatus(_ s: String) {
        statusText = s
        onStatus?(s)
    }

    // MARK: 工具

    /// 最后几段文字（中文不加空格，英文用空格连接）
    static func tail(_ parts: [String], zh: Bool, max: Int) -> String {
        var picked: [String] = []
        var n = 0
        for p in parts.reversed() {
            picked.insert(p, at: 0)
            n += p.count
            if n >= max { break }
        }
        let s = picked.joined(separator: zh ? "" : " ")
        return s.count > max ? String(s.suffix(max)) : s
    }

    static func join(_ parts: [String], zh: Bool) -> String {
        return parts.joined(separator: zh ? "" : " ")
    }

    static let punctuationChars: Set<Character> = Set("，。！？、；：,.!?;:…—”’）)》」』")

    static func endsWithPunct(_ s: String) -> Bool {
        guard let c = s.trimmingCharacters(in: .whitespaces).last else { return true }
        return punctuationChars.contains(c)
    }

    static func startsWithPunct(_ s: String) -> Bool {
        guard let c = s.trimmingCharacters(in: .whitespaces).first else { return true }
        return punctuationChars.contains(c)
    }

    /// 最后一个逗号（分号、冒号）后面的位置；逗号太靠前（前 30%）不算
    static func clauseBreak(_ s: String) -> Int? {
        let chars = Array(s)
        var i = chars.count - 1
        while i > 0 {
            if "，,；;：:".contains(chars[i]) {
                return Double(i) >= Double(chars.count) * 0.3 && i + 1 < chars.count ? i + 1 : nil
            }
            i -= 1
        }
        return nil
    }

    /// 以句号、问号、感叹号等结尾（后面的引号、括号不算）
    static func endsSentence(_ s: String) -> Bool {
        var t = Substring(s)
        while let last = t.last, "”’」』)）\"' ".contains(last) { t = t.dropLast() }
        guard let c = t.last else { return false }
        return "。！？!?；;….".contains(c)
    }

    static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    static func requestSpeechAuthorization() async -> Bool {
        let s = SFSpeechRecognizer.authorizationStatus()
        if s == .authorized { return true }
        if s == .denied || s == .restricted { return false }
        return await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    /// 所有有输入声道的音频设备
    static func inputDevices() -> [(id: AudioDeviceID, name: String)] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [(id: AudioDeviceID, name: String)] = []
        for id in ids where inputChannelCount(id) > 0 {
            out.append((id: id, name: deviceName(id) ?? "音频设备 \(id)"))
        }
        return out
    }

    static func inputChannelCount(_ id: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: kAudioObjectPropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        var n = 0
        for b in list { n += Int(b.mNumberChannels) }
        return n
    }

    static func deviceName(_ id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &name) { ptr in
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let n = name else { return nil }
        return n.takeRetainedValue() as String
    }

    static func defaultInputDevice() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    /// 按名字选音频输入（包含即可）；找不到就用系统默认输入
    static func selectInput(engine: AVAudioEngine, wanted: String) -> (name: String, ok: Bool) {
        let w = wanted.trimmingCharacters(in: .whitespaces)
        if w.isEmpty { return (name: "系统默认输入", ok: true) }
        let devices = inputDevices()
        guard let d = devices.first(where: { $0.name.localizedCaseInsensitiveContains(w) }) else {
            writeLog("⚠️ 找不到音频输入“\(w)”，改用系统默认输入。现有输入：" + devices.map { $0.name }.joined(separator: "、"))
            return (name: "系统默认输入", ok: false)
        }
        if let def = defaultInputDevice(), def == d.id {
            return (name: d.name, ok: true)   // 已经是系统默认输入，不用切换
        }
        guard let au = engine.inputNode.audioUnit else { return (name: "系统默认输入", ok: false) }
        var id = d.id
        let status = AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        if status != noErr {
            writeLog("⚠️ 设置音频输入“\(d.name)”失败（\(status)），改用系统默认输入")
            return (name: "系统默认输入", ok: false)
        }
        return (name: d.name, ok: true)
    }

    /// 多声道 → 单声道：channel = 0 混合所有声道；1、2… 只用第几个输入
    static func configure(_ converter: AVAudioConverter, channel: Int, inputChannels: AVAudioChannelCount) {
        guard converter.outputFormat.channelCount == 1, inputChannels > 1 else { return }
        if channel >= 1 && channel <= Int(inputChannels) {
            converter.channelMap = [NSNumber(value: channel - 1)]
        } else {
            converter.downmix = true
        }
    }

    /// 音频线程里：把每段声音转换成识别模型要的格式，送进识别器
    static func makeTap(converter: AVAudioConverter, format: AVAudioFormat,
                        continuation: AsyncStream<AnalyzerInput>.Continuation, pauses: PauseTracker) -> AVAudioNodeTapBlock {
        return { buffer, _ in
            let ratio = format.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            let flag = OnceFlag()
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { _, inputStatus in
                if flag.used {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                flag.used = true
                inputStatus.pointee = .haveData
                return buffer
            }
            if status == .error || out.frameLength == 0 { return }
            pauses.feed(out)
            continuation.yield(AnalyzerInput(buffer: out))
        }
    }
}

#endif
