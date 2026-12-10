# HP Engage 6.6" macOS 驱动 + Apple 风格独立触控中控屏完整方案

一套专为 **HP Engage 6.6" Customer Facing Display**（惠普 6.6 寸 USB 触控副屏，MCT Trigger 6 `T6-688SL`）打造的 macOS 完整驱动与独立桌面小部件方案。无需内核扩展、无需关闭 SIP，支持 **60 FPS 硬件 JPEG 推流**、**双屏独立触摸（不抢主屏鼠标）**、**Apple 天气级日出日落线性变色 UI** 与 **主屏息屏同步熄灭**。

---

## 核心特性

### 1. 底层 USB 显示驱动（`HP66Display.app` — `driver/`）
- **60 FPS 满速推流**：通过 ScreenCaptureKit 捕获虚拟屏，Apple Accelerate (`vImage`) 旋转并硬件编码 JPEG，经 IOKit USB Bulk OUT 推送至 Trigger 6 芯片硬件解码显示（单帧 ~7 ms）。
- **主屏息屏同步熄灭**：监听 `screensDidSleep` / `willSleep` / `CGDisplayIsAsleep`，主屏熄灭时自动发送硬件关屏指令彻底关闭副屏背光，唤醒后自动恢复显示。
- **亮度记忆与鼠标感知调光**：支持持久化记住亮度，调至 0% 自动硬件熄屏。
- **单实例锁 + 无弹窗静默等待**：内置 `flock` 防止多开抢占 USB，无权限时静默轮询等待，不反复弹出系统录屏提示。
- **支持 `--no-touch` 模式**：配合 `HP66Hub` 实现双屏完全独立触摸，不再劫持主屏鼠标。

### 2. Apple 风格独立触控中控台（`HP66Hub.app` — `hub/`）
- **双屏独立触摸（零鼠标干扰）**：直接通过 USB HID (`03f0:0282`) 读取手指触摸坐标并在窗口内部派发点击事件，手指操作副屏时**主屏鼠标 1 像素都不会移动**，也不抢占主屏窗口焦点。
- **纯粹无苹果菜单栏 + 智能自动让层**：平时自动覆盖副屏顶部的 macOS 菜单栏，一旦检测到有普通窗口误拖入副屏，自动降层让该窗口完整浮在最上层，移出后自动恢复。
- **日出日落连续线性变色**：自动拉取所在城市每日真实日出/日落时间，在前后 90 分钟内平滑线性过渡（清澈晴空白天 → 黄金晚霞暮色 → 深邃星夜），全天候高对比通透玻璃质感。
- **实时动态天气背景 + 防烧屏**：晴天流动浮云与体积阳光、下雨斜向雨丝与玻璃水珠、下雪景深飘雪、多云、星夜及「节能」零 CPU 模式，并内置极慢微像素漂移防烧屏。
- **非对称总览仪表盘**：
  - 超大时钟 + 实时天气 + 未来 7 天最高/最低温平滑双曲线；
  - 紧凑型番茄专注时钟（25m / 5m / 15m）；
  - 最右侧统一形状彩色常用软件快捷栏（Gemini / Antigravity / LocalSend / 微信），一戳即在主屏唤起；
  - 底部定宽实时状态栏（CPU、严格对齐活动监视器内核压力色的内存占用、实时网速）+ 触控亮度指示条与顶部弹出亮度 HUD。

### 3. 硬件参数
| 项目 | 参数 |
|---|---|
| 显示芯片 | Magic Control Technology (MCT) Trigger 6 (`T6-688SL`) |
| 显示 USB ID | `VID 0x03f0 / PID 0x0182` |
| 触控 USB ID | `VID 0x03f0 / PID 0x0282`（HID Multi-Touch） |
| 物理分辨率 | 1440 × 720 @ 60Hz（竖屏面板 720 × 1440 旋转 90°） |

---

## 目录结构

```text
hp-engage-6.6-macos/
├── driver/                      # HP66Display.app 驱动源码 (C + Swift)
│   ├── Trigger6USB.c / .h       # IOKit USB Bulk + Trigger 6 硬件协议
│   ├── BridgingHeader.h
│   ├── main.swift               # ScreenCaptureKit 推流 + 息屏同步 + 亮度
│   ├── TouchInput.swift         # 可选全局鼠标模式触摸驱动
│   └── BrightnessController.swift
├── hub/                         # HP66Hub.app 副屏中控台源码 (SwiftUI + AppKit)
│   ├── main.swift               # 无边框独立窗口 + 自动让层
│   ├── ContentView.swift        # 总览 + 番茄钟 + 快捷面板 + 右侧应用栏
│   ├── WeatherBackdrop.swift    # 日出日落线性色彩引擎 + 实时天气动画
│   ├── WeatherService.swift     # Open-Meteo 7 天预报 + 日出日落
│   ├── SystemMonitor.swift      # Mach CPU / 活动监视器内存压力 / 网速
│   ├── BrightnessSync.swift     # 亮度状态同步与 HUD
│   ├── IndependentTouchDriver.swift # 独立 USB HID 触摸（不动主屏鼠标）
│   └── AmbientViews.swift       # 全屏沉浸式氛围模式（飘雪/极光/星空/翻页时钟）
├── extras/
│   └── VG2781BrightnessSync.c   # 可选：外接 5K 显示器开机/唤醒 DDC 亮度同步极简 C 服务
├── install.sh                   # 一键编译/安装与开机自启配置脚本
└── README.md
```

---

## 快速安装

### 前置条件
1. 将 HP Engage 6.6" 通过 USB 连接至 Mac。
2. 安装并运行 **BetterDisplay**（`/Applications/BetterDisplay.app`），建议开启登录时启动。
3. 如需从源码编译，需已安装 Xcode Command Line Tools（`xcode-select --install`）。

### 一键部署
```bash
chmod +x install.sh
./install.sh
```
脚本会自动安装 `HP66Display.app` 与 `HP66Hub.app` 到 `/Applications/`，创建 BetterDisplay 虚拟屏并配置开机自启。

### 一次性系统权限
打开 **系统设置 → 隐私与安全性 → 录屏与系统录音**，添加并勾选 `/Applications/HP66Display.app` 即可点亮屏幕。
（`HP66Hub` 独立触摸模式不移动系统鼠标，无需授予辅助功能或录屏权限。）

---

## 自定义配置
- **修改固定天气城市**：编辑 `~/Library/Application Support/HP66Hub/config.json`（或直接点击副屏上的城市名切换）。
- **防止窗口误拖入副屏**：在「系统设置 → 显示器 → 排列」中将 `HP Engage 6.6` 拖至主屏右下角对角线位置（仅角点相接）。
- **查看日志**：
  - 驱动日志：`/tmp/hp66display.log`
  - 中控台日志：`/tmp/hp66hub.log`
