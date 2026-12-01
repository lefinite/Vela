<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="Vela — AI 时代的 macOS 菜单栏进程管家，支持实时 MEM、CPU、GPU、网速监控与后台 AI 服务一键终结">
</p>

<p align="center">
  <a href="./README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  <a href="#为什么是-vela">为什么是 Vela</a> ·
  <a href="#核心能力">核心能力</a> ·
  <a href="#工作原理">工作原理</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#隐私与源码">隐私与源码</a>
</p>

**Vela** 是一款专为 **AI 时代** 打造的纯原生 macOS 菜单栏进程管家。单个 `Swift` 源码编译，体积仅 **652 KB**，常驻零子进程开销（**< 0.05% CPU**），一眼揪出传统清理软件看不见的 AI 后台服务与隐藏 App，一键彻底终结。

https://github.com/user-attachments/assets/f9d446fa-110e-4261-be97-6c6a721bd95a

<p align="center">
  <img src="./assets/readme/showcase.png" width="100%" alt="Vela 实机界面一览：后台服务揪出 AI 偷跑进程、全量 App 含菜单栏应用、原生毛玻璃偏好设置窗口">
</p>

---

## 为什么是 Vela

<p align="center">
  <img src="./assets/readme/comparison.svg" width="100%" alt="同一台 Mac 下传统清理工具与 Vela 的可视范围对比：传统工具漏掉后台 AI 服务与菜单栏应用，Vela 全量透视并一键清理">
</p>

在 AI 时代，传统清理工具（如腾讯柠檬 Lemon）存在两个明显盲区：

- **AI 后台服务彻底「隐身」**：**Cursor、Claude Code、Antigravity、Codex** 拉起的本地服务（`ollama`、`next dev`、`vite`、`uvicorn`、`mcp-server`、`cloudflared`、`redis`）均为非 `.app` 进程，对话关闭后依然在后台偷跑吃内存、耗电量，传统软件完全看不见。
- **应用识别不全、内存虚标**：菜单栏常驻 App、隐藏图标应用与 Helper 容易漏报，Chrome / Electron / IDE 的多进程内存也常被割裂低估。

**Vela 把「后台服务」放在第一顺位**，同时精准归并全部 `.app` 整棵进程树，点一下 `✕` 彻底清场。

---

## 核心能力

| 能力 | 说明 |
| --- | --- |
| **AI 后台服务雷达** | 自动发现 `Node / Python / Vite / Next / Uvicorn / Ollama / MCP / Cloudflared` 等非 `.app` 服务、本地监听端口与 `LaunchAgents` 自启守护。 |
| **全量 App 整树归并** | 覆盖全部非系统 `.app`（含无 Dock 图标的菜单栏常驻与 Helper），同源子进程整树合并统计，内存与 CPU 真实不虚标。 |
| **真·一键彻底终结** | 常规服务对整棵进程树执行 `SIGTERM → 2s 后 SIGKILL` 兜底；`KeepAlive` 自启守护走 `launchctl bootout`，杀完不复活。 |
| **菜单栏实时指标 + 拖拽排序** | 原生系统调用直采 **MEM / CPU / GPU / 实时网速**（`getifaddrs` / `host_statistics` / `IOKit`，`< 0.05%` CPU），偏好设置内支持拖拽排序与实时预览。 |
| **主题色、图标与多语言** | 内置 5 款预设主题色（琥珀橙 / 晴空蓝 / 翡翠绿 / 暮光紫 / 绯红粉）+ macOS 自定义取色盘、6 款单色矢量图标，以及 **跟随系统 / 中文 / English** 即时切换。 |
| **悬停详情 & 右键别名** | 悬停任意条目查看运行时长、CPU%、内存、监听端口、完整命令与 PID/标签；右键可自定义易读别名（本地持久化）、恢复默认或一键复制完整命令。 |
| **异步秒开 & 快捷键** | 后台异步增量扫描，打开面板无卡顿；内置 `⌘,`（偏好设置）、`⌘R`（刷新）、`⌘Q`（退出）快捷键。 |

---

## 工作原理

<p align="center">
  <img src="./assets/readme/architecture.svg" width="100%" alt="Vela 三步工作原理：原生系统调用零子进程直采、Shell 边界切分与 App 整树归并、进程树与 launchctl bootout 彻底终结">
</p>

- **Shell 边界切分**：追溯祖先链时遇到 Shell（`zsh` / `bash` / `fish` / `tmux` 等）自动切断归属，让终端和 AI Agent 拉起的服务独立浮现在「后台服务」中，不会被吞进 IDE 内存。
- **平时零子进程**：面板关闭时仅通过内存态系统调用采集已开启的菜单栏指标；仅在点开面板时按需异步执行 `ps` + `lsof` + `launchctl` 快照扫描。

---

## 快速开始

### 环境要求

- **macOS 13.0 (Ventura) 及以上**（Apple Silicon & Intel）
- 从源码编译需安装 Xcode Command Line Tools（`xcode-select --install`）

### 下载安装（推荐）

前往 [GitHub Releases](https://github.com/lefinite/Vela/releases/latest) 下载 **`Vela-1.0.0-universal.dmg`**（Universal 双架构，支持 Apple Silicon 与 Intel，macOS 13.0+），打开后将 **Vela** 拖入 **Applications** 即可。

> 由于本软件为免费开源构建（未购买 Apple 公证），首次打开如遇到「已损坏，无法打开」或「无法验证开发者」提示，拖入 `/Applications` 后在终端执行一次以下命令即可正常使用：
> ```bash
> xattr -cr /Applications/Vela.app
> ```
> 启动后可在 **⚙ 偏好设置**（`⌘,`）中开启「开机自动启动」。

### 从单文件源码编译

零第三方依赖，全部源码都在 [`Vela.swift`](./Vela.swift) 中：

```bash
git clone https://github.com/lefinite/Vela.git
cd Vela
./scripts/release.sh
open Vela.app
```

*（打包 `.dmg` 需安装 `brew install create-dmg`。仅本地快速编译可运行 `swiftc -O Vela.swift -o Vela.app/Contents/MacOS/Vela && codesign --force --deep --sign - Vela.app`。）*

### 命令行调试扫描

不启动菜单栏 UI，直接在终端查看当前扫描到的全部后台服务与 App 树：

```bash
./Vela.app/Contents/MacOS/Vela --debug-scan
```

---

## 隐私与源码

- **100% 原生**：Swift + AppKit（`NSVisualEffectView` 原生毛玻璃），无 Electron、无 WebView、无第三方 SDK。
- **100% 本地**：零网络请求、零遥测上报，自定义别名与偏好设置仅存本机 `UserDefaults`。
- **致谢**：菜单栏状态条与弹出面板的视觉样式参考了 **腾讯柠檬清理（Tencent Lemon）**，在其克制清爽的交互基础上针对 AI 时代的后台服务治理做了重写与扩展。
- **源码结构**：
  - [`Vela.swift`](./Vela.swift) — 完整菜单栏应用源码（指标直采、异步进程扫描、毛玻璃面板、偏好设置）
  - [`make_icon.swift`](./make_icon.swift) — Vela 极简双帆 `.icns` 矢量图标生成脚本

---

<p align="center">
  如果 Vela 帮你揪出了后台偷跑的僵尸进程，欢迎点一个 <strong>Star</strong> 支持！
</p>
