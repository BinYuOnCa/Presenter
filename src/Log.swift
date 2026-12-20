import Foundation

// MARK: - 日志

var logFileURL: URL?

func writeLog(_ message: String) {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    let data = Data("[\(f.string(from: Date()))] \(message)\n".utf8)
    try? FileHandle.standardError.write(contentsOf: data)
    guard let url = logFileURL else { return }
    appendToFile(data, url)
}

/// 在文件末尾追加；文件不存在就新建。磁盘满等写不进去时只返回 false。
/// 不要用旧的 FileHandle.write(_:) / seekToEndOfFile()：它们写不进去时抛 Objective-C 异常，Swift 接不住，程序会崩溃或卡住
@discardableResult
func appendToFile(_ data: Data, _ url: URL) -> Bool {
    if let h = try? FileHandle(forWritingTo: url) {
        defer { try? h.close() }
        do {
            try h.seekToEnd()
            try h.write(contentsOf: data)
            return true
        } catch {
            return false
        }
    }
    do {
        try data.write(to: url)
        return true
    } catch {
        return false
    }
}
