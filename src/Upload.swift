import Foundation
import CryptoKit

// MARK: - 上传记录到 Google Drive（Apps Script 网页应用接收，见 tools/presenter-upload.gs）

struct UploadConfig: Equatable {
    var enabled = true
    var url = ""                        // Apps Script 网页应用网址（写在 config-local.json）
    var token = ""                      // 暗号，和脚本属性 TOKEN 一样（写在 config-local.json）
    var onQuit = true                   // 退出前上传
    var onLaunch = true                 // 启动后补传上次没传上的
    var quitWaitSeconds: Double = 60    // 退出前最多等几秒
    var launchDelaySeconds: Double = 60 // 启动后多久补传
    var sinceDays = 30                  // 只传最近几天的文件
    var label: String?                  // Drive 里日期文件夹后面加的名字；nil = 这台电脑的名字，"" = 不加
}

/// 要上传的一个文件：key = 本机上的标识（记在 upload-state.json 里）；folder / name = Drive 里的子文件夹和文件名
struct UploadItem {
    let key: String
    let folder: String
    let name: String
    let data: Data
}

struct UploadOutcome {
    var uploaded: [String] = []
    var unchanged = 0
    var failed: [(name: String, error: String)] = []
    var notTried = 0                    // 时间到了，没来得及传的
    var state: [String: String] = [:]   // key → 已上传内容的 SHA-256
}

func sha256Hex(_ d: Data) -> String {
    return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
}

/// POST 一个 JSON 给 Apps Script 网页应用（在后台线程运行，等到有结果）：返回 ok 的 JSON，或者出错原因
func postToScript(session: URLSession, url: URL, body: [String: Any]) -> (obj: [String: Any]?, error: String?) {
    guard let json = try? JSONSerialization.data(withJSONObject: body, options: []) else { return (nil, "无法生成请求") }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = json
    // Apps Script 处理完 POST 后用 302 把结果放到另一个网址，URLSession 会自动跟过去取（改用 GET）
    let sem = DispatchSemaphore(value: 0)
    var respData: Data?
    var respErr: Error?
    var status = 0
    session.dataTask(with: req) { d, r, e in
        respData = d
        respErr = e
        status = (r as? HTTPURLResponse)?.statusCode ?? 0
        sem.signal()
    }.resume()
    sem.wait()
    if let e = respErr { return (nil, e.localizedDescription) }
    guard let d = respData, let obj = (try? JSONSerialization.jsonObject(with: d, options: [])) as? [String: Any] else {
        return (nil, "返回的不是 JSON（HTTP \(status)；部署网页应用时“谁可以访问”要选“任何人”，网址要用 /exec 结尾的那个）")
    }
    if obj["ok"] as? Bool != true {
        let e = (obj["error"] as? String) ?? "未知错误"
        return (nil, e == "bad token" ? "暗号不对（config-local.json 的 upload.token 和脚本属性 TOKEN 要一样）" : e)
    }
    return (obj, nil)
}

/// 逐个文件 POST 给 Apps Script（在后台线程运行）：内容和上次上传的一样就跳过；到 deadline 就停
func runUpload(url: URL, token: String, items: [UploadItem], known: [String: String], deadline: Date) -> UploadOutcome {
    var out = UploadOutcome()
    out.state = known
    let conf = URLSessionConfiguration.ephemeral
    conf.timeoutIntervalForRequest = 30
    conf.timeoutIntervalForResource = 90
    let session = URLSession(configuration: conf)
    defer { session.finishTasksAndInvalidate() }
    for (i, it) in items.enumerated() {
        let sum = sha256Hex(it.data)
        if known[it.key] == sum {
            out.unchanged += 1
            continue
        }
        if Date() >= deadline {
            out.notTried = items.count - i
            break
        }
        let body: [String: Any] = ["token": token, "folder": it.folder, "name": it.name, "data": it.data.base64EncodedString()]
        let (_, err) = postToScript(session: session, url: url, body: body)
        if let e = err {
            out.failed.append((it.name, e))
            writeLog("⚠️ 上传 \(it.folder)/\(it.name) 失败：\(e)")
            // 暗号或部署设置错了，后面的也一定失败：不再试
            if e.hasPrefix("暗号不对") || e.hasPrefix("返回的不是 JSON") {
                out.notTried = items.count - i - 1
                break
            }
        } else {
            out.uploaded.append(it.name)
            out.state[it.key] = sum
        }
    }
    return out
}

/// presenter.log 按日期切开：每行开头是 [yyyy-MM-dd …]，没有日期的行（多行的报告）跟着上一行
func splitLogByDay(_ text: String) -> [(day: String, text: String)] {
    var order: [String] = []
    var parts: [String: [Substring]] = [:]
    var cur: String?
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.count >= 11, line.hasPrefix("["), line.dropFirst().prefix(10).allSatisfy({ $0.isNumber || $0 == "-" }) {
            let day = String(line.dropFirst().prefix(10))
            if day.filter({ $0 == "-" }).count == 2 { cur = day }
        }
        guard let d = cur else { continue }
        if parts[d] == nil { order.append(d) }
        parts[d, default: []].append(line)
    }
    return order.map { d in (d, parts[d]!.joined(separator: "\n") + "\n") }
}
