#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HUB_APP="/Applications/HP66Hub.app"
HUB_PLIST="$HOME/Library/LaunchAgents/com.local.hp66hub.plist"
OLD_DISPLAY_PLIST="$HOME/Library/LaunchAgents/com.local.hp66display.plist"
UID_NUM="$(id -u)"

echo "==> 1. 清理旧版录屏驱动自启配置（v2.0 已内置 USB 直驱，无需录屏）..."
launchctl bootout "gui/$UID_NUM/com.local.hp66display" 2>/dev/null || true
rm -f "$OLD_DISPLAY_PLIST"

echo "==> 2. 安装 HP66Hub.app (v2.0 Direct USB 全功能套件)..."
launchctl bootout "gui/$UID_NUM/com.local.hp66hub" 2>/dev/null || true
pkill -f HP66Hub 2>/dev/null || true
sleep 1

if [ -f "$SCRIPT_DIR/HP66Hub.app.zip" ]; then
    rm -rf "$HUB_APP"
    ditto -x -k "$SCRIPT_DIR/HP66Hub.app.zip" /Applications/
elif [ -d "$SCRIPT_DIR/hub" ]; then
    echo "    未找到预编译包，正在从 hub/ 源码编译..."
    TMP_BUILD="$(mktemp -d)"
    clang -O2 -c "$SCRIPT_DIR/hub/Trigger6USB.c" -o "$TMP_BUILD/Trigger6USB.o"
    swiftc -O -import-objc-header "$SCRIPT_DIR/hub/BridgingHeader.h" \
        "$SCRIPT_DIR/hub/SystemMonitor.swift" "$SCRIPT_DIR/hub/WeatherService.swift" \
        "$SCRIPT_DIR/hub/WeatherBackdrop.swift" "$SCRIPT_DIR/hub/MarketService.swift" \
        "$SCRIPT_DIR/hub/MarketView.swift" "$SCRIPT_DIR/hub/ScheduleView.swift" \
        "$SCRIPT_DIR/hub/MusicView.swift" "$SCRIPT_DIR/hub/SystemDashboardView.swift" \
        "$SCRIPT_DIR/hub/HabitsView.swift" "$SCRIPT_DIR/hub/NewsView.swift" \
        "$SCRIPT_DIR/hub/BrightnessSync.swift" "$SCRIPT_DIR/hub/IndependentTouchDriver.swift" \
        "$SCRIPT_DIR/hub/AmbientViews.swift" "$SCRIPT_DIR/hub/DirectUSBDisplay.swift" \
        "$SCRIPT_DIR/hub/MacControlWindow.swift" "$SCRIPT_DIR/hub/ContentView.swift" \
        "$SCRIPT_DIR/hub/main.swift" "$TMP_BUILD/Trigger6USB.o" \
        -o "$TMP_BUILD/HP66Hub" \
        -framework AppKit -framework SwiftUI -framework Combine -framework Foundation \
        -framework CoreGraphics -framework IOKit -framework ApplicationServices \
        -framework Accelerate -framework ImageIO -framework UniformTypeIdentifiers \
        -framework EventKit -framework WebKit -framework Carbon
    rm -rf "$HUB_APP"
    mkdir -p "$HUB_APP/Contents/MacOS"
    cp "$TMP_BUILD/HP66Hub" "$HUB_APP/Contents/MacOS/HP66Hub"
    cat << 'PLIST' > "$HUB_APP/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>HP66Hub</string>
    <key>CFBundleIdentifier</key><string>com.local.hp66hub</string>
    <key>CFBundleName</key><string>HP66Hub</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>2.1</string>
    <key>CFBundleVersion</key><string>21</string>
    <key>LSUIElement</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>HP66Hub 需要读取浏览器当前 YouTube 标签页以实现一键投屏到 6.6 寸副屏。</string>
</dict>
</plist>
PLIST
    rm -rf "$TMP_BUILD"
else
    echo "错误：未找到 HP66Hub.app.zip 或 hub/ 源码目录"
    exit 1
fi

codesign --force --deep --sign - "$HUB_APP" >/dev/null 2>&1 || true

echo "==> 3. 配置开机自启动（支持随时完全退出，不强制复活）..."
mkdir -p "$HOME/Library/LaunchAgents"
cat << 'PLIST' > "$HUB_PLIST"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.local.hp66hub</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/HP66Hub.app/Contents/MacOS/HP66Hub</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/tmp/hp66hub.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/hp66hub.log</string>
</dict>
</plist>
PLIST

launchctl bootstrap "gui/$UID_NUM" "$HUB_PLIST"
echo "==> 安装完成！HP66Hub v2.0 已启动，可点击顶部菜单栏双屏图标或聚焦搜索 HP66Hub 打开控制中心。"
