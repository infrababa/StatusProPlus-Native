<h1 align="center">StatusPro+ (Native macOS)</h1>

<p align="center">A lightweight native macOS menu-bar and dashboard monitor built with SwiftUI and Swift Charts.</p>

<p align="center">
  <a href="https://github.com/infrababa/StatusProPlus-Native/releases/latest"><img src="https://img.shields.io/github/v/release/infrababa/StatusProPlus-Native?style=flat-square" alt="Latest Release"></a>
  <a href="https://github.com/infrababa/StatusProPlus-Native/releases"><img src="https://img.shields.io/github/downloads/infrababa/StatusProPlus-Native/total?style=flat-square" alt="Downloads"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey?style=flat-square&logo=apple" alt="Platform">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-black?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/UI-SwiftUI-0D96F6?style=flat-square" alt="SwiftUI">
  <a href="https://github.com/infrababa/StatusProPlus-Native/commits/main"><img src="https://img.shields.io/github/last-commit/infrababa/StatusProPlus-Native?style=flat-square" alt="Last Commit"></a>
  <a href="https://github.com/infrababa/StatusProPlus-Native/stargazers"><img src="https://img.shields.io/github/stars/infrababa/StatusProPlus-Native?style=social" alt="Stars"></a>
</p>

> Looking for Windows, Linux, or universal Electron support? Check out the cross-platform edition at **[infrababa/StatusProPlus](https://github.com/infrababa/StatusProPlus)**.

## ✨ Features

- 📶 **Menu Bar Live Rates**: Compact download/upload speed indicator (`↓ / ↑`) with green/red arrows, bold monospaced digits, and live 1-second updates.
- 🧮 **Menu Bar Popover**: Live download/upload speeds, packets/s in and out, CPU/RAM/GPU gauges, a full-width Storage usage bar, today's total data consumed, current network name, and top 3 apps by live data usage.
- 🖱️ **Clickable Resource Drill-Downs**: Click the **CPU**, **RAM**, **GPU**, or **Storage** tile in the popover to toggle an inline **Top 5 apps** list (CPU %, Memory, per-app GPU %, and live Disk Read/Write rates).
- 🖥️ **Dashboard Window**:
  - 🌐 **Network**: Live 2-minute throughput line chart, packet rates and session counts, and a per-interface breakdown.
  - 📊 **History**: Data usage totals and time-series bar charts across `1h`, `24h`, `7d`, `30d`, and `All`, plus a per-network usage table.
  - 🗂️ **Apps**: Ranked per-app breakdown by **Data** (Live or historical `24h` / `7d` / `30d`), **CPU**, and **Memory**.
  - 🧠 **System**: Live CPU, RAM, and GPU charts, summary cards (including Storage), per-core CPU bars, and memory breakdown (active, wired, compressed, swap).
- 🧪 **Self-Test CLI**: Run `.build/release/StatusPro --selftest` to print a single diagnostic snapshot of all monitors and exit.

## ⬇️ Download

Grab the latest `StatusPro-<version>-macOS-arm64.zip` from [GitHub Releases](https://github.com/infrababa/StatusProPlus-Native/releases/latest).

### Install

1. Unzip `StatusPro-<version>-macOS-arm64.zip`.
2. Move `StatusPro+.app` to `/Applications`.
3. Because the app is ad-hoc signed and not notarized, macOS Gatekeeper will block it on first launch. You can open it either by:
   - Right-clicking `StatusPro+.app` → **Open** → **Open**, or
   - Clearing the quarantine attribute in Terminal:
     ```bash
     xattr -dr com.apple.quarantine "/Applications/StatusPro+.app"
     ```

**Requirements:** macOS 14+ on Apple Silicon (`arm64`).

## 🛠️ Build & Run

```bash
# Build release binary
swift build -c release

# Assemble & ad-hoc sign build/StatusPro+.app
./scripts/build_app.sh

# Package release zip + sha256 checksum
./scripts/package_release.sh

# Launch the app
open "build/StatusPro+.app"
```

## 📝 Notes & Permissions

- **Data Storage**: Historical network and per-app usage are persisted in SQLite at:
  `~/Library/Application Support/StatusPro/usage.sqlite`
  Minute-level network rows older than 90 days are pruned at launch.
- **Background Accumulation & Launch at Login**: History only accumulates while StatusPro+ is running. You can enable **Launch at login** from the **Settings** popover in the dashboard window (note: ad-hoc code signing may prevent macOS from registering a login item unless signed with a Developer ID certificate).
- **Location Permission (Wi-Fi SSID)**: macOS requires Location Services authorization (`NSLocationWhenInUseUsageDescription`) to read the current Wi-Fi SSID via CoreWLAN. If denied or unavailable, StatusPro+ falls back to `"Wi-Fi (unknown)"` or the hardware port / interface name (e.g., `"Ethernet (en0)"`).
- **GPU Usage (System & Per-App)**: System-wide GPU utilization is read from IOKit (`IOAccelerator` → `PerformanceStatistics` → `Device Utilization %`), and per-app GPU % is computed from `IOAccelerator` child client `AppUsage` (`accumulatedGPUTime` deltas) without elevated privileges.
