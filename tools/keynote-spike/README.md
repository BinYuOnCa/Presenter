# keynote-spike：Keynote 放映时的字幕和翻页小实验

用完就丢的测试程序，**不进 Presenter**（和 `tools/slides-spike` 一样）。PPT 转成 Google Slides 会丢掉很多换页效果和动画；Keynote 直接打开 PPTX，效果保留得多（2026-12-20 在 Air 上手动试过，可以接受）。做 Keynote 模式之前，先确认这几件事：

| # | 要确认的 | 怎么做 |
|---|---|---|
| ① | 字幕条盖在 Keynote 全屏放映的**上面** | 和 Presenter 一样的不抢焦点面板；盖不住时 `⌃⌥L` 换更高的层级一个个试 |
| ② | 焦点在 OBS（或别的程序）时，`⌃⌥→ / ⌃⌥←` 能翻页，多快 | AppleScript：`show next` / `show previous` |
| ③ | 读得出第几页、共几页、哪些页跳过 | AppleScript：`slide number of current slide`、`skipped of slide` |
| ④ | 能导出 PDF（给内建屏预览），要多久，跳过的页在不在里面 | AppleScript：`export … as PDF` |
| ⑤ | Keynote 放映用哪块屏；Air 自己的屏幕（OBS 在那里）会不会被“演讲者显示”占掉 | 看屏幕 + `⌃⌥I` 打印 Keynote 的窗口在哪块屏、什么层级 |

## 编译（开发机）

```bash
cd ~/GitRepos/Presenter/tools/keynote-spike
./build.sh
```
AirDrop 编译好的 `keynote-spike`（没有扩展名的那个）到 Air，然后：
```bash
cd ~/Downloads
xattr -d com.apple.quarantine keynote-spike
chmod +x keynote-spike
```

## 测试（Air，接上投影，扩展模式）

先退出 Presenter（快捷键会冲突）。把那份 PPTX 放在 Air 上，例如 `~/Downloads/测试.pptx`：
```bash
cd ~/Downloads
./keynote-spike ~/Downloads/测试.pptx
```

1. **权限**：第一次会问“终端想要控制 Keynote”，点**好**。点错了：系统设置 › 隐私与安全性 › 自动化 › 终端 › 勾上 Keynote。
2. Keynote 打开、转换 PPTX（可能弹出“有些效果不支持”的清单，点好）。字幕条应该已经出现在投影屏下方。
3. **先点一下 OBS**（让焦点在别的程序），按 `⌃⌥S` 从第一页开始放映。看：
   - Keynote 在**哪块屏**放映？Air 屏幕上出现了什么（演讲者显示？黑屏？还是原样）？
   - 字幕条还在不在投影上？不在就按 `⌃⌥L` 换层级（每按一次换一个，字幕条第一行写着层级数字），记下哪一个能盖住。
4. 焦点留在 OBS，`⌃⌥→` 翻十几页，经过有动画、有视频的页，再 `⌃⌥←` 翻回几页。看翻页快不快、动画和视频正常不正常。
5. 有动画的页可以多按几下，日志里会写“现在 第几页/共几页”，看页号什么时候变。
6. `⌃⌥I`：打印状态（第几页、跳过的页、窗口层级）。
7. `⌃⌥X` 停止放映，再 `⌃⌥E` 导出 PDF（大的文件要等一会儿）。日志写导出了几页、多大、多久。
   - 想看跳过的页：在 Keynote 里把一页设成跳过（选中缩略图 › 右键 › 跳过幻灯片），再 `⌃⌥E` 一次，对比页数。
8. 如果第 3 步 Air 屏幕被 Keynote 占了：Keynote 菜单 › 播放 里看有没有“使用替代显示器”/“演讲者显示”之类的选项，关掉以后再从第 3 步试一次，记下是哪个选项。
9. `⌃⌥Esc` 退出（Keynote 不关）。

把 `~/Downloads/keynote-spike.log` 放到仓库根目录，再告诉我第 3、4、8 步**看到的**（日志里看不到画面）。

## 快捷键（Control + Option + …）

| 键 | 作用 |
|---|---|
| `S` / `X` | 从第一页开始放映 / 停止 |
| `→ ↓` / `← ↑` | 下一页 / 上一页 |
| `T` | 字幕条 显示/隐藏 |
| `L` | 换字幕条的层级：screenSaver（Presenter 现在用的）→ shielding → shielding+1 → maximumWindow |
| `I` | 打印状态 |
| `E` | 导出 PDF（存到程序旁边的 `export.pdf`） |
| `W` | Keynote 自己说有哪些窗口（放映窗口在不在里面） |
| `M` | 试着用 AppleScript 把最前面的 Keynote 窗口移到投影屏 |
| `1` | 试着回到第一页（放映中） |
| `F` | 移到投影屏并自动全屏（辅助功能接口设 `AXFullScreen`，等于点绿色按钮；要“辅助功能”权限，从终端运行算在终端头上） |
| `G` | 备用：移到投影屏，把 Keynote 切到前面，发 `⌃⌘F`（一样要“辅助功能”权限；按键只送到 Keynote 最前面的窗口） |
| `Esc` | 退出 |

启动时带文件：先列出 Keynote 开着的文件和“改过没有”，没改过的关掉（不保存），改过没存的留着；要放的文件改过没存就直接用它，否则重新打开（第五轮试 Presenter 打算用的做法）。

AppleScript 每次最多等 5 秒（导出 3 分钟），Keynote 弹着对话框时不会一直卡住，日志里会写超时。

## 结果

- **第一轮（全屏放映）**：两块屏都被 Keynote 占（投影是幻灯片，Air 是演讲者显示），`⌘Tab` 切不出去。
- **第二轮（设置里允许别的程序用屏幕、关演讲者显示）**：Air 屏全黑；能切到 OBS，但一切过去 Keynote 就退出放映，翻页报 “No window”。
- **第三轮（播放 › 在窗口中播放幻灯片，窗口拖到投影屏、点绿色按钮全屏）**：✅ 焦点在 OBS 时翻页、读页号、导出 PDF 都正常；字幕条用 Presenter 现在的层级（screenSaver）就盖得住。翻页 6–80 ms；导出 15 页 1.6 秒。
- 有换页效果或动画时，按一下“下一页”可能只播动画、页号不变；页号要等效果播完才更新。
- **第四轮（12-21）**：
  - “在窗口中播放”会一直记着：停止再开始、关掉文件重开，都还是窗口放映。
  - `set bounds of front window` 能把放映窗口移到投影屏，但只有 1867×1050，不是全屏（`zoomed=false`）；全屏还得点绿色按钮。Keynote 不可靠地记得上次的屏幕，从不记得全屏。
  - `show slide 1 of front document` 在放映中可以回第一页。
  - 翻页后 0.3 秒读到的多半还是旧页，1.5 秒后基本是新页；换页效果没播完时再按“下一页”会被吞掉（快速连按只走一页）。
  - 视频、声音在窗口放映里正常。
  - AppleScript 的窗口列表里有其他文件留下的“幽灵”窗口，判断投影屏上有没有放映要用 CGWindowList。
  - 停止后重新开始用的是 `from slide 1`，回到第一页；Presenter 里要改成从当前页继续。
- **第五轮（12-21 晚）**：
  - 启动时打开：没改过的文件关掉了，改过没存的 `testing` 留着并直接用它（218 ms）。
  - `⌃⌥F`（辅助功能设 `AXFullScreen`）✅：放映窗口 1920×1080 铺满投影屏，113–142 ms；焦点在 OBS 时按也行；已经全屏时再设没有副作用。
  - `⌃⌥G`（发 `⌃⌘F`）也能全屏，但要先把 Keynote 切到前面（抢焦点），而且是“切换”：已经全屏时再发理论上会退出全屏 → 不用。
  - 坑：没在放映时按 `⌃⌥F`，被移到投影屏并全屏的是**编辑窗口**（21:36:03）。Presenter 只在 `playing` 为真、刚开始放映时做。
  - 没在放映时 `stop` 会报 -1708 “Document is not playing”：先查 `playing`。
