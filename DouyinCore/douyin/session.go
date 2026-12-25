package douyin

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// ErrLoginRequired is returned when a recommendation feed request needs a
// signed-in Douyin web session.
var ErrLoginRequired = errors.New("douyin: login required")

// ErrRateLimited covers Douyin risk-control answers: HTTP 403/429, empty
// bodies, HTML captcha pages and API status codes such as 2154 / 9.
var ErrRateLimited = errors.New("douyin: rate limited or verification required")

// ErrSessionInvalid means the supplied cookie does not contain a Douyin login
// credential (sessionid / sessionid_ss / sid_tt).
var ErrSessionInvalid = errors.New("douyin: cookie has no login session")

const webBaseQuery = "device_platform=webapp&aid=6383&channel=channel_pc_web&pc_client_type=1&version_code=190500&version_name=19.5.0&cookie_enabled=true&screen_width=1920&screen_height=1080&browser_language=zh-CN&browser_platform=Win32&browser_name=Chrome&browser_version=90.0.4430.212&browser_online=true&engine_name=Blink&engine_version=90.0.4430.212&os_name=Windows&os_version=10&cpu_core_num=8&device_memory=8&platform=PC"

type sessionState struct {
	Cookie    string    `json:"cookie"`
	UserAgent string    `json:"user_agent"`
	UID       string    `json:"uid,omitempty"`
	Nickname  string    `json:"nickname,omitempty"`
	UpdatedAt time.Time `json:"updated_at,omitempty"`
}

// SessionSummary is the public, cookie-free description of the stored login.
type SessionSummary struct {
	LoggedIn    bool   `json:"logged_in"`
	Verified    bool   `json:"verified"`
	UID         string `json:"uid,omitempty"`
	Nickname    string `json:"nickname,omitempty"`
	CookieCount int    `json:"cookie_count"`
	UpdatedAt   string `json:"updated_at,omitempty"`
}

func (r *Resolver) currentSession() sessionState {
	r.sessionMu.RLock()
	defer r.sessionMu.RUnlock()
	return r.session
}

func (r *Resolver) loadSessionFile() {
	if r.sessionFile == "" {
		return
	}
	data, err := os.ReadFile(r.sessionFile)
	if err != nil || len(data) == 0 {
		return
	}
	var s sessionState
	if json.Unmarshal(data, &s) != nil {
		return
	}
	s.Cookie = normalizeCookieHeader(s.Cookie)
	if !hasLoginCookie(s.Cookie) {
		return
	}
	s.UserAgent = cleanUserAgent(s.UserAgent)
	r.sessionMu.Lock()
	r.session = s
	r.sessionMu.Unlock()
}

func (r *Resolver) persistSession(s sessionState) {
	if r.sessionFile == "" {
		return
	}
	if err := os.MkdirAll(filepath.Dir(r.sessionFile), 0o700); err != nil {
		return
	}
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return
	}
	tmp := r.sessionFile + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return
	}
	if err := os.Rename(tmp, r.sessionFile); err != nil {
		_ = os.Remove(tmp)
	}
}

func cleanUserAgent(ua string) string {
	ua = strings.TrimSpace(strings.ReplaceAll(strings.ReplaceAll(ua, "\r", " "), "\n", " "))
	if ua == "" || len(ua) > 512 || !strings.HasPrefix(ua, "Mozilla/") {
		return apiUA
	}
	return ua
}

func normalizeCookieHeader(raw string) string {
	raw = strings.ReplaceAll(raw, "\r", ";")
	raw = strings.ReplaceAll(raw, "\n", ";")
	seen := map[string]bool{}
	var parts []string
	for _, chunk := range strings.Split(raw, ";") {
		chunk = strings.TrimSpace(chunk)
		if chunk == "" {
			continue
		}
		idx := strings.IndexByte(chunk, '=')
		if idx <= 0 {
			continue
		}
		name := strings.TrimSpace(chunk[:idx])
		value := strings.TrimSpace(chunk[idx+1:])
		if name == "" || value == "" || len(name) > 128 || len(value) > 8192 {
			continue
		}
		bad := false
		for _, c := range name {
			if c <= 0x20 || c >= 0x7f || strings.ContainsRune("()<>@,;:\\\"/[]?={}", c) {
				bad = true
				break
			}
		}
		if bad || seen[name] {
			continue
		}
		seen[name] = true
		parts = append(parts, name+"="+value)
		if len(parts) >= 120 {
			break
		}
	}
	out := strings.Join(parts, "; ")
	if len(out) > 32768 {
		return ""
	}
	return out
}

func parseCookieMap(cookie string) map[string]string {
	out := map[string]string{}
	for _, chunk := range strings.Split(cookie, ";") {
		idx := strings.IndexByte(chunk, '=')
		if idx <= 0 {
			continue
		}
		name := strings.TrimSpace(chunk[:idx])
		value := strings.TrimSpace(chunk[idx+1:])
		if name != "" && value != "" {
			out[name] = value
		}
	}
	return out
}

func hasLoginCookie(cookie string) bool {
	m := parseCookieMap(cookie)
	for _, key := range []string{"sessionid", "sessionid_ss", "sid_tt"} {
		if v := strings.TrimSpace(m[key]); len(v) >= 8 && !strings.EqualFold(v, "undefined") && !strings.EqualFold(v, "null") {
			return true
		}
	}
	return false
}

// SetSession stores a Douyin web login cookie + matching User-Agent. The core
// rejects cookies that carry no login credential so the UI can ask the user to
// finish logging in instead of silently serving guest traffic.
func (r *Resolver) SetSession(cookie, userAgent, uid, nickname string) (SessionSummary, error) {
	cookie = normalizeCookieHeader(cookie)
	if !hasLoginCookie(cookie) {
		return r.SessionSummary(), ErrSessionInvalid
	}
	s := sessionState{
		Cookie:    cookie,
		UserAgent: cleanUserAgent(userAgent),
		UID:       strings.TrimSpace(uid),
		Nickname:  strings.TrimSpace(nickname),
		UpdatedAt: time.Now(),
	}
	r.sessionMu.Lock()
	r.session = s
	r.sessionMu.Unlock()
	resetSearchEndpointCooldown()
	r.persistSession(s)
	return r.SessionSummary(), nil
}

// ClearSession removes the stored login cookie and its file.
func (r *Resolver) ClearSession() {
	r.sessionMu.Lock()
	r.session = sessionState{}
	r.sessionMu.Unlock()
	if r.sessionFile != "" {
		_ = os.Remove(r.sessionFile)
		_ = os.Remove(r.sessionFile + ".tmp")
	}
}

// SessionSummary reports login state without exposing cookie values.
func (r *Resolver) SessionSummary() SessionSummary {
	s := r.currentSession()
	cookies := parseCookieMap(s.Cookie)
	out := SessionSummary{
		LoggedIn:    hasLoginCookie(s.Cookie),
		UID:         s.UID,
		Nickname:    s.Nickname,
		CookieCount: len(cookies),
		Verified:    s.UID != "" || s.Nickname != "",
	}
	if !s.UpdatedAt.IsZero() {
		out.UpdatedAt = s.UpdatedAt.Format(time.RFC3339)
	}
	return out
}

// UserAgent returns the User-Agent paired with the current login cookie.
func (r *Resolver) UserAgent() string {
	return cleanUserAgent(r.currentSession().UserAgent)
}

// mergedCookieHeader adds cookies from the shared jar (such as ttwid fetched
// by ensureTtwid) when they are missing from the stored login cookie.
func (r *Resolver) mergedCookieHeader() string {
	s := r.currentSession()
	base := normalizeCookieHeader(s.Cookie)
	cookies := parseCookieMap(base)
	var extra []string
	if r.jar != nil {
		for _, raw := range []string{"https://www.douyin.com/", "https://live.douyin.com/"} {
			u, err := url.Parse(raw)
			if err != nil {
				continue
			}
			for _, c := range r.jar.Cookies(u) {
				if c == nil || c.Name == "" || c.Value == "" {
					continue
				}
				if _, ok := cookies[c.Name]; ok {
					continue
				}
				cookies[c.Name] = c.Value
				extra = append(extra, c.Name+"="+c.Value)
			}
		}
	}
	if len(extra) == 0 {
		return base
	}
	return normalizeCookieHeader(base + "; " + strings.Join(extra, "; "))
}

// signedWebQuery builds the shared web query string + verifyFp/fp + msToken
// and signs it with a_bogus. extra must already be percent-encoded and must
// not start with '&'.
func (r *Resolver) signedWebQuery(extra string) string {
	s := r.currentSession()
	cookies := parseCookieMap(s.Cookie)
	q := webBaseQuery

	fp := strings.TrimSpace(cookies["s_v_web_id"])
	if fp == "" {
		fp = genVerifyFp()
	}
	q += "&verifyFp=" + url.QueryEscape(fp) + "&fp=" + url.QueryEscape(fp)

	if extra != "" {
		q += "&" + extra
	}

	ms := strings.TrimSpace(cookies["msToken"])
	if ms == "" {
		ms = randomAlphaNum(107)
	}
	q += "&msToken=" + url.QueryEscape(ms)
	return withABogus(q)
}

func randomAlphaNum(n int) string {
	const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	if n <= 0 {
		return ""
	}
	buf := make([]byte, n)
	randBytes := make([]byte, n)
	if _, err := rand.Read(randBytes); err != nil {
		seed := time.Now().UnixNano()
		for i := range buf {
			seed = seed*6364136223846793005 + 1442695040888963407
			buf[i] = alphabet[uint64(seed)%uint64(len(alphabet))]
		}
		return string(buf)
	}
	for i, b := range randBytes {
		buf[i] = alphabet[int(b)%len(alphabet)]
	}
	return string(buf)
}

func genVerifyFp() string {
	ts := strconv.FormatInt(time.Now().UnixMilli(), 36)
	return "verify_" + ts + "_" + randomAlphaNum(8) + "_" + randomAlphaNum(4) + "_" +
		randomAlphaNum(4) + "_" + randomAlphaNum(4) + "_" + randomAlphaNum(12)
}

// doWebGET performs a GET for a signed Douyin web endpoint using the stored
// login cookie and User-Agent. It never attaches the shared cookie jar: the
// Cookie header already carries the merged cookie string.
func (r *Resolver) doWebGET(ctx context.Context, rawURL string) ([]byte, int, error) {
	if !r.isPublicHTTPURL(rawURL) {
		return nil, 0, ErrUnsafeURL
	}
	s := r.currentSession()
	cookie := r.mergedCookieHeader()
	if !hasLoginCookie(cookie) {
		return nil, 0, ErrLoginRequired
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, 0, err
	}
	ua := cleanUserAgent(s.UserAgent)
	req.Header.Set("User-Agent", ua)
	req.Header.Set("Accept", "application/json, text/plain, */*")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
	req.Header.Set("Agw-Js-Conv", "str")
	req.Header.Set("Referer", "https://www.douyin.com/")
	req.Header.Set("Cookie", cookie)
	if m := parseCookieMap(cookie); m["UIFID"] != "" {
		req.Header.Set("uifid", m["UIFID"])
		req.Header.Set("x-tt-argus", "1")
	}
	client := r.newHTTPClient(15*time.Second, false)
	resp, err := client.Do(req)
	if err != nil {
		return nil, 0, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return nil, resp.StatusCode, err
	}
	return body, resp.StatusCode, nil
}

// fetchWebJSON GETs a signed endpoint and decodes its JSON object. Douyin's
// risk-control answers (login expired, captcha HTML, empty body, 403/429) are
// mapped to ErrLoginRequired / ErrRateLimited.
func (r *Resolver) fetchWebJSON(ctx context.Context, endpoint string) (map[string]any, error) {
	body, status, err := r.doWebGET(ctx, endpoint)
	if err != nil {
		return nil, err
	}
	return decodeWebJSON(body, status)
}

// decodeWebJSON maps Douyin's risk-control and API replies to Go errors.
func decodeWebJSON(body []byte, status int) (map[string]any, error) {
	trimmed := strings.TrimSpace(string(body))
	if status == http.StatusUnauthorized {
		return nil, ErrLoginRequired
	}
	if status == http.StatusTooManyRequests || status == http.StatusForbidden {
		return nil, fmt.Errorf("%w: 抖音拒绝请求（HTTP %d），请稍后再试", ErrRateLimited, status)
	}
	if status >= 500 {
		return nil, fmt.Errorf("抖音服务暂时不可用（HTTP %d）", status)
	}
	if trimmed == "" {
		return nil, fmt.Errorf("%w: 抖音返回空响应，可能登录态失效或触发风控", ErrRateLimited)
	}
	if strings.HasPrefix(trimmed, "<") {
		return nil, fmt.Errorf("%w: 抖音返回了验证页面，请稍后再试或重新登录", ErrRateLimited)
	}
	var root map[string]any
	if err := json.Unmarshal(body, &root); err != nil {
		return nil, fmt.Errorf("%w: 无法解析抖音响应", ErrRateLimited)
	}
	code := int(jsonInt64(root["status_code"]))
	msg := strings.TrimSpace(stringValue(root["status_msg"]))
	if code != 0 {
		lowerMsg := strings.ToLower(msg)
		switch {
		case code == 8 || code == 2483 || strings.Contains(msg, "未登录") || strings.Contains(lowerMsg, "not login") || strings.Contains(lowerMsg, "login"):
			return nil, ErrLoginRequired
		case code == 2154 || code == 9 || strings.Contains(msg, "验证") || strings.Contains(lowerMsg, "verify") || strings.Contains(lowerMsg, "captcha") || strings.Contains(lowerMsg, "risk"):
			if msg == "" {
				msg = "触发安全验证"
			}
			return nil, fmt.Errorf("%w: %s（%d）", ErrRateLimited, msg, code)
		default:
			if msg == "" {
				msg = "接口返回异常"
			}
			return nil, &FeedAPIError{Code: code, Message: msg}
		}
	}
	return root, nil
}

// FeedAPIError describes a non-risk API error returned by Douyin.
type FeedAPIError struct {
	Code    int
	Message string
}

func (e *FeedAPIError) Error() string {
	return fmt.Sprintf("抖音接口返回错误（%d）：%s", e.Code, e.Message)
}

func stringValue(v any) string {
	switch x := v.(type) {
	case string:
		return strings.TrimSpace(x)
	case float64:
		return strconv.FormatInt(int64(x), 10)
	case json.Number:
		return x.String()
	default:
		return ""
	}
}

// VerifySession best-effort calls /aweme/v1/web/query/user/ to fill in the
// account uid / nickname. A missing profile field does not clear the login:
// the sessionid cookie remains the source of truth.
func (r *Resolver) VerifySession(ctx context.Context) (SessionSummary, error) {
	summary := r.SessionSummary()
	if !summary.LoggedIn {
		return summary, ErrLoginRequired
	}
	endpoint := "https://www.douyin.com/aweme/v1/web/query/user/?" + r.signedWebQuery("")
	root, err := r.fetchWebJSON(ctx, endpoint)
	if err != nil {
		return r.SessionSummary(), err
	}
	uid := findJSONString(root, 0, "user_id_str", "uid", "user_id", "uid_str")
	nickname := findJSONString(root, 0, "nickname", "user_name", "screen_name")
	if uid != "" || nickname != "" {
		r.sessionMu.Lock()
		if uid != "" {
			r.session.UID = uid
		}
		if nickname != "" {
			r.session.Nickname = nickname
		}
		s := r.session
		r.sessionMu.Unlock()
		r.persistSession(s)
	}
	return r.SessionSummary(), nil
}

const maxJSONSearchDepth = 5

func findJSONString(node any, depth int, keys ...string) string {
	if depth > maxJSONSearchDepth || node == nil {
		return ""
	}
	m, ok := node.(map[string]any)
	if !ok {
		return ""
	}
	// Prefer the conventional profile containers before scanning other keys.
	for _, container := range []string{"user", "user_info", "data", "user_detail", "user_profile"} {
		if child, ok := m[container]; ok {
			if v := findJSONString(child, depth+1, keys...); v != "" {
				return v
			}
		}
	}
	for _, key := range keys {
		if raw, ok := m[key]; ok {
			if s := stringValue(raw); s != "" {
				return s
			}
		}
	}
	for k, child := range m {
		if k == "user" || k == "user_info" || k == "data" || k == "user_detail" || k == "user_profile" {
			continue
		}
		if v := findJSONString(child, depth+1, keys...); v != "" {
			return v
		}
	}
	return ""
}
