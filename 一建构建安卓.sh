#!/usr/bin/env bash
# ============================================================
# MeowHub Android 一键构建 + 安装脚本（Linux / macOS 通用）
#
# 用法：
#   ./一建构建安卓.sh              # release 拆包，按设备架构自动选包安装
#   ./一建构建安卓.sh debug        # 编译 debug 包（更大但含调试符号）
#   ./一建构建安卓.sh full         # 编译全架构胖包（117MB，兼容所有设备）
#   ADB_CONNECT=192.168.1.5:5555 ./一建构建安卓.sh   # 无线 adb 安装
#
# 流程：
#   1. flutter build 编译 APK
#   2. 检测 adb 设备（USB 或无线）→ 有则直接安装并启动
#   3. 无设备 → 起局域网 HTTP 服务 + 终端二维码，手机扫码下载
# ============================================================
set -euo pipefail
cd "$(dirname "$0")"

APP_ID="com.example.meowhub"
PORT="${PORT:-8899}"

# 定位 adb：macOS 默认 SDK 路径 / Linux 默认路径 / PATH 里找
ADB="${ADB:-}"
if [ -z "$ADB" ]; then
  for candidate in \
    "$HOME/Library/Android/sdk/platform-tools/adb" \
    "$HOME/Android/Sdk/platform-tools/adb"; do
    if [ -x "$candidate" ]; then ADB="$candidate"; break; fi
  done
fi
if [ -z "$ADB" ] || [ ! -x "$ADB" ]; then
  ADB=$(command -v adb 2>/dev/null) || true
fi
if [ -z "$ADB" ] || [ ! -x "$ADB" ]; then
  echo "❌ 找不到 adb。请安装 Android SDK Platform-Tools："
  echo "   macOS:  brew install --cask android-platform-tools"
  echo "   Linux:  sudo apt install adb  （或 sdkmanager 里装 platform-tools）"
  exit 1
fi

MODE="${1:-release}"
case "$MODE" in
  debug) BUILD_CMD=(flutter build apk --debug)
         APK="build/app/outputs/flutter-apk/app-debug.apk" ;;
  full)  BUILD_CMD=(flutter build apk --release)
         APK="build/app/outputs/flutter-apk/app-release.apk" ;;
  *)     BUILD_CMD=(flutter build apk --release --split-per-abi)
         APK="build/app/outputs/flutter-apk/app-arm64-v8a-release.apk" ;;
esac

echo "==> [1/3] 编译 APK（模式: ${MODE}）"
"${BUILD_CMD[@]}"
ls -lh "$APK" | awk '{print "    产物: "$NF" ("$5")"}'

# 按设备 ABI 从拆分包中选择最合适的一个
apk_for_device() {
  local abi
  abi=$($ADB -s "$1" shell getprop ro.product.cpu.abi 2>/dev/null | tr -d '\r')
  local f="build/app/outputs/flutter-apk/app-${abi}-release.apk"
  if [ "$MODE" = "release" ] && [ -f "$f" ]; then echo "$f"; else echo "$APK"; fi
}

# 可选：先无线连接指定设备
if [ -n "${ADB_CONNECT:-}" ]; then
  echo "==> 无线连接 $ADB_CONNECT"
  "$ADB" connect "$ADB_CONNECT" || true
fi

echo "==> [2/3] 检测设备"
DEVICES=$("$ADB" devices | awk 'NR>1 && $2=="device" {print $1}') || true

if [ -n "$DEVICES" ]; then
  for dev in $DEVICES; do
    TARGET=$(apk_for_device "$dev")
    echo "    发现设备: $dev -> 安装 $(basename "$TARGET") ..."
    "$ADB" -s "$dev" install -r "$TARGET"
    echo "    启动应用..."
    "$ADB" -s "$dev" shell monkey -p "$APP_ID" \
      -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
  done
  echo "==> 完成！应用已在手机上启动。"
  exit 0
fi

echo "==> [3/3] 未检测到 adb 设备，改用局域网下载"

# 取局域网 IP：macOS 用 ipconfig，Linux 用 hostname/ip route，都失败则回退 ifconfig
detect_ip() {
  local ip=""
  if [ "$(uname -s)" = "Darwin" ]; then
    ip=$(ipconfig getifaddr en0 2>/dev/null) || true
    if [ -z "$ip" ]; then
      ip=$(ipconfig getifaddr en1 2>/dev/null) || true
    fi
  else
    ip=$(hostname -I 2>/dev/null | awk '{print $1}') || true
    if [ -z "$ip" ]; then
      ip=$(ip route get 1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -1) || true
    fi
  fi
  if [ -z "$ip" ]; then
    ip=$(ifconfig 2>/dev/null | awk '/inet / && $2 != "127.0.0.1" {print $2; exit}') || true
  fi
  printf '%s' "$ip"
}
IP=$(detect_ip)
[ -n "$IP" ] || IP="<你的电脑IP>"

SERVE_DIR=$(mktemp -d)
cp "$APK" "$SERVE_DIR/meowhub.apk"
URL="http://$IP:$PORT/meowhub.apk"

echo ""
echo "    手机与电脑连同一 WiFi，然后任选其一："
echo "    ① 手机浏览器打开:  $URL"
echo "    ② 扫描二维码安装："
if command -v qrencode >/dev/null 2>&1; then
  qrencode -t ANSIUTF8 "$URL" || true
else
  echo "    （未安装 qrencode，可执行 brew install qrencode 后重试）"
fi
echo ""
echo "    （可选）无线 adb：手机「开发者选项 → 无线调试」配对后执行"
echo "    ADB_CONNECT=<手机IP:端口> ./一建构建安卓.sh"
echo ""
echo "    下载完成后按回车停止下载服务..."
python3 -m http.server "$PORT" --bind 0.0.0.0 -d "$SERVE_DIR" >/dev/null 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null; rm -rf "$SERVE_DIR"' EXIT
read -r || true
