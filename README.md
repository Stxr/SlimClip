# SlimClip · 视频轻压

一款轻量、原生的 macOS SwiftUI 视频压缩工具，专为相机与无人机（DJI Osmo / Mini / Pocket、松下、iPhone 等）直出的高码率 4K / 2K / 1080p 素材打造。基于 Apple Silicon 硬件加速（`hevc_videotoolbox`）与 `ffmpeg`，在保持高观感画质的前提下将体积缩减 75%–90%。

## 功能特性

- **开箱即用的 4 档压缩模式**：
  - **智能平衡（默认推荐）**：Apple 硬件加速 HEVC，自动保留 10-bit 色彩，智能匹配码率，约省 78%–85%，接近 1:1 实时速度。
  - **网络通用（H.264）**：`libx264` 8-bit 编码，全平台浏览器 / 微信 / 电视高兼容。
  - **高清收藏（10-bit）**：更高码率 HEVC 10-bit，大屏回看几乎无损感。
  - **极限轻量**：紧凑码率 HEVC，适合聊天或网盘分享。
- **灵活的目标分辨率**：支持 `保持原分辨率` / `4K (2160p)` / `2K (1440p)` / `1080p`，自动兼容横屏与竖屏按长边等比缩放，绝不放大低分辨率视频。
- **视频预览、时间裁剪与画面裁切**：点击任意视频缩略图或 `✂` 按钮即可打开内置预览编辑器——支持原生播放与时间轴胶片条双向拖动裁剪入点/出点，支持 16:9 / 9:16 / 4:3 / 1:1 / 自由拖拽画面裁切，并实时更新导出尺寸与体积预估。
- **导出旋转与实时预览**：支持单条视频一键顺时针旋转（缩略图实时跟着转）或全局批量旋转（`0°` / `90°` / `180°` / `270°`）。
- **相机素材友好**：支持拖入文件或整个文件夹，自动跳过 DJI `.LRF` 代理文件，自动清理 `djmd` / `dbgi` 相机冗余数据轨，自动开启 `faststart` 支持网页边下边播，绝不覆盖原文件。
- **实时预估与历史记录**：压缩前预估输出大小与节省比例，压缩中显示倍速与剩余时间，完成后持久化保存历史记录并汇总累计节省空间。

## 环境要求

- **macOS 14.0+**（推荐 Apple Silicon 以获得硬件加速）
- **FFmpeg**（用于探测与编码）：
  ```bash
  brew install ffmpeg
  ```
- **Xcode / Swift 6.0+**（仅从源码编译时需要）

## 编译与打包 `.app`

```bash
git clone git@github.com:Stxr/SlimClip.git
cd SlimClip
./scripts/build_app.sh
```

构建完成后会生成 `dist/SlimClip.app`，直接复制到 `/Applications/` 即可使用：

```bash
cp -R dist/SlimClip.app /Applications/
open /Applications/SlimClip.app
```

## 项目结构

```text
SlimClip/
├── Package.swift
├── Sources/SlimClip/
│   ├── SlimClipApp.swift     # 应用入口、菜单快捷键与 Finder 拖放代理
│   ├── Models.swift          # 预设模式、分辨率/旋转模型、码率估算与历史记录模型
│   ├── MediaProbe.swift      # ffprobe 媒体解析、文件夹扫描与 AVFoundation 缩略图
│   ├── FFmpegEngine.swift    # FFmpeg 参数组装、VideoToolbox/x264 调度与实时进度解析
│   ├── HistoryStore.swift    # 压缩历史 JSON 持久化
│   ├── AppState.swift        # 队列状态与批量调度
│   ├── VideoEditorSheet.swift # 原生 AVPlayer 预览、胶片条时间裁剪与交互式画面裁切
│   └── ContentView.swift     # 原生 macOS 双栏界面（队列/历史 + 参数检查器）
└── scripts/
    ├── make_icon.swift       # 生成 1024px 原生应用图标
    └── build_app.sh          # Release 编译、图标打包、Info.plist 装配与签名
```

## License

MIT
