<p align="center">
  <img src="./assets/readme/hero-en.svg" width="100%" alt="Vela — AI-era macOS menu bar process monitor with live MEM, CPU, GPU, and network speed telemetry">
</p>

<p align="center">
  <strong>English</strong> · <a href="./README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="#why-vela">Why Vela</a> ·
  <a href="#features">Features</a> ·
  <a href="#how-it-works">How It Works</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#privacy--source">Privacy &amp; Source</a>
</p>

**Vela** is a native macOS menu bar process monitor built for the **AI era**. Compiled from a single `Swift` file into a **652 KB** binary (**< 0.05% idle CPU**, zero background forks), it surfaces the hidden AI-agent servers and menu-bar apps that traditional cleaners miss — and terminates them cleanly in one click.

https://github.com/user-attachments/assets/f9d446fa-110e-4261-be97-6c6a721bd95a

<p align="center">
  <img src="./assets/readme/showcase-en.png" width="100%" alt="Vela live macOS HUD: Background Services catching AI-agent servers, full Apps tree including menu-bar apps, and native Preferences window">
</p>

---

## Why Vela

<p align="center">
  <img src="./assets/readme/comparison-en.svg" width="100%" alt="Visual comparison on the same Mac: traditional cleaners miss AI background services and menu-bar apps while Vela exposes all of them">
</p>

Traditional macOS cleaners (such as Tencent Lemon) leave two blind spots wide open:

- **Hidden AI-agent services**: Tools like **Cursor, Claude Code, Antigravity, and Codex** spawn non-`.app` processes (`ollama`, `next dev`, `vite`, `uvicorn`, `mcp-server`, `cloudflared`, `redis`) that keep burning RAM and battery long after you close the chat. Traditional cleaners never list them.
- **Incomplete `.app` totals**: Menu-bar utilities, hidden-icon apps, and LoginItem helpers vanish, while multi-process Chrome / Electron / IDE helpers are split across fragments.

**Vela puts Background Services first**, merges full `.app` process trees accurately, and lets you kill any leak with one click.

---

## Features

| Capability | Details |
| --- | --- |
| **AI Service Radar** | Detects non-`.app` servers (`Node`, `Python`, `Vite`, `Next`, `Uvicorn`, `Ollama`, `MCP`, `Cloudflared`, etc.), listening TCP ports, and `LaunchAgents` daemons. |
| **Full `.app` Tree Merging** | Captures every non-system `.app` (including menu-bar & hidden helpers) and sums the entire child tree for accurate RAM & CPU totals. |
| **1-Click Clean Kill** | Sends `SIGTERM` to the full process tree with a 2s `SIGKILL` fallback; unloads `KeepAlive` LaunchAgents via `launchctl bootout` so they don't respawn. |
| **Live Menu Bar Telemetry** | Native syscall sampling for **MEM / CPU / GPU / Net Speed** (`getifaddrs` / `host_statistics` / `IOKit`, `< 0.05%` CPU) with drag-to-reorder cards and live preview in Preferences. |
| **Themes, Icons & Languages** | 5 preset accents (`Amber`, `Blue`, `Green`, `Purple`, `Rose`) + macOS custom color picker, 6 monochrome menu-bar icons, and instant **System / 中文 / English** switching. |
| **Hover Telemetry & Aliases** | Hover any row for uptime, CPU%, memory, ports, full command, and PID/label. Right-click to assign custom aliases (saved locally), reset names, or copy the full command. |
| **Instant Async Popover** | Non-blocking background scanning keeps popover opening instant; supports `⌘,` (Preferences), `⌘R` (Refresh), and `⌘Q` (Quit). |

---

## How It Works

<p align="center">
  <img src="./assets/readme/architecture-en.svg" width="100%" alt="Vela 3-stage pipeline: native syscalls, shell-boundary splitting and app-tree merging, and clean process-tree or launchctl bootout termination">
</p>

- **Shell-boundary split**: While walking parent chains, Vela stops at shell boundaries (`zsh`, `bash`, `fish`, `tmux`, etc.) so AI-agent or terminal servers appear independently in **Services** instead of being swallowed into your IDE's memory total.
- **On-demand process scan**: While closed, Vela only runs in-memory syscalls for enabled menu-bar metrics — zero child processes spawned. Full `ps` + `lsof` + `launchctl` scanning runs asynchronously only when you open the popover.

---

## Quick Start

### Requirements

- **macOS 13.0 (Ventura)+** (Apple Silicon & Intel)
- Optional (build from source): Xcode Command Line Tools (`xcode-select --install`)

### Download Prebuilt Release (Recommended)

Download **`Vela-1.0.0-universal.dmg`** (Universal: Apple Silicon & Intel, macOS 13.0+) from [GitHub Releases](https://github.com/lefinite/Vela/releases/latest), open it, and drag **Vela** into **Applications**.

> Because Vela is an open-source build without paid Apple notarization, macOS Gatekeeper may show *"Vela is damaged"* or *"unidentified developer"* on first launch. Run this once in Terminal after dragging to `/Applications`:
> ```bash
> xattr -cr /Applications/Vela.app
> ```
> Then open Vela and enable **Launch at Login** in **⚙ Preferences** (`⌘,`).

### Build from Single-File Source

Zero third-party dependencies — the entire app lives in [`Vela.swift`](./Vela.swift):

```bash
git clone https://github.com/lefinite/Vela.git
cd Vela
./scripts/release.sh
open Vela.app
```

*(Requires `brew install create-dmg` for DMG packaging. To compile a quick local binary only: `swiftc -O Vela.swift -o Vela.app/Contents/MacOS/Vela && codesign --force --deep --sign - Vela.app`.)*

### CLI Debug Scan

Inspect everything Vela detects directly in your terminal without launching the UI:

```bash
./Vela.app/Contents/MacOS/Vela --debug-scan
```

---

## Privacy & Source

- **100% Native**: Swift + AppKit (`NSVisualEffectView` vibrancy) — no Electron, no WebView, no external SDKs.
- **100% Local**: Zero network calls, zero telemetry. Custom aliases and preferences stay in local `UserDefaults`.
- **Design Credit**: Menu bar HUD & popover visual styling is inspired by **Tencent Lemon**, re-engineered from scratch in native Swift for AI-era background service visibility.
- **Files**:
  - [`Vela.swift`](./Vela.swift) — Complete menu bar app (telemetry monitor, async process scanner, HUD popover, Preferences)
  - [`make_icon.swift`](./make_icon.swift) — Twin-sail `.icns` vector app icon generator

---

<p align="center">
  If Vela caught a zombie background service eating your Mac's RAM, consider giving it a <strong>Star</strong>!
</p>
