---
name: presenter-dev
description: 给 Presenter 加功能或改功能时的检查清单：新增设置项（config.json）、新增快捷键动作、新增启动参数或 presenter.sh 命令时各要改哪几处，以及直播安全、文档、类型检查、交给用户彩排的做法。改 src/ 里的源代码、加设置、加快捷键、加菜单项时使用。
---

# Presenter 开发检查清单

Presenter 是 Swift 程序，源代码在 `src/`（一个模块，`build.sh` 把 `src/*.swift` 一起编译；AppKit + WebKit + PDFKit + Carbon 热键；各文件分工见 README 的“文件说明”），配合 `config.json` / `config-local.json`、`stage.html`、`presenter.sh`、`build.sh`。用户是教会直播的操作者，**任何改动都要考虑直播中的安全**。

## 工作方式

- 代码结构：`AppDelegate` 的存储属性都在 `src/AppDelegate.swift`（扩展里不能放存储属性，新加的状态变量也放那里，放进对应的分组）；方法按功能分在 `src/AppDelegate+*.swift`（`extension AppDelegate`）；和 `AppDelegate` 无关的类型、函数在其他文件。找函数：`grep -rn "func 名字" src/`。
- **两种模式**：平时（时间表 + PDF）和 Google Slides 模式（`--slides`，`slidesMode`；`src/Slides.swift` 控制专用 Chrome，`src/AppDelegate+Slides.swift` 接进 Presenter）。加功能时想一下 Slides 模式下该怎样：快捷键在 `runInSlidesMode()` 里转给 Chrome 或提示“不可用”，菜单是 `addSlidesInfoMenu` / `addSlidesActionMenu`（平时是 `addTimelineInfoMenu` / `addTimelineActionMenu`），启动提示和状态行（`statusLines`、`captionDayText`）有 Slides 模式的分支。

- 在功能分支上改：分支由用户自己建（git 写操作都由用户运行，我只列命令，只读命令可以自己跑）。改完不提交，交给用户 build、彩排、提交。
- 代码注释、提示框、日志、菜单、文档全部用中文，延续现有风格：提示框写清楚“现在怎样 + 再按什么键恢复”，日志写清楚原因。
- **系统组成图**：原图是 `docs/system-overview.svg`（手写 SVG，`OP_Manual.md` 第一节引用，`build.sh` 的 `RELEASE_FILES` 里有它）。改动影响系统组成（新来源、新模式、新输出、内建屏上多了东西、端口改了）时，在同一个分支里直接改这个文件，和代码一起提交；不要从 Claude Docs 导出或另画一份。箭头头部用 `polygon`，不用 `marker`（macOS 预览不显示）。改完渲染成 PNG 看一眼（沙箱里 `qlmanage` 不能用：在 scratchpad 编一个用 `NSImage` 画进 `NSBitmapImageRep` 存 PNG 的小 Swift 程序）。
- **`OP_Manual.md` 的结构**：开头有“目录”（GitHub 锚点链接）和“快速操作速查”，最后是附录“版本变化”。章节编号不要改（README 和这些 skill 按“第七节”等引用）；新增或改名章节时同时改目录，并检查锚点（标题小写、去掉标点、空格换成 -）。新功能是主日常用操作（新快捷键、新的出问题处理）时，速查里也加一行，只写怎么做，不写原因。
- 每个状态变化都 `writeLog`（复盘全靠 `presenter.log`）；菜单里能看到当前状态。
- 写文件用 `appendToFile`（不抛异常，磁盘满时不会卡住）；退出、重开用 `Timer`，不要在 `DispatchQueue.main` 的 block 里调用 `NSApp.terminate`（2.5 (10) 卡在“正在上传”就是这个原因）。
- **直播安全**：会让投影黑掉、切画面、退出或重开的操作，要防误按（例如 `⌃⌥⇧R` 4 秒内连按两下）；读进来的设置有错时保留原来的，不要换成默认值；时间已经过了的退出时间不要马上执行。

## A. 新增一个设置项（7 处 + 1 处）

1. **结构体**（`src/Config.swift`）：在对应的 `XxxConfig` 结构体（`CaptionConfig`、`AppleCaptionConfig`、`OBSCaptionConfig`、`PreviewConfig`、`GlossaryConfig`、`DiskConfig`、`UploadConfig`、`GDriveConfig`，或顶层 `PresenterConfig`）里加字段、默认值和中文注释。这些结构体都是 `Equatable`，字段类型要能比较（不要用 `Any`）。
2. **`loadConfig()`**（`src/AppDelegate+Config.swift`）：解析这一项，**带取值范围检查**（照现有写法 `if let v = x["key"] as? Double, v >= …, v <= … { … }`），不合法就保留默认值。字符串 `trimmingCharacters(in: .whitespaces)`。
3. **`config.json`**：加这一项，并在它所在的段落加 `"_xxx说明"` 一行（取值、单位、默认值、什么时候改）。改完检查能解析：`python3 -c "import json;json.load(open('config.json'))"`。本机特有的值（网址、暗号、设备名）不写进 `config.json`，写进 `config-local.example.json` 的样例。
4. **`reloadConfig()`**（`src/AppDelegate+Reload.swift`；直播中改设置自动生效）：在相应的段落比对 `new.xxx != old.xxx`，需要的话调用让它生效的函数（重新排版 `layoutContent()`、`applyCaptionStyle()`、`previewTick()`、`startRecognizer` 等），并 `done.append("…")`。
   - 运行时随时读 `cfg.xxx` 的：只需 `done.append`。
   - 只在启动时用一次的：想办法让它能重新生效；实在不行就 `restart.append("…")`（提示要重开）。
   - 菜单 / 快捷键会临时改的值：文件里这一项没改时保留运行时的值（参考 `obs.visibility`）。
   - **漏了这一步不会报错**，只是直播中改这一项没反应，所以一定要加。
5. **`logSummary()`**（`src/AppDelegate+HUD.swift`）：启动时在日志里写一行这一项的值（复盘时要知道当时的设置）。
6. **`OP_Manual.md` 第十一节“config.json 设置速查”**：加一行“设置 | 默认值 | 说明”。
7. **`README.md`**：在对应功能的小节写清楚用法；功能是新版本才有的，写“（2.5 (N) 起）”，N 先写预计的号，发布时再核对（见 presenter-release）。
8. （和本机识别有关时）**`transcriptParams()`**（`src/AppDelegate+Background.swift`）：加进字幕记录开头那行“参数：”，以后按讲员调参数用。

## B. 新增一个快捷键动作（6 处）

1. **`enum HotAction`**（`src/HotKeys.swift`）：加一个 case，`title` 写中文说明（菜单和快捷键报告里显示）。
2. **`run(_ action:)`**（`src/AppDelegate+HotKeys.swift`）：处理这个动作（Slides 模式下没有意义的，加进 `runInSlidesMode()` 的“不可用”一组）；会弹提示框的，提示里写“再按 \(hotkeyLabels[.xxx]) 恢复”。
3. **`defaultHotkeys`**（`src/Config.swift`）：默认按键。
4. **`config.json` 的 `hotkeys`**：同样的默认按键（对齐现有格式）。
5. **菜单**（`src/AppDelegate+Menu.swift`）：`menuNeedsUpdate` 里用 `addAction(menu, .xxx, "标题", #selector(menuXxx))`（会自动显示按键），并加 `@objc func menuXxx()`。
6. **文档**：`README.md` 第八节快捷键表、`OP_Manual.md` 第七节快捷键清单，各加一行（写上助记，如 `⌃⌥G`（改））。

选键规则：
- 必须带 `ctrl` 或 `cmd`（macOS 15 起不允许只用 ⌥ / ⌥⇧ 的全局快捷键）。不带修饰键的只有 PageUp/PageDown/Home/End/F 键。
- **不要选和常用键只差一个 ⇧ 的组合**：直播中按错会触发另一个动作（例如没用 ⌃⌥⇧C 当“重新读取设置”，因为 ⌃⌥C 是关 OBS 字幕）。
- 先查已用的：`grep -n -A25 "let defaultHotkeys" src/Config.swift`。
- 和 OBS 冲突的会在启动时自动避开（`loadOBSBindings`），不用手动处理；快捷键使用统计（`hotkey-usage.csv`）自动包含新动作。

## C. 新增启动参数或 presenter.sh 命令

- 启动参数：`parseArgs()`（`src/AppDelegate+Launch.swift`）加 case；要在重新启动后保留的，看 `restartApp()`（`src/AppDelegate+Restart.swift`）里怎样把参数带过去（`--at`、`--hold` 是重新计算后再带的）。
- 文档：`README.md` 第七节“彩排”、`OP_Manual.md` 第十节“彩排与命令行参数”。
- `presenter.sh` 新命令：`case` 里加分支，`usage()` 里加说明。

## D. 改完之后

1. **类型检查**（sandbox 里模块缓存要指定到可写的地方）：
   ```bash
   mkdir -p "$TMPDIR/mc"
   xcrun swiftc -typecheck -swift-version 5 -target arm64-apple-macos11.0 \
     -module-cache-path "$TMPDIR/mc" src/*.swift 2>&1 | grep error
   ```
   本机识别相关代码在 `#if compiler(>=6.2)` 和 `@available(macOS 26.0, *)` 里，这台机器的 SDK 会一起检查。
2. **能在 sandbox 里单独验证的小逻辑**（正则、文字处理、JSON 解析）：在 `$TMPDIR` 写一个小 swift 文件编译运行验证。
3. **界面在 sandbox 里跑不起来**（打开 app、`say`、麦克风都会被拦）：写出具体的彩排步骤交给用户：
   ```bash
   ./build.sh                          # 改了代码一定要重新 build 再彩排
   open Presenter.app --args --test    # 或 --at 10:28:00 模拟时间
   ```
   每个新功能列出：按什么键 / 改什么设置 → 应该看到什么提示 / 日志里有哪一行。还要列一个“故意出错”的测试（设置写错、文件不存在等）。
4. **汇报**（按 CLAUDE.md 的格式）：先一句结论，再列改了哪些文件、执行了哪些命令及结果；明确写“只做了类型检查，界面没实际测”。给出提交命令：
   ```bash
   git add <具体文件>                  # 不用 -A，避免带进 *-local.*、日志
   git commit -m "<中文一句话>"
   ```
5. **更新项目进度记忆**：分支、做了什么、没测的部分、下一步。
