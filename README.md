<div align="center">

<img src="docs/images/hero.webp" alt="TrackFerry：掌控喇叭的神" width="100%">

<br>

[![Release](https://img.shields.io/github/v/release/madrays/trackferry?style=for-the-badge&logo=github&label=Release&labelColor=142c38&color=f2a98f)](https://github.com/madrays/trackferry/releases)
[![Stars](https://img.shields.io/github/stars/madrays/trackferry?style=for-the-badge&logo=github&label=Stars&labelColor=142c38&color=f8c27e)](https://github.com/madrays/trackferry/stargazers)
[![Docker Pulls](https://img.shields.io/docker/pulls/madrays/trackferry?style=for-the-badge&logo=docker&logoColor=white&label=Pulls&labelColor=142c38&color=8fd3d6)](https://hub.docker.com/r/madrays/trackferry)
[![License](https://img.shields.io/badge/License-MIT-b7e4c7?style=for-the-badge&labelColor=142c38)](LICENSE)

<img src="https://img.shields.io/badge/amd64_%7C_arm64_%7C_armv7-142c38?style=flat-square&logo=linux&logoColor=white" alt="amd64、arm64 与 armv7">
<img src="https://img.shields.io/badge/Go-142c38?style=flat-square&logo=go" alt="Go">
<img src="https://img.shields.io/badge/React-142c38?style=flat-square&logo=react" alt="React">
<img src="https://img.shields.io/badge/Android_TV-142c38?style=flat-square&logo=android&logoColor=b7e4c7" alt="Android TV">
<img src="https://img.shields.io/badge/SQLite-142c38?style=flat-square&logo=sqlite&logoColor=8fd3d6" alt="SQLite">

<br><br>

<a href="#快速开始"><img src="docs/images/tab-start.svg" alt="快速开始" height="44"></a>
<a href="#功能"><img src="docs/images/tab-features.svg" alt="功能" height="44"></a>
<a href="#界面"><img src="docs/images/tab-screens.svg" alt="界面" height="44"></a>
<a href="#文档"><img src="docs/images/tab-docs.svg" alt="文档" height="44"></a>
<a href="https://github.com/madrays/trackferry"><img src="docs/images/tab-star.svg" alt="点个星标" height="44"></a>

</div>

<br>

<p align="center">家里会出声的东西，从今天起听同一个人的。</p>

<br>

TrackFerry 住在你的 NAS 里。小爱音箱、电视、DLNA 功放、Chromecast，还有你手里这台手机，只要能出声，它就能让那里响起你想听的那首歌。

歌先从自己的地盘找：飞牛音乐、Navidrome、Jellyfin、Emby，或者一个普通的音乐文件夹，想开几家开几家，同一首歌只算一首。找不到，再问你的 Subsonic 服务器，然后去酷我、酷狗、咪咕、网易云要免费完整版。都没有，才把话筒还给小爱。

不知道听什么？四家平台的榜单摆在那，曲库里有的会标出来；网易云上攒的歌单也能整张搬过来。

歌还会跟着你走。厨房音箱上放到一半，坐到沙发上在“切换到”里点一下电视，它就从刚才那一秒接着唱；出门前再接回手机，后面排着的歌一首不丢。一首歌，在家里每一只喇叭之间接力。

你只管开口，或者点一下。

## 全能力拓扑

<img src="docs/images/topology.svg" alt="全能力拓扑：四种发号施令的方式，四处歌源（曲库服务器、音乐文件夹、榜单与歌单、在线找歌），五类出声设备，都经过 NAS 上的 TrackFerry" width="100%">

三端各司其职：

- **服务端**：NAS 上一个 Docker 容器，是大脑。听小爱的对话、找歌、推流、记账，网页关了它照样干活。
- **网页**：手机、平板、电脑打开就能用，装到主屏就是一个应用。遥控所有喇叭，也能自己出声。
- **电视端**：Android TV 应用。大屏点歌、看歌词，自己就是一只喇叭，也能被手机遥控、和手机互相接力。

## 一句话，三秒钟

<img src="docs/images/desk-flow.webp" alt="流转：一句“放一首成都”经过曲库、四个在线源，最终在客厅音箱出声" width="100%">

对客厅的小爱说“放一首成都”。

曲库里没有。四家在线源同时问，网易云先给出完整版。TrackFerry 先让小爱安静，再把歌推给音箱，等音箱真的取了流、报了在播，最后把音量还回去。从听到这句话到第一声出来，3.1 秒。

这一路经过了谁、为什么选这首、每一步花了多久，都画在“流转”页上，事后还能回放。小爱嘴快想抢在前奏前面说“好的”？有三种压法，按音箱选。

## 功能

<img src="docs/images/hero.svg" alt="小爱点歌，曲库优先" width="100%">

<table>
<tr>
<td width="33%" valign="top"><h3>🗣️ 开口点歌</h3>歌名、歌手、专辑、歌单、收藏都能点，“放热歌榜”“放我网易云喜欢的歌”也行。“换成林屿的版本”“收藏这首”接得住，听错一个字会按曲库纠正。</td>
<td width="33%" valign="top"><h3>🎵 几家曲库，一个曲库</h3>飞牛音乐、Navidrome、Jellyfin、Emby、音乐文件夹可以同时开，在「来源顺序」里排先后。同一首歌只显示一份，放排前面的；那家连不上，自动换下一家。</td>
<td width="33%" valign="top"><h3>🌊 在线补歌</h3>曲库没有的，先问你加的 Subsonic 服务器，再从酷我、酷狗、咪咕、网易云找免费完整版；登录自己的网易云，会员能听的也能放。每个来源单独开关。</td>
</tr>
<tr>
<td valign="top"><h3>🏆 榜单</h3>网易云、酷我、酷狗、QQ 音乐各四张，每张前 100 首。曲库有的会标出来，能只放曲库有的，能存成歌单。电视上也有。</td>
<td valign="top"><h3>☁️ 网易云歌单</h3>贴分享链接，或从登录的账号里挑，“我喜欢的音乐”也行，每天自动同步。曲库没有的歌进缺歌清单，能导出表格，补进曲库后自己消失。</td>
<td valign="top"><h3>❤️ 收藏和歌单</h3>新装的存在 TrackFerry 自己这里，在线找来的歌也能收藏、加歌单；曲库还没有的先记歌名，补上了自动对上。以前连着飞牛等曲库服务器的，照旧存在服务器上。</td>
</tr>
<tr>
<td valign="top"><h3>📡 投放</h3>DLNA 和 Chromecast 设备直接出现在“切换到”里，由服务器驱动。设备掉线自动重连，被别的应用占着不硬抢。</td>
<td valign="top"><h3>📺 电视端</h3>同一局域网里自动找到 NAS，输入配对码就连上。曲库、搜索、榜单、歌词都在大屏上，声音从电视出。</td>
<td valign="top"><h3>🔀 接力</h3>正在放的歌，从音箱推到电视，从电视接回手机，接着刚才的位置放，后面排着的歌一首不丢。</td>
</tr>
<tr>
<td valign="top"><h3>🎚️ 真实音质</h3>“此刻”页标的是实际取到的格式和码率，不是猜的。点一下看同一首歌的其他版本，从当前进度换过去。音箱放不了无损，可以先在 NAS 上转成 MP3。</td>
<td valign="top"><h3>🔁 连续播放</h3>专辑、歌手、收藏、歌单、榜单整张放；点一首就随机接下去。随机、顺序、单曲循环任选，能设最长时间。想听的排到“下一首放”，不打断正在放的。</td>
<td valign="top"><h3>🤫 压住小爱</h3>普通、加强、等她说完，三种方式按音箱选。小爱负责听，TrackFerry 负责放；听歌时和她聊两句，聊完从断点接着唱。</td>
</tr>
<tr>
<td valign="top"><h3>🔊 多台音箱</h3>每台各放各的，分别设为不接入、观察或接管。观察只记录会放什么，不出声，适合先试再交权。</td>
<td valign="top"><h3>🧹 缓存与空间</h3>线上歌、转码的 MP3、封面共用一个上限，默认 4 GB，满了先删最久没用的。放在哪、盘还剩多少、各占多少一眼看清，能分类清空。</td>
<td valign="top"><h3>🔔 事件推送</h3>放了一首歌、有歌放不了、音箱上的一句话、歌单刷新了，签好名 POST 到你给的地址，送不到再试 3 次。</td>
</tr>
<tr>
<td valign="top"><h3>🏠 Home Assistant</h3>每只音箱都是一个媒体播放器，状态实时推送，歌词、队列和控制都能接进自动化。</td>
<td valign="top"><h3>🤖 AI 问答（实验性）</h3>对小爱说口令进入，接上自己的大模型问问题，回答用选好的声音播报。哼不出歌名？说一句歌词或描述一下，它帮你猜是哪首。</td>
<td valign="top"><h3>⬆️ 一键更新</h3>设置页点一下就升级。更新包验签，新版本起不来自动退回旧版本。</td>
</tr>
</table>

## 界面

### 📱 手机：口袋里的总控台

<p align="center">
  <img src="docs/images/m-home.webp" alt="此刻：歌词与真实音质" width="24%">
  <img src="docs/images/m-search.webp" alt="搜索" width="24%">
  <img src="docs/images/m-library.webp" alt="曲库" width="24%">
  <img src="docs/images/m-speakers.webp" alt="音箱" width="24%">
</p>

<p align="center">
  <img src="docs/images/m-flow.webp" alt="流转" width="24%">
  <img src="docs/images/m-tv.webp" alt="电视和投放" width="24%">
  <img src="docs/images/m-settings.webp" alt="设置" width="24%">
  <img src="docs/images/m-versions.webp" alt="换个版本" width="24%">
</p>

- **此刻**：歌词跟着唱，切歌、拖进度、调音量、换播放方式、收藏、加歌单、换一只喇叭，都在一屏里
- **搜索**：曲库和在线源一起搜，在线结果也按歌手、专辑分好组，点一下就放，也能排到下一首
- **曲库**：几家曲库合成一份，收藏、歌单、专辑、歌手、随手翻到的，每一处都能整张、整单连播；网易云歌单也在“歌单”里
- **榜单**：四家平台的榜单，曲库有的会标出来，每首写明是曲库有、在线能放还是按歌名找
- **音箱**：每台的模式、音量、队列和压住小爱的方式，一眼看完
- **电视和投放**：配对电视，开关 DLNA 和 Chromecast；也能用浏览器自带的 AirPlay 或 Cast 把这台手机的声音送出去
- **整页跟着封面变色**，底栏是会折射的液态玻璃。好看不算功能，但确实好看

### 🖥️ 电脑：同一套，更宽

| 此刻 | 曲库 |
| :---: | :---: |
| ![此刻](docs/images/desk-home.webp) | ![曲库](docs/images/desk-library.webp) |

### 📺 电视：大屏也归它管

| 首页 | 正在播放 |
| :---: | :---: |
| ![电视首页](docs/images/tv-home.webp) | ![电视正在播放](docs/images/tv-player.webp) |

网页「设置 → 关于」里按服务器自己的版本给了三个链接：安卓手机、电视盒子、飞牛应用包。
也可以去 [Releases](https://github.com/madrays/trackferry/releases) 找同名文件——64 位盒子用
`trackferry-tv-<版本>-android-arm64-v8a.apk`，32 位用 `...-armeabi-v7a.apk`（拿不准就用 32 位的，
64 位盒子也能装），之后可以在设置页一键更新。说明见 [docs/android-tv.md](docs/android-tv.md)。

<sub>截图全部使用演示数据：歌是生成的，乐队是虚构的，音箱是模拟的。</sub>

## 快速开始

准备一台 NAS（amd64 或 arm64；32 位 armv7 也有镜像，但还没在实机上测过），以及同一局域网内的小爱音箱。没有小爱也能用，只当电视和投放的总控。

两种装法，选一个：

- **Docker**（下面这段）：任何有 Docker 的 NAS 都能用。
- **飞牛应用包**：fnOS 用户按 CPU 装 `trackferry-<版本>-fnos-x86.fpk` 或 `-fnos-arm.fpk`，在应用中心里点装，不需要 Docker、不用写配置。
  装完打开桌面图标，**初始化码直接显示在页面上**。详见 [fnos-app/README.md](fnos-app/README.md)。

**1. 下载部署文件**

```sh
mkdir -p trackferry && cd trackferry && curl -fLO https://raw.githubusercontent.com/madrays/trackferry/main/compose.yaml
```

**2. 看一眼配置**

`compose.yaml` 里可能要改的只有三处：

- **端口**：默认 18561，电视端自动用 18562；
- **音乐文件夹**：只读挂一个文件夹当曲库（挂上后在「设置 → 曲库 → 音乐文件夹」打开，能和飞牛音乐、Navidrome、Jellyfin、Emby 同时开；只有 Docker 部署能用）；
- **在线歌的缓存**：默认放在 `data/cache`。线上歌、转码的 MP3、封面共用一个上限，默认 4 GB，满了先删最久没用的，在「设置 → 缓存与空间」里调或分类清空。想把线上歌放到别的盘就挂一个 `/cache`。

音箱的取歌地址**不在这里配**——登录网页后，页面会拿你此刻的访问地址自动填好，
之后在「设置 → 音箱取歌地址」里随时能改，改完立刻生效。

> 老版本升级上来的 `compose.yaml` 里如果还留着 `TRACKFERRY_URL`，不删也能用：
> 它只作为全新部署的初始值，页面里设过的值优先。

想用音乐文件夹的话，顺手把 `volumes` 里音乐文件夹那一行的 `#` 去掉，改成自己的路径，末尾的 `:ro` 保留；起来后在「设置 → 曲库 → 音乐文件夹」把开关打开：

```yaml
- /vol1/1000/Music:/music:ro
```

> [!WARNING]
> **音箱放 FLAC 不出声？** L05B、L05C、LX05、L16A 等型号放不了无损，TrackFerry 默认先把无损歌转成 320k MP3 再给它们（你的能放无损就在音箱页关掉“无损转 MP3”）。飞牛音乐里的歌由飞牛转，默认镜像就行（48 kHz 的歌结尾会少最多 2 秒左右）。音乐文件夹里的歌要 ffmpeg：把 `compose.yaml` 里的 `image` 改成 **`madrays/trackferry:ffmpeg`**。别的型号不出声，装了 ffmpeg 后在“音箱”页点开那台音箱，打开 **“无损转 MP3”**。
>
> ffmpeg 的代价：每首歌第一次要等几秒（ARM 小盒子可能十几秒）、转码时占一个 CPU 核、MP3 有损；这个镜像约 220 MB，不能在设置页一键更新。详见[无损转 MP3](docs/configuration.md#无损转-mp3)。

**3. 启动**

```sh
docker compose up -d
```

**4. 拿到初始化码**

码在容器启动日志里，单独一个框，`docker compose logs trackferry` 就能看到。
也可以用命令再看一次：

```sh
docker exec trackferry /trackferry setup-code
```

**5. 完成设置**

打开 `http://<NAS 地址>:18561`，填初始化码，设管理密码，然后：

- 在「设置 → 曲库」连上飞牛音乐、Navidrome、Jellyfin、Emby，或打开音乐文件夹，想开几家开几家；开了不止一家，在「来源顺序」里排先后；
- 有小爱就登录小米账号（没有可以跳过），先把音箱设为“观察”，看过流转觉得靠谱，再改成“接管”。

**6. 装到手机，全家一起用**

iPhone 用 Safari 打开，分享 → 添加到主屏幕。

安卓还有另一个选择：装 [android-app](android-app/README.md) 那个 APK——独立的应用、没有地址栏，
后台播放靠前台服务保活，比浏览器更稳。两种方式的取舍见[装到手机或电脑桌面](docs/usage.md#装到手机或电脑桌面)。

家里每个人用同一个管理密码登录。每台设备会自动起个名字，在“更多 → 这台设备”里改成“客厅 iPad”这样好认的，往音箱送歌时会写上是谁点的。见[家里多人一起用](docs/usage.md#家里多人一起用)。

**7. 电视和投放（可选）**

- **电视：** 在 [Releases](https://github.com/madrays/trackferry/releases) 下载电视应用装到盒子上，打开后选这台 NAS，在网页“更多 → 电视和投放 → 配对电视”里输入屏幕上的配对码。
- **投放：** 同一个页面里打开局域网里的 DLNA / Chromecast 设备，它就出现在“切换到”里。

> [!IMPORTANT]
> 接管前，先让 xiaomusic 等程序退出对这台音箱的控制。一只喇叭只能有一个神。

> [!TIP]
> 管理页打不开或音箱不出声，多半是防火墙没放行 TCP 18561。用电视端还要放行 18562/TCP 和 5353/UDP，投放到 DLNA 还要放行 1900/UDP。见[部署教程](docs/deployment.md#第四步放行端口)。

<details>
<summary><b>更新</b></summary>

两种装法，更新方式不一样。

**Docker 部署**

“设置 → 关于”会提示新版本，点“更新”即可——它把新程序下载到 `data/update`，下次启动时接管，
镜像本身不动，起不来会自动退回旧版本。用的是 `ffmpeg` 镜像时没有这个按钮，用下面的命令更新。

也可以用命令：先备份 `data`，再在 `compose.yaml` 所在目录执行：

```sh
docker compose pull && docker compose up -d
```

**飞牛应用包（fnOS）**

在应用中心里更新，和别的应用一样：有新版时应用中心会提示，点更新即可。

这种装法**照样会检查新版本**：“设置 → 关于”里会告诉你有没有新版，但不给安装按钮，
而是让你去应用中心点更新——程序装在 `app/server/` 下，由应用中心管；
让它自己换版本会出现“应用中心显示 1.14、实际在跑 1.15 残留二进制”的错位。

- 升级走应用中心；
- 数据（管理密码、曲库索引、音箱设置、缓存）都保留，位置不变；
- 缓存目录如果放在你自己授权的目录里，升级也不会动它。

</details>

<details>
<summary><b>从源码构建</b></summary>

```sh
git clone https://github.com/madrays/trackferry.git && cd trackferry
```

修改 `compose.yaml` 后执行：

```sh
docker compose -f compose.yaml -f compose.build.yaml up -d --build
```

</details>

## 文档

| 使用 | 了解与参与 |
| --- | --- |
| 🚀 [部署教程](docs/deployment.md) | 🧭 [架构](docs/architecture.md) |
| 🗣️ [使用说明](docs/usage.md) | 🔌 [接口](docs/api.md) |
| 📱 [装到手机](docs/usage.md#装到手机或电脑桌面) | 🎧 [音箱的三种模式](docs/usage.md#音箱的三种模式) |
| 📺 [电视端](docs/android-tv.md) | 🔁 [连续播放](docs/usage.md#连续播放) |
| 📲 [安卓应用](android-app/README.md) | 🐟 [飞牛应用包](fnos-app/README.md) |
| 🏠 [接入 Home Assistant](docs/homeassistant.md) | 🤝 [参与贡献](CONTRIBUTING.md) |
| ⚙️ [配置](docs/configuration.md) | 📝 [更新记录](CHANGELOG.md) |
| 🩺 [问题排查](docs/troubleshooting.md) | 💛 [致谢](docs/credits.md) |
| 🔐 [隐私与安全](docs/security.md) | 🔔 [事件推送](docs/api.md#事件推送) |
| 🎵 [曲库从哪来](docs/usage.md#曲库从哪来) | 🤖 [AI 问答（实验性）](docs/usage.md#ai-问答实验性) |
| 🏆 [榜单和网易云歌单](docs/usage.md#榜单和网易云歌单) | ❤️ [收藏和歌单](docs/usage.md#收藏和歌单) |

## 参与

问题和建议请提 [Issue](https://github.com/madrays/trackferry/issues)，改代码前看一下[贡献说明](CONTRIBUTING.md)。

<img src="docs/images/community.webp" alt="掌控喇叭的神：QQ 交流群 126231567，WX 支持码" width="100%">

想聊用法、交流折腾心得，扫左边进 QQ 交流群（群号 126231567）；觉得好用想请作者喝一杯，扫右边微信支持码，V50 随缘，音量随你。设置页“关于”里也有这两个码。

<div align="center">

喜欢 TrackFerry 的话，点个 ⭐ 吧。

<a href="https://star-history.com/#madrays/trackferry&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=madrays/trackferry&type=Date&theme=dark">
    <img src="https://api.star-history.com/svg?repos=madrays/trackferry&type=Date" alt="星标趋势" width="720">
  </picture>
</a>

</div>

## 致谢与许可

感谢 [xiaomusic](https://github.com/hanxi/xiaomusic)、[fnmusic-miot](https://github.com/le5inioo/fnmusic-miot)、[songloft-plugin-miot](https://github.com/songloft-org/songloft-plugin-miot)、[fnos_music_ext](https://github.com/javycoder/fnos_music_ext) 和 [musicdl](https://github.com/CharlesPikachu/musicdl)。

TrackFerry 以 [MIT](LICENSE) 许可开源。
