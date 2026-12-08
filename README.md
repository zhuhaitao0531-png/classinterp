# 课堂同传 ClassInterp

中英实时同声传译 App，专为**大教室**设计：讲者边说，屏幕上边出原文和译文；坐在后排的学生也能用。

- **本机同传**：手机/电脑自己收音，实时出中英双语字幕，可朗读译文。中英混说自动识别方向。
- **远场增强**：高通滤波 + 底噪跟踪 + 自适应放大（最高 +30 dB），远处讲者的声音也能识别。
- **课堂主讲 / 加入课堂**：讲台设备近距离收音并在局域网广播，学生扫码即可在手机浏览器（安卓、鸿蒙、iPhone 均可）或 App 中看字幕——座位远近不再影响效果。
- **离线可用**：识别（sherpa-onnx）与翻译（opus-mt）都在设备上运行；可选填入自己的云端大模型 API（豆包/火山方舟、DeepSeek、通义等 OpenAI 兼容接口），失败时自动回退离线。
- **边说边出**：长句不等停顿，说完一个分句就先出字幕和译文。
- **高精度识别（电脑版）**：每句说完后由 Fun-ASR-Nano 大模型再听一遍并自动修正，对各地口音、嘈杂教室、专业术语更准；可在设置里填“课程术语”。
- **投屏大字幕**：一键全屏大字，适合投影仪。

| 电脑（课堂主讲） | 手机（本机同传） | 学生手机网页 |
|---|---|---|
| <img src="docs/app-desktop-host.png" width="420"> | <img src="docs/app-phone.png" width="200"> | <img src="docs/listener-phone.png" width="200"> |

## 平台

| 平台 | 产物 | 说明 |
|---|---|---|
| Android | `ClassInterp-android.apk` | arm64 / armv7 |
| macOS | `ClassInterp-macOS-universal.dmg` | 一个包同时支持 Apple 芯片与 Intel，需 macOS 14 及以上；未签名，首次打开请右键 → 打开 |
| Windows | `ClassInterp-windows-x64.zip` | 解压运行 `classinterp.exe` |
| iPhone / 鸿蒙 | 课堂模式下扫码用浏览器收看 | 原生 iOS 包需苹果开发者签名 |

安装包由 GitHub Actions 自动构建，见 Actions 页面的 Artifacts。

## 开发

```bash
cd app
bash tool/fetch_models.sh          # 或 Windows: powershell tool/sync_models.ps1（从 ../models 链接）
flutter pub get
flutter test test/widget_test.dart test/room_test.dart
flutter run
```

结构：`lib/engine`（识别 worker、远场前端、离线/云端翻译、同传流水线）· `lib/room`（局域网广播与听讲网页）· `lib/ui`（界面）。

第三方组件与许可见 [NOTICE.md](NOTICE.md)。
