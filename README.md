<p align="center">
  <img src="ios-app/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="120" alt="StumblEnglish App Icon" />
</p>

<h1 align="center">StumblEnglish</h1>

<p align="center">
  自己写的一套<strong>离线双语英语播客 + 通勤免掏手机 AI 语音助教</strong>系统（Windows GPU 批量预处理端 + 原生 iOS SwiftUI 客户端）
</p>

## 为什么做这个项目

平时上下学路上喜欢听 *All Ears English* 练听力，但在用现成播客软件时一直有几个痛点：
- 看中英双语字幕需要开会员，而且机翻经常翻不出美式口语里的地道短语和俚语；
- 走路戴耳机听播客时语速很快，遇到听不懂的词或句子，掏手机解锁、找进度条回退特别麻烦；
- 切去微信聊天或刷别的 App 时，想时不时瞄一眼当前播到哪句，灵动岛一滑屏就会收起。

干脆自己从零搭了一套 **PC 端批量生产 + iPhone 原生端离线学习** 的完整工具链，把 *stumble*（听卡壳的地方）直接变成随时能问、能藏、能开口练的学习闭环。

---

## 真机实拍效果

<p align="center">
  <img src="docs/screenshots/player.jpg" width="300" alt="精听播放器与高亮地道短语" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/pip-floating.jpg" width="300" alt="画中画永久悬浮字幕窗与桌面图标" />
</p>

- **左图（极简精听界面）**：双人主持人分色标签、句级精准同步、**句内黄色高亮地道短语** + 离线释义胶囊、双语/仅英/盲听一键切换、自由上下滑动 + 右下角悬浮定位球（◎）、跟读停顿与听后英文口语小测。
- **右图（永久悬浮字幕窗）**：基于 iOS 画中画（PiP）实现的桌面级常驻双语字幕条，切去微信聊天或任意 App 划屏都不会消失，实时同步字幕模式与当前句进度。

---

## 核心功能

### 1. Windows 电脑端（`pc-studio/` — Python + CUDA）
- **播客拉取与分目录管理**：支持任意公开播客 RSS（预置 *All Ears English*）并发批量下载与本地 MP3/M4A 导入，按 `episodes/<podcast>/<episode>/` 自动归档。
- **本地 GPU 极速打轴**：基于 `faster-whisper`（`large-v3-turbo` FP16 + CUDA 12）在本地显卡上免费生成词级/句级精准时间轴，实测 RTX 5070 可达 **65x ~ 70x 实时速度**（20 期共 6.5 小时播客约 5 分钟全部转写完成）。
- **双语精翻与地道表达提取**：支持导出轻量原稿交由大模型精翻或配置 OpenAI 兼容接口（DeepSeek / Gemini）批量处理，自动生成上下文中文精翻、主持人角色标注、地道短语释义与例句、精准跳过片头广告时间戳，以及 3 道听后英文口语小测题。
- **多方式同步到手机**：内置 FastAPI 局域网 Wi-Fi 同步服务（含网页实时双语试听预览 + 二维码），同时支持 `pymobiledevice3` **USB 数据线直推**（~18–20 MB/s，彻底绕开校园网 AP 隔离）。

### 2. iPhone 原生端（`ios-app/` — 纯原生 SwiftUI，零第三方库依赖）
- **通勤免掏手机 AI 语音助教（双模式一键切换）**：
  - **随口打断模式（一直开麦）**：持续监测麦克风，结合音量阈值过滤路人噪音，支持免唤醒词直说或自定义 AI 名字唤醒；开口瞬间自动暂停播客并**回溯前 2.5 秒语境**（附带当前句 + 前 2 句上下文）。
  - **高清捏耳机模式（A2DP 高清省电）**：拦截蓝牙耳机远程按键（`MPRemoteCommandCenter`），捏 2 下唤醒 AI 提问，捏 3 下直接回退上一句。
  - **本地极速指令 + 联网自由问答**：*“上一句 / 中文 / 加关注”* 完全离线毫秒响应；自由提问接入 OpenAI 兼容接口（默认支持 DeepSeek 国内直连与 Gemini），AI 结合播客上下文生成口语化短答并通过 `AVSpeechSynthesizer` 语音播报，答完自动续播。
- **永久悬浮字幕窗 & 锁屏/灵动岛实时字幕**：同时支持 `ActivityKit` 灵动岛/锁屏实时字幕，以及可在任意 App 上方常驻不消失的 PiP 悬浮字幕条，均实时跟随「双语 / 仅英 / 盲听」切换。
- **难点收藏夹（“加关注”）& 通勤复习电台**：收藏时自动保存原句、中文、原声音频片段、高亮短语与当时 AI 问答记录；支持“原声 2 遍 → 中文 1 遍”自动连播复习。
- **跟读停顿（Shadowing）& 听后英文口语小测**：播放器支持句末自动停顿留出跟读时间；听完本集可开启 `en-US` 英文语音识别作答，AI 教练打分纠错并给出地道母语升级版朗读跟读。

---

## 系统架构

```text
┌─────────────────────────────────────┐         ┌──────────────────────────────────────┐
│      Windows PC Studio (Python)     │         │     iPhone Native App (SwiftUI)      │
│                                     │  Wi-Fi  │                                      │
│  RSS / Local Audio                  │  (HTTP) │  Offline Library & EpisodeStore      │
│    └─> faster-whisper (CUDA FP16)   │ ──────> │  AVPlayer + BoundaryTimeObserver     │
│    └─> LLM 精翻 + 短语提取 + 口语题  │   or    │  VoiceAssistant (AVAudioEngine/ASR)  │
│    └─> episode.json + audio.mp3     │   USB   │  PiP Floating Subtitle (IOSurface)   │
│    └─> FastAPI Server / Web Player  │ (20MB/s)│  ActivityKit Dynamic Island Widget   │
└─────────────────────────────────────┘         └──────────────────────────────────────┘
                     ▲                                              ▲
                     └────────── 统一数据协议 (schema/episode.schema.json) ───────────┘
```

---

## 工程难点与优化实践

1. **跨进程画中画悬浮字幕（`AVPictureInPictureController` + `IOSurface`）**
   - iOS 系统的展开灵动岛在用户滑动其他 App 时会被强制收起，无法满足“边聊微信边看原文”的需求。
   - 通过 `AVSampleBufferDisplayLayer` 将实时字幕动态绘制为 `CVPixelBuffer` 并封装为 `CMSampleBuffer` 驱动画中画；针对 iOS 跨进程 WindowServer 渲染黑屏问题，显式配置 `kCVPixelBufferIOSurfacePropertiesKey`（共享显存）与 `kCMSampleAttachmentKey_DisplayImmediately`，实现极低延迟的常驻悬浮字幕，且支持直接通过浮窗按键切上一句/下一句。
2. **120Hz 高刷防掉帧与 SwiftUI 状态隔离**
   - 初版在开启持续麦克风监听与播放器进度条更新时，高频 `@Published` 变更触发了根视图与 500 行字幕列表的级联重绘。
   - 优化方案：将播放时钟拆分为独立的 `PlaybackClock`、将麦克风电平拆分为仅设置页订阅的 `MicMeterModel`，将 RMS 能量阈值检测下沉至音频后台回调线程（静默监听时零主线程唤醒），并对字幕卡片实现 `Equatable` 隔离，实现开启一直开麦状态下依然稳跑 120Hz 满帧滑动。
3. **后台精确句级同步与蓝牙音频路由**
   - 为避免 App 退入后台后定时器被系统降频导致灵动岛/悬浮窗字幕卡死，改用 `AVPlayer.addBoundaryTimeObserver` 监听精确句界时间戳，保障后台稳定刷新。
   - 针对蓝牙耳机开麦强制降级为 HFP 宽带通话模式的问题，提供「随口打断」与「高清捏耳机（A2DP）」双模式动态切换 `AVAudioSession`。
4. **无 Mac 环境的原生 iOS 工程化交付**
   - 整个 iOS 端（含主 App 与 `StumblWidget` Live Activity Extension）基于 **XcodeGen (`project.yml`)** 声明式管理，配合 **GitHub Actions (`macos-latest`)** 实现每次 Push 自动云端编译打包 `.ipa`（约 35 秒出包），在 Windows 端完成全链路开发与真机验证。

---

## 技术栈

- **iOS 端**：Swift / SwiftUI / AVFoundation / AVKit (PiP) / Speech (`SFSpeechRecognizer`) / MediaPlayer / ActivityKit & WidgetKit / XcodeGen
- **PC 端**：Python 3.12 (`uv`) / `faster-whisper` (CTranslate2 CUDA 12) / FastAPI / Uvicorn / `feedparser` / `httpx` / `pymobiledevice3` / Click / Rich
- **CI/CD**：GitHub Actions (`macos-latest` 自动构建无签名 `.ipa`)

---

## 目录结构

```text
StumblEnglish/
├── schema/
│   └── episode.schema.json          # PC 与 iOS 端统一的播客数据包协议
├── pc-studio/                       # Windows GPU 批量处理与同步工具
│   ├── config.json                  # 播客 RSS、Whisper 与可选 API 配置
│   ├── pyproject.toml
│   └── stumbl/
│       ├── cli.py                   # CLI 入口（list/fetch/transcribe/merge/serve/push-usb）
│       ├── rss.py                   # RSS 拉取、并发下载与本地音频导入
│       ├── transcribe.py            # CUDA faster-whisper 词级转写与智能断句
│       ├── translate.py             # 精翻合并与 OpenAI 兼容批量翻译
│       └── sync_server.py           # FastAPI Wi-Fi 同步服务 + 网页双语播放器
├── ios-app/                         # 纯原生 SwiftUI iOS 客户端
│   ├── project.yml                  # XcodeGen 工程配置（含主 App 与灵动岛扩展）
│   ├── Shared/                      # 主 App 与 Widget 共享的 Live Activity 模型
│   ├── Sources/
│   │   ├── Models/                  # Episode / Bookmark / AppSettings
│   │   ├── Services/                # 播放引擎、语音助教、PiP 悬浮窗、复习电台、口语小测
│   │   └── Views/                   # 播客库、精听播放器、难点本、口语小测、设置
│   └── WidgetExtension/             # 锁屏 & 灵动岛 Live Activity 扩展
└── .github/workflows/build-ios.yml  # 云端 macOS 自动编译打包 .ipa
```

---

## 快速开始

### 1. PC 端批量处理播客

```powershell
cd pc-studio
uv sync --python 3.12

# 查看最新播客列表并下载 + GPU 转写
uv run stumbl list --limit 10
uv run stumbl fetch 1 --transcribe

# 合并精翻结果（或使用 translate-api 自动批量精翻）
uv run stumbl merge

# 启动局域网 Wi-Fi 同步 & 本地网页双语播放器 (http://127.0.0.1:8765)
uv run stumbl serve

# 或直接通过 USB 数据线高速推送到 iPhone
uv run stumbl push-usb --all
```

### 2. 编译与安装 iOS 端
- Fork 本仓库后在 GitHub Actions 手动触发或推送代码，等待约 35 秒即可在 Artifacts 下载 `StumblEnglish.ipa`。
- 使用 **Sideloadly** 或 **SideStore** 自签名安装到 iPhone（需 iOS 17+，并开启开发者模式）。
