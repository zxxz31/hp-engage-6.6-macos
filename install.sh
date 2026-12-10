#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DISPLAY_APP="/Applications/HP66Display.app"
HUB_APP="/Applications/HP66Hub.app"
DISPLAY_PLIST="$HOME/Library/LaunchAgents/com.local.hp66display.plist"
HUB_PLIST="$HOME/Library/LaunchAgents/com.local.hp66hub.plist"
BD_CLI="/Applications/BetterDisplay.app/Contents/MacOS/BetterDisplay"
UID_NUM="$(id -u)"

echo "==> 1. 安装 HP66Display.app（USB 显示驱动 + 息屏同步 + 亮度控制）..."
if [ -f "$SCRIPT_DIR/HP66Display.app.zip" ]; then
    rm -rf "$DISPLAY_APP"
    ditto -x -k "$SCRIPT_DIR/HP66Display.app.zip" /Applications/
elif [ -d "$SCRIPT_DIR/driver" ]; then
    echo "    未找到预编译包，正在从 driver/ 源码编译..."
    TMP_BUILD="$(mktemp -d)"
    clang -O2 -c "$SCRIPT_DIR/driver/Trigger6USB.c" -o "$TMP_BUILD/Trigger6USB.o"
    swiftc -O -import-objc-header "$SCRIPT_DIR/driver/BridgingHeader.h" \
        "$SCRIPT_DIR/driver/main.swift" "$SCRIPT_DIR/driver/TouchInput.swift" \
        "$SCRIPT_DIR/driver/BrightnessController.swift" "$TMP_BUILD/Trigger6USB.o" \
        -o "$TMP_BUILD/HP66Display" \
        -framework AppKit -framework IOKit -framework CoreFoundation -framework CoreGraphics \
        -framework CoreMedia -framework CoreVideo -framework ScreenCaptureKit \
        -framework Foundation -framework Accelerate -framework ImageIO -framework UniformTypeIdentifiers
    rm -rf "$DISPLAY_APP"
    mkdir -p "$DISPLAY_APP/Contents/MacOS"
    cp "$TMP_BUILD/HP66Display" "$DISPLAY_APP/Contents/MacOS/HP66Display"
    cat << 'PLIST' > "$DISPLAY_APP/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>HP66Display</string>
    <key>CFBundleIdentifier</key><string>com.local.hp66display</string>
    <key>CFBundleName</key><string>HP66Display</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
    rm -rf "$TMP_BUILD"
else
    echo "错误：未找到 HP66Display.app.zip 或 driver/ 源码目录"
    exit 1
fi
codesign --force --deep --sign - "$DISPLAY_APP" >/dev/null 2>&1 || true

echo "==> 2. 安装 HP66Hub.app（副屏桌面中控台 + 独立触摸 + 动态天气）..."
if [ -f "$SCRIPT_DIR/HP66Hub.app.zip" ]; then
    rm -rf "$HUB_APP"
    ditto -x -k "$SCRIPT_DIR/HP66Hub.app.zip" /Applications/
elif [ -d "$SCRIPT_DIR/hub" ]; then
    echo "    未找到预编译包，正在从 hub/ 源码编译..."
    TMP_BUILD="$(mktemp -d)"
    swiftc -O \
        "$SCRIPT_DIR/hub/SystemMonitor.swift" "$SCRIPT_DIR/hub/WeatherService.swift" \
        "$SCRIPT_DIR/hub/WeatherBackdrop.swift" "$SCRIPT_DIR/hub/BrightnessSync.swift" \
        "$SCRIPT_DIR/hub/IndependentTouchDriver.swift" "$SCRIPT_DIR/hub/AmbientViews.swift" \
        "$SCRIPT_DIR/hub/ContentView.swift" "$SCRIPT_DIR/hub/main.swift" \
        -o "$TMP_BUILD/HP66Hub" \
        -framework AppKit -framework SwiftUI -framework Foundation -framework CoreGraphics -framework IOKit -framework ApplicationServices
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
    <key>CFBundleShortVersionString</key><string>2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
    rm -rf "$TMP_BUILD"
fi
codesign --force --deep --sign - "$HUB_APP" >/dev/null 2>&1 || true

echo "==> 3. 配置 BetterDisplay 虚拟屏 (HP Engage 6.6, 1440x720 HiDPI) ..."
if [ -x "$BD_CLI" ]; then
    if ! pgrep -x BetterDisplay >/dev/null 2>&1; then
        open -g -a BetterDisplay
        sleep 3
    fi
    if ! "$BD_CLI" get -name="HP Engage 6.6" -connected >/dev/null 2>&1; then
        "$BD_CLI" create -type=VirtualScreen -virtualScreenName="HP Engage 6.6" \
            -aspectWidth=2 -aspectHeight=1 -useResolutionList=on \
            -resolutionList="720x360,1440x720" -hiDPI=on >/dev/null 2>&1 || true
    fi
    "$BD_CLI" set -name="HP Engage 6.6" -connected=on >/dev/null 2>&1 || true
    "$BD_CLI" set -name="HP Engage 6.6" -resolution=1440x720 -hiDPI=on >/dev/null 2>&1 || true
else
    echo "提示：未检测到 /Applications/BetterDisplay.app，请先安装 BetterDisplay。"
fi

echo "==> 4. 安装开机自启 LaunchAgent ..."
mkdir -p "$HOME/Library/LaunchAgents"

cat << 'EOF' > "$DISPLAY_PLIST"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.local.hp66display</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/HP66Display.app/Contents/MacOS/HP66Display</string>
        <string>--rotate</string>
        <string>90</string>
        <string>--no-touch</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>5</integer>
    <key>StandardOutPath</key><string>/tmp/hp66display.log</string>
    <key>StandardErrorPath</key><string>/tmp/hp66display.log</string>
</dict>
</plist>
EOF

cat << 'EOF' > "$HUB_PLIST"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.local.hp66hub</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/HP66Hub.app/Contents/MacOS/HP66Hub</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>5</integer>
    <key>StandardOutPath</key><string>/tmp/hp66hub.log</string>
    <key>StandardErrorPath</key><string>/tmp/hp66hub.log</string>
</dict>
</plist>
EOF

launchctl bootout "gui/$UID_NUM/com.local.hp66display" 2>/dev/null || true
launchctl bootout "gui/$UID_NUM/com.local.hp66hub" 2>/dev/null || true
sleep 1
launchctl bootstrap "gui/$UID_NUM" "$DISPLAY_PLIST"
launchctl bootstrap "gui/$UID_NUM" "$HUB_PLIST"

echo ""
echo "安装完成！请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中添加并勾选："
echo "  /Applications/HP66Display.app"
echo "（HP66Hub 独立触摸无需任何额外权限，不会移动主屏鼠标）"
