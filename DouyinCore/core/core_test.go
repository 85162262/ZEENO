package core

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"zeeno/douyincore/douyin"
)

func TestVideoTarget(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"7512345678901234567", "https://www.iesdouyin.com/share/video/7512345678901234567/"},
		{"https://www.douyin.com/video/7668470846721856889", "https://www.douyin.com/video/7668470846721856889"},
		{"快看 https://v.douyin.com/abc123/ 笑死", "https://v.douyin.com/abc123/"},
		{"www.douyin.com/video/7668470846721856889", "https://www.douyin.com/video/7668470846721856889"},
	}
	for _, c := range cases {
		if got := videoTarget(c.in); got != c.want {
			t.Errorf("videoTarget(%q) = %q, want %q", c.in, got, c.want)
		}
	}
}

func TestParseWebEnterLive(t *testing.T) {
	raw := `{
		"status_code": 0,
		"data": {
			"data": [{
				"status": 2,
				"title": "测试直播",
				"cover": {"url_list": ["https://example.com/cover.jpg"]},
				"stream_url": {
					"hls_pull_url_map": {
						"FULL_HD1": "https://example.com/full.m3u8",
						"SD1": "https://example.com/sd.m3u8",
						"HD1": "https://example.com/hd.m3u8"
					},
					"flv_pull_url": {"FULL_HD1": "https://example.com/full.flv"}
				}
			}],
			"user": {"nickname": "主播", "sec_uid": "sec", "avatar_thumb": {"url_list": ["https://example.com/a.jpg"]}}
		}
	}`
	var root map[string]any
	if err := json.Unmarshal([]byte(raw), &root); err != nil {
		t.Fatal(err)
	}
	data, err := parseWebEnter(root, "68038946101")
	if err != nil {
		t.Fatal(err)
	}
	if !data.IsLive || data.Title != "测试直播" || data.RoomID != "68038946101" {
		t.Fatalf("unexpected live data: %+v", data)
	}
	if data.Cover.URL != "https://example.com/cover.jpg" {
		t.Fatalf("cover = %q", data.Cover.URL)
	}
	if len(data.Streams) != 3 {
		t.Fatalf("streams = %+v", data.Streams)
	}
	for _, s := range data.Streams {
		if s.Format != "hls" || s.URL == "" || s.Quality == "" {
			t.Fatalf("bad stream: %+v", s)
		}
	}
}

func TestParseReflowEnded(t *testing.T) {
	raw := `{
		"status_code": 0,
		"data": {
			"room": {
				"status": 4,
				"title": "已下播",
				"stream_url": {"hls_pull_url_map": {"HD1": "http://example.com/hd.m3u8"}},
				"owner": {"web_rid": "68038946101", "nickname": "主播"}
			}
		}
	}`
	var root map[string]any
	if err := json.Unmarshal([]byte(raw), &root); err != nil {
		t.Fatal(err)
	}
	data, err := parseReflowInfo(root)
	if err != nil {
		t.Fatal(err)
	}
	if data.IsLive || len(data.Streams) != 0 || data.RoomID != "68038946101" {
		t.Fatalf("unexpected ended room: %+v", data)
	}
}

func TestHealthRoute(t *testing.T) {
	srv := httptest.NewServer(newHandler(douyin.New(douyin.Options{}), newLiveResolver()))
	defer srv.Close()
	resp, err := http.Get(srv.URL + "/health")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("health status = %d", resp.StatusCode)
	}
}
