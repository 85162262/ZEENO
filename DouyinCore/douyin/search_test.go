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
		"offset=20",
		"count=10",
		"search_id=IMPR123",
	} {
		if !strings.Contains(extra, want) {
			t.Fatalf("extra %q missing %q", extra, want)
		}
	}
	// 搜索 extra 不允许重复拼 version_code/version_name（webBaseQuery 已带）。
	if strings.Contains(extra, "version_code=") || strings.Contains(extra, "version_name=") {
		t.Fatalf("extra must not duplicate base version params: %q", extra)
	}
	general := buildSearchExtra("脑洞 乌托邦", "0", "", 10, "aweme_general")
	if !strings.Contains(general, "search_channel=aweme_general") {
		t.Fatalf("general extra missing channel: %q", general)
	}
}
