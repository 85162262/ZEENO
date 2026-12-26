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
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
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
	// mediaProxyUA 与 douyin 核心下载媒体时保持一致；抖音 CDN 会拒绝
	// AVPlayer 默认的 AppleCoreMedia UA，所以改由本机核心带浏览器头代理取流。
	mediaProxyUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/90.0.4430.212 Safari/537.36"
)

var mediaProxyClient = &http.Client{
	Transport: &http.Transport{
		Proxy: http.ProxyFromEnvironment,
		DialContext: (&net.Dialer{
			Timeout:   10 * time.Second,
			KeepAlive: 30 * time.Second,
		}).DialContext,
		ResponseHeaderTimeout: 15 * time.Second,
		ForceAttemptHTTP2:     true,
		DisableCompression:    true,
	},
}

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
	opts := douyin.Options{
		HTTPTimeout:     10 * time.Second,
		DownloadTimeout: 45 * time.Second,
		CacheTTL:        15 * time.Minute,
		CacheSize:       256,
	}
	if strings.TrimSpace(dataDir) != "" {
		opts.SessionFile = filepath.Join(dataDir, "douyin_session.json")
	}
	resolver := douyin.New(opts)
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
	return newHandlerWith(resolver, live, true)
}

func newHandlerWith(resolver *douyin.Resolver, live *liveResolver, verifyProfile bool) http.Handler {
	s := &apiServer{resolver: resolver, live: live, verifyProfile: verifyProfile}
	mux := http.NewServeMux()
	mux.HandleFunc("/health", s.handleHealth)
	mux.HandleFunc("/api/v1/health", s.handleHealth)
	mux.HandleFunc("/api/v1/douyin/video", s.handleVideo)
	mux.HandleFunc("/api/v1/douyin/live", s.handleLive)
	mux.HandleFunc("/api/v1/douyin/session", s.handleSession)
	mux.HandleFunc("/api/v1/douyin/feed", s.handleFeed)
	mux.HandleFunc("/api/v1/douyin/search", s.handleSearch)
	mux.HandleFunc("/api/v1/douyin/media", s.handleMediaProxy)
	mux.HandleFunc("/api/v1/tasks/", s.handleTask)
	return mux
}

type apiServer struct {
	resolver      *douyin.Resolver
	live          *liveResolver
	verifyProfile bool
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

type douyinSessionRequest struct {
	Cookie    string `json:"cookie"`
	UserAgent string `json:"user_agent"`
	UID       string `json:"uid"`
	Nickname  string `json:"nickname"`
}

func (s *apiServer) handleSession(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeOK(w, s.resolver.SessionSummary())
	case http.MethodPost:
		r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
		var req douyinSessionRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "请求体不是合法的 JSON")
			return
		}
		summary, err := s.resolver.SetSession(req.Cookie, req.UserAgent, req.UID, req.Nickname)
		if err != nil {
			if errors.Is(err, douyin.ErrSessionInvalid) {
				writeError(w, http.StatusBadRequest, "登录 Cookie 不完整：缺少 sessionid，请在网页里完成抖音登录")
			} else {
				writeError(w, http.StatusBadRequest, "保存抖音登录态失败："+err.Error())
			}
			return
		}
		// Best-effort profile lookup: a risk-controlled query/user must not
		// block saving the cookie, the feed request is the real test.
		if s.verifyProfile {
			ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
			if verified, verr := s.resolver.VerifySession(ctx); verr == nil {
				summary = verified
			}
			cancel()
		}
		writeOK(w, summary)
	case http.MethodDelete:
		s.resolver.ClearSession()
		writeOK(w, s.resolver.SessionSummary())
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *apiServer) handleFeed(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	q := r.URL.Query()
	count := jsonInt(q.Get("count"))
	if count <= 0 {
		count = 10
	}
	refresh := jsonInt(q.Get("refresh_index"))
	if refresh < 0 {
		refresh = 0
	}
	if !s.resolver.SessionSummary().LoggedIn {
		writeError(w, http.StatusUnauthorized, "抖音未登录：请先在手机端 ZEENO 登录抖音账号")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 40*time.Second)
	defer cancel()
	page, err := s.resolver.FetchFeed(ctx, count, refresh)
	if err != nil {
		status := http.StatusBadGateway
		message := "获取推荐流失败：" + err.Error()
		switch {
		case errors.Is(err, douyin.ErrLoginRequired):
			status = http.StatusUnauthorized
			message = "抖音登录态已失效，请重新在手机端登录抖音账号"
		case errors.Is(err, douyin.ErrRateLimited):
			status = http.StatusTooManyRequests
			message = err.Error()
		case errors.Is(err, context.DeadlineExceeded), errors.Is(ctx.Err(), context.DeadlineExceeded):
			status = http.StatusGatewayTimeout
			message = "获取推荐流超时，请检查仪表网络后重试"
		}
		writeError(w, status, message)
		return
	}
	writeOK(w, page)
}

func (s *apiServer) handleSearch(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	q := r.URL.Query()
	keyword := strings.TrimSpace(q.Get("keyword"))
	if keyword == "" {
		writeError(w, http.StatusBadRequest, "缺少 keyword 参数")
		return
	}
	count := jsonInt(q.Get("count"))
	if count <= 0 {
		count = 10
	}
	if count > 20 {
		count = 20
	}
	cursor := strings.TrimSpace(q.Get("cursor"))
	if cursor == "" {
		cursor = strings.TrimSpace(q.Get("offset"))
	}
	searchID := strings.TrimSpace(q.Get("search_id"))
	if !s.resolver.SessionSummary().LoggedIn {
		writeError(w, http.StatusUnauthorized, "抖音未登录：请先在手机端 ZEENO 登录抖音账号")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 40*time.Second)
	defer cancel()
	page, err := s.resolver.Search(ctx, keyword, cursor, searchID, count)
	if err != nil {
		status := http.StatusBadGateway
		message := "搜索抖音内容失败：" + err.Error()
		switch {
		case errors.Is(err, douyin.ErrEmptyKeyword):
			status = http.StatusBadRequest
			message = "搜索关键词不能为空"
		case errors.Is(err, douyin.ErrLoginRequired):
			status = http.StatusUnauthorized
			message = "抖音登录态已失效，请重新在手机端登录抖音账号"
		case errors.Is(err, douyin.ErrRateLimited), errors.Is(err, douyin.ErrSearchVerify):
			status = http.StatusTooManyRequests
			message = err.Error()
		case errors.Is(err, context.DeadlineExceeded), errors.Is(ctx.Err(), context.DeadlineExceeded):
			status = http.StatusGatewayTimeout
			message = "搜索抖音内容超时，请检查仪表网络后重试"
		}
		writeError(w, status, message)
		return
	}
	writeOK(w, page)
}

// handleMediaProxy streams a Douyin CDN video through the local core with the
// browser User-Agent / Referer the CDN expects, preserving Range requests so
// AVPlayer can seek and preload normally.
func (s *apiServer) handleMediaProxy(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	raw := strings.TrimSpace(r.URL.Query().Get("url"))
	parsed, err := url.Parse(raw)
	if err != nil || parsed.Host == "" || (parsed.Scheme != "http" && parsed.Scheme != "https") {
		writeError(w, http.StatusBadRequest, "缺少有效的 url 参数")
		return
	}
	if !isAllowedDouyinMediaHost(parsed.Hostname()) {
		writeError(w, http.StatusBadRequest, "不支持的媒体域名")
		return
	}
	req, err := http.NewRequestWithContext(r.Context(), r.Method, raw, nil)
	if err != nil {
		writeError(w, http.StatusBadRequest, "媒体地址无效")
		return
	}
	req.Header.Set("User-Agent", mediaProxyUA)
	req.Header.Set("Referer", refererVideo)
	req.Header.Set("Accept", "*/*")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
	if rangeHeader := r.Header.Get("Range"); rangeHeader != "" {
		req.Header.Set("Range", rangeHeader)
	}
	resp, err := mediaProxyClient.Do(req)
	if err != nil {
		writeError(w, http.StatusBadGateway, "拉取媒体失败："+err.Error())
		return
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		writeError(w, http.StatusBadGateway, fmt.Sprintf("上游媒体返回 HTTP %d", resp.StatusCode))
		return
	}
	for _, key := range []string{
		"Content-Type", "Content-Length", "Content-Range",
		"Accept-Ranges", "Last-Modified", "ETag",
	} {
		if value := resp.Header.Get(key); value != "" {
			w.Header().Set(key, value)
		}
	}
	w.WriteHeader(resp.StatusCode)
	if r.Method == http.MethodHead {
		return
	}
	_, _ = io.CopyBuffer(w, resp.Body, make([]byte, 64*1024))
}

func isAllowedDouyinMediaHost(host string) bool {
	host = strings.ToLower(strings.TrimSpace(host))
	if host == "" {
		return false
	}
	suffixes := []string{
		"douyin.com", "douyinvod.com", "douyincdn.com", "douyinstatic.com",
		"amemv.com", "snssdk.com", "byteimg.com", "ixigua.com",
		"zjcdn.com", "pstatp.com", "bytedance.com", "bytecdn.cn",
	}
	for _, suffix := range suffixes {
		if host == suffix || strings.HasSuffix(host, "."+suffix) {
			return true
		}
	}
	return false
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
