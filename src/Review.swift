import Cocoa
import NaturalLanguage

// MARK: - 字幕记录复查

struct TranscriptItem {
    var time = ""
    var language = "zh-CN"
    var target = "en-US"
    var raw = ""
    var fixed = ""
    var sent = ""
    var translated = ""
}

/// 读字幕记录（transcripts/ 里的 .txt）
func parseTranscript(_ text: String) -> [TranscriptItem] {
    var items: [TranscriptItem] = []
    var cur: TranscriptItem?
    var lang = "zh-CN"
    var target = "en-US"
    let langRE = try? NSRegularExpression(pattern: "（(zh-CN|en-US)→([A-Za-z-]*)）", options: [])
    for line in text.components(separatedBy: .newlines) {
        if line.hasPrefix("=====") {
            if let c = cur { items.append(c) }
            cur = nil
            let ns = line as NSString
            if let re = langRE, let m = re.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length)) {
                lang = ns.substring(with: m.range(at: 1))
                target = ns.substring(with: m.range(at: 2))
            }
        } else if line.hasPrefix("[") && line.hasSuffix("]") && line.count <= 12 {
            if let c = cur { items.append(c) }
            var it = TranscriptItem()
            it.time = String(line.dropFirst().dropLast())
            it.language = lang
            it.target = target
            cur = it
        } else if var c = cur {
            if line.hasPrefix("原：") {
                c.raw = String(line.dropFirst(2))
            } else if line.hasPrefix("改：") {
                let body = line.dropFirst(2)
                c.fixed = String(body.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).first ?? body)
            } else if line.hasPrefix("送：") {
                c.sent = String(line.dropFirst(2))
            } else if line.hasPrefix("译：") {
                c.translated = String(line.dropFirst(2))
            }
            cur = c
        }
    }
    if let c = cur { items.append(c) }
    return items.filter { !$0.raw.isEmpty }
}

let pinyinSyllables: Set<String> = Set("""
ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen ceng cha chai chan chang \
chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo da dai dan \
dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo ei en eng er fa fan fang fei fen feng \
fo fou fu ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen \
heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan \
kang kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao \
lie lin ling liu long lou lu luan lue lun luo lv ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou \
mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nue nuo nv ou pa pai pan pang \
pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun ran \
rang rao re ren reng ri rong rou ru rua ruan rui run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei \
shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te teng \
ti tian tiao tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing \
xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze zei zen zeng \
zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan \
zui zun zuo ai an ang ao
""".split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

/// 像拼音拼出来的词（如 Yuehan、Wang），多半是没认出的中文名字
func isPinyinLike(_ word: String) -> Bool {
    let w = Array(word.lowercased())
    let n = w.count
    guard n >= 2, w.allSatisfy({ $0 >= "a" && $0 <= "z" }) else { return false }
    var ok = [Bool](repeating: false, count: n + 1)
    ok[0] = true
    for i in 0..<n where ok[i] {
        for len in 2...6 where i + len <= n {
            if pinyinSyllables.contains(String(w[i..<(i + len)])) { ok[i + len] = true }
        }
    }
    return ok[n]
}

func isEnglishWord(_ w: String) -> Bool {
    let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false,
                                                inSpellDocumentWithTag: 0, wordCount: nil)
    return r.location == NSNotFound
}

/// 英文句子里的人名、地名（NaturalLanguage 认出来的，加上像拼音的大写词）
func englishNameCandidates(_ text: String) -> [String] {
    var out: [String] = []
    let tagger = NLTagger(tagSchemes: [.nameType])
    tagger.string = text
    let range = text.startIndex..<text.endIndex
    tagger.setLanguage(.english, range: range)
    let opts: NLTagger.Options = [.omitWhitespace, .omitPunctuation, .joinNames]
    tagger.enumerateTags(in: range, unit: .word, scheme: .nameType, options: opts) { tag, r in
        if let tag = tag, tag == .personalName || tag == .placeName || tag == .organizationName {
            let s = String(text[r])
            if !out.contains(s) { out.append(s) }
        }
        return true
    }
    for w in text.split(whereSeparator: { !$0.isLetter }) {
        let word = String(w)
        guard let f = word.first, f.isUppercase, isPinyinLike(word), !isEnglishWord(word) else { continue }
        if !out.contains(where: { $0.contains(word) }) { out.append(word) }
    }
    return out
}

typealias ReviewTranslate = (String) async -> String?
