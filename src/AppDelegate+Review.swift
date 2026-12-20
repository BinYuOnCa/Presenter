import Cocoa

extension AppDelegate {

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
}
