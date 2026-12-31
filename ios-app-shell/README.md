# iOS 应用

把 TrackFerry 装成一个独立的应用：没有地址栏，没有工具栏，剩下的只有页面本身。

```bash
cd ios-app
xcodegen            # 需要 brew install xcodegen
open TrackFerry.xcodeproj   # Xcode 里 Cmd+R
```

首次打开填一次服务器地址，之后直接进。

---

## 它到底是什么

与安卓应用同一套架构：**WKWebView 装着网页，原生层只补系统的耳朵和嘴**。

```
SwiftUI 全屏
└── WKWebView  ← 加载 http://<你的 NAS>:18561/
└── MediaCenter ← 锁屏、控制中心、耳机线控（MPNowPlayingInfoCenter + MPRemoteCommandCenter）
```

界面就是 NAS 上的网页版：此刻、搜索、曲库、音箱、电视和投放、设置，一屏不差，
网页更新了它就跟着更新——和安卓壳「页面自己就是应用」的哲学一致。

## 与安卓应用的对应关系

| 安卓（android-app） | iOS（ios-app） | 职责 |
| --- | --- | --- |
| `ConnectActivity.kt` | `Source/ConnectView.swift` | 首次打开：填服务器地址并验证连通 |
| `WebActivity.kt` | `Source/WebViewScreen.swift` + `Shell.swift` | 网页层：全屏 WebView + 出错自愈 |
| `Server.kt` | `Source/Server.swift` | 地址的规整与保存（只有这一个设置） |
| `Playback.kt`（MediaSession 桥） | `Source/MediaCenter.swift` | 锁屏控制与封面，同一套桥协议 |
| `KeepAliveService.kt`（前台服务） | 不需要：声明 `audio` 后台模式 + 激活 `AVAudioSession` 即可 |

桥协议两边完全一致，网页端不用改一行：

- 网页探测 `window.TrackFerryApp`，把「在放什么、放没放」经 `media(json)` 推给原生层；
  字段：`title / artist / album / cover / playing / waiting / position / duration`（毫秒）。
- 锁屏上的按键经 `window.__trackferryMedia(cmd, arg)` 原样交还页面：
  `play / pause / toggle / next / previous / seek / stop`。
- 原生层在页面脚本跑起来之前注入桥，并顺手按掉页面自己的
  `navigator.mediaSession`：它和原生远端控制会互相打架（一个键触发两次切换）。

## 为什么要有这个壳（尤其是 iOS 16）

在 Safari 或主屏 PWA 里，锁屏信息来自 WebKit 对 `navigator.mediaSession` 的实现：

- **iOS 16.1 实测：锁屏有歌名、歌手、进度，但封面是一块灰色占位**。网页代码已经
  正确设置了 artwork（600px 同源地址、带 Cookie，见 `web/src/here.ts` 的 `tell()`），
  这是 WebKit 在旧系统上锁屏取封面的系统级缺陷，改网页代码救不了；
- 后台播放受 Safari 策略约束，熄屏一会儿可能被掐。

壳里这两件事都由原生层兜底：

- 封面由 `MediaCenter` 带着页面的登录 Cookie 去取（`WKWebsiteDataStore` 的
  cookie store），取到就设成 `MPMediaItemArtwork` 写进 Now Playing——任何 iOS
  版本的锁屏都显示；
- `UIBackgroundModes: audio` + `AVAudioSession`（`.playback`）在播放时激活，
  熄屏、切后台歌不停；队列空了主动释放会话，不白占。

## 出事时自己恢复

- 连不上服务器（主框架加载失败，或返回 5xx）：盖一层说明，写明连的是哪个地址；
  网络一回来（`NWPathMonitor`）或每 8 秒自动重试，回到前台也会立刻重试。
  可以手动「重试」或「换个地址」。
- 网页渲染进程被系统杀掉（`webViewWebContentProcessDidTerminate`）：重新载入，
  应用本身不退出。

## 没有 Mac 怎么装

1. **GitHub Actions 云端构建**（仓库里已带 `.github/workflows/ios.yml`）：
   把 `ios-app/` 推到自己 fork 的 main，Actions 会产出一个**未签名**
   `TrackFerry-unsigned.ipa` 工件；
2. 用 [Sideloadly](https://sideloadly.io) 或 AltStore 把 ipa 装进手机
   （普通免费 Apple ID 即可，7 天续签一次；付费开发者账号 1 年）；
3. 或者任何一台 Mac：装 [XcodeGen](https://github.com/yonaskolb/XcodeGen)
   后 `xcodegen && open TrackFerry.xcodeproj`，Xcode 直接 Cmd+R。

首次使用与地址规整规则和安卓端完全相同（`Server.normalize`）：

| 你填的 | 变成 |
|---|---|
| `10.10.1.18` | `http://10.10.1.18` |
| `10.10.1.18:18561` | `http://10.10.1.18:18561` |
| `https://nas.example.com` | 原样 |

## 已知限制

- **锁屏封面的兜底**：封面取不到（比如会话过期）时锁屏没有图，但歌名和控制都在；
- 没做推送、文件下载等原生能力，都走网页自身（与安卓壳一致）；
- iOS 16.0 以下未测试，`deploymentTarget` 设为 16.0。

## 目录结构

```
ios-app/
├── project.yml                    XcodeGen 工程定义
├── TrackFerry/
│   ├── Info.plist                 后台音频、ATS 明文许可、启动屏
│   ├── Assets.xcassets/           AppIcon（沿用安卓图标）、启动底色
│   └── Source/
│       ├── TrackFerryApp.swift    入口：连接页 ⇄ 网页层
│       ├── Server.swift           地址的规整、保存与连通探测
│       ├── Shell.swift            页面层状态：出错自愈、网络监视、重试
│       ├── ConnectView.swift      首次打开的连接页
│       ├── WebViewScreen.swift    全屏 WKWebView + 桥注入 + 导航代理
│       └── MediaCenter.swift      锁屏/线控：Now Playing、远端命令、封面
└── ../.github/workflows/ios.yml   云端构建未签名 ipa
```
