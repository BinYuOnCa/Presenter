#!/bin/bash
# 编译 slides-spike（第 0 步小实验，不进 Presenter）
set -euo pipefail
cd "$(dirname "$0")"
echo "▶ 正在编译 slides-spike（Apple 芯片 arm64）…"
xcrun swiftc -O -swift-version 5 \
  -target arm64-apple-macos13.0 \
  -framework Cocoa -framework Carbon \
  slides-spike.swift -o slides-spike
echo "✅ 完成：$(pwd)/slides-spike"
echo "   运行：./slides-spike --url 'Google Slides 网址'   （./slides-spike --help 看全部选项）"
