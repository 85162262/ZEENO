// Package core runs the in-process Douyin resolver HTTP service.
//
// It exposes the same JSON routes the app's DouyinRestClient already speaks:
//
//	GET /api/v1/douyin/video?url=... | ?aweme_id=...
//	GET /api/v1/douyin/live?url=... | ?room_id=...
//
// Resolution happens synchronously in Go, so no external server or API key is
// required. The listener is bound to 127.0.0.1 only.
package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"zeeno/douyincore/douyin"
)

const (
	serviceName    = "douyin-core"
	serviceVersion = "1.0.0"
	refererVideo   = "https://www.douyin.com/"
)

var (
	serverMu sync.Mutex
	current  *http.Server
	curPort  int

	awemePathRe = regexp.MustCompile(`/(?:video|note|slides)/(\d{10,})`)
)

// Start launches the local HTTP server on 127.0.0.1 and returns the bound port.
//
// preferredPort > 0 is tried first; if it is unavailable the server falls back
// to 8000 and then to an ephemeral port. preferredPort <= 0 starts at 8000.
// Calling Start while already running returns the existing port.
func Start(preferredPort int, dataDir string) (int, error) {
	serverMu.Lock()
	defer serverMu.Unlock()
	if current != nil && curPort > 0 {
		return curPort, nil
	}
	if strings.TrimSpace(dataDir) != "" {
		_ = os.MkdirAll(dataDir, 0o700)
	}

	ln, err := listenLocal(preferredPort)
	if err != nil {
		return 0, err
	}
	resolver := douyin.New(douyin.Options{
		HTTPTimeout:     10 * time.Second,
		DownloadTimeout: 45 * time.Second,
		CacheTTL:        15 * time.Minute,
		CacheSize:       256,
	})
	srv := &http.Server{
		Handler:           newHandler(resolver, newLiveResolver()),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	current = srv
	curPort = ln.Addr().(*net.TCPAddr).Port
	go func(s *http.Server, l net.Listener) {
		_ = s.Serve(l)
	}(srv, ln)
	return curPort, nil
}

// Stop shuts the local server down. It is safe to call when already stopped.
func Stop() {
	serverMu.Lock()
	srv := current
	current = nil
	curPort = 0
	serverMu.Unlock()
	if srv == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
}

// Port returns the active local port, or 0 when stopped.
func Port() int {
	serverMu.Lock()
	defer serverMu.Unlock()
	if current == nil {
		return 0
	}
	return curPort
}

func listenLocal(preferred int) (net.Listener, error) {
	try := func(port int) (net.Listener, error) {
		return net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", port))
	}
	var lastErr error
	if preferred > 0 {
		if ln, err := try(preferred); err == nil {
			return ln, nil
		} else {
			lastErr = err
		}
	}
	if preferred != 8000 {
		if ln, err := try(8000); err == nil {
			return ln, nil
		} else if lastErr == nil {
			lastErr = err
		}
	}
	if ln, err := try(0); err == nil {
		return ln, nil
	} else if lastErr == nil {
		lastErr = err
	}
	if lastErr == nil {
		lastErr = errors.New("no local port available")
	}
	return nil, lastErr
}

// newHandler builds the local API. Kept separate so tests can exercise it
// without binding a port.
func newHandler(resolver *douyin.Resolver, live *liveResolver) http.Handler {
	s := &apiServer{resolver: resolver, live: live}
	mux := http.NewServeMux()
	mux.HandleFunc("/health", s.handleHealth)
	mux.HandleFunc("/api/v1/health", s.handleHealth)
	mux.HandleFunc("/api/v1/douyin/video", s.handleVideo)
	mux.HandleFunc("/api/v1/douyin/live", s.handleLive)
	mux.HandleFunc("/api/v1/tasks/", s.handleTask)
	return mux
}

type apiServer struct {
	resolver *douyin.Resolver
	live     *liveResolver
}

type apiEnvelope struct {
	Success bool   `json:"success"`
	Code    int    `json:"code"`
	Message string `json:"message,omitempty"`
	Data    any    `json:"data,omitempty"`
	Error   string `json:"error,omitempty"`
}

type videoAuthor struct {
	Nickname string `json:"nickname"`
	Avatar   string `json:"avatar"`
}

type videoStream struct {
	URL     string `json:"url"`
	Quality string `json:"quality,omitempty"`
	Format  string `json:"format,omitempty"`
	Size    int64  `json:"size,omitempty"`
}

type videoCover struct {
	URL string `json:"url"`
}

type videoMedia struct {
	Video   videoStream       `json:"video"`
	Covers  []videoCover      `json:"covers"`
	Access  map[string]string `json:"access"`
	Streams []videoStream     `json:"streams"`
	Images  []string          `json:"images,omitempty"`
}

type videoContent struct {
	Title       string      `json:"title"`
	Description string      `json:"description"`
	Author      videoAuthor `json:"author"`
	Media       videoMedia  `json:"media"`
	WebPageURL  string      `json:"web_page_url,omitempty"`
	Source      string      `json:"source"`
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(body)
}

func writeOK(w http.ResponseWriter, data any) {
	writeJSON(w, http.StatusOK, apiEnvelope{
		Success: true,
		Code:    http.StatusOK,
		Message: "success",
		Data:    data,
	})
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, apiEnvelope{
		Success: false,
		Code:    status,
		Error:   message,
	})
}

func (s *apiServer) handleHealth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"status":  "ok",
		"service": serviceName,
		"version": serviceVersion,
	})
}

func (s *apiServer) handleVideo(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	q := r.URL.Query()
	raw := strings.TrimSpace(q.Get("url"))
	if raw == "" {
		raw = strings.TrimSpace(q.Get("aweme_id"))
	}
	target := videoTarget(raw)
	if target == "" {
		writeError(w, http.StatusBadRequest, "缺少 url 或 aweme_id 参数")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 35*time.Second)
	defer cancel()
	info, err := s.resolver.Resolve(ctx, target)
	if err != nil {
		writeError(w, statusForResolveError(err), videoErrorMessage(err))
		return
	}
	if info.MP4URL == "" {
		if info.IsImagePost || len(info.Images) > 0 {
			writeError(w, http.StatusUnprocessableEntity, "该作品是图文/幻灯片，未返回可投屏的 mp4 直链")
			return
		}
		writeError(w, http.StatusUnprocessableEntity, "未解析到可播放的 mp4 直链")
		return
	}

	title := strings.TrimSpace(info.Title)
	if title == "" {
		title = "抖音视频"
	}
	desc := strings.TrimSpace(info.Title)
	content := videoContent{
		Title:       title,
		Description: desc,
		Author: videoAuthor{
			Nickname: info.AuthorName,
			Avatar:   info.AvatarURL,
		},
		Media: videoMedia{
			Video: videoStream{
				URL:     info.MP4URL,
				Quality: "default",
				Format:  "mp4",
				Size:    info.PlaySize,
			},
			Access: map[string]string{"referer": refererVideo},
			Streams: []videoStream{{
				URL:     info.MP4URL,
				Quality: "default",
				Format:  "mp4",
				Size:    info.PlaySize,
			}},
		},
		WebPageURL: info.WebPageURL,
		Source:     serviceName,
	}
	if info.CoverURL != "" {
		content.Media.Covers = []videoCover{{URL: info.CoverURL}}
	}
	if len(info.Images) > 0 {
		content.Media.Images = info.Images
	}
	writeOK(w, content)
}

func (s *apiServer) handleLive(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	q := r.URL.Query()
	raw := strings.TrimSpace(q.Get("url"))
	if raw == "" {
		raw = strings.TrimSpace(q.Get("room_id"))
	}
	if raw == "" {
		raw = strings.TrimSpace(q.Get("web_rid"))
	}
	if raw == "" {
		writeError(w, http.StatusBadRequest, "缺少 url、room_id 或 web_rid 参数")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	data, err := s.live.resolve(ctx, raw)
	if err != nil {
		status := http.StatusBadGateway
		if errors.Is(err, context.DeadlineExceeded) || errors.Is(ctx.Err(), context.DeadlineExceeded) {
			status = http.StatusGatewayTimeout
		} else if errors.Is(err, errLiveNotFound) {
			status = http.StatusNotFound
		}
		writeError(w, status, err.Error())
		return
	}
	writeOK(w, data)
}

func (s *apiServer) handleTask(w http.ResponseWriter, r *http.Request) {
	writeError(w, http.StatusNotFound, "本地核心为同步解析，不生成异步任务")
}

func videoTarget(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" {
		return ""
	}
	if links := douyin.ExtractLinks(s); len(links) > 0 {
		return links[0]
	}
	if isDigits(s) {
		return "https://www.iesdouyin.com/share/video/" + s + "/"
	}
	lower := strings.ToLower(s)
	if strings.Contains(lower, "douyin.com/") && !strings.HasPrefix(lower, "http://") && !strings.HasPrefix(lower, "https://") {
		return "https://" + s
	}
	if m := awemePathRe.FindStringSubmatch(s); len(m) > 1 {
		return "https://www.iesdouyin.com/share/video/" + m[1] + "/"
	}
	return s
}

func isDigits(s string) bool {
	if s == "" {
		return false
	}
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}

func statusForResolveError(err error) int {
	switch {
	case errors.Is(err, context.DeadlineExceeded), errors.Is(err, context.Canceled):
		return http.StatusGatewayTimeout
	case errors.Is(err, douyin.ErrUnsafeURL):
		return http.StatusBadRequest
	case errors.Is(err, douyin.ErrVideoNotFound):
		return http.StatusUnprocessableEntity
	default:
		return http.StatusBadGateway
	}
}

func videoErrorMessage(err error) string {
	switch {
	case errors.Is(err, context.DeadlineExceeded), errors.Is(err, context.Canceled):
		return "解析超时（抖音页面或接口响应过慢）"
	case errors.Is(err, douyin.ErrUnsafeURL):
		return "链接不是公开可访问的 HTTP(S) 地址"
	case errors.Is(err, douyin.ErrVideoNotFound):
		return "未解析到可播放的视频（作品可能已删除、私密或抖音页面已改版）"
	default:
		return "解析失败：" + err.Error()
	}
}

func jsonInt(v any) int {
	switch x := v.(type) {
	case float64:
		return int(x)
	case int:
		return x
	case int64:
		return int(x)
	case json.Number:
		n, _ := strconv.Atoi(x.String())
		return n
	case string:
		n, _ := strconv.Atoi(strings.TrimSpace(x))
		return n
	default:
		return 0
	}
}
