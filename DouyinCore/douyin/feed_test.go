package douyin

import "testing"

func TestFeedItemParsing(t *testing.T) {
	resolver := New(Options{})
	obj := map[string]any{
		"aweme_id":    "7390000000000000001",
		"desc":        "测试标题",
		"user_digged": float64(1),
		"author": map[string]any{
			"nickname":     "作者甲",
			"avatar_thumb": map[string]any{"url_list": []any{"https://p3.douyinpic.com/avatar.jpeg"}},
		},
		"statistics": map[string]any{
			"digg_count":    float64(12000),
			"comment_count": float64(34),
			"share_count":   float64(5),
			"collect_count": float64(6),
		},
		"music": map[string]any{"title": "原声BGM"},
		"video": map[string]any{
			"duration": float64(15300),
			"cover":    map[string]any{"url_list": []any{"https://p3.douyinpic.com/cover.jpeg"}},
			"play_addr": map[string]any{"url_list": []any{
				"https://v3-web.douyinvod.com/abcdef/video.mp4?a=1&b=2",
			}},
		},
	}
	got, ok := resolver.parseFeedAweme(obj, feedPreferredMaxSize)
	if !ok {
		t.Fatal("expected feed item to parse")
	}
	if got.ID != "7390000000000000001" || got.Title != "测试标题" || got.AuthorName != "作者甲" ||
		got.StreamURL == "" || got.CoverURL == "" || got.AuthorAvatar == "" ||
		got.LikeCount != 12000 || got.CommentCount != 34 || !got.IsLiked || got.DurationMs != 15300 || got.MusicTitle != "原声BGM" {
		t.Fatalf("unexpected feed item: %+v", got)
	}

	// Ads and posts without a playable mp4 must be dropped.
	ad := map[string]any{"aweme_id": "1", "is_ads": float64(1), "video": obj["video"]}
	if _, ok := resolver.parseFeedAweme(ad, feedPreferredMaxSize); ok {
		t.Fatal("ad should be skipped")
	}
	noVideo := map[string]any{"aweme_id": "2", "images": []any{""}}
	if _, ok := resolver.parseFeedAweme(noVideo, feedPreferredMaxSize); ok {
		t.Fatal("image post without mp4 should be skipped")
	}
}

func TestCookieNormalizationAndSession(t *testing.T) {
	sessionFile := t.TempDir() + "/douyin_session.json"
	resolver := New(Options{SessionFile: sessionFile})
	if summary := resolver.SessionSummary(); summary.LoggedIn {
		t.Fatal("fresh resolver must not be logged in")
	}
	if _, err := resolver.SetSession("ttwid=only-guest", apiUA, "", ""); err != ErrSessionInvalid {
		t.Fatalf("guest cookie must be rejected, got %v", err)
	}
	if _, err := resolver.SetSession("sessionid=0123456789abcdef0123456789abcdef; ttwid=t1; msToken=m1", "", "", ""); err != nil {
		t.Fatalf("login cookie rejected: %v", err)
	}
	summary := resolver.SessionSummary()
	if !summary.LoggedIn || summary.CookieCount != 3 {
		t.Fatalf("unexpected summary: %+v", summary)
	}
	// A second resolver reading the same file must keep the login.
	reloaded := New(Options{SessionFile: sessionFile})
	if s := reloaded.SessionSummary(); !s.LoggedIn || s.CookieCount != 3 {
		t.Fatalf("session not persisted: %+v", s)
	}
	reloaded.ClearSession()
	if s := New(Options{SessionFile: sessionFile}).SessionSummary(); s.LoggedIn {
		t.Fatal("ClearSession must remove persisted login")
	}
}