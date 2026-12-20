import Foundation

// MARK: - 字幕数据（投影字幕条和 OBS 叠加共用）
//
// 每路字幕 = 已经定下来的文字（一段一段追加，不再改）+ 最后一段还会变的文字（tail）。
// 显示端只需要拿“上次之后新增的段落”和最新的 tail，已经显示好的行就不会重排。

/// 本机识别送出来的字幕变化
enum CaptionEvent {
    case committed(String)      // 一段原文定下来了
    case volatile(String)       // 正在说的原文（还会变）
    case translation(String)    // 一句译文
    case clear                  // 清空（开始识别、长时间没人说话）
}

final class CaptionStream {
    private(set) var chunks: [(id: Int, text: String)] = []
    private(set) var lastId = 0
    private(set) var tail = ""
    var hasCommitted: Bool { return !chunks.isEmpty }

    func append(_ s: String) {
        guard !s.isEmpty else { return }
        lastId += 1
        chunks.append((id: lastId, text: s))
        if chunks.count > 400 { chunks.removeFirst(chunks.count - 400) }
    }

    func setTail(_ s: String) { tail = s }

    func clear() {
        chunks = []
        tail = ""
    }

    /// since 之后新增的段落；since 太旧（或显示端刚打开）就给全部，r = true 表示显示端先清空
    func delta(since: Int) -> [String: Any] {
        let fresh = since <= 0 || since > lastId || (chunks.first.map { since < $0.id - 1 } ?? false)
        let add = fresh ? chunks.map { $0.text } : chunks.filter { $0.id > since }.map { $0.text }
        return ["r": fresh, "add": add, "t": tail, "id": lastId]
    }
}

final class CaptionFeed {
    private(set) var epoch = 1
    let a = CaptionStream()     // 原文（本机识别）
    let b = CaptionStream()     // 译文；Kaleo 的文字也放这里

    func reset() {
        epoch += 1
        a.clear()
        b.clear()
    }

    /// 给某个显示端的变化：它上次收到的是第 e 轮、a/b 各到第几段
    func delta(epoch e: Int, a sa: Int, b sb: Int, mode: String, visible: Bool) -> [String: Any] {
        let same = e == epoch
        return ["e": epoch, "m": mode, "v": visible,
                "a": a.delta(since: same ? sa : 0), "b": b.delta(since: same ? sb : 0)]
    }
}

/// Kaleo 网页给的是“最近约 400 字”的滑动窗口：接到已有文字后面，较早的部分定下来，最后约 40 字还可能改
final class SnapshotMerger {
    private var committed = ""
    private var tail = ""
    let keep = 40

    func reset() {
        committed = ""
        tail = ""
    }

    /// snap 应该接在已有文字的哪里：从最早可能的位置找起，第一个“一直对到末尾”的位置就是；
    /// 都对不到末尾（最后几个字被网页改过）就取对上最多字的位置；找不到返回 -1
    static func align(_ cs: [Character], _ ss: [Character]) -> Int {
        guard let s0 = ss.first else { return -1 }
        let k = min(8, ss.count)
        let lo = max(0, cs.count - ss.count - 20)
        var best = -1
        var bestL = 0
        var p = lo
        while p < cs.count {
            if cs[p] == s0 {
                var l = 0
                while p + l < cs.count && l < ss.count && cs[p + l] == ss[l] { l += 1 }
                if p + l == cs.count && (l >= min(k, cs.count) || l == ss.count) { return p }
                if l >= min(k, 6) && l > bestL {
                    bestL = l
                    best = p
                }
            }
            p += 1
        }
        return best
    }

    func merge(_ snap: String) -> (append: String, tail: String) {
        guard !snap.isEmpty else { return ("", tail) }
        let combined = committed + tail
        let merged: String
        if combined.isEmpty {
            merged = snap
        } else {
            let cs = Array(combined)
            let p = SnapshotMerger.align(cs, Array(snap))
            merged = p >= 0 ? String(cs[0..<p]) + snap : combined + " " + snap   // 接不上（网页重新载入等）：当作新的一段
        }
        var newTail = merged.hasPrefix(committed) ? String(merged.dropFirst(committed.count))
                                                  : String(merged.dropFirst(min(committed.count, merged.count)))
        var append = ""
        if newTail.count > keep {
            var cut = newTail.index(newTail.endIndex, offsetBy: -keep)
            if let sp = newTail[..<cut].lastIndex(of: " "), newTail.distance(from: sp, to: cut) < 20 {
                cut = newTail.index(after: sp)
            }
            append = String(newTail[..<cut])
            newTail = String(newTail[cut...])
        }
        committed += append
        if committed.count > 1200 { committed = String(committed.suffix(1200)) }
        tail = newTail
        return (append, newTail)
    }
}
