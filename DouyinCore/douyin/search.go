package douyin

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

// ErrEmptyKeyword is returned when a search is requested without a keyword.
var ErrEmptyKeyword = errors.New("douyin: empty search keyword")

// ErrSearchVerify means Douyin answered status 0 with search_nil_type=verify_check.
var ErrSearchVerify = errors.New("抖音搜索需要验证")

const (
	// 2026-11 实测可用的搜索请求身份：UA 与 query 里的 browser_version 必须一致，
	// 新版 a_bogus 会把 UA 编进签名。
	searchUA        = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
	searchBaseQuery = "device_platform=webapp&aid=6383&channel=channel_pc_web&pc_client_type=1&version_code=190500&version_name=19.5.0&cookie_enabled=true&screen_width=1920&screen_height=1080&browser_language=zh-CN&browser_platform=Win32&browser_name=Chrome&browser_version=130.0.0.0&browser_online=true&engine_name=Blink&engine_version=130.0.0.0&os_name=Windows&os_version=10&cpu_core_num=8&device_memory=8&platform=PC"

	searchVideoEndpoint   = "https://www.douyin.com/aweme/v1/web/search/item/"
	searchGeneralEndpoint = "https://www.douyin.com/aweme/v1/web/general/search/single/"
)

var searchRequestSigner = newSearchSigner(searchUA)

// 抖音搜索的「综合」和「视频」是两个独立接口，一个通道被 verify_check 限额后，
// 另一个通道通常还能用（2026-11 实测的 MyDouyin 项目同样采用 5 分钟冷却 + 切换通道）。
const searchVerifyCooldown = 5 * time.Minute

var (
	searchCooldownMu          sync.Mutex
	searchGeneralBlockedUntil time.Time
	searchVideoBlockedUntil   time.Time
)

func searchEndpointBlocked(channel string) bool {
	searchCooldownMu.Lock()
	defer searchCooldownMu.Unlock()
	now := time.Now()
	if channel == "aweme_general" {
		return now.Before(searchGeneralBlockedUntil)
	}
	return now.Before(searchVideoBlockedUntil)
}

func markSearchEndpointBlocked(channel string) {
	searchCooldownMu.Lock()
	defer searchCooldownMu.Unlock()
	until := time.Now().Add(searchVerifyCooldown)
	if channel == "aweme_general" {
		searchGeneralBlockedUntil = until
	} else {
		searchVideoBlockedUntil = until
	}
}

func clearSearchEndpointCooldown(channel string) {
	searchCooldownMu.Lock()
	defer searchCooldownMu.Unlock()
	if channel == "aweme_general" {
		searchGeneralBlockedUntil = time.Time{}
	} else {
		searchVideoBlockedUntil = time.Time{}
	}
}

func resetSearchEndpointCooldown() {
	searchCooldownMu.Lock()
	defer searchCooldownMu.Unlock()
	searchGeneralBlockedUntil = time.Time{}
	searchVideoBlockedUntil = time.Time{}
}

// SearchPage is one page of Douyin video search results.
type SearchPage struct {
	Items      []FeedItem `json:"items"`
	NextCursor string     `json:"cursor"`
	SearchID   string     `json:"search_id,omitempty"`
	HasMore    bool       `json:"has_more"`
	// RawCount 是接口 data 数组的原始条数，便于区分"接口空结果"与"解析后无可播视频"。
	RawCount int    `json:"raw_count,omitempty"`
	Source   string `json:"source,omitempty"`
	// NilType / NilItem 是抖音在 status_code=0 且空结果时给出的 search_nil_info。
	// 常见值：need_login（登录态不被搜索接口接受）、verify_check（搜索风控验证）。
	NilType string `json:"nil_type,omitempty"`
	NilItem string `json:"nil_item,omitempty"`
}

// Search fetches Douyin video search results for keyword using the stored web
// login session. cursor is the offset returned by the previous page as
// next_cursor; search_id is the logid from the previous page. Both are
// empty/0 for the first page.
//
// The web search endpoint requires a signed-in session; guests receive a
// login-required error from Douyin. An empty status-0 reply may instead carry
// search_nil_info (need_login / verify_check), which is mapped to a clear error.
func (r *Resolver) Search(ctx context.Context, keyword, cursor, searchID string, count int) (*SearchPage, error) {
	keyword = strings.TrimSpace(keyword)
	if keyword == "" {
		return nil, ErrEmptyKeyword
	}
	if !r.SessionSummary().LoggedIn {
		return nil, ErrLoginRequired
	}
	if count <= 0 {
		count = 10
	}
	if count > 20 {
		count = 20
	}
	cursor = strings.TrimSpace(cursor)
	if cursor == "" {
		cursor = "0"
	}
	searchID = strings.TrimSpace(searchID)

	if media := parseCookieMap(r.currentSession().Cookie); media["ttwid"] == "" {
		r.ensureTtwid(context.WithoutCancel(ctx), nil)
	}

	maxBytes := int64(feedPreferredMaxSize)
	if r.opts.MaxPlaySize > 0 {
		maxBytes = r.opts.MaxPlaySize
	}

	channels := []string{"aweme_general", "aweme_video_web"}
	generalBlocked := searchEndpointBlocked("aweme_general")
	videoBlocked := searchEndpointBlocked("aweme_video_web")
	if generalBlocked && videoBlocked {
		return nil, fmt.Errorf("%w：两个搜索通道都在冷却，请约 5 分钟后再试", ErrSearchVerify)
	}
	if generalBlocked {
		channels = []string{"aweme_video_web", "aweme_general"}
	}

	var candidate *SearchPage
	var verifyErr error
	for _, channel := range channels {
		if searchEndpointBlocked(channel) {
			continue
		}
		page, err := r.searchChannel(ctx, channel, keyword, cursor, searchID, count, maxBytes)
		if err == nil {
			clearSearchEndpointCooldown(channel)
			if len(page.Items) > 0 {
				return page, nil
			}
			if candidate == nil || page.RawCount > 0 || page.NilType != "" || page.NilItem != "" {
				candidate = page
			}
			continue
		}
		if errors.Is(err, ErrLoginRequired) {
			return nil, fmt.Errorf("%w: 抖音搜索要求重新登录（need_login），请在手机端重新登录抖音并同步登录态", ErrLoginRequired)
		}
		if errors.Is(err, ErrSearchVerify) {
			// 这个通道要验证：冷却 5 分钟并立即切换另一个通道。
			markSearchEndpointBlocked(channel)
			verifyErr = err
			continue
		}
		if candidate != nil {
			return candidate, nil
		}
		return nil, err
	}
	if candidate != nil {
		return candidate, nil
	}
	if verifyErr != nil {
		return nil, fmt.Errorf("%w（verify_check）：短时间连续搜索容易触发，已自动冷却 5 分钟，请稍后再试", ErrSearchVerify)
	}
	return &SearchPage{Items: []FeedItem{}, NextCursor: cursor}, nil
}

func (r *Resolver) searchChannel(ctx context.Context, channel, keyword, cursor, searchID string, count int, maxBytes int64) (*SearchPage, error) {
	endpoint := searchGeneralEndpoint
	source := "general"
	if channel == "aweme_video_web" {
		endpoint = searchVideoEndpoint
		source = "video"
	}
	page, err := r.searchAttempt(ctx, endpoint, keyword, cursor, searchID, count, channel, maxBytes, false)
	if page != nil {
		page.Source = source
	}
	return page, err
}

func (r *Resolver) searchAttempt(ctx context.Context, endpoint, keyword, cursor, searchID string, count int, channel string, maxBytes int64, freshFP bool) (*SearchPage, error) {
	extra := buildSearchExtra(keyword, cursor, searchID, count, channel)
	fullURL := endpoint + "?" + r.signedSearchQuery(extra, freshFP)
	root, err := r.fetchSearchJSON(ctx, fullURL)
	if err != nil {
		return nil, err
	}
	page := r.parseSearchPage(root, cursor, maxBytes)
	if channel == "aweme_general" {
		page.Source = "general"
	} else {
		page.Source = "video"
	}
	page.NilType, page.NilItem = searchNilInfo(root)

	if len(page.Items) == 0 && page.RawCount == 0 {
		switch {
		case page.NilType == "need_login":
			return nil, fmt.Errorf("%w: 抖音返回需要登录（need_login）", ErrLoginRequired)
		case page.NilType == "verify_check" || page.NilItem == "verify_check":
			return nil, ErrSearchVerify
		}
	}
	return page, nil
}

func buildSearchExtra(keyword, cursor, searchID string, count int, channel string) string {
	var params []string
	if channel == "aweme_general" {
		first := 0
		if cursor == "" || cursor == "0" {
			first = 1
		}
		params = []string{
			"search_channel=aweme_general",
			"enable_history=" + strconv.Itoa(first),
			"keyword=" + url.QueryEscape(keyword),
			"search_source=normal_search",
			"query_correct_type=1",
			"is_filter_search=0",
			"from_group_id=",
			"offset=" + url.QueryEscape(cursor),
			"count=" + strconv.Itoa(count),
			"need_filter_settings=" + strconv.Itoa(first),
			"list_type=single",
		}
	} else {
		params = []string{
			"search_channel=aweme_video_web",
			"keyword=" + url.QueryEscape(keyword),
			"search_source=normal_search",
			"query_correct_type=1",
			"is_filter_search=0",
			"offset=" + url.QueryEscape(cursor),
			"count=" + strconv.Itoa(count),
		}
	}
	if searchID != "" {
		params = append(params, "search_id="+url.QueryEscape(searchID))
	}
	return strings.Join(params, "&")
}

// signedSearchQuery signs a search query with the modern a_bogus signer and
// the search UA. freshFP ignores the stored s_v_web_id to retry after verify_check.
func (r *Resolver) signedSearchQuery(extra string, freshFP bool) string {
	cookies := parseCookieMap(r.mergedCookieHeader())
	q := searchBaseQuery

	fp := ""
	if !freshFP {
		fp = strings.TrimSpace(cookies["s_v_web_id"])
	}
	if fp == "" {
		fp = genVerifyFp()
	}
	q += "&verifyFp=" + url.QueryEscape(fp) + "&fp=" + url.QueryEscape(fp)

	if extra != "" {
		q += "&" + extra
	}

	ms := ""
	if !freshFP {
		ms = strings.TrimSpace(cookies["msToken"])
	}
	if ms == "" {
		ms = randomAlphaNum(107)
	}
	q += "&msToken=" + url.QueryEscape(ms)
	return q + "&a_bogus=" + url.QueryEscape(searchRequestSigner.Sign(q, ""))
}

func (r *Resolver) doSearchGET(ctx context.Context, rawURL string) ([]byte, int, error) {
	if !r.isPublicHTTPURL(rawURL) {
		return nil, 0, ErrUnsafeURL
	}
	cookie := r.mergedCookieHeader()
	if !hasLoginCookie(cookie) {
		return nil, 0, ErrLoginRequired
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, 0, err
	}
	req.Header.Set("User-Agent", searchUA)
	req.Header.Set("Accept", "application/json, text/plain, */*")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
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
	// 抖音风控验证有时 HTTP 200 但带验证响应头，body 仍是 status 0 空数据。
	if resp.Header.Get("X-Vc-Bdturing-Parameters") != "" {
		return nil, resp.StatusCode, ErrSearchVerify
	}
	return body, resp.StatusCode, nil
}

func (r *Resolver) fetchSearchJSON(ctx context.Context, endpoint string) (map[string]any, error) {
	body, status, err := r.doSearchGET(ctx, endpoint)
	if err != nil {
		return nil, err
	}
	return decodeWebJSON(body, status)
}

func (r *Resolver) parseSearchPage(root map[string]any, startCursor string, maxBytes int64) *SearchPage {
	page := &SearchPage{
		Items:      make([]FeedItem, 0),
		NextCursor: startCursor,
		HasMore:    truthyValue(root["has_more"]),
	}
	page.SearchID = searchLogID(root)
	if raw, ok := root["cursor"]; ok {
		if next := stringValue(raw); next != "" {
			page.NextCursor = next
		}
	}

	rawList := searchRawList(root)
	page.RawCount = len(rawList)

	seen := make(map[string]bool)
	add := func(candidate map[string]any) {
		if candidate == nil {
			return
		}
		item, ok := r.parseFeedAweme(candidate, maxBytes)
		if !ok || seen[item.ID] {
			return
		}
		seen[item.ID] = true
		page.Items = append(page.Items, item)
	}

	for _, raw := range rawList {
		obj, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		if info, ok := obj["aweme_info"].(map[string]any); ok {
			add(info)
			continue
		}
		if card, ok := obj["card_info"].(map[string]any); ok {
			if attached, ok := card["attached_info"].(map[string]any); ok {
				if list, ok := attached["aweme_list"].([]any); ok {
					for _, entry := range list {
						if item, ok := entry.(map[string]any); ok {
							add(item)
						}
					}
				}
			}
		}
		if mix, ok := obj["aweme_mix_info"].(map[string]any); ok {
			if list, ok := mix["mix_items"].([]any); ok {
				for _, entry := range list {
					if item, ok := entry.(map[string]any); ok {
						add(item)
					}
				}
			}
		}
		// 综合搜索结果里的分组卡片（sub_card_list）也可能包含视频。
		if sub, ok := obj["sub_card_list"].([]any); ok {
			for _, entry := range sub {
				card, ok := entry.(map[string]any)
				if !ok {
					continue
				}
				cardInfo, ok := card["card_info"].(map[string]any)
				if !ok {
					continue
				}
				if info, ok := cardInfo["aweme_info"].(map[string]any); ok {
					add(info)
				}
			}
		}
		if list, ok := obj["aweme_list"].([]any); ok {
			for _, entry := range list {
				if item, ok := entry.(map[string]any); ok {
					add(item)
				}
			}
		}
		// Some responses return video items directly instead of wrapping them
		// in aweme_info.
		if _, ok := obj["aweme_id"]; ok {
			add(obj)
		}
	}

	if page.HasMore {
		if _, hasCursor := root["cursor"]; !hasCursor {
			if offset, err := strconv.Atoi(startCursor); err == nil {
				page.NextCursor = strconv.Itoa(offset + len(rawList))
			}
		} else if page.NextCursor == startCursor {
			if offset, err := strconv.Atoi(startCursor); err == nil {
				page.NextCursor = strconv.Itoa(offset + len(rawList))
			}
		}
	}
	return page
}

func searchRawList(root map[string]any) []any {
	if list, ok := root["data"].([]any); ok {
		return list
	}
	if data, ok := root["data"].(map[string]any); ok {
		if list, ok := data["data"].([]any); ok {
			return list
		}
		if list, ok := data["aweme_list"].([]any); ok {
			return list
		}
	}
	if list, ok := root["aweme_list"].([]any); ok {
		return list
	}
	return nil
}

func searchNilInfo(root map[string]any) (string, string) {
	check := func(m map[string]any) (string, string, bool) {
		info, ok := m["search_nil_info"].(map[string]any)
		if !ok {
			return "", "", false
		}
		typ := stringValue(info["search_nil_type"])
		item := stringValue(info["search_nil_item"])
		if typ != "" || item != "" {
			return typ, item, true
		}
		return "", "", false
	}
	if typ, item, ok := check(root); ok {
		return typ, item
	}
	if data, ok := root["data"].(map[string]any); ok {
		if typ, item, ok := check(data); ok {
			return typ, item
		}
	}
	return "", ""
}

func searchLogID(root map[string]any) string {
	if extra, ok := root["extra"].(map[string]any); ok {
		if id := stringValue(extra["logid"]); id != "" {
			return id
		}
	}
	if logPB, ok := root["log_pb"].(map[string]any); ok {
		if id := stringValue(logPB["impr_id"]); id != "" {
			return id
		}
	}
	return stringValue(root["search_id"])
}

func truthyValue(v any) bool {
	switch x := v.(type) {
	case bool:
		return x
	case float64:
		return x != 0
	case int:
		return x != 0
	case int64:
		return x != 0
	case string:
		return x == "1" || strings.EqualFold(x, "true")
	default:
		return false
	}
}
