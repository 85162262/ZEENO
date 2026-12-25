package douyin

import (
	"context"
	"errors"
	"net/url"
	"strconv"
	"strings"
)

// ErrEmptyKeyword is returned when a search is requested without a keyword.
var ErrEmptyKeyword = errors.New("douyin: empty search keyword")

// SearchPage is one page of Douyin video search results.
type SearchPage struct {
	Items      []FeedItem `json:"items"`
	NextCursor string     `json:"cursor"`
	SearchID   string     `json:"search_id,omitempty"`
	HasMore    bool       `json:"has_more"`
}

// Search fetches Douyin video search results for keyword using the stored web
// login session. cursor is the offset returned by the previous page as
// next_cursor; search_id is the log_pb.impr_id from the previous page. Both are
// empty/0 for the first page.
//
// The web search endpoint requires a signed-in session; guests receive a
// login-required error from Douyin.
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

	extra := buildSearchExtra(keyword, cursor, searchID, count)
	endpoint := "https://www.douyin.com/aweme/v1/web/search/item/?" + r.signedWebQuery(extra)
	root, err := r.fetchWebJSON(ctx, endpoint)
	if err != nil {
		return nil, err
	}
	return r.parseSearchPage(root, cursor, maxBytes), nil
}

func buildSearchExtra(keyword, cursor, searchID string, count int) string {
	params := []string{
		"pc_search_top_1_params=" + url.QueryEscape(`{"enable_ai_search_top_1":1}`),
		"search_channel=aweme_video_web",
		"enable_history=1",
		"keyword=" + url.QueryEscape(keyword),
		"search_source=switch_tab",
		"query_correct_type=1",
		"is_filter_search=0",
		"from_group_id=",
		"disable_rs=0",
		"offset=" + url.QueryEscape(cursor),
		"count=" + strconv.Itoa(count),
		"need_filter_settings=0",
		"list_type=single",
		"version_code=170400",
		"version_name=17.4.0",
	}
	if searchID != "" {
		params = append(params, "search_id="+url.QueryEscape(searchID))
	}
	return strings.Join(params, "&")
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

	var rawList []any
	if list, ok := root["data"].([]any); ok {
		rawList = list
	} else if list, ok := root["aweme_list"].([]any); ok {
		rawList = list
	}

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

func searchLogID(root map[string]any) string {
	if logPB, ok := root["log_pb"].(map[string]any); ok {
		if id := stringValue(logPB["impr_id"]); id != "" {
			return id
		}
	}
	if extra, ok := root["extra"].(map[string]any); ok {
		if id := stringValue(extra["logid"]); id != "" {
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
