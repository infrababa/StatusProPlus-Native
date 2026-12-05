# StatusPro+

A lightweight native macOS menu-bar and dashboard monitor built with SwiftUI and Swift Charts.

## Features

- **Menu Bar Live Rates**: Compact download/upload speed indicator (`↓ / ↑`) with monospaced digits.
- **Menu Bar Popover**: Live download/upload speeds, packets/s in and out, CPU/RAM/GPU gauges, today's total data consumed, current network name, and top 3 apps by live data usage.
- **Dashboard Window**:
  - **Network**: Live 2-minute throughput line chart, packet rates and session counts, and a per-interface breakdown.
  - **History**: Data usage totals and time-series bar charts across `1h`, `24h`, `7d`, `30d`, and `All`, plus a per-network usage table.
  - **Apps**: Ranked per-app breakdown by **Data** (Live or historical `24h` / `7d` / `30d`), **CPU**, and **Memory**.
  - **System**: Live CPU, RAM, and GPU charts, per-core CPU bars, and memory breakdown (active, wired, compressed, swap).
- **Self-Test CLI**: Run `.build/release/StatusPro --selftest` to print a single diagnostic snapshot of all monitors and exit.

## Build & Run

```bash
# Build release binary
swift build -c release

# Assemble & ad-hoc sign build/StatusPro+.app
./scripts/build_app.sh

# Launch the app
open "build/StatusPro+.app"
```

## Notes & Permissions

- **Data Storage**: Historical network and per-app usage are persisted in SQLite at:
  `~/Library/Application Support/StatusPro/usage.sqlite`
  Minute-level network rows older than 90 days are pruned at launch.
- **Background Accumulation & Launch at Login**: History only accumulates while StatusPro+ is running. You can enable **Launch at login** from the **Settings** popover in the dashboard window (note: ad-hoc code signing may prevent macOS from registering a login item unless signed with a Developer ID certificate).
- **Location Permission (Wi-Fi SSID)**: macOS requires Location Services authorization (`NSLocationWhenInUseUsageDescription`) to read the current Wi-Fi SSID via CoreWLAN. If denied or unavailable, StatusPro+ falls back to `"Wi-Fi (unknown)"` or the hardware port / interface name (e.g., `"Ethernet (en0)"`).
- **Per-App GPU Usage**: System-wide GPU utilization is read from IOKit (`IOAccelerator` -> `PerformanceStatistics` -> `Device Utilization %`). Per-app GPU utilization is not available without elevated privileges and is therefore not shown.
