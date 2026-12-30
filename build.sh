#!/bin/bash
# 编译「护眼休息.app」（通用二进制 arm64 + x86_64，ad-hoc 签名），执行内置自测，并安装至 /Applications（无写权限时回退至 ~/Applications）。
#
# 用法：
#   bash build.sh [--user <昵称>] [--records-dir <目录>] [--restart] [--no-install] [--zip] [--dest <目录>] [--demo]
#
# 参数说明：
#   --user         可选：写入记录文件名的昵称（留空则文件名仅按日期 YYYY-MM-DD 命名）
#   --records-dir  可选：自定义 Markdown 工作时间块记录保存目录（如 Obsidian 笔记目录）
#   --restart      装机前自动备份旧数据与应用，优雅退出运行中的旧进程（保存计时断点），安装后自动启动新版
#   --no-install   仅编译并运行自测，不安装到应用程序目录
#   --zip          额外在桌面打包一份可分发给其他 Mac 的免编译安装包（~/Desktop/护眼休息-安装包.zip）
#   --dest         指定安装目标目录（默认 /Applications 或 ~/Applications）
#   --demo         编译演示精简版「护眼休息-演示.app」（独立 Bundle ID 与隔离数据目录，打开即展示遮罩，不影响正式版）
set -euo pipefail

USER_NAME=""
RECORDS_DIR=""
INSTALL=1
ZIP=0
DEST=""
DEMO=0
RESTART=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user) USER_NAME="$2"; shift 2;;
    --user=*) USER_NAME="${1#*=}"; shift;;
    --records-dir) RECORDS_DIR="$2"; shift 2;;
    --records-dir=*) RECORDS_DIR="${1#*=}"; shift;;
    --restart) RESTART=1; shift;;
    --no-install) INSTALL=0; shift;;
    --zip) ZIP=1; shift;;
    --dest) DEST="$2"; shift 2;;
    --demo) DEMO=1; INSTALL=0; shift;;
    *) echo "不认识的参数：$1"; exit 2;;
  esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"

if [[ $DEMO == 1 ]]; then
  APP_NAME="护眼休息-演示.app"
  BUNDLE_ID="com.buzhoustudio.eyebreak.demo"
  DISPLAY_NAME="护眼休息-演示"
  BUILD="${TMPDIR:-/tmp}/eyebreak-demo-build"
  SWIFT_DEFINE=(-D DEMO_VARIANT)
else
  APP_NAME="护眼休息.app"
  BUNDLE_ID="com.buzhoustudio.eyebreak"
  DISPLAY_NAME="护眼休息"
  BUILD="${TMPDIR:-/tmp}/eyebreak-build"
  SWIFT_DEFINE=()
fi

if [[ -n "$DEST" ]]; then
  base="$(basename "${DEST%/}")"
  if [[ $DEMO == 1 && ( "$DEST" == "/Applications" || "$DEST" == "/Applications/" || "$base" == "护眼休息.app" || "${DEST%/}" == "/Applications/护眼休息.app" ) ]]; then
    echo "演示精简版不能覆盖正式版 /Applications/护眼休息.app，请指定其他 --dest 或直接使用 --demo"
    exit 2
  fi
  if [[ $DEMO == 1 ]]; then INSTALL=1; fi
fi

APP="$BUILD/$APP_NAME"
mkdir -p "$BUILD"
[[ -d "$APP" ]] && mv "$APP" "$BUILD/old-$(date +%s).app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

command -v swiftc >/dev/null || { echo "未检测到 swiftc：请先安装 Xcode 命令行工具（xcode-select --install）"; exit 1; }

echo "== 编译 $APP_NAME（arm64 + x86_64 通用二进制）"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" -framework Cocoa -framework IOKit \
    ${SWIFT_DEFINE[@]+"${SWIFT_DEFINE[@]}"} \
    -o "$BUILD/EyeBreak-$arch" "$HERE/EyeBreak.swift"
done
lipo -create -output "$APP/Contents/MacOS/EyeBreak" "$BUILD/EyeBreak-arm64" "$BUILD/EyeBreak-x86_64"

VER=$(grep -m1 'let appVersion' "$HERE/EyeBreak.swift" | sed 's/.*"\(.*\)".*/\1/')
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key><string>$DISPLAY_NAME</string>
  <key>CFBundleExecutable</key><string>EyeBreak</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VER</string>
  <key>CFBundleVersion</key><string>$VER</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License · EyeBreak Contributors</string>
</dict></plist>
PL

cp "$HERE/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$HERE/phrases/default.txt" "$APP/Contents/Resources/phrases-default.txt"
if [[ -n "$USER_NAME" ]]; then
  printf '%s\n' "$USER_NAME" > "$APP/Contents/Resources/default-user.txt"
fi

codesign --force --deep -s - "$APP"
codesign -v "$APP" && echo "签名校验通过（ad-hoc）"

echo "== 运行内置自测"
"$APP/Contents/MacOS/EyeBreak" --selftest
if [[ $DEMO == 0 ]]; then
  "$APP/Contents/MacOS/EyeBreak" --check-record-path
fi

if [[ $INSTALL == 1 ]]; then
  if [[ -z "$DEST" ]]; then
    if [[ -w /Applications ]]; then DEST=/Applications; else DEST="$HOME/Applications"; fi
  fi
  mkdir -p "$DEST"
  if [[ $DEMO == 1 ]]; then
    TARGET="$DEST/$APP_NAME"
    ditto "$APP" "$TARGET"
    echo "== 已安装演示版至 $TARGET"
  else
    if [[ $RESTART == 1 ]]; then
      BKP="$HOME/Library/Application Support/EyeBreak-backups/before-${VER}-$(date +%Y%m%d-%H%M%S)"
      mkdir -p "$BKP"
      [[ -d "$HOME/Library/Application Support/EyeBreak" ]] && ditto "$HOME/Library/Application Support/EyeBreak" "$BKP/EyeBreak"
      [[ -d "$DEST/护眼休息.app" ]] && ditto "$DEST/护眼休息.app" "$BKP/护眼休息.app"
      echo "== 已备份旧数据与应用至 $BKP"
      if pgrep -f "$DEST/护眼休息.app/Contents/MacOS/EyeBreak" >/dev/null 2>&1; then
        osascript -e 'tell application id "com.buzhoustudio.eyebreak" to quit' >/dev/null 2>&1 || pkill -TERM -f "$DEST/护眼休息.app/Contents/MacOS/EyeBreak" || true
        for _ in {1..20}; do
          pgrep -f "$DEST/护眼休息.app/Contents/MacOS/EyeBreak" >/dev/null 2>&1 || break
          sleep 0.25
        done
      fi
    fi
    ditto "$APP" "$DEST/护眼休息.app"
    echo "== 已安装至 $DEST/护眼休息.app"
    INIT_ARGS=(--init)
    [[ -n "$USER_NAME" ]] && INIT_ARGS+=(--user "$USER_NAME")
    [[ -n "$RECORDS_DIR" ]] && INIT_ARGS+=(--records-dir "$RECORDS_DIR")
    "$DEST/护眼休息.app/Contents/MacOS/EyeBreak" "${INIT_ARGS[@]}"
    if [[ $RESTART == 1 ]]; then
      open "$DEST/护眼休息.app"
      echo "== 已启动 $DEST/护眼休息.app（v$VER）"
    fi
  fi
fi

if [[ $ZIP == 1 && $DEMO == 0 ]]; then
  PKG="$BUILD/护眼休息-安装包"
  [[ -d "$PKG" ]] && mv "$PKG" "$BUILD/old-pkg-$(date +%s)"
  mkdir -p "$PKG"
  ditto "$APP" "$PKG/护眼休息.app"
  cp "$HERE/install.sh" "$PKG/install.sh"
  chmod +x "$PKG/install.sh"
  cp "$HERE/README.md" "$PKG/使用说明.md"
  OUT="$HOME/Desktop/护眼休息-安装包.zip"
  [[ -f "$OUT" ]] && mv "$OUT" "$BUILD/旧安装包-$(date +%Y%m%d%H%M%S).zip"
  (cd "$BUILD" && ditto -c -k --norsrc --keepParent "护眼休息-安装包" "$OUT")
  echo "== 免编译安装包已生成：${OUT}（$(du -h "$OUT" | cut -f1)）"
fi
echo "构建产物路径：$APP"
