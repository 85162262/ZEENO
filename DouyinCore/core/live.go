package core

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

const liveUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

var (
	errLiveNotFound      = errors.New("直播间不存在或未开播")
	errEmptyLiveResponse = errors.New("直播接口返回空响应")
	liveURLRe            = regexp.MustCompile(`https?://[^\s"'<>，。！？、；：]+`)
	liveRoomPathRe       = regexp.MustCompile(`/(\d{15,})`)
)

type liveResolver struct {
	mu       sync.Mutex
	client   *http.Client
	warmedAt time.Time
}

type liveCover struct {
	URL string `json:"url"`
}

type liveStream struct {
	URL     string `json:"url"`
	Format  string `json:"format"`
	Quality string `json:"quality"`
}

type liveData struct {
	Title       string            `json:"title"`
	Description string            `json:"description"`
	IsLive      bool              `json:"is_live"`
	Status      int               `json:"status,omitempty"`
	Cover       liveCover         `json:"cover"`
	Access      map[string]string `json:"access"`
	Author      map[string]any    `json:"author,omitempty"`
	Streams     []liveStream      `json:"streams"`
	RoomID      string            `json:"room_id,omitempty"`
	WebPageURL  string            `json:"web_page_url,omitempty"`
	Source      string            `json:"source"`
}

func newLiveResolver() *liveResolver {
	jar, _ := cookiejar.New(nil)
	return &liveResolver{
		client: &http.Client{
			Jar:     jar,
			Timeout: 15 * time.Second,
		},
	}
}

// resolve accepts a live.douyin.com URL, a share text containing one, a
// v.douyin.com short link, a web_rid or a broadcast room_id.
func (l *liveResolver) resolve(ctx context.Context, raw string) (*liveData, error) {
	webRID, roomID := l.parseTargets(ctx, raw)
	var firstErr error

	if webRID != "" {
		data, err := l.fetchByWebRID(ctx, webRID)
		if err == nil {
			return data, nil
		}
		firstErr = err
	}
	if roomID != "" {
		data, err := l.fetchByRoomID(ctx, roomID)
		if err == nil {
			return data, nil
		}
		if firstErr == nil {
			firstErr = err
		}
	}
	// A numeric input may be either a web_rid or a broadcast room_id; try the
	// other lookup before giving up.
	if webRID != "" && roomID == "" {
		if data, err := l.fetchByRoomID(ctx, webRID); err == nil {
			return data, nil
		}
	}
	if roomID != "" && webRID == "" {
		if data, err := l.fetchByWebRID(ctx, roomID); err == nil {
			return data, nil
		}
	}
	if webRID == "" && roomID == "" {
		return nil, fmt.Errorf("无法识别直播间链接或房间号：%s", strings.TrimSpace(raw))
	}
	if firstErr == nil {
		firstErr = errLiveNotFound
	}
	return nil, firstErr
}

func (l *liveResolver) parseTargets(ctx context.Context, raw string) (webRID, roomID string) {
	s := strings.TrimSpace(raw)
	if s == "" {
		return "", ""
	}
	if m := liveURLRe.FindString(s); m != "" {
		s = strings.TrimRight(m, ".,;:!?)]}，。；：！？、）】》」』’”")
	}
	if isDigits(s) {
		if len(s) >= 15 {
			return "", s
		}
		return s, ""
	}
	lower := strings.ToLower(s)
	if !strings.HasPrefix(lower, "http://") && !strings.HasPrefix(lower, "https://") {
		if strings.Contains(lower, "live.douyin.com/") || strings.Contains(lower, "v.douyin.com/") {
			s = "https://" + strings.TrimLeft(s, "/")
		} else {
			return "", ""
		}
	}

	u, err := url.Parse(s)
	if err != nil {
		return "", ""
	}
	host := strings.ToLower(u.Hostname())
	if host == "v.douyin.com" {
		s = l.followRedirects(ctx, s)
		u, err = url.Parse(s)
		if err != nil {
			return "", ""
		}
		host = strings.ToLower(u.Hostname())
	}

	q := u.Query()
	if rid := strings.TrimSpace(q.Get("room_id")); isDigits(rid) {
		roomID = rid
	}
	if rid := strings.TrimSpace(q.Get("web_rid")); isDigits(rid) {
		webRID = rid
	}
	if host == "live.douyin.com" || strings.HasSuffix(host, ".live.douyin.com") {
		seg := strings.Trim(u.Path, "/")
		if seg != "" {
			first := strings.Split(seg, "/")[0]
			if isDigits(first) {
				webRID = first
			}
		}
		return webRID, roomID
	}
	if strings.Contains(host, "amemv.com") {
		if m := liveRoomPathRe.FindStringSubmatch(u.Path); len(m) > 1 && roomID == "" {
			roomID = m[1]
		}
		if roomID == "" {
			if rid := strings.TrimSpace(q.Get("liveId")); isDigits(rid) {
				roomID = rid
			}
		}
	}
	return webRID, roomID
}

func (l *liveResolver) followRedirects(ctx context.Context, raw string) string {
	current := raw
	noRedirect := &http.Client{
		Jar:     l.client.Jar,
		Timeout: 10 * time.Second,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	for hop := 0; hop < 5; hop++ {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, current, nil)
		if err != nil {
			return current
		}
		req.Header.Set("User-Agent", liveUA)
		req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
		resp, err := noRedirect.Do(req)
		if err != nil {
			return current
		}
		location := strings.TrimSpace(resp.Header.Get("Location"))
		resp.Body.Close()
		if location == "" || resp.StatusCode < 300 || resp.StatusCode >= 400 {
			return current
		}
		base, err := url.Parse(current)
		if err != nil {
			return current
		}
		next, err := base.Parse(location)
		if err != nil {
			return current
		}
		current = next.String()
		if strings.Contains(strings.ToLower(current), "live.douyin.com/") {
			return current
		}
	}
	return current
}

func (l *liveResolver) warm(ctx context.Context, roomURL string) error {
	l.mu.Lock()
	already := roomURL == "" && time.Since(l.warmedAt) < 30*time.Minute
	l.mu.Unlock()
	if already {
		return nil
	}
	target := "https://live.douyin.com/"
	if roomURL != "" {
		target = roomURL
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", liveUA)
	req.Header.Set("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
	resp, err := l.client.Do(req)
	if err != nil {
		return err
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 2<<20))
	resp.Body.Close()
	if resp.StatusCode >= 400 {
		return fmt.Errorf("直播页面 HTTP %d", resp.StatusCode)
	}
	l.mu.Lock()
	l.warmedAt = time.Now()
	l.mu.Unlock()
	return nil
}

func (l *liveResolver) fetchByWebRID(ctx context.Context, webRID string) (*liveData, error) {
	if !isDigits(webRID) {
		return nil, fmt.Errorf("直播间号格式不正确：%s", webRID)
	}
	_ = l.warm(ctx, "")
	params := url.Values{}
	params.Set("aid", "6383")
	params.Set("app_name", "douyin_web")
	params.Set("live_id", "1")
	params.Set("device_platform", "web")
	params.Set("language", "zh-CN")
	params.Set("enter_from", "web_live")
	params.Set("cookie_enabled", "true")
	params.Set("screen_width", "1920")
	params.Set("screen_height", "1080")
	params.Set("browser_language", "zh-CN")
	params.Set("browser_platform", "Win32")
	params.Set("browser_name", "Chrome")
	params.Set("browser_version", "131.0.0.0")
	params.Set("web_rid", webRID)
	params.Set("enter_source", "")
	params.Set("is_need_double_stream", "false")
	endpoint := "https://live.douyin.com/webcast/room/web/enter/?" + params.Encode()
	referer := "https://live.douyin.com/" + webRID

	root, err := l.getJSON(ctx, endpoint, referer)
	if errors.Is(err, errEmptyLiveResponse) {
		_ = l.warm(ctx, referer)
		root, err = l.getJSON(ctx, endpoint, referer)
	}
	if err != nil {
		if errors.Is(err, errEmptyLiveResponse) {
			return nil, errors.New("直播接口返回空响应（可能被风控，请稍后重试或填写直播链接）")
		}
		return nil, err
	}
	return parseWebEnter(root, webRID)
}

func (l *liveResolver) fetchByRoomID(ctx context.Context, roomID string) (*liveData, error) {
	if !isDigits(roomID) {
		return nil, fmt.Errorf("房间号格式不正确：%s", roomID)
	}
	params := url.Values{}
	params.Set("type_id", "0")
	params.Set("live_id", "1")
	params.Set("room_id", roomID)
	params.Set("app_id", "1128")
	endpoint := "https://webcast.amemv.com/webcast/room/reflow/info/?" + params.Encode()
	root, err := l.getJSON(ctx, endpoint, "https://live.douyin.com/")
	if err != nil {
		return nil, err
	}
	return parseReflowInfo(root)
}

func (l *liveResolver) getJSON(ctx context.Context, endpoint, referer string) (map[string]any, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", liveUA)
	req.Header.Set("Accept", "application/json, text/plain, */*")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
	req.Header.Set("Referer", referer)
	req.Header.Set("Origin", "https://live.douyin.com")
	resp, err := l.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode >= 400 {
		return nil, fmt.Errorf("直播接口 HTTP %d", resp.StatusCode)
	}
	if len(bytes.TrimSpace(body)) == 0 {
		return nil, errEmptyLiveResponse
	}
	var root map[string]any
	if err := json.Unmarshal(body, &root); err != nil {
		return nil, errors.New("直播接口响应不是有效 JSON")
	}
	return root, nil
}

func parseWebEnter(root map[string]any, webRID string) (*liveData, error) {
	if code := jsonInt(root["status_code"]); code != 0 {
		msg := liveAPIMessage(root)
		if msg == "" {
			msg = fmt.Sprintf("直播接口返回 status_code=%d", code)
		}
		return nil, fmt.Errorf("直播间不存在或未开播：%s", msg)
	}
	dataMap, _ := root["data"].(map[string]any)
	if dataMap == nil {
		return nil, errLiveNotFound
	}
	rooms, _ := dataMap["data"].([]any)
	if len(rooms) == 0 {
		return nil, errLiveNotFound
	}
	room, _ := rooms[0].(map[string]any)
	if room == nil {
		return nil, errLiveNotFound
	}
	anchor, _ := dataMap["user"].(map[string]any)
	return buildLiveData(room, anchor, webRID), nil
}

func parseReflowInfo(root map[string]any) (*liveData, error) {
	if code := jsonInt(root["status_code"]); code != 0 {
		msg := liveAPIMessage(root)
		if msg == "" {
			msg = fmt.Sprintf("直播接口返回 status_code=%d", code)
		}
		return nil, fmt.Errorf("直播间不存在或未开播：%s", msg)
	}
	dataMap, _ := root["data"].(map[string]any)
	if dataMap == nil {
		return nil, errLiveNotFound
	}
	room, _ := dataMap["room"].(map[string]any)
	if room == nil {
		return nil, errLiveNotFound
	}
	anchor, _ := room["owner"].(map[string]any)
	if anchor == nil {
		anchor, _ = dataMap["user"].(map[string]any)
	}
	webRID := stringValue(anchor["web_rid"])
	return buildLiveData(room, anchor, webRID), nil
}

func buildLiveData(room, anchor map[string]any, webRID string) *liveData {
	status := jsonInt(room["status"])
	isLive := status == 2
	title := stringValue(room["title"])
	if title == "" {
		title = "抖音直播"
	}
	desc := "未开播"
	if isLive {
		desc = "正在直播"
	}
	streams := parseLiveStreams(room["stream_url"])
	if !isLive {
		streams = nil
	}
	data := &liveData{
		Title:       title,
		Description: desc,
		IsLive:      isLive,
		Status:      status,
		Cover:       liveCover{URL: firstURL(room["cover"])},
		Access:      map[string]string{"referer": "https://live.douyin.com/"},
		Streams:     streams,
		RoomID:      webRID,
		Source:      serviceName,
	}
	if webRID != "" {
		data.WebPageURL = "https://live.douyin.com/" + webRID
	}
	if author := authorMap(anchor); len(author) > 0 {
		data.Author = author
	}
	return data
}

func parseLiveStreams(raw any) []liveStream {
	streamMap, _ := raw.(map[string]any)
	if streamMap == nil {
		return nil
	}
	var out []liveStream
	seen := map[string]bool{}
	add := func(quality, rawURL string) {
		u := strings.TrimSpace(rawURL)
		if u == "" || seen[u] || (!strings.HasPrefix(u, "http://") && !strings.HasPrefix(u, "https://")) {
			return
		}
		seen[u] = true
		if quality == "" {
			quality = "HD1"
		}
		out = append(out, liveStream{URL: u, Format: "hls", Quality: strings.ToUpper(quality)})
	}
	if hlsMap, ok := streamMap["hls_pull_url_map"].(map[string]any); ok {
		keys := make([]string, 0, len(hlsMap))
		for k := range hlsMap {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		for _, quality := range keys {
			if u, ok := hlsMap[quality].(string); ok {
				add(quality, u)
			}
		}
	}
	if len(out) == 0 {
		if u := stringValue(streamMap["hls_pull_url"]); u != "" {
			add("HD1", u)
		}
	}
	return out
}

func authorMap(anchor map[string]any) map[string]any {
	if anchor == nil {
		return nil
	}
	out := map[string]any{}
	if nickname := stringValue(anchor["nickname"]); nickname != "" {
		out["nickname"] = nickname
	}
	if avatar := firstURL(anchor["avatar_thumb"]); avatar != "" {
		out["avatar"] = avatar
	}
	if secUID := stringValue(anchor["sec_uid"]); secUID != "" {
		out["sec_uid"] = secUID
	}
	if uid := stringValue(anchor["id_str"]); uid != "" {
		out["uid"] = uid
	}
	return out
}

func firstURL(raw any) string {
	switch v := raw.(type) {
	case string:
		if strings.HasPrefix(v, "http://") || strings.HasPrefix(v, "https://") {
			return v
		}
	case []any:
		for _, item := range v {
			if u := firstURL(item); u != "" {
				return u
			}
		}
	case map[string]any:
		for _, key := range []string{"url_list", "urls", "url", "cover"} {
			if u := firstURL(v[key]); u != "" {
				return u
			}
		}
	}
	return ""
}

func stringValue(raw any) string {
	switch v := raw.(type) {
	case string:
		return strings.TrimSpace(v)
	case json.Number:
		return v.String()
	case float64:
		return fmt.Sprintf("%.0f", v)
	case int:
		return fmt.Sprintf("%d", v)
	case int64:
		return fmt.Sprintf("%d", v)
	default:
		return ""
	}
}

func liveAPIMessage(root map[string]any) string {
	if dataMap, ok := root["data"].(map[string]any); ok {
		for _, key := range []string{"message", "prompts", "description"} {
			if msg := stringValue(dataMap[key]); msg != "" {
				return msg
			}
		}
	}
	for _, key := range []string{"message", "prompts", "description"} {
		if msg := stringValue(root[key]); msg != "" {
			return msg
		}
	}
	return ""
}
