package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/redis/go-redis/v9"
)

func TestWindow(t *testing.T) {
	s := snapshot{Latest: Event{RPS: 102}}
	for i := 0; i < windowSize; i++ {
		if s.analyze().Anomaly != nil {
			t.Fatal("prediction during warmup")
		}
		s.Previous = append(s.Previous, 99+float64(2*(i%2)))
	}
	r := s.analyze()
	if *r.Forecast != 100 || *r.Sigma != 1 || *r.Anomaly {
		t.Fatal("threshold must be strict")
	}
	for _, val := range []float64{97, 103} {
		s.Latest.RPS = val
		if !*s.analyze().Anomaly {
			t.Fatal("missed spike")
		}
	}
}

func TestValidation(t *testing.T) {
	h := newHandler(t.Context(), Store{}, 1, 1)
	base := `{"device_id":"a","timestamp":"2026-01-01T00:00:00Z","cpu":0,"rps":0}`
	for _, body := range []string{"{}", base + base, strings.Replace(base, "2026", "bad", 1), strings.Replace(base, `"a"`, `"a}"`, 1), strings.Replace(base, "0,", "101,", 1), strings.Replace(base, "0}", "-1}", 1), strings.Replace(base, "0}", "null}", 1), strings.Replace(base, "rps", "missing", 1)} {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("POST", "/analyze", strings.NewReader(body)))
		if w.Code != 400 {
			t.Fatalf("%s: %d", body, w.Code)
		}
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("POST", "/analyze", strings.NewReader(strings.Repeat(" ", 4097)+base)))
	if w.Code != 413 {
		t.Fatal(w.Code)
	}
}

func TestQueueFull(t *testing.T) {
	s := service{queues: []chan job{make(chan job)}}
	if _, err := s.submit(t.Context(), Event{}); err != errBusy {
		t.Fatal(err)
	}
}

func TestRedisUnavailable(t *testing.T) {
	db := redis.NewClient(&redis.Options{Addr: "127.0.0.1:1"})
	db.Close()
	h := newHandler(t.Context(), Store{db, time.Minute}, 1, 1)
	for path, want := range map[string]int{"/livez": 200, "/readyz": 503, "/analyze?device_id=a": 503} {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if w.Code != want {
			t.Fatalf("%s: %d", path, w.Code)
		}
	}
}

func request(t *testing.T, url, body string, want int) (string, string) {
	t.Helper()
	var r *http.Response
	var err error
	if body == "" {
		r, err = http.Get(url)
	} else {
		r, err = http.Post(url, "application/json", strings.NewReader(body))
	}
	if err != nil {
		t.Error(err)
		return "", ""
	}
	defer r.Body.Close()
	data, err := io.ReadAll(r.Body)
	if err != nil || r.StatusCode != want {
		t.Errorf("%s: %d %s %v", url, r.StatusCode, data, err)
	}
	return strings.TrimSpace(string(data)), r.Header.Get("X-Cache")
}

func TestRedisHTTP(t *testing.T) {
	addr := os.Getenv("TEST_REDIS_ADDR")
	if addr == "" {
		t.Skip("set TEST_REDIS_ADDR for integration tests")
	}
	ctx := t.Context()
	newDB := func() *redis.Client {
		db := redis.NewClient(&redis.Options{Addr: addr, Password: os.Getenv("REDIS_PASSWORD"), MaxRetries: -1})
		t.Cleanup(func() { db.Close() })
		return db
	}
	db := newDB()
	id := fmt.Sprintf("test_%d", time.Now().UnixNano())
	defer func() { db.Del(context.Background(), append(keys(id), keys(id+"b")...)...) }()
	a := httptest.NewServer(newHandler(ctx, Store{db, time.Minute}, 4, 16))
	defer a.Close()
	b := httptest.NewServer(newHandler(ctx, Store{newDB(), time.Minute}, 4, 16))
	defer b.Close()
	get := b.URL + "/analyze?device_id=" + id
	request(t, get, "", 404)
	request(t, a.URL+"/readyz", "", 200)
	post := func(server, device string, rps int) string {
		data, _ := request(t, server+"/analyze", fmt.Sprintf(`{"device_id":%q,"timestamp":"2026-12-01T00:00:00Z","cpu":0,"rps":%d}`, device, rps), 200)
		return data
	}
	var wg sync.WaitGroup
	// Concurrent replicas must commit every value exactly once.
	for _, server := range []string{a.URL, b.URL} {
		wg.Go(func() {
			for i := 0; i < 25; i++ {
				post(server, id, 100)
			}
		})
	}
	wg.Wait()
	post(a.URL, id+"b", 50)
	last := post(a.URL, id, 250)
	var out Result
	if err := json.Unmarshal([]byte(last), &out); err != nil || out.Samples != 50 || *out.Forecast != 100 || *out.Sigma != 0 || !*out.Anomaly {
		t.Fatalf("bad spike: %s", last)
	}
	check := func(expected string) {
		data, status := request(t, get, "", 200)
		if data != last || status != expected {
			t.Fatalf("%s %s", status, data)
		}
	}
	check("HIT")
	if err := db.Del(ctx, keys(id)[1]).Err(); err != nil {
		t.Fatal(err)
	}
	check("MISS")
	check("HIT")
	data, status, err := (Store{db, 0}).latest(ctx, id)
	if err != nil || status != "BYPASS" || string(data) != last {
		t.Fatal("uncached read differs")
	}
	last = post(b.URL, id, 100)
	check("HIT")
	if err := json.Unmarshal([]byte(last), &out); err != nil || *out.Forecast != 103 {
		t.Fatal(last)
	}
	metrics, _ := request(t, a.URL+"/metrics", "", 200)
	for server, sum := range map[string]int{a.URL: 100, b.URL: 103} {
		body, _ := request(t, server+"/metrics", "", 200)
		if !strings.Contains(body, "stream_forecasts_total 1\n") ||
			!strings.Contains(body, fmt.Sprintf("stream_forecast_rps_sum_total %d\n", sum)) ||
			strings.Contains(body, "device_id=") {
			t.Fatal("forecast metrics must count only committed, post-warmup writes without device labels")
		}
	}
	if !strings.Contains(metrics, "stream_anomalies_total 1\n") || !strings.Contains(metrics, "stream_request_duration_seconds_bucket") {
		t.Fatal("metrics missing")
	}
	t.Log("2 replicas, 50 concurrent baseline writes, spike, window rollover, device isolation, HIT/MISS/BYPASS, Prometheus OK")
}
