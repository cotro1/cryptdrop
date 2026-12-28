#!/usr/bin/env bash
# 在 macOS + Xcode 环境下构建 iOS 安装包
#   bash scripts/build_ios.sh            -> 免签名 IPA（release/CryptDrop-<version>/CryptDrop-iOS-<version>-unsigned.ipa）
#                                           用 Sideloadly / AltStore / Xcode 以 Apple ID 重签后装真机
#   TEAM_ID=XXXXXXXXXX bash scripts/build_ios.sh signed
#                                        -> 签名 IPA（release/CryptDrop-<version>/CryptDrop-iOS-<version>.ipa），可分发 / TestFlight
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-unsigned}"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "[X] 该脚本只能在 macOS 上运行（当前系统：$(uname -s)）。iOS 应用必须在 macOS + Xcode 下编译与打包。" >&2
  exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "[X] 未找到 Xcode 命令行工具，请安装 Xcode 并执行：sudo xcode-select -s /Applications/Xcode.app" >&2
  exit 1
fi
if ! command -v flutter >/dev/null 2>&1; then
  echo "[X] 未找到 flutter，请先把 Flutter SDK 的 bin 目录加入 PATH。" >&2
  exit 1
fi

cd "$ROOT/CryptDrop"
VERSION="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)"
OUTDIR="$ROOT/release/CryptDrop-$VERSION"
mkdir -p "$OUTDIR"

flutter pub get

if [ "$MODE" = "signed" ]; then
  EXPORT_PLIST="${EXPORT_OPTIONS_PLIST:-$ROOT/scripts/ExportOptions.plist}"
  if [ ! -f "$EXPORT_PLIST" ] && [ -n "${TEAM_ID:-}" ]; then
    sed "s/__TEAM_ID__/$TEAM_ID/" "$ROOT/scripts/ExportOptions.plist.example" > "$EXPORT_PLIST"
  fi
  if [ ! -f "$EXPORT_PLIST" ]; then
    echo "[X] 缺少 $EXPORT_PLIST（或未设置 TEAM_ID 环境变量）" >&2
    echo "    用法：TEAM_ID=你的TeamID bash scripts/build_ios.sh signed" >&2
    exit 1
  fi
  flutter build ipa --release --export-options-plist="$EXPORT_PLIST"
  IPA="$(find build/ios/ipa -maxdepth 1 -name '*.ipa' | head -1)"
  if [ -z "$IPA" ]; then
    echo "[X] 未生成签名 IPA，请检查 Xcode 签名配置（Runner target -> Signing & Capabilities）。" >&2
    exit 1
  fi
  cp "$IPA" "$OUTDIR/CryptDrop-iOS-${VERSION}.ipa"
  echo "[OK] $OUTDIR/CryptDrop-iOS-${VERSION}.ipa"
  exit 0
fi

# 免签名构建
flutter build ios --release --no-codesign
APP="build/ios/iphoneos/Runner.app"
if [ ! -d "$APP" ]; then
  echo "[X] 未找到 $APP，构建失败。" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/Runner.app"
OUT="$OUTDIR/CryptDrop-iOS-${VERSION}-unsigned.ipa"
rm -f "$OUT"
( cd "$STAGE" && zip -qry "$OUT" Payload )
rm -rf "$STAGE"
echo "[OK] $OUT"
echo "[i] 免签名 IPA：真机安装需用 Sideloadly / AltStore 以 Apple ID 重签（免费账号 7 天有效）。"
echo "    App Store / TestFlight 分发请用：TEAM_ID=你的TeamID bash scripts/build_ios.sh signed"
