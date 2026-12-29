#!/bin/bash
set -euo pipefail

# Xcode 26 ships the Metal compiler separately. Some hosted runners have
# the executable shim but not its backing toolchain, so probe the compiler.
if xcrun --sdk iphoneos metal -v >/dev/null 2>&1; then
    exit 0
fi

if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
    echo "缺少 Metal 编译器，请执行 xcodebuild -downloadComponent MetalToolchain 后重试。" >&2
    exit 1
fi

xcodebuild -downloadComponent MetalToolchain
xcrun --sdk iphoneos metal -v
