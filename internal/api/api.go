// Package api serves health checks, the management JSON API and the embedded web UI.
package api

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"trackferry/funding"
	"trackferry/internal/cast"
	"trackferry/internal/comments"
	"trackferry/internal/fill"
	"trackferry/internal/netcover"

	"trackferry/internal/aimode"
	"trackferry/internal/auth"
	"trackferry/internal/cache"
	"trackferry/internal/config"
	"trackferry/internal/feiniu"
	"trackferry/internal/fscheck"
	"trackferry/internal/home"
	"trackferry/internal/hooks"
	"trackferry/internal/library"
	"trackferry/internal/lists"
	"trackferry/internal/live"
	"trackferry/internal/observe"
	"trackferry/internal/online"
	"trackferry/internal/routing"
	"trackferry/internal/space"
	"trackferry/internal/store"
	"trackferry/internal/stream"
	"trackferry/internal/subsonic"
	"trackferry/internal/takeover"
	"trackferry/internal/tv"
	"trackferry/internal/update"
	"trackferry/internal/xiaomi"
)

// Build identifies the running binary.
type Build struct {
	Version string `json:"version"`
	Commit  string `json:"commit"`
}

// Options holds everything the handlers need.
type Options struct {
	AI            *aimode.Service
	TV            *tv.Pairer    // optional, enabled with the TV TLS listener
	Remote        *tv.Remote    // the outputs driven as TVs: paired TVs and cast devices; defaults to TV's
	Cast          *cast.Manager // DLNA and Chromecast devices; nil: none
	Config        config.Config
	DeployURL     string // TRACKFERRY_URL as deployed; Config.PublicBaseURL may hold the page's value
	Store         *store.Store
	Token         string // bearer token for scripts
	SetupCodePath string // file holding the one-time code that authorises the first admin password
	Packaged      bool   // the 飞牛 app package: no shell to read the code with, so the setup page shows it
	Build         Build
	Boot          store.Boot
	Xiaomi        *xiaomi.Manager
	Played        func(deviceID, title, artist string, track int64) // optional: a song was sent to a speaker
	Dispatcher    *takeover.Dispatcher                              // nil: nothing follows a song
	Observer      *observe.Observer                                 // nil in tests that do not need it
	Engine        *takeover.Engine                                  // nil: no takeover in this server
	Stream        *stream.Server                                    // serves /stream/ to speakers
	Library       *library.Library
	NetCovers     *netcover.Cache // the platforms' cover pictures; nil: none
	Fill          *fill.Filler    // covers and lyrics found online for the library; nil: off
	Cache         *cache.Cache    // nil: online songs are not kept
	Spaces        []Space         // the other things kept in the data folder, for the storage page
	Space         *space.Budget   // the one limit every cache shares; nil: none
	Router        *routing.Router
	Lists         *lists.Service    // nil: no favourites or playlists
	Subsonic      *subsonic.Manager // the music servers people added, as online platforms
	MediaServers  []MediaServer     // Navidrome, Jellyfin, Emby: servers that can provide the library
	Feiniu        *feiniu.Manager   // nil: no 飞牛音乐 in this server
	Netease       *online.Netease   // nil: no 网易云 login
	Hooks         *hooks.Service    // nil: no event push
	Comments      *comments.Service // 网易云 hot comments; nil: none
	Live          *live.Hub         // nil: no live view
	Home          *home.Tracker     // nil: no endpoint for home automation
	Update        *update.Checker   // nil: never looks for a newer release
	Funding       *funding.Keeper   // 赞赏进度；nil: 关于页不显示
	SetupLog      func(code string) // prints the setup code where the owner finds it
	Web           http.Handler      // embedded UI; nil serves nothing at /
	Log           *slog.Logger
}

// Server serves the HTTP API.
type Server struct {
	Options
	missMu  sync.Mutex // the list of songs taken off
	favs    favSnapshot
	here    here
	started time.Time
	ready   atomic.Bool
	limiter *auth.Limiter
	// xmLimiter throttles Xiaomi password attempts so a typo loop cannot get the account locked.
	xmLimiter *auth.Limiter
	fnLimiter *auth.Limiter // same for 飞牛音乐

	setupMu    sync.Mutex
	setupShown time.Time
}

const (
	sessionCookie = "tf_session"
	sessionTTL    = 30 * 24 * time.Hour
	keptTTL       = 180 * 24 * time.Hour // "保存密码"
	visitTTL      = 12 * time.Hour       // without it, and gone with the browser
	csrfHeader    = "X-Requested-With"
	csrfValue     = "trackferry"
)

// New builds a Server. Call MarkReady once initialisation has finished.
func New(o Options) *Server {
	if o.Remote == nil && o.TV != nil {
		o.Remote = o.TV.Remote
	}
	return &Server{Options: o, started: time.Now(), limiter: auth.NewLimiter(), xmLimiter: auth.NewLimiter(), fnLimiter: auth.NewLimiter()}
}

// MarkReady flips readiness on.
func (s *Server) MarkReady() { s.ready.Store(true) }

// Handler returns the HTTP routes.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz/live", s.live)
	mux.HandleFunc("GET /healthz/ready", s.readyz)

	mux.HandleFunc("GET /api/session", s.session)
	mux.Handle("POST /api/setup", s.csrf(http.HandlerFunc(s.setup)))
	mux.Handle("POST /api/login", s.csrf(http.HandlerFunc(s.login)))
	mux.Handle("POST /api/logout", s.csrf(http.HandlerFunc(s.logout)))

	authed := func(pattern string, h http.HandlerFunc) { mux.Handle(pattern, s.auth(h)) }
	authed("POST /api/password", s.changePassword)
	authed("GET /api/status", s.status)
	// 音箱从哪里取歌：这个地址只有"正在访问的这个人"能给出最准的值。
	authed("GET /api/public-url", s.publicURLState)
	authed("PUT /api/public-url", s.publicURLSave)
	authed("POST /api/public-url/check", s.publicURLCheck)
	if s.AI != nil {
		authed("GET /api/ai-mode", s.aiState)
		authed("GET /api/ai-mode/history", s.aiHistory)
		authed("GET /api/ai-mode/history/{id}", s.aiHistoryTurn)
		authed("PUT /api/ai-mode", s.aiSave)
		authed("POST /api/ai-mode/models", s.aiModels)
		authed("POST /api/ai-mode/test", s.aiTest)
		authed("POST /api/ai-mode/preview", s.aiPreview)
		authed("POST /api/ai-mode/music/preview", s.aiMusicPreview)
		authed("DELETE /api/ai-mode/session/{id}", s.aiStop)
	}
	if s.Remote == nil && s.TV != nil {
		s.Remote = s.TV.Remote // a pairer given after New
	}
	if s.TV != nil {
		authed("GET /api/tv/devices", s.tvDevices)
		authed("POST /api/tv/devices", s.tvApprove)
		authed("PUT /api/tv/devices/{id}", s.tvRename)
		authed("DELETE /api/tv/devices/{id}", s.tvRevoke)
	}
	if s.Remote != nil {
		authed("GET /api/tv/outputs", s.tvOutputs)
		authed("GET /api/tv/outputs/{id}/snapshot", s.tvSnapshot)
		authed("POST /api/tv/outputs/{id}/commands", s.tvCommand)
		authed("GET /api/tv/outputs/{id}/commands/{command}", s.tvCommandStatus)
		authed("DELETE /api/tv/outputs/{id}/commands/{command}", s.tvCommandCancel)
	}
	if s.Cast != nil {
		authed("GET /api/cast", s.castList)
		authed("POST /api/cast/scan", s.castScan)
		authed("PUT /api/cast/{id}", s.castSet)
	}
	if s.Funding != nil {
		authed("GET /api/about/funding", func(w http.ResponseWriter, r *http.Request) {
			ctx, cancel := context.WithTimeout(r.Context(), 12*time.Second)
			defer cancel()
			writeJSON(w, http.StatusOK, s.Funding.Get(ctx))
		})
	}
	if s.Update != nil {
		authed("GET /api/update", func(w http.ResponseWriter, _ *http.Request) { writeJSON(w, http.StatusOK, s.Update.Status()) })
		authed("POST /api/update", func(w http.ResponseWriter, r *http.Request) { writeJSON(w, http.StatusOK, s.Update.Check(r.Context())) })
		authed("PUT /api/update/proxy", func(w http.ResponseWriter, r *http.Request) {
			var in struct {
				Proxy string `json:"proxy"`
			}
			if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&in); err != nil {
				writeError(w, http.StatusBadRequest, "bad_request", "请求格式不对")
				return
			}
			if err := s.Update.SetProxy(in.Proxy); err != nil {
				writeError(w, http.StatusBadRequest, "bad_proxy", err.Error())
				return
			}
			writeJSON(w, http.StatusOK, s.Update.Check(r.Context()))
		})
		authed("PUT /api/update/early", func(w http.ResponseWriter, r *http.Request) {
			var in struct {
				On bool `json:"on"`
			}
			if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&in); err != nil {
				writeError(w, http.StatusBadRequest, "bad_request", "请求格式不对")
				return
			}
			if err := s.Update.SetEarly(in.On); err != nil {
				writeError(w, http.StatusConflict, "no_early", err.Error())
				return
			}
			s.Log.Info("更新　抢先更新", "打开", in.On)
			writeJSON(w, http.StatusOK, s.Update.Status())
		})
		authed("POST /api/update/install", func(w http.ResponseWriter, r *http.Request) {
			// Outlives this request.
			if err := s.Update.Install(context.WithoutCancel(r.Context())); err != nil {
				writeError(w, http.StatusConflict, "no_update", err.Error())
				return
			}
			s.Log.Info("更新　开始安装")
			writeJSON(w, http.StatusAccepted, s.Update.Status())
		})
	}
	authed("GET /api/xiaomi", s.xiaomiStatus)
	authed("DELETE /api/xiaomi", s.xiaomiUnlink)
	authed("POST /api/xiaomi/qr", s.qrStart)
	authed("GET /api/xiaomi/qr", s.qrStatus)
	authed("DELETE /api/xiaomi/qr", s.qrCancel)
	authed("GET /api/xiaomi/qr.png", s.qrImage)
	authed("POST /api/xiaomi/password", s.passwordStart)
	authed("GET /api/xiaomi/password", s.passwordStatus)
	authed("DELETE /api/xiaomi/password", s.passwordCancel)
	authed("POST /api/xiaomi/password/captcha", s.passwordCaptcha)
	authed("GET /api/xiaomi/password/captcha.png", s.passwordCaptchaImage)
	authed("POST /api/xiaomi/password/captcha/refresh", s.passwordCaptchaRefresh)
	authed("POST /api/xiaomi/password/verify", s.passwordVerify)
	authed("GET /api/devices", s.devices)
	authed("GET /api/me", s.me)
	authed("PUT /api/me", s.meRename)
	authed("POST /api/devices/sync", s.devicesSync)
	authed("PATCH /api/devices/{id}", s.deviceUpdate)
	if s.Live != nil {
		authed("GET /api/live", s.liveEvents)
	}
	authed("GET /api/observer", s.observerStatus)
	authed("GET /api/commands", s.commands)
	authed("PATCH /api/commands/{id}", s.commandUpdate)
	authed("POST /api/devices/{id}/takeover-test", s.takeoverTest)
	authed("GET /api/takeover/runs", s.takeoverRuns)
	authed("GET /api/playing", s.playing)
	authed("PUT /api/playing", s.playingUpdate)
	authed("GET /api/listening", s.listening)
	authed("PUT /api/listening", s.listeningUpdate)
	if s.Dispatcher != nil {
		authed("POST /api/devices/{id}/play", s.play)
		authed("GET /api/devices/{id}/queue", s.queue)
		if s.Engine != nil && s.Live != nil {
			authed("GET /api/devices/{id}/handoff", s.speakerSnapshot)
			authed("POST /api/devices/{id}/handoff", s.speakerReceive)
			authed("POST /api/devices/{id}/handoff/pause", s.speakerPauseRun)
		}
		authed("POST /api/devices/{id}/queue", s.queueChange)
	}
	if s.Engine != nil {
		authed("POST /api/devices/{id}/control", s.control)
		authed("GET /api/devices/{id}/control", s.controlState)
	}
	if s.Home != nil {
		authed("GET /api/home", s.homeStatus)
		authed("PUT /api/home", s.homeSwitch)
		authed("POST /api/home/token", s.homeToken)
		ha := func(pattern string, h http.HandlerFunc) { mux.Handle(pattern, s.haAuth(h)) }
		ha("GET /api/ha/state", s.haState)
		ha("GET /api/ha/events", s.haEvents)
		if s.Engine != nil {
			ha("POST /api/ha/speakers/{id}/control", s.control)
		}
		if s.Feiniu != nil && s.Library != nil {
			ha("GET /api/ha/cover/{id}", s.cover)
			ha("GET /api/ha/lyrics/{id}", s.haLyrics)
		}
	}
	if s.Lists != nil {
		authed("GET /api/lists/covers", s.listCovers)
		authed("GET /api/lists/{id}/cover", s.listCover)
	}
	authed("PUT /api/library/cast", s.castUpdate)
	if s.Library != nil && s.Router != nil {
		authed("GET /api/library", s.libraryStatus)
		authed("PUT /api/library/sources", s.librarySources)
		authed("GET /api/library/search", s.librarySearch)
		authed("POST /api/library/scan", s.libraryScan)
		authed("POST /api/library/forget-empty", s.libraryForgetEmpty)
		authed("PUT /api/library/every", s.libraryEvery)
		authed("PUT /api/library/tracks/{id}/lyrics", s.lyricsOffset)
		if s.Stream != nil {
			authed("GET /api/here", s.hereList)
			authed("GET /api/here/audio", s.hereAudio)
		}
		authed("GET /api/library/missing", s.libraryMissing)
		authed("GET /api/library/missing.csv", s.libraryMissingCSV)
		authed("POST /api/library/missing/dismiss", s.libraryMissingDismiss)
		authed("POST /api/library/playlists/{guid}/tracks", s.libraryPlaylistAdd)
		authed("GET /api/library/shelf", s.libraryShelf)
		authed("GET /api/library/albums", s.libraryCatalog)
		authed("GET /api/library/artists", s.libraryCatalog)
		authed("GET /api/library/albums/{id}", s.libraryAlbum)
		authed("GET /api/library/artist", s.libraryArtist)
		authed("GET /api/library/favorites", s.libraryFavorites)
		authed("GET /api/library/playlists", s.libraryPlaylists)
		authed("GET /api/library/playlists/{guid}", s.libraryPlaylist)
		authed("GET /api/library/online", s.librarySearchOnline)
		authed("GET /api/library/online/albums", s.onlineShelves("album"))
		authed("GET /api/library/online/album", s.onlineAlbum)
		authed("GET /api/library/online/artists", s.onlineShelves("artist"))
		authed("GET /api/library/online/artists/{source}/{id}/albums", s.onlineArtistAlbums)
		authed("GET /api/library/tracks/{id}/lyrics", s.libraryLyrics)
		authed("POST /api/route/try", s.routeTry)
		authed("GET /api/intent", s.intentGuide)
		authed("POST /api/intent", s.intentExplain)
		authed("GET /api/library/tracks/{id}/favorite", s.isFavorite)
		authed("PUT /api/library/tracks/{id}/favorite", s.favorite)
		authed("GET /api/library/online/favorite", s.onlineFavorite)
		authed("PUT /api/library/online/favorite", s.onlineFavoriteSet)
		authed("GET /api/lists", s.listsView)
		authed("PUT /api/lists/home", s.listsHome)
		authed("POST /api/lists/copy-feiniu", s.listsCopy)
		authed("POST /api/lists", s.listCreate)
		authed("POST /api/lists/playlist-writes", s.writePlaylists)
		authed("PATCH /api/lists/{id}", s.listRename)
		authed("DELETE /api/lists/{id}", s.listDelete)
		authed("POST /api/lists/{id}/items", s.listAdd)
		authed("DELETE /api/lists/{id}/items", s.listRemove)
		authed("GET /api/lists/{id}", s.listDetail)
		authed("PUT /api/lists/{id}/cover", s.listCover)
		authed("DELETE /api/lists/{id}/cover", s.listCover)
		authed("PUT /api/lists/{id}/random-exclusion", s.listRandomExclusion)
		authed("PUT /api/lists/{id}/listening", s.listListening)
		authed("PUT /api/lists/{id}/progress", s.playlistProgress)
		authed("GET /api/lists/{id}/missing.csv", s.listLacking)
		authed("POST /api/lists/import", s.listImport)
		authed("GET /api/lists/netease", s.neteaseLists)
		authed("GET /api/lists/netease/mine", s.neteaseMine)
		authed("POST /api/lists/netease", s.neteaseFollow)
		authed("POST /api/lists/{id}/sync", s.listSync)
		if s.Hooks != nil {
			authed("GET /api/hooks", s.hooksView)
			authed("POST /api/hooks", s.hookPut)
			authed("POST /api/hooks/preview", s.hookPreview)
			authed("PUT /api/hooks/{id}", s.hookPut)
			authed("DELETE /api/hooks/{id}", s.hookDelete)
			authed("POST /api/hooks/{id}/secret", s.hookSecret)
			authed("POST /api/hooks/{id}/try", s.hookTry)
		}
		authed("GET /api/charts", s.charts)
		authed("GET /api/charts/{platform}", s.chartsOf)
		authed("POST /api/charts/{platform}/{key}/save", s.chartSave)
		authed("PATCH /api/sources/{name}", s.sourceUpdate)
		if s.Subsonic != nil {
			authed("GET /api/sources/subsonic", s.subsonicList)
			authed("POST /api/sources/subsonic/try", s.subsonicTry)
			authed("POST /api/sources/subsonic", s.subsonicSave)
			authed("PUT /api/sources/subsonic/{id}", s.subsonicSave)
			authed("DELETE /api/sources/subsonic/{id}", s.subsonicDelete)
			authed("PUT /api/sources/subsonic/{id}/keep", s.subsonicKeep)
		}
		if s.Comments != nil {
			authed("GET /api/comments", s.songComments)
			authed("GET /api/comments/settings", s.commentsSettings)
			authed("PUT /api/comments/settings", s.commentsSave)
		}
		authed("PUT /api/sources/quality", s.qualityUpdate)
		authed("PUT /api/library/fill", s.fillUpdate)
		authed("GET /api/online/lyrics", s.onlineLyrics)
		if s.Netease != nil {
			authed("GET /api/sources/netease/account", s.neteaseAccount)
			authed("GET /api/sources/netease/api", s.neteaseAPI)
			authed("PUT /api/sources/netease/api", s.neteaseAPISet)
			authed("DELETE /api/sources/netease/account", s.neteaseLogout)
			authed("POST /api/sources/netease/account", s.neteaseSignIn)
			authed("POST /api/sources/netease/qr", s.neteaseStart)
			authed("GET /api/sources/netease/qr", s.neteaseQR)
			authed("DELETE /api/sources/netease/qr", s.neteaseCancel)
		}
	}
	authed("GET /api/storage", s.storage)
	authed("DELETE /api/storage/{kind}", s.storageClear)
	if s.Cache != nil {
		authed("GET /api/cache", s.cacheStatus)
		authed("PUT /api/cache", s.cacheLimit)
		authed("DELETE /api/cache", s.cacheClear)
	}
	if s.Feiniu != nil && s.Library != nil {
		authed("GET /api/feiniu", s.feiniuStatus)
		authed("GET /api/feiniu/discover", s.feiniuDiscover)
		authed("POST /api/feiniu", s.feiniuLogin)
		authed("DELETE /api/feiniu", s.feiniuLogout)
		authed("GET /api/cover/find", s.findCover)
		authed("GET /api/cover/{id}", s.cover)
		authed("GET /api/library/servers", s.mediaList)
		authed("POST /api/library/servers/{kind}", s.mediaLogin)
		authed("DELETE /api/library/servers/{kind}", s.mediaLogout)
		authed("GET /api/tech", s.tech)
		authed("GET /api/versions", s.versions)
	}
	if s.Stream != nil {
		// Speakers fetch audio without a login; the unguessable token is the access control.
		mux.Handle("GET /stream/", s.Stream)
		mux.HandleFunc("GET /stream/_probe/{nonce}", s.probeServe) // 「试一下」走和音箱一样的路径
	}

	mux.HandleFunc("/api/", func(w http.ResponseWriter, _ *http.Request) {
		writeError(w, http.StatusNotFound, "not_found", "没有这个接口")
	})
	if s.Web != nil {
		mux.Handle("/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method != http.MethodGet && r.Method != http.MethodHead {
				w.Header().Set("Allow", "GET, HEAD")
				http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
				return
			}
			s.Web.ServeHTTP(w, r)
		}))
	}
	return s.logRequests(securityHeaders(mux))
}

func (s *Server) live(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "alive"})
}

type check struct {
	Name  string `json:"name"`
	OK    bool   `json:"ok"`
	Error string `json:"error,omitempty"`
}

func (s *Server) checks(ctx context.Context) []check {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	out := []check{{Name: "initialised", OK: s.ready.Load()}}
	db := check{Name: "database", OK: true}
	if err := s.Store.Ping(ctx); err != nil {
		db.OK, db.Error = false, err.Error()
	}
	data := fscheck.CheckData(s.Config.DataDir)
	// The folder is optional: with 飞牛音乐 nothing is mounted.
	if _, err := os.Stat(s.Config.MusicDir); err == nil {
		music := fscheck.CheckMusic(s.Config.MusicDir)
		out = append(out, check{Name: "music_read_only", OK: music.OK(), Error: music.Error})
	}
	return append(out, db,
		check{Name: "data_writable", OK: data.Writable, Error: data.Error})
}

// readyz reports whether TrackFerry's own prerequisites hold. External services (Xiaomi,
// online sources) are reported elsewhere and never make the process unready.
func (s *Server) readyz(w http.ResponseWriter, r *http.Request) {
	checks := s.checks(r.Context())
	code := http.StatusOK
	for _, c := range checks {
		if !c.OK {
			code = http.StatusServiceUnavailable
		}
	}
	writeJSON(w, code, map[string]any{"ready": code == http.StatusOK, "checks": checks})
}

func (s *Server) status(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	resp := map[string]any{
		"build":              s.Build,
		"started_at":         s.started.UTC(),
		"uptime_s":           int(time.Since(s.started).Seconds()),
		"process":            map[string]int{"uid": os.Getuid(), "gid": os.Getgid()},
		"music":              fscheck.CheckMusic(s.Config.MusicDir),
		"data":               fscheck.CheckData(s.Config.DataDir),
		"current_boot":       s.Boot,
		"takeover_supported": len(s.Config.TakeoverSpeakers) > 0,
	}
	if n, err := s.Store.BootCount(ctx); err == nil {
		resp["boot_count"] = n
	}
	if fb, err := s.Store.FirstBoot(ctx); err == nil {
		resp["first_boot"] = fb
	}
	if v, err := s.Store.SchemaVersion(ctx); err == nil {
		resp["schema_version"] = v
	}
	writeJSON(w, http.StatusOK, resp)
}

// --- admin session ---

func (s *Server) setupRequired(ctx context.Context) (bool, error) {
	_, err := s.Store.AdminCredential(ctx)
	if errors.Is(err, store.ErrNotFound) {
		return true, nil
	}
	return false, err
}

func (s *Server) cookieSession(r *http.Request) bool {
	ck, err := r.Cookie(sessionCookie)
	if err != nil || ck.Value == "" {
		return false
	}
	ok, err := s.Store.SessionValid(r.Context(), ck.Value, time.Now())
	return err == nil && ok
}

func (s *Server) bearer(r *http.Request) bool {
	got, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	return ok && subtle.ConstantTimeCompare([]byte(got), []byte(s.Token)) == 1
}

func (s *Server) session(w http.ResponseWriter, r *http.Request) {
	need, err := s.setupRequired(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	body := map[string]any{
		"setup_required": need,
		"authenticated":  !need && (s.cookieSession(r) || s.bearer(r)),
		"build":          s.Build,
	}
	if need {
		s.showSetupCode()
		body["packaged"] = s.Packaged
		// 只有飞牛应用包把初始化码直接给页面：装完点图标就进来，用户手里没有命令行可看。
		// Docker 和直接运行的部署照旧要从日志或 setup-code 命令里拿，码不出现在网上。
		if s.Packaged {
			if code, err := auth.LoadOrCreateSetupCode(s.SetupCodePath); err == nil && code != "" {
				body["setup_code"] = code
			}
		}
	}
	writeJSON(w, http.StatusOK, body)
}

// showSetupCode puts the code at the end of the log when somebody opens the setup page, at
// most once every two minutes.
func (s *Server) showSetupCode() {
	if s.SetupLog == nil {
		return
	}
	s.setupMu.Lock()
	defer s.setupMu.Unlock()
	if time.Since(s.setupShown) < 2*time.Minute {
		return
	}
	if code, err := auth.LoadOrCreateSetupCode(s.SetupCodePath); err == nil {
		s.setupShown = time.Now()
		s.SetupLog(code)
	}
}

func clientKey(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func (s *Server) throttled(w http.ResponseWriter, r *http.Request) bool {
	if ok, wait := s.limiter.Allow(clientKey(r), time.Now()); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(wait.Seconds())+1))
		writeError(w, http.StatusTooManyRequests, "throttled", "尝试次数过多，请 "+wait.Round(time.Minute).String()+" 后再试")
		return true
	}
	return false
}

// startSession signs the browser in. A session that is not to outlive the browser leaves the
// cookie without an end.
func (s *Server) startSession(w http.ResponseWriter, r *http.Request, ttl time.Duration) error {
	tok := auth.NewToken()
	exp := time.Now().Add(ttl)
	if err := s.Store.CreateSession(r.Context(), tok, exp, deviceName(r.UserAgent())); err != nil {
		return err
	}
	_ = s.Store.PruneSessions(r.Context(), time.Now())
	ck := &http.Cookie{
		Name: sessionCookie, Value: tok, Path: "/",
		HttpOnly: true, SameSite: http.SameSiteStrictMode, Secure: r.TLS != nil,
	}
	if ttl != visitTTL {
		ck.Expires, ck.MaxAge = exp, int(ttl.Seconds())
	}
	http.SetCookie(w, ck)
	return nil
}

func (s *Server) setup(w http.ResponseWriter, r *http.Request) {
	var req struct {
		SetupCode string `json:"setup_code"`
		Password  string `json:"password"`
	}
	if !readJSON(w, r, &req) || s.throttled(w, r) {
		return
	}
	need, err := s.setupRequired(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	if !need {
		writeError(w, http.StatusConflict, "already_setup", "管理密码已经设置过了，请直接登录")
		return
	}
	want, err := auth.LoadOrCreateSetupCode(s.SetupCodePath)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	if !auth.SetupCodeMatches(want, req.SetupCode) {
		s.limiter.Fail(clientKey(r), time.Now())
		writeError(w, http.StatusForbidden, "bad_setup_code", "初始化码不对。在 NAS 上运行 docker exec trackferry /trackferry setup-code 查看")
		return
	}
	hash, salt, err := auth.Hash(req.Password)
	if err != nil {
		writeError(w, http.StatusBadRequest, "weak_password", "密码至少 8 位")
		return
	}
	if err := s.Store.SetAdminCredential(r.Context(), store.AdminCredential{Hash: hash, Salt: salt, Iterations: auth.Iterations}, false); err != nil {
		writeError(w, http.StatusConflict, "already_setup", "管理密码已经设置过了，请直接登录")
		return
	}
	s.limiter.Reset(clientKey(r))
	_ = os.Remove(s.SetupCodePath) // single use
	s.Log.Info("网页　管理密码已设置")
	if err := s.startSession(w, r, sessionTTL); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"authenticated": true})
}

func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Password string `json:"password"`
		Remember *bool  `json:"remember"`
	}
	if !readJSON(w, r, &req) || s.throttled(w, r) {
		return
	}
	cred, err := s.Store.AdminCredential(r.Context())
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusConflict, "setup_required", "还没有设置管理密码")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	if !auth.Verify(req.Password, cred.Hash, cred.Salt, cred.Iterations) {
		s.limiter.Fail(clientKey(r), time.Now())
		writeError(w, http.StatusUnauthorized, "bad_password", "密码不对")
		return
	}
	s.limiter.Reset(clientKey(r))
	ttl := time.Duration(sessionTTL)
	if req.Remember != nil && *req.Remember {
		ttl = keptTTL
	} else if req.Remember != nil {
		ttl = visitTTL
	}
	if err := s.startSession(w, r, ttl); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"authenticated": true})
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	if ck, err := r.Cookie(sessionCookie); err == nil {
		_ = s.Store.DeleteSession(r.Context(), ck.Value)
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", MaxAge: -1, HttpOnly: true, SameSite: http.SameSiteStrictMode})
	writeJSON(w, http.StatusOK, map[string]bool{"authenticated": false})
}

func (s *Server) changePassword(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Current string `json:"current"`
		New     string `json:"new"`
	}
	if !readJSON(w, r, &req) || s.throttled(w, r) {
		return
	}
	cred, err := s.Store.AdminCredential(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	if !auth.Verify(req.Current, cred.Hash, cred.Salt, cred.Iterations) {
		s.limiter.Fail(clientKey(r), time.Now())
		writeError(w, http.StatusUnauthorized, "bad_password", "当前密码不对")
		return
	}
	hash, salt, err := auth.Hash(req.New)
	if err != nil {
		writeError(w, http.StatusBadRequest, "weak_password", "新密码至少 8 位")
		return
	}
	if err := s.Store.SetAdminCredential(r.Context(), store.AdminCredential{Hash: hash, Salt: salt, Iterations: auth.Iterations}, true); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	_ = s.Store.DeleteAllSessions(r.Context())
	if err := s.startSession(w, r, sessionTTL); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// --- Xiaomi account ---

func (s *Server) xiaomiStatus(w http.ResponseWriter, _ *http.Request) {
	resp := map[string]any{"account": s.Xiaomi.Status()}
	if qr, ok := s.Xiaomi.QR(); ok {
		resp["qr"] = qr
	}
	writeJSON(w, http.StatusOK, resp)
}

func (s *Server) xiaomiUnlink(w http.ResponseWriter, _ *http.Request) {
	if err := s.Xiaomi.Unlink(); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	s.Log.Info("小米　已解除关联")
	writeJSON(w, http.StatusOK, map[string]any{"account": s.Xiaomi.Status()})
}

func xiaomiError(w http.ResponseWriter, err error) {
	kind := xiaomi.KindOf(err)
	msg := map[string]string{
		xiaomi.KindNetwork:  "连不上小米服务器，请检查 NAS 的外网连接",
		xiaomi.KindUpstream: "小米服务器拒绝了请求",
		xiaomi.KindProtocol: "小米接口返回了看不懂的内容，可能接口有变化",
		xiaomi.KindExpired:  "二维码已过期，请刷新",
		xiaomi.KindAuth:     "小米登录已失效，请重新扫码",
	}[kind]
	writeJSON(w, http.StatusBadGateway, map[string]string{"error": "xiaomi_" + kind, "message": msg, "detail": err.Error()})
}

func (s *Server) qrStart(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	st, err := s.Xiaomi.StartQR(ctx)
	if err != nil {
		xiaomiError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, st)
}

func (s *Server) qrStatus(w http.ResponseWriter, _ *http.Request) {
	st, ok := s.Xiaomi.QR()
	if !ok {
		writeError(w, http.StatusNotFound, "no_qr", "没有进行中的扫码登录")
		return
	}
	writeJSON(w, http.StatusOK, st)
}

func (s *Server) qrCancel(w http.ResponseWriter, _ *http.Request) {
	s.Xiaomi.CancelQR()
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) qrImage(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	q := r.URL.Query()
	image, ct, err := s.Xiaomi.QRImage(ctx, q.Get("id"), q.Get("backup") == "1")
	if err != nil {
		xiaomiError(w, err)
		return
	}
	w.Header().Set("Content-Type", ct)
	w.Write(image)
}

// --- devices ---

func (s *Server) devices(w http.ResponseWriter, r *http.Request) {
	devs, err := s.Store.Devices(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"devices": s.deviceViews(devs), "takeover_supported": len(s.Config.TakeoverSpeakers) > 0})
}

func (s *Server) devicesSync(w http.ResponseWriter, r *http.Request) {
	if !s.Xiaomi.Status().Linked {
		writeError(w, http.StatusConflict, "not_linked", "还没有关联小米账号")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 60*time.Second)
	defer cancel()
	info := s.Xiaomi.Sync(ctx)
	devs, err := s.Store.Devices(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sync": info, "devices": s.deviceViews(devs), "takeover_supported": len(s.Config.TakeoverSpeakers) > 0})
}

func (s *Server) deviceUpdate(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Mode string  `json:"mode"`
		Hush *string `json:"hush"`
		MP3  *bool   `json:"mp3"`
	}
	if !readJSON(w, r, &req) {
		return
	}
	if req.Hush != nil {
		s.deviceHush(w, r, *req.Hush)
		return
	}
	if req.MP3 != nil {
		s.deviceMP3(w, r, *req.MP3)
		return
	}
	switch req.Mode {
	case store.ModeOff, store.ModeObserve:
	case store.ModeTakeover:
		d, err := s.Store.Device(r.Context(), r.PathValue("id"))
		if err == nil && !s.takeoverAllowed(d) {
			writeError(w, http.StatusConflict, "takeover_unavailable", "这台音箱还没开放接管：先在 config.yaml 的 takeover_speakers 里加上它的名字")
			return
		}
	default:
		writeError(w, http.StatusBadRequest, "bad_mode", "mode 只能是 off、observe 或 takeover")
		return
	}
	d, err := s.Store.SetDeviceMode(r.Context(), r.PathValue("id"), req.Mode)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusNotFound, "no_device", "没有这台音箱")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", err.Error())
		return
	}
	s.Log.Info("音箱　改了模式", "音箱", d.Name, "模式", d.Mode)
	writeJSON(w, http.StatusOK, s.deviceView(d))
}

type deviceView struct {
	store.Device
	TakeoverAllowed bool `json:"takeover_allowed"`
	CanWake         bool `json:"can_wake"`
	CanHush         bool `json:"can_hush"`
	// CanMP3 is whether ffmpeg is there for the lossless-to-MP3 switch; ServerMP3 whether a
	// library server (飞牛音乐, Navidrome, Jellyfin, Emby) is, which converts its own songs without it.
	CanMP3    bool          `json:"can_mp3"`
	ServerMP3 bool          `json:"server_mp3"`
	Notes     []xiaomi.Note `json:"notes"`
}

func (s *Server) deviceView(d store.Device) deviceView {
	d.Hush = firstNonEmpty(takeover.HushStyle(d.Hush, d.Hardware, d.MiotDID), takeover.HushChosenNormal)
	notes := xiaomi.Notes(d.Hardware)
	if notes == nil {
		notes = []xiaomi.Note{}
	}
	d.MP3 = xiaomi.WantsMP3(d.Hardware, d.MP3, d.MP3Off) // what is done, chosen or not
	return deviceView{d, s.takeoverAllowed(d), xiaomi.CanWake(d.Hardware, d.MiotDID), xiaomi.CanHush(d.Hardware, d.MiotDID), s.Stream != nil && s.Stream.FFmpeg(), s.serverMP3(), notes}
}

// serverMP3 is whether a library server is linked and answering: 飞牛音乐, Navidrome, Jellyfin
// and Emby each convert their own songs to MP3, ffmpeg or not.
func (s *Server) serverMP3() bool {
	if s.Library == nil {
		return false
	}
	for _, srv := range s.Library.Servers {
		if srv.Ready() {
			return true
		}
	}
	return false
}

// canMP3 is whether some song here can be made MP3: ffmpeg converts any, a server its own.
func (s *Server) canMP3() bool { return (s.Stream != nil && s.Stream.FFmpeg()) || s.serverMP3() }

func (s *Server) takeoverAllowed(d store.Device) bool {
	return s.Config.TakeoverAllowed(firstNonEmpty(d.Alias, d.Name))
}

func (s *Server) deviceViews(devs []store.Device) []deviceView {
	out := []deviceView{}
	for _, d := range devs {
		out = append(out, s.deviceView(d))
	}
	return out
}

// --- middleware ---

// csrf requires a custom header on state-changing requests. Browsers cannot add it to a
// cross-site form post, and cross-origin fetches with it need a preflight we never grant.
func (s *Server) csrf(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead && r.Header.Get(csrfHeader) != csrfValue {
			writeError(w, http.StatusForbidden, "csrf", "missing "+csrfHeader+" header")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Server) auth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if s.bearer(r) {
			next.ServeHTTP(w, r)
			return
		}
		if s.cookieSession(r) {
			s.csrf(next).ServeHTTP(w, r)
			return
		}
		w.Header().Set("WWW-Authenticate", `Bearer realm="trackferry"`)
		writeError(w, http.StatusUnauthorized, "unauthorized", "请先登录")
	})
}

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Content-Security-Policy", "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
		next.ServeHTTP(w, r)
	})
}

type statusRecorder struct {
	http.ResponseWriter
	code int
}

func (r *statusRecorder) Unwrap() http.ResponseWriter { return r.ResponseWriter }

func (r *statusRecorder) WriteHeader(code int) { r.code = code; r.ResponseWriter.WriteHeader(code) }

func (s *Server) logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, code: http.StatusOK}
		next.ServeHTTP(rec, r)
		if strings.HasPrefix(r.URL.Path, "/healthz/") || !strings.HasPrefix(r.URL.Path, "/api/") && rec.code < 400 {
			return
		}
		// Reading pages is no event; changes and refusals are.
		level := slog.LevelInfo
		// The login page asks whether a QR login is going on; most of the time none is.
		asked := rec.code == http.StatusNotFound && r.Method == http.MethodGet && r.URL.Path == "/api/xiaomi/qr"
		if rec.code >= 400 && rec.code != http.StatusUnauthorized && !asked {
			level = slog.LevelWarn
		} else if r.Method == http.MethodGet {
			level = slog.LevelDebug
		}
		s.Log.Log(r.Context(), level, "网页　"+r.Method+" "+r.URL.Path, "状态", rec.code, "用时ms", time.Since(start).Milliseconds())
	})
}

func readJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	return readJSONLimit(w, r, v, 16<<10)
}

func readJSONLimit(w http.ResponseWriter, r *http.Request, v any, limit int64) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		writeError(w, http.StatusBadRequest, "bad_json", "请求格式不对："+err.Error())
		return false
	}
	return true
}

func writeError(w http.ResponseWriter, code int, kind, msg string) {
	writeJSON(w, code, map[string]string{"error": kind, "message": msg})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	enc := json.NewEncoder(w)
	enc.SetIndent("", "  ")
	enc.Encode(v)
}
