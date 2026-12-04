# 接口

管理页使用的 JSON 接口，也可以给脚本用。接口可能随版本调整。

## 鉴权

- 浏览器：登录后的会话 Cookie，写操作加请求头 `X-Requested-With: trackferry`。
- 脚本：`Authorization: Bearer <data/private/admin_token 的内容>`。

错误返回 `{"error": "代号", "message": "给人看的说明"}`。

## 无需登录

| 接口 | 说明 |
| --- | --- |
| `GET /healthz/live` | 进程在运行 |
| `GET /healthz/ready` | 数据库与目录可用，含版本 |
| `GET /api/session` | 登录状态与版本 |
| `POST /api/setup` · `/api/login` · `/api/logout` | 初始化、登录、退出。登录可带 `remember`：`true` 180 天，`false` 随浏览器关闭失效（最长 12 小时），不写 30 天 |
| `GET /stream/<令牌>` | 音箱取歌 |

## 点歌与音箱

| 接口 | 说明 |
| --- | --- |
| `GET /api/commands?limit=&before=` | 点歌记录 |
| `PATCH /api/commands/{id}` | 标注小爱当时的反应 |
| `POST /api/route/try` `{"text":"播放晴天"}` | 试一句，不出声 |
| `GET /api/intent` · `POST /api/intent` | 说法示例；解释一句话 |
| `GET /api/devices` · `POST /api/devices/sync` · `PATCH /api/devices/{id}` | 音箱列表、同步、改模式、别名，或压住小爱的方式 `{"hush":"normal\|strong\|wait"}` |
| `POST /api/devices/{id}/takeover-test` | 接管测试，会出声 |
| `GET·POST /api/devices/{id}/control` | 播放状态与音量；控制：`{"action":"play\|pause\|stop\|next\|previous\|wake"}`、`{"action":"volume","volume":35}`、`{"action":"seek","position":毫秒,"run_id":播放记录ID}` 或 `{"action":"mode","mode":"loop\|shuffle\|one"}`。`run_id` 可选，控制端应传当前记录 ID；换歌后该定位返回 409。成功返回 204；播放中的定位要等音箱回读，暂停中的定位留到恢复播放时生效 |
| `GET·POST /api/devices/{id}/queue` | 播放列表；点一首放、移出 |
| `POST /api/devices/{id}/play` | `source` 支持 `favorites`、`playlist`、`artist`、`album`、`picks`、`track`、`online`、`songs`。`songs` 是一串在线歌按给的顺序放（搜索在线源时按歌手、按专辑分出的一组）：`songs` 为 `[{key,title,artist}]`（最多 300 首），`list` 是列表名，`start` 是从第几首（0 起）开始，放完从头循环，不接随机。`id` 为歌单、专辑或线上歌曲，`name` 为歌手，`track_ids` 为本次“随手翻到的”列表（最多 12 首）。列表可用 `track_id` 指定从哪首开始，`track` 用 `track_id` 指定单曲。单曲可用 `next: true` 排到下一首，曲库歌曲也可用 `last: true` 放到队尾。成功时若接替了另一台设备点的歌，返回里带 `took`（那台设备的名字）；队列里的 `by` 是点这首的设备名。 |
| `GET·PUT /api/playing` `{"single":true,"pool":"library","hours":3}` | 连续播放的设置：`single` 点的歌放完是否随机接上，`pool` 为 `library` 或 `favorites`，`hours` 为 0 不限；没写的不变 |
| `GET·PUT /api/listening` | 听歌识别：要不要读音箱的对话、多久读一次、没人说话时放慢、睡眠时段等，见[听歌识别](usage.md#听歌识别)；没写的不变 |
| `GET·POST /api/devices/{id}/handoff` · `POST /api/devices/{id}/handoff/pause` | 音箱和电视、本机之间接力：取这台音箱现在的列表和进度；把列表接到这台音箱；接过去后暂停原来那次播放 |
| `GET /api/takeover/runs?limit=` | 接管经过 |
| `GET /api/observer` | 监听状态 |
| `GET /api/live` | 实时事件（SSE）：`hello` 全量，`flow` 一条点歌的变化（从网页送来的带 `by`，点歌设备的名字），`pulse` 一次监听 |

## 曲库与音源

| 接口 | 说明 |
| --- | --- |
| `GET /api/library` · `POST /api/library/scan` | 状态，含自动同步间隔 `every_minutes`；同步 |
| `POST /api/library/forget-empty` | 音乐文件夹读出来是空的时（多半是挂载掉了），马上清掉它原来的歌，不等自动处理 |
| `PUT /api/library/every` `{"minutes":360}` | 自动同步间隔，分钟：0（关）、5、15、30、60、180、360、720、1440 |
| `PUT /api/library/sources` `{"server":{"kind":"navidrome","on":true}}` · `{"folder":true}` · `{"order":["jellyfin","files"]}` | 曲库来源开关，可以同时开几个；`kind` 为 `feiniu`、`navidrome`、`jellyfin`、`emby`。`order` 排先后（`files` 是音乐文件夹），必须正好是开着的那几个：同一首歌几处都有时显示排在前面的那份，它连不上就换下一份。`GET /api/library` 的 `use.order` 是现在的顺序；同步报告开着几个来源时 `source` 为 `many`，各家的明细在 `parts` |
| `GET /api/library/servers` | Navidrome、Jellyfin、Emby 的连接状态（不含令牌）和曲库来源 |
| `POST /api/library/servers/{kind}` `{"url":"","user":"","password":""}` | 连接并设为曲库；Jellyfin、Emby 可以给 `key`（API 密钥）代替 `password`，此时 `user` 可空。回 `report` 逐步说明 |
| `DELETE /api/library/servers/{kind}` | 断开，删除保存的令牌，这家的歌从曲库清掉 |
| `GET /api/here` · `GET /api/here/audio?track=\|online=` | 在浏览器里放：要放的列表（`source=random` 是随机的 30 首）；音频，`index=1` 时 FLAC 装进带索引的 MP4，不重新编码，给跳不准 FLAC 的浏览器 |
| `GET /api/library/search?q=` · `/shelf` · `/albums/{id}` · `/artist` | 搜索与浏览 |
| `GET /api/library/favorites` · `/playlists` · `/playlists/{guid}` | 收藏、歌单、歌单里的歌。开着几家服务器时收藏和歌单是各家合起来的；排第一以外那家的歌单 id 写成 `kind~id`，`from` 是它来自哪家 |
| `GET /api/library/online?q=` | 搜在线源 |
| `GET /api/online/lyrics?key=` | 在线歌的歌词，先问它自己的平台，再找曲库和别的平台 |
| `GET /api/tech?track=\|online=` · `GET /api/versions?title=&artist=` | 一首歌的格式、码率、音质档位；同一首歌在曲库和各平台的版本，供“换个版本” |
| `GET /api/cover/find?title=&artist=&album=` | 没封面的歌按歌名找一张，回图片地址，找不到 404 |
| `GET·PUT /api/library/tracks/{id}/lyrics` | 歌词，`offset_ms` 为正表示提前；PUT `{"offset_ms":500}` 记下偏移 |
| `GET /api/library/missing` · `/api/library/missing.csv` | 缺歌清单，不含已补上和移除的；导出同一份 |
| `POST /api/library/missing/dismiss` `{"title":"","artist":"","back":false}` | 从缺歌清单移除；`back` 为撤销 |
| `POST /api/library/playlists/{guid}/tracks` | 把曲库的歌加入曲库服务器上的歌单（本地歌单用 `/api/lists/{id}/items`） |
| `GET /api/cache` · `PUT` `{"limit_mb": 4096}` 或 `{"on": false}` · `DELETE` | 线上歌曲缓存：是否在存 `on`、用量、真实目录 `folder`、是否挂了缓存盘 `mounted`、挂了却写不进去的原因 `fallback`、所在盘的剩余与总量、最近一次存或没存的结果 `last`。`PUT` 改的是所有缓存共用的总上限（512 到 102400 MB，`-1` 为不限）或线上歌存不存（关掉会清空已存的）；`DELETE` 清空 |
| `GET /api/storage` · `DELETE /api/storage/{kind}` | 数据目录里各类东西各占多少：线上歌（同上）、`mp3` 转码、`covers` 线上封面、`thumbs` 曲库小封面、`db` 数据库，带路径和文件数；数据目录所在盘的剩余与总量；共用的总上限 `limit_mb` 和缓存一共占了多少 `used_bytes`（不含数据库）。`DELETE` 清空一类（`songs` 或上面除 `db` 以外的），下次用到时再生成 |
| `GET·PUT /api/library/tracks/{id}/favorite` | 收藏 |
| `GET·PUT /api/library/online/favorite` `{"key":"","on":true}` | 收藏在线歌，只在收藏存在本地时可用 |
| `PUT /api/library/fill` `{"on":true}` | 给曲库里没有封面、歌词的歌去线上补 |
| `GET /api/cover/{id}` | 封面 |
| `PATCH /api/sources/{name}` `{"enabled":false}` | 音源开关，`name` 为 `kuwo`、`kugou`、`migu`、`netease`，或 Subsonic 服务器的 `subsonic-<id>` |
| `PUT /api/sources/quality` `{"quality":"standard\|high"}` | 线上歌的音质 |
| `GET /api/sources/subsonic` · `POST /api/sources/subsonic/try` · `POST /api/sources/subsonic` · `PUT·DELETE /api/sources/subsonic/{id}` | 找歌用的 Subsonic 服务器：列表与各自状态；按表单试连不保存；新加；改、删。表单 `{"name":"","url":"","user":"","password":""}`，改的时候密码留空表示不变 |
| `PUT /api/sources/subsonic/{id}/keep` `{"keep":true}` | 这台服务器上听过的歌要不要存到本机 |
| `GET /api/comments?title=&artist=\|online=&tab=&offset=` · `GET·PUT /api/comments/settings` `{"on":true,"covers":true}` | 一首歌的网易云热评，一页；热评开关，`covers` 为翻唱的歌找原唱的热评 |
| `GET / POST / DELETE /api/sources/netease/account` | 网易云登录状态 / 用浏览器的 MUSIC_U 登录（`cookie`）/ 退出 |
| `POST / GET / DELETE /api/sources/netease/qr` | 取二维码内容 / 查扫码进度（waiting、scanned、expired、done）/ 取消 |
| `GET·POST·DELETE /api/feiniu` · `GET /api/feiniu/discover` | 飞牛音乐登录与查找 |

## 列表与榜单

列表的 id：本地歌单 `local:<n>`，网易云歌单的副本 `mirror:<n>`，榜单 `chart:<平台>:<榜>`，收藏 `favorites`。曲库服务器上的歌单用它自己的 id。网易云歌单和榜单只读，改它们会返回 409 `read_only`。

| 接口 | 说明 |
| --- | --- |
| `GET /api/lists` · `PUT /api/lists/home` `{"home":"local\|server"}` · `POST /api/lists/copy-feiniu` | 收藏和歌单存在哪、各有几个；改存的位置；从曲库服务器一次性复制过来 |
| `POST /api/lists` `{"name":""}` · `PATCH /api/lists/{id}` `{"name":""}` · `DELETE /api/lists/{id}` | 新建、改名、删除。删网易云歌单就是不再同步，网易云那边不动 |
| `POST /api/lists/{id}/items` `{"songs":[{"track_id":1}\|{"key":"在线歌"}\|{"title":"","artist":""}]}` · `DELETE /api/lists/{id}/items` `{"ref":""}` | 加歌、删一首（也可以给 `title`、`artist`） |
| `GET /api/lists/{id}` | 一张列表现在的样子：`list`；`entries` 每首带 `state`（`library`、`online`、`missing`），按歌名找的带 `by_name`；`tracks` 是曲库里有的；`summary` 是三种各几首 |
| `GET /api/lists/{id}/missing.csv` | 这张列表里曲库没有的歌 |
| `POST /api/lists/import` `{"name":"","items":[{"title":"","artist":""}]}` | 一次建好一张本地歌单，最多 2000 首，多的截掉（返回里的 `cut`）。曲库里有的记成曲库的歌，没有的只记歌名，以后曲库补上了自动对上 |
| `GET /api/lists/netease` | 同步过来的网易云歌单，和有没有连网易云账号 `linked` |
| `GET /api/lists/netease/mine` | 已连账号里的歌单；同步过的带 `followed`（这里的 id） |
| `POST /api/lists/netease` `{"link":"分享链接或 id"}` · `{"liked":true}` | 同步一张网易云歌单，或者账号的「我喜欢的音乐」。只从网易云往这边拉，每天刷新一次；刷新失败时保留原来的，`sync_error` 写明原因 |
| `POST /api/lists/{id}/sync` | 马上刷新一张网易云歌单 |
| `GET /api/charts` | 有哪些榜单，按平台分；`plays` 为 `false` 的平台（QQ）放不了自己的歌，按歌名去别处找 |
| `GET /api/charts/{platform}` | 一个平台的全部榜单，每张带 `summary`；榜单读一次管半小时 |
| `POST /api/charts/{platform}/{key}/save` `{"name":""}` | 把榜单现在的样子存成一张本地歌单，名字可不填 |

## 事件推送

| 接口 | 说明 |
| --- | --- |
| `GET /api/hooks` | 地址（含密钥）、能选的事件、最近 20 次推送的结果 |
| `POST /api/hooks` `{"url":"","events":["song.played"],"on":true}` · `PUT /api/hooks/{id}` | 加一个地址（自动生成密钥），或者改；最多 10 个 |
| `DELETE /api/hooks/{id}` · `POST /api/hooks/{id}/secret` · `POST /api/hooks/{id}/try` | 删掉、换新密钥、马上发一条 `test` |

每个事件是一个 POST，请求体是 JSON：`{"event":"song.played","at":"RFC 3339 时间","data":{…}}`。请求头 `X-TrackFerry-Event` 是事件名；`X-TrackFerry-Signature` 是 `sha256=` 加上用这个地址的密钥对整个请求体算的 HMAC-SHA256（十六进制）。

| 事件 | `data` |
| --- | --- |
| `song.played` | `device`、`title`、`artist`、`album`、`source`（哪家）、`from`（`library` 曲库、`server` Subsonic 服务器、`online` 在线）、`list`（放的是哪张列表，单曲为空） |
| `song.missing` | `title`、`artist`；列表里遇到的带 `list`，点歌没找到的带 `said`、`device`、`reason` |
| `command` | `device`、`said`（听成什么）、`intent`（理解成什么）、`decision`、`reason`（怎么处理的）、`title`、`artist`、`source`、`list`、`note` |
| `list.synced` | `id`、`list`、`source`、`total`、`library`、`online`、`missing` |

回 2xx 算送到；没送到就在 2 秒、10 秒、30 秒后各再试一次，还不行就丢掉。推送在后台排队，不影响点歌；不带音频地址，也不带任何登录信息。

## AI 问答（实验性）

见[AI 问答](usage.md#ai-问答实验性)。密钥只写不读，返回里只有 `has_key`。

| 接口 | 说明 |
| --- | --- |
| `GET·PUT /api/ai-mode` | 现在的配置和状态；保存配置 |
| `POST /api/ai-mode/models` · `/test` · `/preview` · `/music/preview` | 列出接口上的模型；问一句试试；试听声音；试一下“找歌与点歌” |
| `GET /api/ai-mode/history` · `/history/{id}` | 最近几轮的运行记录，只在内存里 |
| `DELETE /api/ai-mode/session/{id}` | 结束一台音箱上正在进行的问答 |

## 电视遥控与投放

| 接口 | 说明 |
| --- | --- |
| `GET /api/tv/devices` · `POST` · `PUT·DELETE /api/tv/devices/{id}` | 已配对和等待配对的电视；确认配对 `{"code":"电视上的六位码"}`；改名、撤销 |
| `GET /api/tv/outputs` · `/api/tv/outputs/{id}/snapshot` | 在线的电视和它们在放什么；一台电视现在的列表和进度 |
| `POST /api/tv/outputs/{id}/commands` · `GET·DELETE /api/tv/outputs/{id}/commands/{command}` | 给电视发一条播放或控制指令，返回 202 和指令编号；查它的结果、取消 |
| `GET /api/cast` · `POST /api/cast/scan` · `PUT /api/cast/{id}` `{"on":true}` | 局域网里找到的 DLNA、Chromecast 设备；重新搜索；打开或关掉一台 |

## Android TV

Android TV 使用独立的 HTTPS 端口（默认 `18562`）。`/api/tv/v1/info` 用于发现后的探测，`POST /api/tv/v1/pair`、`/pair/status` 和 `/pair/cancel` 用于配对。`/api/tv/v1/shelf`、`/search`、`/playlists`、`/queue`、`/cover/{id}`、`/cover/find?title=&artist=&album=`（没封面的歌按歌名找，直接回图片，找不到回 404）、`/sources`（在线平台和自己加的音乐服务器的名字）、`/lyrics/{id}`、`/audio?track=`，以及和网页同一份的 `/online`（搜在线源）、`/online-lyrics`、`/tech`、`/versions`、`/comments`，只接受 TV 设备凭据。手机遥控电视时，电视用 `POST /api/tv/v1/sync` 定时报告播放状态并取回待办指令，`GET /pending?command=` 查一条指令是否还在等，`POST /resolve` 把队列里的条目换成歌曲信息。管理员从 Web 端的 `/api/tv/devices` 查看或确认配对，经 `/api/tv/devices/{id}` 撤销。

已配对设备可通过 `GET /api/tv/v1/tracks/{id}/favorite` 查收藏状态，通过同一路径的 `PUT` 设置 `{"on":true}` 或 `{"on":false}`，并用 `POST /api/tv/v1/playlists/{guid}/tracks` 把 `{"track_id":123}` 加入现有歌单。加入成功后返回 `changed`，歌曲已在歌单中时返回 `false`。

榜单和网页同一份：`GET /api/tv/v1/charts` 列出平台和榜单，`GET /api/tv/v1/charts/{platform}` 给每张榜的 `summary`（曲库有几首），`GET /api/tv/v1/charts/{platform}/{key}` 给整张榜。每首带 `state`（`library`、`online`、`missing`）：曲库的歌带 `track`（和 `/queue` 里的歌同样的字段，不带文件路径），在线能放的带 `key` 和 `source`，按歌名去找的带 `by_name`。`POST /api/tv/v1/charts/{platform}/{key}/save` 用 `{"name":""}` 把榜单存成歌单。

`GET /api/tv/v1/queue?source=random` 返回随机的 30 首，电视点播单曲后用它接着放。`/lyrics/{id}` 带上这首歌的 `offset_ms`，`PUT /api/tv/v1/lyrics/{id}/offset` 用 `{"offset_ms":300}` 改它，范围是 ±60000，正数让歌词提前。这个值和网页共用。

`GET /api/tv/v1/app?abi=armeabi-v7a|arm64-v8a` 说明和服务器同版本的电视应用：`version`、`phase`（空、`download`、`ready`、`failed`）、进度 `done`/`total`、就绪后的 `size` 和 `sha256`，失败时的 `error`。`POST` 同一路径让服务器从 Release 取包并核对签名。就绪后 `GET /api/tv/v1/app/apk?abi=` 下载安装包，响应头 `X-TrackFerry-SHA256` 和 `X-TrackFerry-Version` 给出校验值和版本。

## 账号与系统

| 接口 | 说明 |
| --- | --- |
| `GET·DELETE /api/xiaomi` | 关联状态、解除 |
| `/api/xiaomi/qr`、`/qr.png` | 扫码登录 |
| `/api/xiaomi/password`、`/captcha`、`/verify` | 密码登录 |
| `POST /api/password` | 改管理密码 |
| `GET·PUT /api/me` `{"name":"客厅 iPad"}` | 这台浏览器的名字（登录时按设备自动起，重名加 2、3）；改名 1 到 20 个字，只影响这一台。脚本令牌没有名字 |
| `GET /api/status` | 运行状态 |
| `GET·PUT /api/public-url` · `POST /api/public-url/check` `{"url":""}` | 音箱取歌地址：现在的值和来自哪里（`page` 页面填的、`config` 部署时给的）；保存，`{"empty":true}` 回到部署时的值；“试一下”，按音箱的路径回连一次 |
| `GET·PUT /api/home` · `POST /api/home/token` | Home Assistant 接口的开关 `{"enabled": true}`；换新令牌，只返回这一次 |
| `/api/ha/…` | 给 Home Assistant 用，另有令牌，见[接入 Home Assistant](homeassistant.md) |
| `GET /api/update` · `POST /api/update` | 上次检查结果与安装进度；立即检查 |
| `POST /api/update/install` | 安装最新版本并重启 |
| `PUT /api/update/proxy` | 设置更新用的代理 `{"proxy": "http://192.168.1.2:7890"}`，空字符串为直接连接 |
