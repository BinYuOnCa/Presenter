// Presenter — 外接投影屏按时间表自动切换：欢迎页 / PDF / 时钟 / 倒计时，实时翻译字幕条，全局翻页快捷键
//
// 编译：bash build.sh（需要 Xcode 命令行工具）
// 运行：双击 Presenter.app
// 彩排：killall Presenter; open Presenter.app --args --test
//
// 设计要点
// - 时间表、PDF 文件名规则、快捷键都在 config.json 里，默认：
//   09:10 欢迎页 → 09:12 pdf1 → 10:18 欢迎页 → 10:21 时钟 → 10:28:30 倒计时 → 10:30 pdf2 → 12:15 退出
// - PDF 从 ~/Downloads 读取：pdf1 = 符合 ^[ A-Z][a-z]+-yyyymmdd\.pdf$ 的文件，pdf2 = yyyymmdd.pdf
// - PDF 结束前 60 秒在内建屏上方提醒，按 ⌃⌥E 可延长当前画面（每次 +2 分钟，可连按），不操作就按时间表切换。
// - 每月第一个星期天，pdf2 时在投影下方 1/5 显示实时翻译（Kaleo 网页在后台运行，提取最新文字显示成大字）。
// - 投影窗口是“不抢焦点”的面板：出现、切换、翻页都不会把焦点从 OBS 抢走，鼠标点击也会穿透。
// - 全局快捷键用系统热键接口（RegisterEventHotKey），不需要“辅助功能/输入监控”权限。
// - 启动时读取 OBS 的快捷键设置，与 OBS 相同的组合不会注册，并在菜单栏里标出。
// - 本机识别（Apple）：术语表纠错 + 翻译前替换译名、整句翻译（⌃⌥J）、高保真翻译、字幕记录（transcripts/），
//   --review 复查字幕记录，帮助补充术语表。
// - 程序运行期间阻止系统/显示器休眠和屏保。
// - 投影屏断开时窗口自动隐藏（不会跑到内建屏盖住 OBS），重新接上后自动回来。

import Cocoa

// MARK: - 启动

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
