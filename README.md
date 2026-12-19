# StumblEnglish

个人自用英语播客 AI 学习软件（Windows RTX 5070 批量预处理端 + iPhone 原生通勤 AI 语音助教端）。

## 目录结构

- `schema/` — 电脑端与 iPhone 端统一的数据协议（`episode.schema.json`）
- `pc-studio/` — Windows 电脑端工具（RSS 拉取、RTX 5070 本地 Whisper 转写、Antigravity 零成本精翻衔接、Wi-Fi 局域网同步服务）
- `ios-app/` — iPhone 原生 SwiftUI App（Phase 2 开发，GitHub Actions 云端自动打包 `.ipa`）
