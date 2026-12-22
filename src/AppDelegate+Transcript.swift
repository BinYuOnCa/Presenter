import Foundation

extension AppDelegate {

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
        if deckMode {
            pattern = deckTranscriptName     // 放映模式不按时段分文件（换了放映的文件就换记录文件）
        } else {
            for r in transcriptRules where (r.days.isEmpty || r.days.contains(c.weekday ?? 0))
                && secs >= seconds(r.from) && secs < seconds(r.to) {
                pattern = r.name
                break
            }
        }
        let day = dayString(d)
        var name = pattern.replacingOccurrences(of: "{date}", with: day)
            .replacingOccurrences(of: "{hour}", with: pad2(c.hour ?? 0))
        for key in ["{slides}", "{keynote}"] where name.contains(key) { name = name.replacingOccurrences(of: key, with: deckFileTitle()) }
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
}
