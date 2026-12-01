# Vela（船帆座）中文产品发布片 · Treatment

## 方向
**真实产品重建 + 快节奏动作演示（Hybrid Launch Film）**
- 底色：macOS 深黑曜石 `#0B0E14`，表面 `#161A23`，核心强调色 Vela 琥珀橙 `#F59E0B`，辅助电光青 `#38BDF8` / 状态绿 `#22C55E` / 警报红 `#EF4444`。
- 字体：`PingFang SC`（中文主标题/字幕）+ `SF Pro Display` / `ui-monospace`（数字与命令）。
- 音乐与节奏：**128 BPM** 紧凑电子脉冲，MiniMax `speech-2.8-hd`（`Chinese (Mandarin)_Crisp_Girl`, `speed=1.32`）快节奏口播，关键动作（点关闭、切 Tab、数字落点）全部卡拍配音效。

## 节奏表（30fps，1920×1080，约 36 秒）
| 段落 | 旁白 | 画面事件 |
|---|---|---|
| 01 Hook：隐形内存黑洞 | L1 | 内存告急 94% → 传统清理软件显示「0 项异常」→ 琥珀扫描线横扫，7 个 AI 偷跑后台服务（ollama / next dev / mcp / uvicorn 等）破壳浮现 |
| 02 品牌亮相：Vela 船帆座 | L2 | 琥珀闪切 → Vela 双帆几何 Logo 弹簧落位 → 收束飞入顶部 macOS 菜单栏实时网速胶囊 |
| 03 核心卖点：AI 后台服务雷达 & 一键清场 | L3 L4 | 光标点击菜单栏 → Vela 后台服务面板弹出（3.08 GB · 7 项）→ 悬停展示完整命令与端口 → 光标连点 4 次 `✕` 瞬杀僵尸进程，内存计数从 3.08 GB 实时归零 |
| 04 全量 APP 归并 | L5 | Tab 丝滑切换至 APP → 真实界面展示 Chrome / ChatGPT / Notion / Easydict / FlClash / Alfred 5，标出「含菜单栏常驻」与「整树内存归并」 |
| 05 极轻性能 Burst | L6 L7 | 三拍快切数据卡片（475 KB 纯原生 Swift → < 0.05% CPU 零子进程 → 真实偏好设置界面：6 款极简图标 + 实时网速 + 全本地零上报） |
| 06 落版 CTA | L8 | Vela 双帆 Logo +「开源免费 · macOS 13+」+ `github.com/lefinite/Vela` + Star 脉冲停留 |

## 四张关键帧
- `hook`：扫描线揭开 7 个 AI 后台服务（~3.2s）
- `hero`：后台服务面板一键连点清场、内存条塌缩（~14.5s）
- `densest`：三拍极轻数据 + 偏好设置窗口亮相（~26.5s）
- `end`：Vela 品牌落版 + GitHub 仓库地址（~34.5s）

## 约束
- 全程仅用 `transform` / `opacity` / `clip-path` 动画（符合 `om check` 规范）。
- 零私人路径、零 API 密钥、零内部项目名。
