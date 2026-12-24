#!/usr/bin/env bash
set -euo pipefail

# 在 macOS + Xcode + Go 环境下将 DouyinCore 编译为 iOS arm64 静态库
# 输出：
#   Frameworks/DouyinCore.a
#   Frameworks/DouyinCore.h
#   Frameworks/DouyinCore.xcframework
#
# 用法：
#   ./scripts/build_douyin_core.sh [Go 核心目录，默认 DouyinCore]

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GO_SRC_DIR="${1:-${ROOT_DIR}/DouyinCore}"
if [[ ! -d "${GO_SRC_DIR}" ]]; then
  echo "找不到 Go 核心目录: ${GO_SRC_DIR}" >&2
  exit 1
fi

OUT_DIR="${ROOT_DIR}/Frameworks"
mkdir -p "${OUT_DIR}"

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --sdk iphoneos --find clang)"

pushd "${GO_SRC_DIR}" >/dev/null
CGO_ENABLED=1 \
GOOS=ios \
GOARCH=arm64 \
SDKROOT="${SDK_PATH}" \
CC="${CLANG} -arch arm64 -isysroot ${SDK_PATH} -miphoneos-version-min=16.0" \
go build -trimpath -buildmode=c-archive -ldflags="-s -w" \
  -o "${OUT_DIR}/DouyinCore.a" ./cmd/douyincore
popd >/dev/null

if [[ ! -f "${OUT_DIR}/DouyinCore.a" || ! -f "${OUT_DIR}/DouyinCore.h" ]]; then
  echo "编译完成但未找到 DouyinCore.a / DouyinCore.h" >&2
  ls -lh "${OUT_DIR}" >&2
  exit 1
fi

# 额外生成单平台 xcframework，便于作为二进制依赖分发。
HEADERS_DIR="$(mktemp -d)"
cp "${OUT_DIR}/DouyinCore.h" "${HEADERS_DIR}/"
rm -rf "${OUT_DIR}/DouyinCore.xcframework"
xcodebuild -create-xcframework \
  -library "${OUT_DIR}/DouyinCore.a" \
  -headers "${HEADERS_DIR}" \
  -output "${OUT_DIR}/DouyinCore.xcframework" >/dev/null
rm -rf "${HEADERS_DIR}"

echo "已生成: ${OUT_DIR}/DouyinCore.a"
echo "已生成: ${OUT_DIR}/DouyinCore.h"
echo "已生成: ${OUT_DIR}/DouyinCore.xcframework"
echo "符号: _DouyinCoreStart / _DouyinCoreStop"