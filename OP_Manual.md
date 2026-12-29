# 直播小助手（Presenter）操作手册

橡城华人希望教会主日直播投影控制程序 · Dec 27, 2026 

## 目录

- [快速操作速查](#快速操作速查)：周六准备、主日流程、常用快捷键、出问题时（第一次用先看这里）
- [一、概况](#一概况)：做什么、两块屏幕、主日时间表、系统组成图
- [二、安装与升级](#二安装与升级)：第一次安装、升级、自动启动、Google Drive 设置
- [三、每周准备（周六）](#三每周准备周六)：Slides 标题规则、周六晚上检查清单
- [四、主日当天](#四主日当天)：开机前检查、按时间顺序的操作
- [五、实时翻译字幕](#五实时翻译字幕)：Kaleo 与本机识别、OBS 字幕叠加
- [六、主日后：字幕复查和术语表](#六主日后字幕复查和术语表)
- [七、快捷键清单](#七快捷键清单)
- [八、菜单栏图标和菜单](#八菜单栏图标和菜单)
- [九、常见问题与解决办法](#九常见问题与解决办法)
- [十、彩排与命令行参数](#十彩排与命令行参数)
- [十一、config.json 设置速查](#十一configjson-设置速查)
- [十二、文件说明](#十二文件说明)
- [十三、Google Slides 模式（退修会、特别聚会）](#十三google-slides-模式退修会特别聚会)
- [十四、Keynote 模式（PPT 有很多换页效果时）](#十四keynote-模式ppt-有很多换页效果时)
- [附录、版本变化](#附录版本变化)：每个版本新增了什么、升级时要注意什么

## 快速操作速查

只列最常用的操作；原因和细节见后面各章。`⌃` = Control，`⌥` = Option；快捷键焦点在 OBS 也有效。

**周六晚上**

1. 检查两个 Google Slides：主日学标题 `BookName-20261122`，敬拜标题 `20261122`（换成周日的日期）。
2. 终端：`~/Presenter/presenter.sh test 20261122` → 状态提示里两个都是 ✅，投影上看一遍。
3. 磁盘剩余至少 15 GB；Air 接电源充满电。

**主日**

| 时间 | 投影上 | 你要做的 |
| --- | --- | --- |
| 09:05 | 自动启动 | 看状态提示都是 ✅、菜单栏图标前没有 ⚠️。手动启动命令，在Terminal运行：`~/Presenter/presenter.sh start` |
| 09:12 | 主日学 PDF | `⌃⌥→` / `⌃⌥←` 翻页 |
| 10:17 | 橙色提醒 | 还没讲完按 `⌃⌥E`（每次 +2 分钟） |
| 10:18–10:30 | 欢迎页 → 时钟 → 倒计时 | 不用操作 |
| 10:30 | 敬拜 PDF | 翻页；需要时 `⌃⌥B` 黑屏 |
| 10:40（每月第一个主日） | 字幕条 | `⌃⌥T` 显示/隐藏；`⌃⌥C` 只关直播画面上的字幕 |
| 12:14 | 提醒 | 聚会还没结束按 `⌃⌥E` |
| 12:15 | 自动退出 | 不用操作 |

**常用快捷键**（连同 OBS 快捷键的键盘图见[第七章](#七快捷键清单)）

| 键 | 作用 | 键 | 作用 |
| --- | --- | --- | --- |
| `⌃⌥→` / `⌃⌥←` | 下一页 / 上一页 | `⌃⌥T` | 字幕显示/隐藏 |
| `⌃⌥1` | 回到第一页 | `⌃⌥C` | 直播（OBS）字幕关闭/恢复 |
| `⌃⌥B` | 黑屏/恢复 | `⌃⌥S` | 字幕来源 Kaleo ↔ 本机识别 |
| `⌃⌥P` | 马上显示 PDF | `⌃⌥L` | 英文讲员（本机识别） |
| `⌃⌥E` | 延长当前画面 | `⌃⌥V` | Air 屏幕上的预览显示/隐藏 |
| `⌃⌥R` | 恢复按时间表 | `⌃⌥⇧R` 连按两下 | 重新启动，回到原来那页 |
| `⌃⌥F` | 仅Slides / Keynote 模式：全屏放映 | `⌃⌥Esc` | 退出 |

**出问题时**

| 情况 | 做什么 |
| --- | --- |
| 菜单栏图标前有 ⚠️ | 点开菜单，看写的原因 |
| 投影画面不对、HDMI 松过 | 4 秒内连按两下 `⌃⌥⇧R`（或菜单 › 重新启动 Presenter） |
| 要跳到某一页 | 菜单 › 跳到… › 点那一页 |
| Slides 临时改过 | 菜单 › 从 Google Drive 重新下载 |
| Kaleo 字幕不对 | `⌃⌥S` 换成本机识别 |
| 快捷键没反应 | 菜单 › 快捷键，看哪个没启用 |
| 画面卡住不动 | 多半磁盘满了：删几个旧的 OBS 录像，终端 `~/Presenter/presenter.sh restart` |
| 已经自动退出，聚会还没结束 | 用“预览”打开 PDF，全屏放到投影上 |

**特别聚会（没有时间表）**

- **Google Slides**：`cd ~/Presenter && ./presenter.sh slides 'Slides 网址'` → 自动全屏（没有就按 `⌃⌥F`）→ `⌃⌥T` 显示字幕 → 翻页 → `⌃⌥Esc` 退出。
- **Keynote（PPTX）**：`cd ~/Presenter && ./presenter.sh keynote '文件.key'` → `⌃⌥F` 开始放映 → 点一下 OBS → `⌃⌥T` 显示字幕 → 翻页 → 菜单 › 停止放映 → `⌃⌥Esc` 退出。

## 一、概况

直播小助手（以下称Presenter） 是装在直播用 MacBook Air 上的投影控制程序（本手册对应 2.6 版）：主日早上自动启动，按时间表在投影上切换欢迎页、主日学 PDF、时钟、倒计时、敬拜 PDF，需要时在下方叠加实时翻译字幕，12:15 自动退出。OBS 在内建屏上照常直播，两者互不干扰。
同时，对主日以外的其他需要应用直播的场，比如圣诞晚会，退修会等，提供Google Slides和Keynote两种不同PPT来源的直播模型，详见本文档第十三、十四章。

**两块屏幕的分工**

- **内建屏**：OBS（直播）。Presenter 的状态提示和橙色提醒也出现在这里的上方，不抢焦点、鼠标点击会穿透，不会出现在投影上。
- **外接投影**：Presenter 的全屏画面。必须设为“扩展显示器”，不要“镜像”。
- **菜单栏图标**：随时显示当前状态，点开可以手动切换画面、查看问题。

**主日时间表**（在 `config.json` 的 `schedule` 里修改）

| 时间 | 投影显示 | 说明 |
| --- | --- | --- |
| 按 crontab 设置（建议 09:05） | 自动启动 | 启动时从 Google Drive 下载当天的两个 PDF |
| 09:10 | 欢迎页 | Logo + 中英文欢迎语 |
| 09:12 | 主日学 PDF | 如 `Sunday-20261115.pdf`；10:17 起橙色提醒，可按 ⌃⌥E 延长 |
| 10:18 | 欢迎页 |  |
| 10:21 | 时钟页 | 当前时间（带秒） |
| 10:28:30 | 90 秒倒计时 |  |
| 10:30 | 敬拜 PDF | 如 `20261115.pdf`；10:26 再从 Google Drive 检查一次新版 |
| 10:40 | 实时翻译字幕条 | 每月第一个星期天，叠加在投影下方 1/5，同时叠加到 OBS 直播画面；10:38 在后台先准备好 |
| 12:15 | 自动退出 | 12:14 提醒，可按 ⌃⌥E 推迟 |

**主要功能**

- 按时间表自动切换；晚开也能直接进入当时该显示的画面。
- 全局快捷键翻页、黑屏、延长当前画面；启动时自动避开 OBS 已用的快捷键。
- 从 Google Drive 文件夹把当天的 Google Slides 自动导出成 PDF，放进“下载”文件夹。
- 实时翻译字幕两种来源，随时切换：Kaleo 网页，或本机识别 + Apple 翻译（不联网）。字幕从左到右、逐行向上滚动，并同时叠加到 OBS 直播画面上，线上听众也看得到。
- 本机翻译的质量工具：术语表、今日术语、整句翻译、高保真翻译、字幕记录和复查。

![系统组成：来源 → Presenter → 投影和内建屏](docs/system-overview.svg)

Presenter 只读取 PDF、Kaleo 文字和讲台声音，不经手 OBS 的直播信号；两者用同一个 Maono 输入，互不影响。

## 二、安装与升级

Air 上没有 Xcode，所以在另一台有 Xcode 的 M1 Mac 上编译，发布到 GitHub 的 release 分支，Air 用 git 取下来。Air 需要 macOS 26（现为 26.4）。

**两类文件**
- **通用的**（来自 release 分支，升级时更新）：`Presenter.app`、`config.json`、`stage.html`、`glossary.csv`、`glossary-bible.csv`、`presenter.sh`、说明文档。不要在 Air 上直接改。
- **本机的**（`*-local.*` 等，升级时不动，不在仓库里）：`config-local.json`、`glossary-local.csv`、`stage-local.html`、`images/LogoNew.png`、`gdrive-sa.json`（凭证）、`rclone`。

**编译和发布（在 M1 上）**

1. 在源代码文件夹（`git clone https://github.com/BinYuOnCa/Presenter.git`）里先提交改动。
2. 运行 `./build.sh --release`：编译、发布到 release 分支并推送。只想编译试试就运行 `./build.sh`。
3. release 分支只保留最近 10 个版本。要更早的版本：切到那个源代码版本（发布说明里写着 `main@提交号`），重新 `./build.sh`。
4. 需要 Xcode 26 以上（本机识别和 Apple 翻译需要）。编译出错时把终端里的错误信息完整保存下来。

**第一次安装到 Air（或新换的电脑）**

1. 终端运行 `xcode-select --install` 安装命令行工具（git 要用）。
2. `git clone --depth 1 -b release https://github.com/BinYuOnCa/Presenter.git ~/Presenter`
3. 把本机文件放进 `~/Presenter`（从旧电脑 AirDrop）：`config-local.json`、`glossary-local.csv`、`stage-local.html`、`images/LogoNew.png`、`gdrive-sa.json`、`rclone`。
   全新的教会：照 `config-local.example.json` 建 `config-local.json`，`cp stage.html stage-local.html` 后改文字，Google Drive 见下面。
4. 系统设置 › 显示器：投影仪设为“扩展显示器”，建议内建屏作主显示器。
5. 彩排一次：`~/Presenter/presenter.sh test tomorrow`，把系统弹出的权限询问都点“允许”：“下载”文件夹、麦克风、语音识别。
6. 设置自动启动（见下面）。

**升级**

```bash
~/Presenter/presenter.sh update
```

- 只更新通用的文件；本机文件、字幕记录、crontab 都不动。通用的文件在本机改过的话，先备份成 `.bak`。
- **升级后一定先手动彩排一次**（`./presenter.sh test tomorrow`）：开发机没有签名证书时（见 README 第一章“签名证书”），每次重新编译后系统会再问一次“下载”文件夹等权限。不先点“允许”，周日自动启动时会卡在这个询问上。有证书以后升级不再问，但还是要彩排。

**从 v2.4 及以前（zip 安装）改成 git 升级**，在 Air 上运行一次：

```bash
cd ~/Presenter
mv -n glossary.csv glossary-local.csv     # 旧的 glossary.csv 是教会自己的术语表
mv -n stage.html stage-local.html         # 欢迎页/时钟页（有教会名字的那份）
curl -fsSLO https://raw.githubusercontent.com/BinYuOnCa/Presenter/release/presenter.sh && chmod +x presenter.sh
./presenter.sh update                     # 改过的 config.json 会备份成 config.json.bak
```

然后照 `config-local.example.json` 建 `config-local.json`，把 `config.json.bak` 里自己的设置写进去：`gdrive.folderId`、`gdrive.remote`（Air 上是 `GoogleDrive`；改用服务账号后不需要）、`caption.url`、`caption.apple.inputDevice`（Maono ProStudio 2x2 Lite）。已有的 crontab 要重设一次（换成新的启动命令）：`./presenter.sh autostart on 09:05`，时间换成自己的。

**每周日自动启动（crontab）**

```bash
cd ~/Presenter
./presenter.sh autostart on 14:05 daily   # 先测试：时间设成几分钟后，确认会自动打开
./presenter.sh autostart on 09:05         # 再改回每周日 09:05
./presenter.sh autostart status           # 查看当前设置；取消：./presenter.sh autostart off
```

- 到时 Mac 必须开机、已登录、没有锁屏、没有合盖睡眠，错过不补。可以让 Mac 每周日自动唤醒：`sudo pmset repeat wakeorpoweron U 09:00:00`。
- 启动记录在 `~/Presenter/cron.log`。到点时还有 Presenter 在运行会先关掉再启动（5 秒没退出就强制结束）。
- 2.6 (2) 及更早版本设置的自动启动，更新后要重新运行一次 `./presenter.sh autostart on 09:05`，换成新的启动命令；以后不用再重设。

**Google Drive 一次性设置**（已完成的话跳过；详细步骤见 README 第三章）

1. 把 `rclone` 放在 `~/Presenter/rclone`；被系统拦时运行 `xattr -d com.apple.quarantine ~/Presenter/rclone`。
2. Google Cloud Console：启用 Google Drive API → 建一个服务账号 → 建 JSON 密钥，改名 `gdrive-sa.json` 放进 `~/Presenter/`（凭证，只放在这台电脑上）。
3. 把放 Slides 的 Drive 文件夹共享给服务账号的邮箱（密钥文件里的 `client_email`），权限“查看者”。
4. `config-local.json` 写：`"gdrive": { "folderId": "文件夹网址 folders/ 后面那一串", "serviceAccountFile": "gdrive-sa.json" }`。不需要 `rclone config`。
5. 周六晚上按明天的日期测试：`~/Presenter/presenter.sh test tomorrow`，状态提示里 Google Drive 两个 PDF 都应是 ✅。

还没换成服务账号时，旧的 `rclone config` 授权照样能用：`config-local.json` 里写 `gdrive.remote`（Air 上是 `GoogleDrive`），不写 `serviceAccountFile`。

## 三、每周准备（周六）

负责制作PPT的同工会制作好两个 Google Slides，直播同工需要周六晚上检查文件名符合规范，并在晚上按明天的日期试一次；周日 Presenter 会自动下载。

**Google Slides 的标题规则**（日期为当天的 yyyymmdd）

| 用途 | 标题 | 示例 | 下载后的文件名 |
| --- | --- | --- | --- |
| 主日学（pdf1） | 英文单词（首字母大写，其余小写）+ `-` + 日期 | `Psalms-20261206` | `Psalms-20261206.pdf` |
| 敬拜（pdf2） | 只有日期 | `20261206` | `20261206.pdf` |
| 今日术语（可选） | `terms-` + 日期（Google 表格） | `terms-20261206` | `terms-20261206.csv` |

- `PSA-20261206` 这种中间有大写的不符合规则。
- 手动下载时浏览器可能生成 `20261122 (1).pdf`，这种不会被使用。
- 星期五、六没有今天日期的文件，就自动顺延用接下来那个星期天的（周六直接 `presenter.sh test` 也能下载、显示明天的 PDF）；有今天的文件时总是用今天的；星期一到四不顺延。哪几天顺延：`"nextSundayOn": ["fri", "sat"]`（`[]` = 不顺延）。
- 每月第一个星期天要显示实时翻译：敬拜 PDF 里 10:40 以后的页，把下方 1/5 留白。
- 今日术语表格：A 列中文、B 列英文、C 列常被识别成的写法；写讲员名字和这次经文里不常见的人名地名。只对本机识别有效。

**注：如果有多个满足条件的主日学文件，请马上在服侍群里提出，请制作PPT的同工确认，只保留一个**
比如，同时存在Psalms-20261206和Psalms-v1-20261206，都符合命名规则，需要请制作PPT的同工删除冗余的文件。

**周六晚上检查清单**

- [ ] 两个 Google Slides 已在 Drive 文件夹里，标题符合规则
- [ ] 敬拜 PDF 需要翻译的页下方 1/5 已留白
- [ ] （可选）`terms-日期` 表格已建好
- [ ] 终端运行 `~/Presenter/presenter.sh test 20261122`（换成明天的日期）
- [ ] 状态提示里 Google Drive 主日学、敬拜都是 ✅，“下载”里出现两个 PDF
- [ ] 投影上看一遍两个 PDF 的页面和顺序
- [ ] `~/Presenter/presenter.sh autostart status` 显示周日的自动启动时间
- [ ] Air 接电源充电
- [ ] 磁盘剩余空间至少 **15 GB**（菜单栏图标里看“磁盘”一行；每周新的本地录像约 10–11 GB）。不够请及时在IT群通知以删除或搬走旧的 OBS 录像（`~/Movies`，“影片”文件夹）
- [ ] 想保险：再手动放一份 PDF 到“下载”，作为备份

## 四、主日当天

正常情况下当天只需要翻页；切换画面、下载 PDF、开关字幕、退出都是自动的。

**开机前（自动启动之前）**

- [ ] 两个投影仪电源已开，讲台位置、领诗Mic位置无误，讲员面部补光射灯打开
- [ ] Air 接电源、接USB扩展坞，开机、登录、不合盖
- [ ] 投影仪是扩展屏幕而非镜像
- [ ] Maono ProStudio 2x2 Lite 已接好（OBS 和本机识别都用它）
- [ ] Air 已联网（Google Drive 下载、Kaleo 需要）
- [ ] 内建屏上没有橙色/红色的“磁盘只剩 … GB”提醒（有的话先清理旧录像）

**按时间顺序**

1. **自动启动（建议 09:05）**：内建屏上方弹出状态提示，下载完成后再弹一次。确认：
   - Google Drive 主日学、敬拜都是 ✅
   - 投影屏 ✅
   - 每月第一个主日：实时翻译 ✅
   - 菜单栏图标前没有 ⚠️（有的话点开菜单看原因，对照第九章）
2. **没有自动启动**：终端运行 `~/Presenter/presenter.sh start`。晚开也没关系，会直接进入当时该显示的画面。
3. **09:10 欢迎页 → 09:12 主日学 PDF**：用 `⌃⌥→` / `⌃⌥←` 翻页（焦点在 OBS 也有效）。需要提前显示 PDF 按 `⌃⌥P`。
   - 投影上是 PDF 时，Air 屏幕左下角显示 **上一页 / 投影中（红框）/ 下一页** 的小图，不用抬头看投影也知道翻到哪了。挡住 OBS 的东西时按 `⌃⌥V` 隐藏，再按一次显示。
4. **10:17 橙色提醒**：“60 秒后关闭主日学”。还没讲完就按 `⌃⌥E` 延长 2 分钟，可以连按；不操作就 10:18 照常切换。延长后提前结束按 `⌃⌥R` 恢复按时间表。
5. **10:18 欢迎页 → 10:21 时钟 → 10:28:30 倒计时 → 10:30 敬拜 PDF**：自动。敬拜 PDF 10:26 会再从 Google Drive 检查一次新版。
6. **敬拜期间**：翻页同上；需要时 `⌃⌥B` 黑屏，再按一次恢复。翻到“请会众打开圣经”“本周背诵经文”或有 `#识别开始#` 的页，后台识别自动打开（内建屏有提示）；往前翻到“回应诗歌”等结束页 10 秒后自动关闭。讲道中往回翻（回看经文、上一首诗歌）不会关。
   - 要跳到某一页：菜单栏图标 › **跳到…** › 点那一页。
   - 事后（或彩排后）查识别什么时候开、关：终端 `~/Presenter/presenter.sh asrlog`（今天；别的日子加日期，如 `asrlog 20261206`）。
7. **每月第一个主日 10:40 字幕条自动出现在投影和 OBS 直播画面上**（详见第五章）：
   - `⌃⌥T` 显示/隐藏（例如某页没留白）
   - `⌃⌥C` 只关掉直播画面（OBS）上的字幕，投影上照旧；再按一次恢复。关闭期间菜单栏图标多一个 🚫
   - `⌃⌥S` 在 Kaleo 和本机识别之间切换
   - 讲员说英语时按 `⌃⌥L`（只对本机识别）
8. **12:14 提醒、 12:15 自动退出**：聚会还没结束就按 `⌃⌥E` 推迟。提前退出按 `⌃⌥Esc`。
9. **直播中要改设置**（例如推迟 `quit` 时间、改字幕时段、换音频输入、挪预览位置）：用 TextEdit 改 `~/Presenter/config-local.json` 后存盘，几秒内自动生效，Air 屏幕上提示“✅ 设置已生效：……”，不用重开。提示“⚠️ 设置没有生效”时按提示改好（多半是弯引号或少了逗号）再存盘，期间仍用原来的设置。没反应就按 `⌃⌥G`。
10. **直播中投影出问题（HDMI 松了、画面不对）要重开**：菜单栏图标 › **重新启动 Presenter**，或 **4 秒内连按两下 `⌃⌥⇧R`**（按一下只弹提示）。约 5 秒后回到原来那一页，延长过的时间也保留。菜单打不开时才用终端 `~/Presenter/presenter.sh restart`。

**手动切换的规则**：菜单里手动切到某个画面，只管到时间表的下一个时间点，之后自动恢复。例如 09:11 提前显示主日学，10:18 照样回到欢迎页。错过提醒、已切到欢迎页时，菜单 › 显示主日学会回到刚才那一页（15 分钟内）。

**主日后（用了本机识别的话）**：做一次字幕复查，见第六章。

## 五、实时翻译字幕

每月第一个星期天，敬拜 PDF 期间 10:40 起，字幕条自动叠加在投影下方 1/5，同时叠加到 OBS 直播画面；任何一天都可以按 `⌃⌥T` 手动显示。字从左到右写，一行写满就整行向上滚动，写完的行不再变动，只有最下面正在说的那一行会微调；左右各留白 10%。

**两种字幕来源**（`⌃⌥S` 随时切换，同一时间只显示一种）

|  | Kaleo 网页 | 本机识别 + Apple 翻译 |
| --- | --- | --- |
| 原理 | 10:38 在后台打开 Kaleo 翻译网页，提取正在更新的文字 | Air 从 Maono 听讲台声音，本机转成文字再翻译 |
| 需要联网 | 需要 | 不需要 |
| 菜单栏图标 | 💬 | 🎙 |
| 显示 | 大字文字（或「原网页」备用方式） | 原文 + 译文 / 只译文 / 只原文 |
| 提高质量的工具 | 无 | 术语表、今日术语、整句翻译、高保真、字幕记录 |
| 默认 | `caption.source` 为 `kaleo` 时 | `caption.source` 改成 `apple` |

**本机识别的使用**

- 显示方式：`⌃⌥A` 原文 + 译文（默认：上面一行原文，下面两行译文）、`⌃⌥Y` 只译文、`⌃⌥O` 只原文。
- 识别语言：默认普通话 → 英语；英文讲员时按 `⌃⌥L` 切成英语 → 中文，再按一次切回。
- **整句翻译**（默认开，`⌃⌥J` 开/关）：等一句说完（句号、问号，或停顿 1.2 秒，最长 7 秒）再翻译，更准，译文晚一两秒。讲得很快、觉得译文太慢时关掉。
- **高保真翻译**（菜单 › 实时翻译 › 翻译质量）：Air 打开 Apple Intelligence 时用它的模型，否则自动用普通模型。Air 变慢、发热或译文太慢时改成“快速”。菜单里有“翻译平均 x 秒/句”可以参考。
- 15 秒没人说话会清空字幕条。
- 术语表和今日术语自动生效：识别结果先纠错，翻译前把专有名词换成固定译名（详见第六章）。

**本机识别第一次使用前（只做一次）**

1. 系统设置 › 通用 › 语言与地区 › 翻译语言：下载中文（普通话）和英语。
2. （要用高保真）系统设置 › Apple Intelligence 与 Siri：打开 Apple Intelligence。
3. 试一次：`~/Presenter/presenter.sh test --apple --pdftime 300`，预览窗出现后按 `⌃⌥T`。麦克风、语音识别权限点“允许”；第一次会自动下载识别模型（几分钟）。
4. 对着讲台麦克风说几句，确认出现原文和译文。

**Kaleo 字幕显示不对时**：菜单 › 实时翻译 › 显示方式：原网页（直接把网页放大显示）；或按 `⌃⌥S` 换成本机识别。

**按停顿自动补标点**（本机识别，默认只对普通话）

- Presenter 同时用识别结果里每个词的时间和自己听到的音量判断停顿：停顿超过 0.3 秒补“，”，超过 0.8 秒补“。”；已有标点的地方不补。
- 标点还是太少：把 `caption.apple.pauseComma` / `pausePeriod` 调小（如 0.25 / 0.6）；太多就调大。效果在字幕记录里能看到。
- 很长、一直没有句号的句子，整句翻译等到 7 秒时在最后一个逗号处断开先翻。
- 识别开始后的头几十秒判断还不准，补的标点会少一些；10:38 开始识别、10:40 才显示，一般不影响。

**OBS 字幕叠加（线上听众也看得到）**

Presenter 运行时在本机提供字幕网页 `http://127.0.0.1:8765/caption`：透明背景，只有底部一条半透明黑底白字的滚动字幕；没有字幕或 Presenter 没在运行时自动隐藏。Kaleo 和本机识别都可以用。

在 OBS 里设置（只做一次）：

1. 场景列表 › + › 新建场景“字幕叠加”。
2. 在“字幕叠加”里：来源 › + › 浏览器，URL 填 `http://127.0.0.1:8765/caption`（菜单 › 实时翻译 › 复制 OBS 字幕网址），宽高与 OBS 画布相同（如 1920 × 1080）；“不可见时关闭源”“场景激活时刷新浏览器”都不要勾。
3. 每个直播用的场景：来源 › + › 场景 › 选“字幕叠加”，拖到来源列表最上面；以后新建场景也要加。
4. 试一次：`~/Presenter/presenter.sh test --apple --caption --pdftime 300`，在 OBS 预览里切换场景，字幕应一直在。不开 OBS 也可以先看：菜单 › 实时翻译 › 在浏览器里预览 OBS 字幕页。

- 显示/隐藏默认跟投影字幕条一起（`⌃⌥T` 两边一起开关）。想让线上在字幕时段内一直有字幕：菜单 › 实时翻译 › “OBS 字幕：字幕时段内一直显示”。
- 只关线上的字幕：`⌃⌥C`（菜单 › 实时翻译 › “OBS 字幕：手动关闭”），投影照旧；再按一次恢复。一直有效到再按或重开 Presenter。
- 显示原文/译文跟投影一样（`⌃⌥A` / `⌃⌥Y` / `⌃⌥O`）；样式在 `config.json` 的 `obs` 里改（第十一章）。
- 菜单里看状态：“OBS 字幕叠加：✅ …（OBS 已连接）”。

## 六、主日后：字幕复查和术语表

每个用了本机识别的主日后花 10–15 分钟复查一次字幕记录，把认错、翻错的词加进 `glossary-local.csv`，以后每次自动用上。

**术语表格式**（用 TextEdit 编辑，保存后几秒内自动生效；不要用 Numbers 打开再保存）

```csv
中文,English,中文常被识别成,英文常被识别成,方向
以利亚,Elijah,一里亚|伊利亚,,
王约翰牧师,Pastor John Wang,王约汉牧师,,
诗篇,Psalm,,,中→英
```

- 第 3 列、第 4 列：识别错的写法，多个用 `|` 分开，可以不填。
- 第 5 列：不填 = 双向；`中→英` = 只在中文翻英文时替换。
- 只写中文不写英文：不指定译名，只保护这个词不被拆开。
- `!` 开头的行（如 `!一粒沙`）：这几个字永远不自动改。`#` 开头是注释。
- 优先级：`glossary-local.csv`（教会自己的：牧者同工、团契）> `glossary-bible.csv`（圣经书卷、人名、地名、神学用语）> `glossary.csv`（一般用语）。给后两个表里的词加错误写法：在 `glossary-local.csv` 写同样的中文，英文也要写上。
- 今日术语：当天 PDF 里出现的术语和“讲员：xxx”这类名字自动算；也可以用 `terms-日期` 表格（第三章）。今日术语还会做“读音相同就改”，但像“哥哥他”“八十八”这样的普通词语只记下来、不改。

**复查步骤**

1. **生成复查报告**：
   - Presenter 还在运行：菜单 › 实时翻译 › 术语表和字幕记录 › 复查最近一天的字幕记录。
   - 已退出：`~/Presenter/presenter.sh review`（某天：`--review 20261115`）。不会投影，同一天的几个字幕记录文件合在一起复查，生成 `transcripts/review-日期.txt` 并用 TextEdit 打开。
2. **看报告“一、译文里的人名、地名”**：没认出或译错的名字（标“像拼音”的多半是没认出的中文名字）→ 加一行 `中文,English`；原文的字也错了 → 错的写法放第 3 列。
3. **看“二、自动纠正”**：
   - “已改”里改错的 → 加一行 `!那几个字`。
   - “可能听错”确实是听错，而且这个写法平时不会说 → 加到那个词的第 3 列；平时也会说的不要加。
4. **（可选）用 ⌘F 扫一眼字幕记录** `transcripts/` 里那天的文件（主日学 `书卷名_日期.txt`、敬拜 `Worship_日期.txt`、其他时间 `transcript_日期_小时.txt`），按下表处理。
5. **保存后再复查一次**：看报告“三”里每句的旧译 / 新译，都对就完成。

| 字幕记录里看到 | 是什么问题 | `glossary-local.csv` 里怎么写 |
| --- | --- | --- |
| `原：……一里亚……`（应是以利亚） | 识别错（字错了） | `以利亚,Elijah,一里亚` |
| `原` 对，`译` 里成了 Yi Liya | 翻译错 | `以利亚,Elijah` |
| `送` 里的英文词让译文变别扭 | 这个词不适合翻译前替换 | 只写中文；或第 5 列写方向 |
| `改` 把对的字改错了 | 误改 | `!那几个字` |
| 英文讲员：`原：……Oak Ville……` | 英文识别错 | `橡城,Oakville,,Oak Ville` |

字幕记录每句四行：`原` = 识别原文，`改` = 纠正后（后面注明改了什么），`送` = 送去翻译的文字，`译` = 译文。
每段开头的 `参数：` 行记着当时生效的识别参数（`clearAfterSeconds`、`sentenceMode`、`sentencePauseSeconds`、`pauseComma`、`pausePeriod` 等，名字同 `config.json`）。复查时对照讲员的语速调整：标点太少就调小 `pauseComma` / `pausePeriod`，一句话被切断就调大 `sentencePauseSeconds`。

## 七、快捷键清单

**直播常用快捷键速查图**（可以打印出来放在 Air 旁边）

![橡城华人希望教会常用直播快捷键速查](docs/OCHC_LiveStreaming_HotKeys.png)

图里两种快捷键放在一起：
- 只按 `⌃` 的是 **OBS 的快捷键**（`⌃1` / `⌃2` / `⌃3` / `⌃6` 切换场景，`⌃P` / `⌃H` 显示/隐藏画中画，`⌃M` 直播静音），在 OBS 的“设置 › 快捷键”里设置，和 Presenter 无关。
- 按 `⌃⌥` 的是 **Presenter 的快捷键**。图里没有的（`⌃⌥B` 黑屏、`⌃⌥C` OBS 字幕、`⌃⌥V` 预览、`⌃⌥⇧R` 重新启动、`⌃⌥Esc` 退出等）见下表。

下表是 Presenter 的全部快捷键，都是全局快捷键：焦点在 OBS 或任何程序都有效。`⌃` = Control，`⌥` = Option。

| 类别 | 动作 | 快捷键 |
| --- | --- | --- |
| 翻页 | 下一页 | `⌃⌥→` 或 `⌃⌥↓` |
| 翻页 | 上一页 | `⌃⌥←` 或 `⌃⌥↑` |
| 翻页 | 回到第一页 | `⌃⌥1` |
| 画面 | 立即显示 PDF（当前时段的，或下一个） | `⌃⌥P` |
| 画面 | 黑屏开/关 | `⌃⌥B` |
| 时间表 | 延长当前画面（每次 +2 分钟，可连按） | `⌃⌥E` |
| 时间表 | 恢复按时间表（取消延长和手动切换） | `⌃⌥R` |
| 字幕 | 实时翻译显示/隐藏 | `⌃⌥T` |
| 字幕 | 字幕来源 Kaleo ↔ 本机识别 | `⌃⌥S` |
| 本机识别 | 识别语言 普通话 ↔ 英语 | `⌃⌥L` |
| 本机识别 | 原文 + 译文 | `⌃⌥A` |
| 本机识别 | 只显示译文 | `⌃⌥Y` |
| 本机识别 | 只显示原文 | `⌃⌥O` |
| 本机识别 | 整句翻译开/关 | `⌃⌥J` |
| 本机识别 | 后台识别并记录 开/关（启动时默认不开；有识别标记时翻到标记页自动开关；不管字幕来源、是否显示；字幕来源是 Kaleo 时 Kaleo 文字另存 `*_Kaleo.txt`） | `⌃⌥M` |
| 字幕 | OBS 字幕 关闭/恢复（只管直播画面，投影照旧） | `⌃⌥C` |
| 画面 | Air 屏幕角落的幻灯片预览 显示/隐藏 | `⌃⌥V` |
| 画面 | Google Slides 模式：Chrome 移到投影屏并全屏（第十三章）；Keynote 模式：开始放映，移到投影屏并全屏（第十四章） | `⌃⌥F` |
| 程序 | 重新启动 Presenter（4 秒内连按两下；回到原来那页） | `⌃⌥⇧R` |
| 程序 | 重新读取设置（改了 `config-local.json` 不用重开；平时存盘后自动读） | `⌃⌥G` |
| 程序 | 退出 Presenter | `⌃⌥Esc` |

- 启动时会读取 OBS 的快捷键设置；和 OBS 或其他软件冲突的组合不会启用，菜单栏标 ⚠️，菜单 › 快捷键 里可以看到哪个没启用。
- 改快捷键：`config.json` 的 `hotkeys`，写法如 `"ctrl+alt+right"`。欢迎页、时钟、倒计时也可以配快捷键（`welcomeNow`、`clockNow`、`countdownNow`，默认没有）。
- 用翻页笔：在 `next` 里加 `"pagedown"`，`prev` 里加 `"pageup"`。
- macOS 15 起不允许只用 Option 的全局快捷键，组合里要带 ctrl 或 cmd。
- 使用统计：每按一次快捷键记到 `hotkey-usage.csv`（所有日子一个文件，可用 Excel 统计）；Presenter 退出前在 `presenter.log` 里写当天报告：每 5 分钟一格的各快捷键次数和总计。不想记录：`config.json` 里 `"hotkeyStats": false`。

## 八、菜单栏图标和菜单

菜单栏图标一眼就能看出现在在哪一步；图标前出现 ⚠️ 就是有问题，点开菜单看原因。

| 图标显示 | 意思 |
| --- | --- |
| `⏱9:10` | 等待中，9:10 开始第一个画面 |
| `👋欢迎页` | 正在显示欢迎页 |
| `📄3/12` | 正在显示 PDF，第 3 页 / 共 12 页 |
| `📄12/12→10:20` | 已延长到 10:20 |
| `🕐时钟` | 正在显示时钟页 |
| `⏳1:23` | 倒计时还剩 1 分 23 秒 |
| `…💬` | 正在显示 Kaleo 字幕 |
| `…🎙` | 正在显示本机识别字幕 |
| `…🚫` | OBS 字幕被 `⌃⌥C` 手动关闭（直播画面上没有字幕） |
| `⚠️…` | 有问题，点开菜单看原因 |

**菜单里有什么**（从上到下）

- **时间表、当前画面、PDF 状态**：今天的安排和两个 PDF 是否找到。
- **从 Google Drive 重新下载**：随时手动再取一次；正在显示的 PDF 换成新版，停在原来那一页。
- **PDF 文件**：PDF 文件夹、每个 PDF 的状态、Google Drive 下载状态、“含今天日期但不符合规则”的文件；重新检查 PDF、打开 PDF 文件夹、在浏览器打开 Google Drive 文件夹。
- **投影屏状态**和当前的 ⚠️ 问题。
- **画面控制**：延长当前画面、手动切到欢迎页 / 主日学 / 时钟 / 倒计时 / 敬拜、立即显示 PDF、恢复按时间表、黑屏、幻灯片预览（Air 屏幕角落）。
- **实时翻译**：
  - 字幕来源（Kaleo / 本机识别）；显示/隐藏；自动 / 显示 / 隐藏。
  - 本机识别：状态、识别语言、显示方式、整句翻译、翻译质量（高保真 / 快速）、翻译平均用时、音频输入。
  - 术语表和字幕记录：术语表和今日术语的条数、打开教会术语表、打开今日术语、重新载入术语表、打开今天的字幕记录、复查最近一天的字幕记录、打开字幕记录文件夹。
  - OBS：字幕叠加状态（是否已连接）、复制 OBS 字幕网址、在浏览器里预览 OBS 字幕页、显示方式（跟投影字幕条一起 / 字幕时段内一直显示）、手动关闭（只关直播画面）。
  - Kaleo：显示方式（提取文字 / 原网页）、重新载入翻译网页、打开可点击的翻译网页窗口、保存网页结构和截图。
- **工具**：打开 Presenter 文件夹、查看日志、重新读取设置（`⌃⌥G`）、上传记录到 Google Drive（现在）和上次上传的结果。
- **快捷键**：每个快捷键是否启用、有没有冲突、读到了几个 OBS 绑定。
- **重新启动 Presenter**（回到现在这页，延长保留）、**退出 Presenter**。

## 九、常见问题与解决办法

大多数问题菜单栏都会标 ⚠️ 并写明原因；更详细的记录在菜单 › 工具 › 查看日志（`presenter.log`）。

**启动和显示**

| 现象 | 原因 | 解决办法 |
| --- | --- | --- |
| `open` 后什么都没出现，或带的参数没生效 | 已经有一个 Presenter 在运行 | 用 `./presenter.sh test …`（会先退出旧的），或先 `./presenter.sh stop` |
| 周日没有自动启动 | 到点时 Mac 睡眠、合盖、锁屏或没登录 | 手动 `open ~/Presenter/Presenter.app`；看 `~/Presenter/cron.log`；设 `pmset` 自动唤醒 |
| 启动后很快自己退出 | 12:15 以后打开，今天的时间表已结束 | 正常。要试用 `--test` 或 `--at` |
| 12:15 退出了，聚会还没结束 | 12:14 的提醒时没按延长 | 用“预览”打开 PDF 全屏放到投影上；下次 12:14 按 `⌃⌥E` |
| 投影上没有画面 | 投影是“镜像”，或线松了 | 系统设置 › 显示器 改成扩展；重新接上后自动恢复 |
| 重新接上 HDMI 后投影还是不对（2026-12-06 发生过） | 显示器重新接上后窗口没放对 | 菜单栏图标 › **重新启动 Presenter**，或 4 秒内连按两下 `⌃⌥⇧R`；回到原来那页 |
| Air 屏幕左下角的预览挡住 OBS 的按钮 | 预览窗在最上层 | `⌃⌥V` 隐藏；或在 `config-local.json` 里改 `preview.position`（如 `"bottomRight"`）、`widthPercent`、`heightPercent` |
| 接了多块外接屏，画面上了另一块 | 自动选屏选错 | `config.json` 的 `screenName` 填投影屏名字里的几个字 |
| 快捷键没反应 | 和 OBS 或其他软件（Rectangle、Magnet）冲突，没启用 | 菜单 › 快捷键 看哪个没启用；在 `config.json` 的 `hotkeys` 里换一个 |
| `zsh: permission denied: ./Presenter.app` | `.app` 不能直接运行 | 用 `./presenter.sh test …` 或 `open Presenter.app --args …` |
| 直播中画面卡住不动（2026-11-29 发生过） | 磁盘满了，macOS 暂停了 Presenter（系统日志里有 `No space left on device`） | 终端里删掉几个旧的 OBS 录像（`~/Movies`）腾出空间，再 `~/Presenter/presenter.sh restart`（5 秒内没退出会强制结束）。重开后 PDF 自动回到原来那页；要换页用菜单 › 跳到…。平时：周六检查剩余空间至少 15 GB；Presenter 低于 15 GB 橙色提醒、低于 5 GB 红色提醒 |
| 内建屏上方橙色/红色“磁盘只剩 … GB” | 磁盘空间不够（多半是 OBS 录像） | 删除或搬走旧录像，几十秒内提醒自动消失；提醒线在 `config.json` 的 `disk` |

**PDF 和 Google Drive**

| 现象 | 原因 | 解决办法 |
| --- | --- | --- |
| 文件在“下载”里但找不到 PDF | “下载”文件夹权限被拒绝 | 系统设置 › 隐私与安全性 › 文件和文件夹 › Presenter，打开“下载文件夹” |
| 文件名是 `20261115 (1).pdf` | 浏览器重复下载，不符合规则 | 改名成 `20261115.pdf`，或删掉旧的再下载 |
| Google Drive：云端文件夹里没有今天的文件 | Slides 标题不符合规则、日期写错、放错文件夹 | 按第三章的规则改标题，然后菜单 › 从 Google Drive 重新下载 |
| Google Drive：连接失败 / 401 / 403 / 404 | 没联网；密钥被删；文件夹没共享给服务账号 | 先查网络；再查 `gdrive-sa.json` 和文件夹共享（用旧的 rclone 授权时：`~/Presenter/rclone config reconnect GoogleDrive:`）。当天先用“下载”里的备份 |
| 找不到服务账号密钥文件 | `gdrive-sa.json` 没放或名字不对 | 放进 `~/Presenter/`，名字和 `config-local.json` 的 `serviceAccountFile` 一致 |
| rclone：“Apple 无法验证” | macOS 拦截下载的程序 | `xattr -d com.apple.quarantine ~/Presenter/rclone` |
| 礼拜前临时改了 Slides | — | 菜单 › 从 Google Drive 重新下载；敬拜 10:26 也会自动再检查 |

**实时翻译**

| 现象 | 原因 | 解决办法 |
| --- | --- | --- |
| Kaleo 字幕内容不对或一直不更新 | 网页结构和自动提取不匹配 | 菜单 › 显示方式：原网页；或 `⌃⌥S` 换成本机识别；翻译时“保存网页结构和截图”以便调整 |
| Kaleo 网页需要先选语言 | 第一次打开 | 菜单 › 打开可点击的翻译网页窗口，选好后“重新载入翻译网页” |
| 本机识别 ⚠️ 找不到 Maono | 设备没接好或名字不同 | 菜单里看“这台 Mac 的音频输入”，把正确名字填到 `config-local.json` 的 `caption.apple.inputDevice` |
| 显示“翻译语言还没下载” | 中文或英语翻译模型没装 | 系统设置 › 通用 › 语言与地区 › 翻译语言 下载，再按两次 `⌃⌥S` |
| 反复提示“音频设备有变化” | 音频接口重新连接 | 检查 Maono 的 USB 线；按两次 `⌃⌥S` 重新开始；还不行换回 Kaleo |
| 讲台声音里混着音乐，识别很差 | 两路输入混在一起 | 讲台麦只在第 1 路时，`caption.apple.channel` 设为 1 |
| 译文太慢、Air 发热变慢 | 整句翻译或高保真占用时间 | `⌃⌥J` 关掉整句翻译；菜单 › 翻译质量：快速 |
| 人名、地名认错或翻错 | 不在术语表里 | 加进 `glossary-local.csv` 或当天的 `terms-日期`（第六章） |
| 自动纠正把对的词改错了 | 读音相同或第 3 列写法太常见 | `glossary-local.csv` 加一行 `!那个词`；或删掉那个第 3 列写法 |
| 菜单显示“术语表有 N 行看不懂” | 格式不对，或用 Numbers 保存成了别的格式 | 看日志里的行号；用 TextEdit 改成 `中文,English,…` 格式 |
| 翻译前替换让译文变别扭 | 中英夹杂的句子翻译得不好 | 给那个词只写中文；普遍如此就把 `glossary.beforeTranslation` 改成 `false` |
| `--review` 没反应 | Presenter 已经在运行 | 用菜单 › 术语表和字幕记录 › 复查最近一天的字幕记录 |
| 字幕标点太少、句子很长 | 讲员语速快，停顿短 | 把 `caption.apple.pauseComma` / `pausePeriod` 调小（如 0.25 / 0.6）；字幕记录里看效果 |
| 标点太多、句子断得太碎 | 停顿的标准太低 | 把这两个数调大；不要自动补标点就把 `caption.apple.autoPunctuation` 改成 `off` |
| 字幕最下面一行的字会变 | 那一行是正在说的话，识别结果还在修正 | 正常；上面写完的行不会再变 |
| OBS 直播画面上没有字幕 | 当前场景没加“字幕叠加”、网址不对，或字幕是隐藏状态 | 菜单 › 实时翻译 看是否“OBS 已连接”；每个场景都要加“字幕叠加”场景来源；投影上隐藏时 OBS 也隐藏（可改成“字幕时段内一直显示”） |
| 菜单显示 OBS 字幕页“端口可能被占用” | 别的程序用了 8765 端口 | `config.json` 的 `obs.port` 改成 8766，OBS 里的网址也跟着改 |

**升级和编译**

| 现象 | 原因 | 解决办法 |
| --- | --- | --- |
| `build.sh` 编译失败 | Xcode 版本太旧，或代码问题 | 确认 Xcode 26 以上；把完整错误信息发给开发者 |
| 编译提示“不包含本机识别功能” | Xcode 低于 26 | 更新 Xcode；其他功能照常 |
| 升级后又问权限 | 新编译的 App 要重新授权（开发机没有签名证书，或第一次换成证书签名） | 彩排一次并点“允许”；辅助功能要在系统设置里删掉 Presenter 再加回来 |

## 十、彩排与命令行参数

彩排用 `./presenter.sh test [tomorrow|日期] [参数…]`：整个时间表压缩成约 1 分钟，没接投影时在本屏中间开小窗预览。会先退出正在运行的 Presenter。

```bash
~/Presenter/presenter.sh test
```

测试模式：欢迎页 5 秒 → 主日学 15 秒 → 欢迎页 5 秒 → 时钟 6 秒 → 倒计时 10 秒 → 敬拜 15 秒 → 自动退出；PDF 结束前 5 秒提醒，`⌃⌥E` 每次延长 10 秒。“下载”里没有当天的 PDF 时用 `pdf/sample.pdf` 代替。

| 参数 | 作用 |
| --- | --- |
| `--test` | 压缩时间表彩排 |
| `--pdftime 300` | 每个 PDF 显示 300 秒（试翻页、延长、字幕） |
| `--countdown 90` | 倒计时用 90 秒 |
| `--at 10:16:50` | 按真实时间表运行，假装现在是 10:16:50（试 10:17 的提醒） |
| `--date 20261122` | 按某天的日期找 PDF，也按这天从 Google Drive 下载 |
| `--nogdrive` | 这次不从 Google Drive 下载 |
| `--caption` / `--nocaption` | 不管哪天都显示 / 不显示实时翻译 |
| `--apple` / `--kaleo` | 这次用本机识别 / Kaleo 作字幕来源 |
| `--nobackground` | 这次启动不打开后台识别（启动时不开，翻到识别标记页也不自动开） |
| `--input "MacBook"` | 这次用哪个音频输入（名字包含即可；`""` = 系统默认） |
| `--channel 1` | 只用第 1 路输入（0 = 混合） |
| `--lang en` | 这次识别英语（`zh` = 普通话） |
| `--review` / `--review 20261115` | 不投影，只复查最近一天 / 某一天的字幕记录 |
| `--upload` | 不投影，只把字幕记录和日志上传到 Google Drive（`presenter.sh upload`） |
| `--slides '网址'` | Google Slides 模式（`./presenter.sh slides '网址'`，见第十三章）；加 `--test` 没接投影时字幕条在本屏下方 |
| `--keynote '文件'` | Keynote 模式（`./presenter.sh keynote '文件.pptx'`，见第十四章）；不写文件用 `keynote.file`；加 `--test` 没接投影时字幕条在本屏下方 |

**常用组合**

- 周六晚上试明天的文件：`./presenter.sh test 20261122`
- 试字幕条 2 分钟：`./presenter.sh test --caption --pdftime 120`
- 用 MacBook 自带麦克风试本机识别：`./presenter.sh test --apple --input "MacBook" --pdftime 300`，然后按 `⌃⌥T`
- 试 10:40 字幕条自动出现：`./presenter.sh start` 不带参数；要模拟时间用 `./presenter.sh stop; open Presenter.app --args --at 10:39:30 --caption`
- 看实时日志：`./Presenter.app/Contents/MacOS/Presenter --test`（Ctrl+C 结束；这样运行时权限算在“终端”头上）

## 十一、config.json 设置速查

下表是 `config.json` 里的默认值。**不要直接改 `config.json`**（升级时会被替换）：要改的项写进 `config-local.json`，同名项覆盖 `config.json`，只写要改的那几项。存盘后几秒内自动生效，不用重开（`⌃⌥G` 手动重读）；只有字幕条透明背景、`caption.textSelector` 要重新启动，提示框会写明。用 TextEdit 编辑，引号要是英文直引号 `"`，不能是弯引号。

| 设置 | 当前值 | 说明 |
| --- | --- | --- |
| `schedule` | 09:10 欢迎页 … 12:15 退出 | 时间表；`show` 可用 `welcome`、`clock`、`countdown`、`quit`、`pdf1`、`pdf2` |
| `pdfFolder` | `~/Downloads` | PDF 从哪里读 |
| `pdfs.pdf1` / `pdfs.pdf2` | `^[A-Z][a-z]+-{date}\.pdf$` / `^{date}\.pdf$` | 文件名规则（正则），`{date}` = 当天 yyyymmdd |
| `pdfNames` | 主日学、敬拜 | 菜单和提示里显示的名字 |
| `gdrive.enabled` / `folderId` / `serviceAccountFile` | `true` / 文件夹 ID / `gdrive-sa.json` | Google Drive 下载；后两项写在 `config-local.json` |
| `gdrive.remote` | `gdrive` | 不用服务账号时 rclone 里的名字（Air 旧设置是 `GoogleDrive`） |
| `caption.url` | Kaleo 翻译网页 | 在 `config-local.json` |
| `gdrive.recheckBeforeMinutes` / `waitSeconds` | 4 / 60 | PDF 开始前几分钟再检查；到点还在下载时最多等几秒 |
| `nextSundayOn` | `["fri", "sat"]` | 这几天没有今天日期的文件时，下载和使用接下来那个星期天的 PDF、今日术语；`[]` = 不顺延 |
| `extend.minutes` / `warnSeconds` / `warnFor` | 2 / 60 / pdf1、pdf2 | 每次延长几分钟、提前几秒提醒、哪些画面提醒 |
| `caption.source` | `kaleo` | 默认字幕来源，`apple` = 本机识别 |
| `caption.when` | `firstSunday` | 哪天自动显示：`firstSunday`、`sunday`、`always`、`never` |
| `caption.showDuring` / `from` / `to` | pdf2 / 10:40:00 / 空 | 哪些画面、几点开始、几点停止（空 = 到画面结束） |
| `caption.heightPercent` / `lines` | 20 / 3 | 字幕条高度、行数 |
| `caption.marginPercent` | 10 | 字幕左右各留白（屏幕宽度的百分比） |
| `caption.background` / `color` | `#000000` / `#ffffff` | 背景（`transparent` = 透明）和字的颜色 |
| `caption.overlay` | `true` | 叠加在 PDF 下方；`false` = PDF 缩到上方 4/5 |
| `caption.mode` / `textSelector` | `text` / 空 | Kaleo：提取文字或 `page`（原网页）；找不准时填 CSS 选择器 |
| `caption.apple.language` / `translateTo` | `zh-CN` / `auto` | 识别语言；翻成另一种语言或 `none` |
| `caption.apple.inputDevice` / `channel` | 空（`config-local.json` 里是 Maono ProStudio 2x2 Lite）/ 0 | 音频输入，空 = 系统默认；0 = 混合，1、2 = 只用某一路 |
| `caption.apple.display` / `clearAfterSeconds` | `both` / 15 | 显示方式；多少秒没人说话清空 |
| `caption.apple.sentenceMode` / `sentenceMaxSeconds` / `sentencePauseSeconds` | `true` / 7 / 1.2 | 整句翻译、最多等几秒、停顿几秒算一句 |
| `caption.apple.translationQuality` | `high` | `high` = 高保真，`fast` = 快速 |
| `caption.apple.saveTranscript` | `true` | 保存字幕记录到 `transcripts/` |
| `caption.apple.backgroundTranscribe` | `false` | 启动时就打开后台识别并记录（`⌃⌥M` 随时开关） |
| `caption.apple.transcribeStart` / `transcribeStop` | `#识别开始#`、请会众打开圣经、本周背诵经文 / `#识别结束#`、完全的奉献(生 459-1/4)、赞美之泉 (领1-91) 让赞美飞揚、回应诗歌 | PDF 某页有这些词：翻到这页自动打开 / 关闭后台识别（不看空格标点、不分繁简） |
| `caption.apple.transcribeStopDelay` | `10` | 往前翻到结束页后再识别几秒才关闭（这期间翻回来就不关；往回翻出识别范围不关） |
| `transcripts.files` / `default` | 星期天 9:15–10:25 `{pdf1}_{date}`、10:30–12:10 `Worship_{date}` / `transcript_{date}_{hour}` | 字幕记录按时段分文件：`days`（sun…sat，不写 = 每天）、`from`、`to`（不含）、`name`；都不符合用 `default` |
| `hotkeyStats` | `true` | 快捷键使用记到 `hotkey-usage.csv`，退出前在日志里写报告 |
| `autoReloadConfig` | `true` | 设置文件存盘后自动重新读取；`false` = 只在按 `⌃⌥G` 时读 |
| `disk.warnGB` / `criticalGB` | `15` / `5` | 磁盘剩余低于这两个数：内建屏橙色提醒（每 15 分钟一次）/ 红色提醒（每分钟一次）；只提醒，不删文件 |
| `disk.checkSeconds` / `recordingFolder` | `60` / `~/Movies` | 多久查一次；OBS 录像的文件夹（提醒里显示它占了多少） |
| `caption.apple.autoPunctuation` / `pauseComma` / `pausePeriod` | `zh` / 0.3 / 0.8 | 按停顿补标点：`zh` 只对普通话 / `all` / `off`；停顿几秒补逗号、句号 |
| `glossary.enabled` / `files` | `true` / glossary-local.csv、glossary-bible.csv、glossary.csv | 术语表开关和文件（前面的优先） |
| `glossary.beforeTranslation` | `true` | 翻译前把术语换成译名 |
| `glossary.fuzzy` / `fuzzyMinLength` | `today` / 3 | 读音纠正：只对今日术语 / `all` / `off`；几个字以上才做 |
| `glossary.pdfTerms` / `termsFile` / `fromGoogleDrive` | `true` / `^terms-{date}\.(csv\|txt)$` / `true` | 从 PDF 找今日术语、今日术语文件名、从 Google Drive 下载 |
| `glossary.localFromGoogleDrive` | `true` | 从上传记录用的 Drive 文件夹（经同一个 Apps Script）下载教会术语表（Google 表格 `glossary-local`），替换 `glossary-local.csv`，旧的备份到 `backups/` |
| `upload.url` / `token` | 写在 `config-local.json` | 上传记录到 Google Drive 的 Apps Script 网址和暗号；没填不上传 |
| `upload.onQuit` / `quitWaitSeconds` / `onLaunch` / `sinceDays` | `true` / 60 / `true` / 30 | 退出前上传（最多等几秒）、启动后补传、只传最近几天；字幕记录和 `presenter.log` 按日期分文件夹，其他 `*.log` 和 `hotkey-usage.csv` 整份放进“日志”文件夹 |
| `obs.enabled` / `port` | `true` / 8765 | OBS 字幕页 `http://127.0.0.1:8765/caption` |
| `obs.visibility` | `same` | `same` = 跟投影字幕条一起显示/隐藏；`auto` = 字幕时段内一直显示 |
| `obs.lines` / `heightPercent` / `bottomPercent` / `marginPercent` | 3 / 15 / 4 / 10 | 叠加字幕的行数，占视频高度、离底边、左右留白的百分比 |
| `obs.background` / `color` | `rgba(0,0,0,0.55)` / `#ffffff` | 叠加字幕条的背景（最后一个数是不透明度）和字的颜色 |
| `screenName` | 空 | 自动选外接屏；多块外接屏时填投影屏名字里的几个字 |
| `preview.enabled` / `position` | `true` / `bottomLeft` | Air 屏幕角落的幻灯片预览（上一页 / 投影中 / 下一页）；位置 `bottomLeft`、`bottomRight`、`topLeft`、`topRight` |
| `preview.widthPercent` / `heightPercent` / `showCurrent` | 20 / 67 / `true` | 预览占屏幕宽度、最高占屏幕高度的百分比；`false` = 只显示上一页和下一页 |
| `slides.url` / `present` | 空 / `true` | Google Slides 模式默认打开哪份 Slides（写在 `config-local.json`）；`true` = 打开放映网址 |
| `slides.fullscreenOnLaunch` / `captionHeightPercent` | `true` / 0 | 连上后自动移到投影屏全屏；字幕条高度（0 = 同 `caption.heightPercent`） |
| `slides.transcriptName` | `{slides}_{date}` | Slides 模式的字幕记录文件名，`{slides}` = Slides 标题 |
| `slides.chrome` / `profile` / `port` | Chrome / `~/Library/Application Support/Presenter/chrome-profile` / 9222 | Chrome 位置、专用配置文件夹、远程调试端口（改了要重新启动） |
| `keynote.file` | 空 | Keynote 模式启动时打开的文件（写在 `config-local.json`；不是 / 开头的从“下载”找）；空 = 控制 Keynote 最前面的文件 |
| `keynote.captionHeightPercent` / `transcriptName` | 0 / `{keynote}_{date}` | Keynote 模式的字幕条高度（0 = 同 `caption.heightPercent`）、字幕记录文件名（`{keynote}` = 文件名） |
| `hotkeys` | 见第七章 | 快捷键 |

## 十二、文件说明

程序和设置都在 Air 的 `~/Presenter`；PDF 和今日术语文件下载到 `~/Downloads`。

| 文件 | 作用 | 升级时 |
| --- | --- | --- |
| `Presenter.app` | 程序 | 自动更新 |
| `config.json` | 默认设置：时间表、PDF 规则、Google Drive、延长、实时翻译、术语表、快捷键 | 自动更新 |
| `config-local.json` | 本机设置：Drive 文件夹 ID、服务账号密钥、Kaleo 网页、音频输入等（覆盖 `config.json` 的同名项） | 不动 |
| `README.md` | 开发者写的完整说明 | 自动更新 |
| `glossary-local.csv` | 教会自己的术语表：教会名、牧者同工、团契（优先级最高） | 不动 |
| `glossary-bible.csv` | 圣经术语表：圣经书卷、人名、地名、教会用语、神学用语 | 自动更新 |
| `glossary.csv` | 一般术语表：与圣经和本教会无关的词（优先级最低） | 自动更新 |
| `stage.html` | 通用的欢迎页、时钟页、倒计时画面 | 自动更新 |
| `stage-local.html` | 本教会的画面（文字、字号、颜色、留白）；有它就不用 `stage.html` | 不动 |
| `presenter.sh` | 彩排、启动、Google Slides 模式、退出、自动启动、更新、复查 | 自动更新 |
| `gdrive-sa.json` | Google 服务账号密钥（凭证） | 不动 |
| `images/LogoNew.png` | Logo | 不动 |
| `autostart.sh` | 旧入口，等于 `presenter.sh autostart` | 自动更新 |
| `rclone` | 从 Google Drive 下载用的工具 | 不动 |
| `pdf/sample.pdf` | 只在测试模式使用 | 自动更新 |
| `transcripts/书卷名_日期.txt`、`Worship_日期.txt`、`transcript_日期_小时.txt` | 本机识别的字幕记录（按时段分文件，见 `transcripts` 设置） | 自动生成 |
| `transcripts/*_Kaleo.txt` | 后台识别（`⌃⌥M`）时，同一时段 Kaleo 网页的文字 | 自动生成 |
| `transcripts/review-日期.txt` | 字幕复查报告 | 自动生成 |
| `presenter.log` | 运行日志（菜单 › 工具 › 查看日志）；退出前写当天的快捷键使用报告 | 自动生成 |
| `hotkey-usage.csv` | 每次按快捷键的记录（统计使用频率用） | 自动生成 |
| `upload-state.json` | 哪些记录已经上传到 Google Drive（删掉 = 全部重传） | 自动生成 |
| `tools/presenter-upload.gs` | 上传接收端的 Apps Script 代码（设置步骤见 README 第三章） | 自动更新 |
| `cron.log` | 自动启动记录 | 自动生成 |
| `gdrive-state.json` | 上次从 Google Drive 下载的版本（删掉也没关系） | 自动生成 |
| `caption-dump-*` | “保存网页结构和截图”生成（调整 Kaleo 用） | 自动生成 |
| `~/Downloads/terms-日期.csv` | 当天的今日术语（也可以放在 `~/Presenter`） | — |

## 十三、Google Slides 模式（退修会、特别聚会）

投影上放 Google Slides（可以有音频、视频），没有固定的时间和流程。实时翻译字幕、翻页快捷键照常用。详细说明见 README 第十一章。

**第一次（每台 Mac 一次）**：装 Google Chrome；运行一次 `./presenter.sh slides '网址'`，在打开的 Chrome（Presenter 专用，和平时的 Chrome 分开）里登录 Google 账号，以后会记住。

**每次使用**
1. 接好投影（扩展模式），打开 OBS。
2. 终端：`cd ~/Presenter && ./presenter.sh slides 'Slides 网址'`（网址一定要加引号；`config-local.json` 里写了 `slides.url` 的可以不写网址）。
3. Chrome 自动打开这份 Slides 的放映，移到投影屏并全屏（不用手动点）。没移过去就按 `⌃⌥F`。
4. 字幕启动时是隐藏的：要显示时按 `⌃⌥T`。
5. 翻页 `⌃⌥→` / `⌃⌥←`，焦点在 OBS 也可以。
6. 结束后按 `⌃⌥Esc` 退出 Presenter（Chrome 不会关，自己关掉即可）。

**音频和视频**
- 音频页：在 Slides 里把音频设成“自动播放”，翻到那页就播。
- 视频页：把视频设成“手动”。翻到视频页后再按一次 `⌃⌥→` 开始播放；播放中再按 `⌃⌥→` 翻到下一页。

**出问题时**
- 菜单栏图标前面有 ⚠️、或翻页时提示“没有送到 Chrome”：菜单 › **重新连接 Chrome**（Chrome 被关掉了会重新打开，并自动移到投影屏全屏）。
- 要换一份 Slides：菜单 › **打开 Slides 网址…**。
- `⌃⌥⇧R` 连按两下重新启动 Presenter 不影响放映，重开后自动连回 Chrome。
- `⌃⌥E`、`⌃⌥R`、`⌃⌥P` 在这个模式下没有作用。
- `⌃⌥V` 幻灯片预览：Air 屏幕左下角显示上一页 / 投影中 / 下一页（和平时一样）。第一次用某份 Slides 时要先下载（大的半分钟以上），之后才出现。
  - **Slides 改过以后**：菜单 › **重新下载预览**；不然预览可能是旧的。
  - 预览不出现：看菜单里“预览：”那一行。有“跳过”的页时页数对不上，不会显示。

## 十四、Keynote 模式（PPT 有很多换页效果时）

投影上用 Keynote 放 PPTX（换页效果、动画比转成 Google Slides 保留得多）。实时翻译字幕、翻页快捷键照常用。详细说明见 README 第十二章。

**第一次（每台 Mac 一次）**
1. 装 Keynote；打开 Keynote，菜单 **播放 › 勾上“在窗口中播放幻灯片”**（勾一次一直有效。不勾的话放映会占住两块屏，切到 OBS 就退出放映）。
2. 运行一次 `./presenter.sh keynote '文件.pptx'`：系统问“Presenter 想要控制 Keynote”点 **好**。
3. 按 `⌃⌥F` 时系统问“辅助功能”：系统设置 › 隐私与安全性 › 辅助功能 › 打开 **Presenter**（不开也能用，每次要自己点放映窗口的绿色按钮全屏）。

**每次使用**
1. 接好投影（扩展模式），打开 OBS。PPTX 放在“下载”文件夹。
2. 终端：`cd ~/Presenter && ./presenter.sh keynote '文件.pptx'`（`config-local.json` 里写了 `keynote.file` 的可以不写文件名）。Keynote 打开这个文件，没改过的其他文件会被关掉。
3. 要开始时按 `⌃⌥F`：从第一页开始放映（中途停了再按，接着停下的那页），自动移到投影屏并全屏。然后点一下 OBS（焦点在 Keynote 上）。
4. 字幕启动时是隐藏的：要显示时按 `⌃⌥T`。
5. 翻页 `⌃⌥→` / `⌃⌥←`，焦点在 OBS 也可以。有换页效果的页，等效果播完再按下一页（播放中按的会被吞掉）。
6. 结束：菜单 › **停止放映**，再按 `⌃⌥Esc` 退出 Presenter（Keynote 不会关）。

**出问题时**
- 菜单栏图标前面有 ⚠️：看菜单第二行写的原因。
  - “投影屏上没有全屏”：按 `⌃⌥F`，或点放映窗口左上角的绿色按钮。
  - “没有控制 Keynote 的权限”：系统设置 › 隐私与安全性 › 自动化 › Presenter › 勾上 Keynote。
  - “找不到文件”：检查 `keynote.file`，或用菜单 › **打开 Keynote 文件…**。
- 按翻页键提示“Keynote 没在放映”：按 `⌃⌥F` 开始。
- 要换文件：菜单 › **打开 Keynote 文件…**（放映中会先问）。
- `⌃⌥⇧R` 连按两下重新启动 Presenter 不打断放映。
- 启动时 Keynote 正在放映别的文件：Presenter 不打断它，先控制正在放的，内建屏会提醒；要换文件用菜单 › **打开 Keynote 文件…**（会先停止放映）。
- `⌃⌥V` 预览：第一次打开文件时要导出 PDF（几秒），之后才出现。**在 Keynote 里改过以后**：停止放映，菜单 › **重新生成预览**。

## 附录、版本变化

最新的在最上面。版本号写成 `2.6 (3)`：括号里是同一版本的第几次发布。Air 上装的是哪个版本：终端运行 `~/Presenter/presenter.sh update`，会显示“已经是最新版本：Presenter 2.6 (3) · …”或“已更新到：…”。

| 版本 | 发布日期 | 主要新增和变化 | 升级后要做的 |
| --- | --- | --- | --- |
| 2.6 (3) | 2026-12-26 | 自动启动改为调用 `presenter.sh start`：到点时还有卡住的旧 Presenter，会先强制结束再启动 | 重新运行一次 `./presenter.sh autostart on 09:05` |
| 2.6 (2) | 2026-12-22 | **Keynote 模式**（第十四章）：用 Keynote 放 PPTX，`⌃⌥F` 开始放映并自动全屏，翻页、字幕照常；Google Slides 模式也有 Air 屏幕上的幻灯片预览；程序用固定证书签名，以后升级不再重问权限 | 第一次用 Keynote 模式时允许“控制 Keynote”和“辅助功能”；升级后彩排一次，点“允许” |
| 2.6 (1) | 2026-12-20 | **Google Slides 模式**（第十三章）：退修会、特别聚会用，投影上是 Chrome 放映 Slides（可以有音频、视频），Presenter 只显示字幕条、转发翻页键、黑屏 | 装 Google Chrome，在专用 Chrome 里登录一次 Google 账号 |
| 2.5 (13) | 2026-12-07 | Air 屏幕左下角的幻灯片预览（上一页 / 投影中 / 下一页，`⌃⌥V`）；`⌃⌥C` 只关直播画面上的字幕；菜单或连按两下 `⌃⌥⇧R` 重新启动、回到原来那页；改了 `config-local.json` 存盘就生效，不用重开 | — |
| 2.5 (12) | 2026-12-04 | 重开后 PDF 回到原来那页；菜单“跳到…”；`presenter.sh restart`；后台识别默认关，翻到“请会众打开圣经”等标记页自动开、到结束页自动关；`presenter.sh asrlog` 查识别开关记录 | 检查 `config-local.json` 里有没有覆盖 `backgroundTranscribe` |
| 2.5 (11) | 2026-12-02 | 磁盘满时不再卡住；剩余空间低于 15 GB 橙色提醒、低于 5 GB 红色提醒 | 周六检查磁盘剩余至少 15 GB |
| 2.5 (10) | 2026-11-28 | 教会术语表 `glossary-local` 可以放在 Google Drive（Google 表格），启动时自动下载；修复到点退出时卡在“正在上传” | 重新部署 Apps Script（README 第三章） |
| 2.5 (9) | 2026-11-27 | 上传时 `cron.log` 等其他日志和快捷键统计也一起传到“日志”文件夹 | — |
| 2.5 (8) | 2026-11-23 | 退出前把字幕记录和日志上传到 Google Drive 的记录文件夹 | 一次性设置上传（README 第三章） |
| 2.5 (7) 及更早的 2.5 | 2026-11-17 起 | 改用 git 升级（`presenter.sh update`，release 分支）；本机设置放进 `*-local.*`；服务账号连接 Google Drive；字幕记录按时段分文件；快捷键使用统计；星期五、六顺延用星期天的文件；`⌃⌥M` 后台识别并记录 | 从 2.4 及以前改成 git 升级：见第二章 |
| 2.4 | 2026-11-15 | 字幕逐行向上滚动、左右留白 10%；按停顿自动补标点；OBS 字幕叠加 | — |
| 2.3 | 2026-11-15 | 术语表、整句翻译（`⌃⌥J`）、高保真翻译、今日术语、字幕记录和复查 | — |
| 2.2 | 2026-11-15 | 本机识别 + Apple 翻译（不联网），和 Kaleo 随时切换（`⌃⌥S`）；从 Google Drive 自动导出当天的 Slides | — |
| 2.1 | 2026-11-02 | `⌃⌥E` 延长当前画面；每月第一个主日显示 Kaleo 实时翻译字幕条（10:40 起，`⌃⌥T`） | — |
| 2.0 | 2026-10-25 | 完整主日时间表：欢迎页、主日学、时钟、倒计时、敬拜、12:15 退出；crontab 自动启动 | — |
| 1.0 | 2026-10-25 | 初版：时钟 → 倒计时 → 显示当天 PDF；全局翻页快捷键（避开 OBS） | — |
