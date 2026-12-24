package douyin

import (
	"context"
	"fmt"
	"net/url"
	"time"
)

const (
	feedReferer          = "https://www.douyin.com/"
	feedPreferredMaxSize = 32 << 20 // keep 1080p streams from stalling the in-car Wi-Fi link
)

// FeedItem is one playable video from the signed-in recommendation feed.
type FeedItem struct {
	ID           string `json:"id"`
	Title        string `json:"title"`
	Description  string `json:"description"`
	AuthorName   string `json:"author_name"`
	AuthorAvatar string `json:"author_avatar,omitempty"`
	StreamURL    string `json:"stream_url"`
	CoverURL     string `json:"cover_url,omitempty"`
	Referer      string `json:"referer"`
	WebPageURL   string `json:"web_page_url,omitempty"`
	DurationMs   int    `json:"duration_ms,omitempty"`
	LikeCount    int    `json:"like_count"`
	CommentCount int    `json:"comment_count"`
	ShareCount   int    `json:"share_count"`
	CollectCount int    `json:"collect_count"`
	MusicTitle   string `json:"music_title,omitempty"`
	IsLiked      bool   `json:"is_liked"`
}

// FeedPage is one batch returned to the app. NextRefreshIndex must be sent as
// refresh_index on the next call.
type FeedPage struct {
	Items            []FeedItem `json:"items"`
	NextRefreshIndex int        `json:"next_refresh_index"`
	HasMore          bool       `json:"has_more"`
}

func buildFeedExtra(count, refreshIndex int) string {
	// aweme_pc_rec_raw_data is echoed by Douyin's own web client. Keeping it
	// percent-encoded here means a_bogus signs exactly what we send.
	rawData := url.QueryEscape(`{"is_client":false,"ff_danmaku_status":0,"danmaku_switch_status":0}`)
	return fmt.Sprintf(
		"count=%d&refresh_index=%d&video_type_select=1&aweme_pc_rec_raw_data=%s&globalwid=&pull_type=0&min_window=0&free_right=0&ug_source=&creative_id=",
		count, refreshIndex, rawData,
	)
}

// FetchFeed pulls the logged-in Douyin home recommendation feed from
// /aweme/v1/web/tab/feed/. One call may return only a few videos, so up to
// two pages are merged while keeping the request rate low.
func (r *Resolver) FetchFeed(ctx context.Context, count, refreshIndex int) (*FeedPage, error) {
	if !r.SessionSummary().LoggedIn {
		return nil, ErrLoginRequired
	}
	if count <= 0 {
		count = 10
	}
	if count > 20 {
		count = 20
	}
	if refreshIndex < 0 {
		refreshIndex = 0
	}
	if media := parseCookieMap(r.currentSession().Cookie); media["ttwid"] == "" {
		r.ensureTtwid(context.WithoutCancel(ctx), nil)
	}

	maxBytes := int64(feedPreferredMaxSize)
	if r.opts.MaxPlaySize > 0 {
		maxBytes = r.opts.MaxPlaySize
	}

	items := make([]FeedItem, 0, count)
	seen := map[string]bool{}
	idx := refreshIndex
	hasMore := true

	for round := 0; round < 2; round++ {
		extra := buildFeedExtra(count, idx)
		endpoint := "https://www.douyin.com/aweme/v1/web/tab/feed/?" + r.signedWebQuery(extra)
		root, err := r.fetchWebJSON(ctx, endpoint)
		if err != nil {
			if round == 0 || len(items) == 0 {
				return nil, err
			}
			// Keep the first batch instead of failing the whole page when the
			// second low-frequency request hits the risk control.
			hasMore = true
			break
		}
		rawList, _ := root["aweme_list"].([]any)
		if rawList == nil {
			if alt, ok := root["data"].([]any); ok {
				rawList = alt
			}
		}
		if raw, ok := root["has_more"]; ok {
			hasMore = jsonInt64(raw) != 0
		} else {
			hasMore = len(rawList) > 0
		}
		for _, raw := range rawList {
			obj, ok := raw.(map[string]any)
			if !ok {
				continue
			}
			item, ok := r.parseFeedAweme(obj, maxBytes)
			if !ok || seen[item.ID] {
				continue
			}
			seen[item.ID] = true
			items = append(items, item)
		}
		idx++
		if len(items) >= count || len(items) >= 5 || !hasMore || len(rawList) == 0 {
			break
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(450 * time.Millisecond):
		}
	}

	return &FeedPage{Items: items, NextRefreshIndex: idx, HasMore: hasMore}, nil
}

func (r *Resolver) parseFeedAweme(item map[string]any, maxBytes int64) (FeedItem, bool) {
	if item == nil {
		return FeedItem{}, false
	}
	if jsonInt64(item["is_ads"]) != 0 {
		return FeedItem{}, false
	}
	if raw, ok := item["raw_ad_data"]; ok && raw != nil {
		return FeedItem{}, false
	}
	if raw, ok := item["cell_room"]; ok && raw != nil {
		return FeedItem{}, false
	}
	if int(jsonInt64(item["aweme_type"])) == 101 {
		return FeedItem{}, false
	}

	id := stringValue(item["aweme_id"])
	if id == "" {
		return FeedItem{}, false
	}
	video, ok := item["video"].(map[string]any)
	if !ok {
		return FeedItem{}, false
	}
	mp4, _ := playURLFromVideoMap(video, maxBytes)
	mp4 = r.publicHTTPURLOrEmpty(mp4)
	if mp4 == "" {
		return FeedItem{}, false
	}

	desc := stringValue(item["desc"])
	if desc == "" {
		if share, ok := item["share_info"].(map[string]any); ok {
			desc = stringValue(share["share_title"])
		}
	}
	title := desc
	if title == "" {
		title = "抖音视频"
	}

	cover := ""
	for _, key := range []string{"cover", "origin_cover", "animated_cover"} {
		if obj, ok := video[key].(map[string]any); ok {
			if u := r.publicHTTPURLOrEmpty(firstURLFrom(obj)); u != "" {
				cover = u
				break
			}
		}
	}

	authorName := ""
	authorAvatar := ""
	if author, ok := item["author"].(map[string]any); ok {
		authorName = stringValue(author["nickname"])
		for _, key := range []string{"avatar_thumb", "avatar_medium", "avatar"} {
			if obj, ok := author[key].(map[string]any); ok {
				if u := r.publicHTTPURLOrEmpty(firstURLFrom(obj)); u != "" {
					authorAvatar = u
					break
				}
			}
		}
	}

	stats, _ := item["statistics"].(map[string]any)
	likes := int(jsonInt64(stats["digg_count"]))
	comments := int(jsonInt64(stats["comment_count"]))
	shares := int(jsonInt64(stats["share_count"]))
	collects := int(jsonInt64(stats["collect_count"]))

	musicTitle := ""
	if music, ok := item["music"].(map[string]any); ok {
		musicTitle = stringValue(music["title"])
	}

	durationMs := int(jsonInt64(video["duration"]))
	if durationMs <= 0 {
		durationMs = int(jsonInt64(item["duration"]))
	}

	liked := jsonInt64(item["user_digged"]) == 1 || jsonInt64(item["is_digg"]) == 1

	return FeedItem{
		ID:           id,
		Title:        title,
		Description:  desc,
		AuthorName:   authorName,
		AuthorAvatar: authorAvatar,
		StreamURL:    mp4,
		CoverURL:     cover,
		Referer:      feedReferer,
		WebPageURL:   "https://www.douyin.com/video/" + id,
		DurationMs:   durationMs,
		LikeCount:    maxInt(likes, 0),
		CommentCount: maxInt(comments, 0),
		ShareCount:   maxInt(shares, 0),
		CollectCount: maxInt(collects, 0),
		MusicTitle:   musicTitle,
		IsLiked:      liked,
	}, true
}

func maxInt(v, floor int) int {
	if v < floor {
		return floor
	}
	return v
}