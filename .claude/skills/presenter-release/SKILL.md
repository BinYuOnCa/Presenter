---
name: presenter-release
description: Presenter 发布新版本的完整流程：功能分支 → 核对 → 编译彩排 → 提交 → 合并 main（--no-ff）→ ./build.sh --release → 核对 release 分支 → 直播机 presenter.sh update。用户说“发布”“出新版本”“release”“合并进 main 并发布”“更新直播电脑”时使用。
---

# Presenter 发布流程

仓库：`~/GitRepos/Presenter`（开发机）；直播机（MacBook Air）上是 `~/Presenter`，跟踪 GitHub 的 `release` 分支。
版本号 `VERSION (BUILD)`，如 `2.5 (13)`：`VERSION` 在 `build.sh` 开头手动改；`BUILD` 由 `build.sh` 自动算（读上一个 release 提交说明，源代码提交号变了就 +1，`VERSION` 改了从 1 开始）。

## 分工（必须遵守）

- **所有写操作的 git 命令由用户自己运行**（commit、merge、push、建/删分支）：只列出可直接复制的命令块，写明每步作用和预期输出。
- **我只运行只读命令**核对结果：`git status`、`git log`、`git diff`、`git rev-parse`。
- `./build.sh`、`./build.sh --release` 也由用户运行（sandbox 里 swiftc 的模块缓存写不进去、推送读不了 ~/.ssh）。
- sandbox 里 `git fetch` 不能用：只能看本地的 `origin/*` 记录，用户没 fetch/push 时可能是旧的。
- 合并到 main 一律用 `git merge --no-ff <分支>`（保留分支节点），不要给 `--ff-only`。

## 第 1 步：发布前核对（我来做，只读）

```bash
cd ~/GitRepos/Presenter
git branch --show-current
git status --short                      # 应为空；有修改先让用户提交
git log --oneline main..HEAD            # 这次要发布的提交
git diff --stat main...HEAD             # 改了哪些文件
git log -1 --format='%s' release        # 上一个发布版本，如“Presenter 2.5 (13) · 源代码 main@bdc5ab2”
```

类型检查（不出 .app，只查编译错误；必须指定可写的模块缓存）：

```bash
mkdir -p "$TMPDIR/mc"
xcrun swiftc -typecheck -swift-version 5 -target arm64-apple-macos11.0 \
  -module-cache-path "$TMPDIR/mc" src/*.swift 2>&1 | grep error
```

逐项检查，有问题先在功能分支上改好：
1. **下一个版本号** = 上一个 release 的 BUILD + 1（`VERSION` 没改时）。
2. **文档里的版本号**：`grep -n "起）\|起，\|(1[0-9]) 起\|([0-9]) 起" README.md OP_Manual.md`，把这次新功能写的“2.5 (N) 起”改成实际要发布的号。
3. **config.json 新增的设置**在 README / OP_Manual 的设置速查表里有没有写；`config.json` 能解析：`python3 -c "import json;json.load(open('config.json'))"`。
4. **`tools/presenter-upload.gs` 改了没有**：`git diff --stat main...HEAD -- tools/`。改了的话，第 6 步要重新部署 Apps Script。
5. **新的发布文件**：新增了要发到直播机的文件时，加进 `build.sh` 的 `RELEASE_FILES`（`*-local.*`、凭证、日志绝不能加）。
6. 要不要改 `VERSION`（大改动才改，改了 BUILD 从 1 开始）。
7. **`OP_Manual.md` 附录“版本变化”**：在表格最上面加一行（版本号、发布日期、用户看得懂的主要新增和变化、升级后要做的；没有就写 —）。用户能感觉到的常用操作变了，同时改开头的“快速操作速查”。

## 第 2 步：编译和彩排（用户运行）

```bash
cd ~/GitRepos/Presenter
./build.sh                                   # 编译 Presenter.app + Presenter-ready.zip
open Presenter.app --args --test             # 或 ./presenter.sh test tomorrow
```

按这次的新功能列出具体的测试步骤（哪个快捷键、改哪个设置、预期看到什么提示）。提醒：**改了代码后彩排前一定要重新 build**（2026-12-03 用旧 app 彩排过，白测）。

## 第 3 步：提交（用户运行）

```bash
git add <改过的文件>                          # 列出具体文件，不用 git add -A（避免带进 *-local.*、日志）
git commit -m "<中文一句话写明这次的功能>"
```

用户执行后我用 `git status --short`、`git log --oneline -3` 核对。

## 第 4 步：合并进 main 并推送（用户运行）

```bash
git checkout main
git merge --no-ff <功能分支>
git push origin main
```

核对：`git log --oneline -3 main`（第一行是 `Merge branch '<分支>'`）、`git rev-parse --short main origin/main`（两个一样 = 已推送）。**特别提醒 push main**：2026-11-28 那次忘了推，release 指向了一个没推送的提交。

## 第 5 步：发布（用户运行）

```bash
./build.sh --release
```

- 要求工作区没有未提交的修改（否则报错；`FORCE=1` 可强制，但一般不要）。
- 第一行会写“▶ 版本 2.5 (N)：……”，确认是预期的号。
- 结果：release 分支新提交“Presenter 2.5 (N) · 源代码 main@<提交号>”，用 `--force-with-lease` 推送；只保留最近 10 个版本。
- 和上一个版本内容完全一样时会提示“不用发布”，不算失败。

核对（只读）：

```bash
git log -2 --format='%h %s' release
git rev-parse --short main origin/release
```

release 说明里的提交号要等于 `main` 的提交号，`origin/release` 要等于本地 `release`。

## 第 6 步：直播机更新（用户在 Air 上运行）

```bash
~/Presenter/presenter.sh update             # Presenter 在运行时会问要不要先退出
~/Presenter/presenter.sh test tomorrow      # 新版本一定先手动彩排一次
```

- 新版本第一次运行，系统会再问“下载”文件夹、麦克风、语音识别权限，都点“允许”；不点的话周日自动启动会卡在询问上。
- 用户改过的 `config.json` 会备份成 `config.json.bak`；本机设置应该写在 `config-local.json`。检查 `config-local.json` 有没有盖住这次新设置的默认值（例如以前写过的 `backgroundTranscribe`、`transcribeStart`）。
- **`tools/presenter-upload.gs` 改过时**：把新脚本整个贴进 Apps Script 的 `Code.gs` › 保存 › 运行一次 `authorize` › 部署 › 管理部署 › ✏️ › 版本选“新版本”。网址不变，用 `/exec` 结尾的；“谁可以访问”要是 Anyone。
- 周六检查清单照旧：磁盘至少 15 GB。

## 第 7 步：收尾（我来做）

1. 更新项目进度记忆：发布了哪个版本、release 提交号、源代码 `main@提交号`、这次的新功能、还有什么没实测。
2. 列出可以删掉的已合并分支（命令让用户运行）：`git branch -d <分支>`；远程分支 `git push origin --delete <分支>`（有的话）。
3. 按 CLAUDE.md 的汇报格式结束：先一句结论，再列改了哪些文件、执行了哪些命令及结果；完成时发手机推送。

## 出问题时

| 现象 | 原因 / 处理 |
| --- | --- |
| `❌ 有未提交的修改` | 先提交（第 3 步）再 `--release` |
| 版本号不对（没 +1） | 源代码提交号和上一个 release 相同：忘了提交或合并；或 `VERSION` 改过 |
| `--force-with-lease` 推送被拒 | 远程 release 被别处更新过：让用户 `git fetch origin release` 后重跑 `./build.sh --release` |
| 直播机 update 后彩排卡在权限询问 | 正常，点“允许”；彩排就是为了先点掉它 |
| 要回到旧版本 | 开发机：`git checkout <旧源代码提交号>`（release 说明里的 `main@…`）后 `./build.sh`，把 `Presenter-ready.zip` 里的 `Presenter.app` 拷到直播机 `~/Presenter/` 替换；用完 `git checkout main`。直播机是浅克隆，本机不一定有旧版本 |
