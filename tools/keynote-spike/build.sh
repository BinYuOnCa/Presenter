#!/bin/bash
# 编译 keynote-spike（Keynote 模式的小实验，不进 Presenter）
set -euo pipefail
cd "$(dirname "$0")"
echo "▶ 正在编译 keynote-spike（Apple 芯片 arm64）…"
xcrun swiftc -O -swift-version 5 \
  -target arm64-apple-macos13.0 \
  -framework Cocoa -framework Carbon -framework PDFKit \
  keynote-spike.swift -o keynote-spike
echo "✅ 完成：$(pwd)/keynote-spike"
echo "   运行：./keynote-spike '文件.pptx 或 .key'   （./keynote-spike --help 看全部选项）"
