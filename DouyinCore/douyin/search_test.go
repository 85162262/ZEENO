package douyin

import (
	"strings"
	"testing"
)

func TestSearchParsing(t *testing.T) {
	resolver := New(Options{})
	root := map[string]any{
		"cursor":   float64(20),
		"has_more": float64(1),
		"log_pb":   map[string]any{"impr_id": "20261225190000ABCDEF"},
		"data": []any{
			map[string]any{
				"aweme_info": map[string]any{
					"aweme_id": "7390000000000000002",
					"desc":     "搜索结果一",
					"author": map[string]any{
						"nickname":     "作者乙",
						"avatar_thumb": map[string]any{"url_list": []any{"https://p3.douyinpic.com/a.jpeg"}},
					},
					"statistics": map[string]any{"digg_count": float64(99)},
					"video": map[string]any{
						"duration": float64(12000),
						"play_addr": map[string]any{"url_list": []any{
							"https://v3-web.douyinvod.com/search.mp4",
						}},
					},
				},
			},
			// Duplicate item should be dropped.
			map[string]any{
				"aweme_info": map[string]any{
					"aweme_id": "7390000000000000002",
					"video": map[string]any{"play_addr": map[string]any{"url_list": []any{
						"https://v3-web.douyinvod.com/search.mp4",
					}}},
				},
			},
			// Direct item shape should also parse.
			map[string]any{
				"aweme_id": "7390000000000000003",
				"desc":     "直接返回的结果",
				"video": map[string]any{
					"play_addr": map[string]any{"url_list": []any{
						"https://v3-web.douyinvod.com/direct.mp4",
					}},
				},
			},
			// Ads/image cards must be skipped.
			map[string]any{"aweme_info": map[string]any{"aweme_id": "4", "is_ads": float64(1),
				"video": map[string]any{"play_addr": map[string]any{"url_list": []any{"https://v3-web.douyinvod.com/ad.mp4"}}}}},
		},
	}
	page := resolver.parseSearchPage(root, "10", feedPreferredMaxSize)
	if len(page.Items) != 2 {
		t.Fatalf("expected 2 items, got %d: %+v", len(page.Items), page.Items)
	}
	if page.Items[0].ID != "7390000000000000002" || page.Items[0].Title != "搜索结果一" ||
		page.Items[0].AuthorName != "作者乙" || page.Items[0].StreamURL == "" {
		t.Fatalf("unexpected first item: %+v", page.Items[0])
	}
	if page.NextCursor != "20" || !page.HasMore || page.SearchID != "20261225190000ABCDEF" || page.RawCount != 4 {
		t.Fatalf("unexpected paging/meta: %+v", page)
	}
}

func TestSearchParsingFallbackCursor(t *testing.T) {
	resolver := New(Options{})
	root := map[string]any{
		"has_more": true,
		"data": []any{
			map[string]any{
				"aweme_id": "5",
				"video": map[string]any{"play_addr": map[string]any{"url_list": []any{
					"https://v3-web.douyinvod.com/fallback.mp4",
				}}},
			},
		},
	}
	page := resolver.parseSearchPage(root, "10", feedPreferredMaxSize)
	if page.NextCursor != "11" || !page.HasMore {
		t.Fatalf("expected fallback cursor 11, got %+v", page)
	}
}

func TestBuildSearchExtra(t *testing.T) {
	extra := buildSearchExtra("脑洞 乌托邦", "20", "IMPR123", 10, "aweme_video_web")
	for _, want := range []string{
		"keyword=%E8%84%91%E6%B4%9E+%E4%B9%8C%E6%89%98%E9%82%A6",
		"search_channel=aweme_video_web",
		"search_source=normal_search",
		"query_correct_type=1",
		"is_filter_search=0",
		"offset=20",
		"count=10",
		"search_id=IMPR123",
	} {
		if !strings.Contains(extra, want) {
			t.Fatalf("extra %q missing %q", extra, want)
		}
	}
	// 搜索 extra 不允许重复拼 version_code/version_name（base query 已带），
	// 也不再带会干扰搜索接口的旧参数。
	for _, banned := range []string{"version_code=", "version_name=", "pc_search_top_1_params=", "disable_rs=", "search_source=switch_tab"} {
		if strings.Contains(extra, banned) {
			t.Fatalf("extra must not contain %q: %q", banned, extra)
		}
	}
	general := buildSearchExtra("脑洞 乌托邦", "0", "", 10, "aweme_general")
	for _, want := range []string{
		"search_channel=aweme_general",
		"search_source=normal_search",
		"enable_history=1",
		"need_filter_settings=1",
		"list_type=single",
	} {
		if !strings.Contains(general, want) {
			t.Fatalf("general extra %q missing %q", general, want)
		}
	}
	next := buildSearchExtra("脑洞 乌托邦", "10", "LOGID", 10, "aweme_general")
	if !strings.Contains(next, "enable_history=0") || !strings.Contains(next, "need_filter_settings=0") || !strings.Contains(next, "search_id=LOGID") {
		t.Fatalf("general next page extra unexpected: %q", next)
	}
}

func TestSearchNilInfoAndLogID(t *testing.T) {
	root := map[string]any{
		"status_code": float64(0),
		"data":        []any{},
		"extra":       map[string]any{"logid": "20261225230000LOGID"},
		"search_nil_info": map[string]any{
			"search_nil_type": "verify_check",
			"search_nil_item": "verify_check",
		},
	}
	page := New(Options{}).parseSearchPage(root, "0", feedPreferredMaxSize)
	if page.SearchID != "20261225230000LOGID" || page.RawCount != 0 {
		t.Fatalf("unexpected page meta: %+v", page)
	}
	typ, item := searchNilInfo(root)
	if typ != "verify_check" || item != "verify_check" {
		t.Fatalf("nil info = %q/%q", typ, item)
	}
	loginRoot := map[string]any{"search_nil_info": map[string]any{"search_nil_type": "need_login"}}
	if typ, _ := searchNilInfo(loginRoot); typ != "need_login" {
		t.Fatalf("need_login not detected: %q", typ)
	}
}

func TestSignedSearchQueryUsesModernParams(t *testing.T) {
	r := New(Options{})
	r.session = sessionState{Cookie: "sessionid=test; ttwid=tt; s_v_web_id=verify_saved"}
	q := r.signedSearchQuery(buildSearchExtra("猫", "0", "", 10, "aweme_video_web"), false)
	for _, want := range []string{
		"browser_version=130.0.0.0",
		"verifyFp=verify_saved",
		"search_source=normal_search",
		"msToken=",
		"a_bogus=",
	} {
		if !strings.Contains(q, want) {
			t.Fatalf("signed query missing %q: %s", want, q)
		}
	}
	if strings.Contains(q, "verify_saved&fp=verify_saved&verify_saved") {
		t.Fatalf("unexpected duplicated fp: %s", q)
	}
	fresh := r.signedSearchQuery("keyword=x", true)
	if strings.Contains(fresh, "verifyFp=verify_saved") {
		t.Fatalf("fresh fp should not reuse stored s_v_web_id: %s", fresh)
	}
}

func TestSearchEndpointCooldown(t *testing.T) {
	resetSearchEndpointCooldown()
	defer resetSearchEndpointCooldown()
	if searchEndpointBlocked("aweme_general") || searchEndpointBlocked("aweme_video_web") {
		t.Fatal("cooldown should start clear")
	}
	markSearchEndpointBlocked("aweme_video_web")
	if !searchEndpointBlocked("aweme_video_web") || searchEndpointBlocked("aweme_general") {
		t.Fatal("video cooldown should not block general")
	}
	clearSearchEndpointCooldown("aweme_video_web")
	if searchEndpointBlocked("aweme_video_web") {
		t.Fatal("video cooldown should clear")
	}
	// 冷却只影响优先顺序；即使两个通道都在冷却，Search 也不能直接拒绝请求。
	r := New(Options{})
	r.session = sessionState{Cookie: "sessionid=test_session_12345"}
	markSearchEndpointBlocked("aweme_general")
	markSearchEndpointBlocked("aweme_video_web")
	if !searchEndpointBlocked("aweme_general") || !searchEndpointBlocked("aweme_video_web") {
		t.Fatal("expected both channels marked as recently verified")
	}
	if r.SessionSummary().LoggedIn != true {
		t.Fatal("fake session should be logged in")
	}
	// 保存新登录态应清空冷却。
	if _, err := r.SetSession("sessionid=new_session_12345", "Mozilla/5.0", "", ""); err != nil {
		t.Fatalf("SetSession: %v", err)
	}
	if searchEndpointBlocked("aweme_general") || searchEndpointBlocked("aweme_video_web") {
		t.Fatal("SetSession should clear cooldown")
	}
}
