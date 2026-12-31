# iOS 应用（原生）

Swift + SwiftUI 直连 TrackFerry 服务端，不装网页。最低 iOS 16。

```bash
cd ios-app
xcodegen            # 需要 brew install xcodegen
open TrackFerry.xcodeproj   # Xcode 里 Cmd+R
```

首次打开填一次服务器地址、输一次密码，之后直接进曲库。

---

## 它是什么

和 `ios-app-shell`（WKWebView 套壳）是两条路：套壳让网页自己当界面，
这里**界面和播放都是原生的**，通过 `/api/client/v1` 那套设备令牌接口直连服务端。

```
SwiftUI
├── ConnectView        填地址 → ping 探活 → 密码换设备令牌
├── LibraryView        新到的专辑 / 专辑网格 / 全部歌曲
├── MiniPlayerBar      底部悬浮播放栏
├── NowPlayingView     全屏播放页：封面、进度拖拽、同步歌词
└── AudioPlayerManager AVPlayer + 锁屏 / 灵动岛 / 耳机线控
        └── APIClient  →  http://<你的 NAS>:18561/api/client/v1
```

| 文件 | 职责 |
| --- | --- |
| `Models.swift` | 全部 Codable 模型 + LRC 解析 |
| `APIClient.swift` | 地址规整、鉴权、曲库/歌单同步、播放流与封面地址、歌词 |
| `AudioPlayerManager.swift` | 后台播放、锁屏封面与进度、远端命令、中断恢复、歌词行跟随 |
| `LibraryView.swift` | 首页曲库 |
| `MiniPlayerBar.swift` | 迷你播放栏 |
| `NowPlayingView.swift` | 全屏播放页 |
| `TrackFerryApp.swift` | 入口：连接页 ⇄ 曲库 |
| `ConnectView.swift` | 连接与登录 |

接口细节见 [`docs/openapi-client-v1.yaml`](../docs/openapi-client-v1.yaml)。

---

## 相比 PWA 补上了什么

- **后台持续播放**：`AVAudioSession(.playback, policy: .longFormAudio)` +
  `UIBackgroundModes: audio`，熄屏、切后台歌不停（PWA 在 Safari 里会被策略掐掉）；
- **锁屏封面**：封面由原生层带着鉴权头去取。iOS 16.1 的 WebKit 锁屏封面是灰块，改网页救不了；
- **耳机线控与灵动岛**：`MPRemoteCommandCenter`，播放/暂停/上一首/下一首/拖进度都能用；
- **中断恢复**：来电、闹钟之后自己接回去；耳机拔掉自动暂停。

---

## 一个容易踩的坑

播放流和封面都要 `Authorization: Bearer <token>`，而 `AVPlayer` 不会自己带请求头。
必须包一层，否则一律 401：

```swift
let asset = AVURLAsset(
    url: try APIClient.shared.streamURL(ref: "track:\(song.id)"),
    options: ["AVURLAssetHTTPHeaderFieldsKey": APIClient.shared.authHeaders]
)
player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
```

`AudioPlayerManager.play(_:queue:)` 已经这么做了。

---

## 没有 Mac 怎么装

仓库里的 `.github/workflows/ios.yml` 会在 GitHub 的 Intel 机器（`macos-15-intel`）上
构建未签名 ipa：把改动推到 main，Actions 跑完下载 `TrackFerry-unsigned.ipa`，
再用 [Sideloadly](https://sideloadly.io) 或 AltStore 装进手机
（普通免费 Apple ID，7 天续签一次）。

排队排不上时 `ios-retry.yml` 会自动重排。

---

## 已知限制

- 还没做：搜索、歌单页、音箱与投放、歌词候选与偏移设置、离线下载；
- 锁屏封面取不到（比如会话过期）时锁屏没有图，歌名和控制都还在。
