package core

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"zeeno/douyincore/douyin"
)

func TestSessionAndFeedEndpointLoginGate(t *testing.T) {
	resolver := douyin.New(douyin.Options{SessionFile: filepath.Join(t.TempDir(), "session.json")})
	handler := newHandlerWith(resolver, newLiveResolver(), false)

	// No session: feed must say login required.
	req := httptest.NewRequest(http.MethodGet, "/api/v1/douyin/feed?count=5&refresh_index=0", nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("feed without session: status=%d body=%s", rec.Code, rec.Body.String())
	}

	// A cookie without sessionid must be rejected.
	req = httptest.NewRequest(http.MethodPost, "/api/v1/douyin/session", strings.NewReader(`{"cookie":"ttwid=abc; odin_tt=1"}`))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("session without sessionid: status=%d body=%s", rec.Code, rec.Body.String())
	}

	// Storing a fake sessionid succeeds locally (VerifySession is best-effort).
	req = httptest.NewRequest(http.MethodPost, "/api/v1/douyin/session", strings.NewReader(`{"cookie":"sessionid=0123456789abcdef0123456789abcdef; ttwid=t1; msToken=m1","user_agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/90.0.4430.212 Safari/537.36"}`))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"logged_in":true`) {
		t.Fatalf("save session: status=%d body=%s", rec.Code, rec.Body.String())
	}

	req = httptest.NewRequest(http.MethodGet, "/api/v1/douyin/session", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"cookie_count":3`) {
		t.Fatalf("get session: status=%d body=%s", rec.Code, rec.Body.String())
	}

	// Clearing removes login and returns feed to the 401 gate.
	req = httptest.NewRequest(http.MethodDelete, "/api/v1/douyin/session", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("delete session: status=%d body=%s", rec.Code, rec.Body.String())
	}
	if _, err := resolver.FetchFeed(context.Background(), 5, 0); !errors.Is(err, douyin.ErrLoginRequired) {
		t.Fatalf("FetchFeed after clear: err=%v", err)
	}
	if _, err := resolver.Search(context.Background(), "脑洞乌托邦", "0", "", 10); !errors.Is(err, douyin.ErrLoginRequired) {
		t.Fatalf("Search after clear: err=%v", err)
	}
	if _, err := resolver.Search(context.Background(), "   ", "0", "", 10); !errors.Is(err, douyin.ErrEmptyKeyword) {
		t.Fatalf("Search should reject an empty keyword first, err=%v", err)
	}
}

func TestSearchEndpointValidationAndLoginGate(t *testing.T) {
	resolver := douyin.New(douyin.Options{SessionFile: filepath.Join(t.TempDir(), "session.json")})
	handler := newHandlerWith(resolver, newLiveResolver(), false)

	// Empty keyword is a bad request.
	req := httptest.NewRequest(http.MethodGet, "/api/v1/douyin/search?keyword=%20", nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("search without keyword: status=%d body=%s", rec.Code, rec.Body.String())
	}

	// Missing session must be rejected before any upstream request.
	req = httptest.NewRequest(http.MethodGet, "/api/v1/douyin/search?keyword=%E8%84%91%E6%B4%9E&cursor=0", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("search without session: status=%d body=%s", rec.Code, rec.Body.String())
	}

	req = httptest.NewRequest(http.MethodPost, "/api/v1/douyin/search?keyword=test", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("search POST: status=%d body=%s", rec.Code, rec.Body.String())
	}
}
