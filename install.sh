#!/bin/bash
# 免 Xcode 编译安装「护眼休息.app」：解压安装包后在终端运行
#   bash install.sh [--user <昵称>] [--records-dir <目录>] [--no-open]
#
# 功能：将同目录下的 护眼休息.app 复制到 /Applications（无写权限时回退至 ~/Applications），
# 移除浏览器下载隔离标记（quarantine），初始化本地配置并自动启动。
set -euo pipefail

USER_NAME=""
RECORDS_DIR=""
OPEN=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user) USER_NAME="$2"; shift 2;;
    --user=*) USER_NAME="${1#*=}"; shift;;
    --records-dir) RECORDS_DIR="$2"; shift 2;;
    --records-dir=*) RECORDS_DIR="${1#*=}"; shift;;
    --no-open) OPEN=0; shift;;
    *) echo "不认识的参数：$1"; exit 2;;
  esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/护眼休息.app"
[[ -d "$SRC" ]] || { echo "同目录下未找到 护眼休息.app"; exit 1; }

if [[ -w /Applications ]]; then
  DEST=/Applications
else
  DEST="$HOME/Applications"
  mkdir -p "$DEST"
fi

osascript -e 'tell application id "com.buzhoustudio.eyebreak" to quit' >/dev/null 2>&1 || true
ditto "$SRC" "$DEST/护眼休息.app"
xattr -dr com.apple.quarantine "$DEST/护眼休息.app" 2>/dev/null || true

INIT_ARGS=(--init)
[[ -n "$USER_NAME" ]] && INIT_ARGS+=(--user "$USER_NAME")
[[ -n "$RECORDS_DIR" ]] && INIT_ARGS+=(--records-dir "$RECORDS_DIR")
"$DEST/护眼休息.app/Contents/MacOS/EyeBreak" "${INIT_ARGS[@]}"

echo "已安装至：$DEST/护眼休息.app"
if [[ $OPEN == 1 ]]; then
  open "$DEST/护眼休息.app"
  echo "已启动！请查看屏幕右上角菜单栏的小猫图标与剩余分钟数。"
fi
echo "提示：若首次打开遇到系统提示「无法验证开发者」，可在访达中右键 护眼休息.app → 打开，或运行：xattr -dr com.apple.quarantine \"$DEST/护眼休息.app\""
