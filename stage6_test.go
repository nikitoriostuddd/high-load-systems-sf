package main

import (
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/redis/go-redis/v9"
)

func TestLocalLayer(t *testing.T) {
	addr := os.Getenv("TEST_REDIS_ADDR")
	if addr == "" {
		t.Skip("requires Redis")
	}
	t.Setenv("LOCAL_TTL", "100ms")
	db := redis.NewClient(&redis.Options{Addr: addr, Password: os.Getenv("REDIS_PASSWORD")})
	defer db.Close()
	id := "layer_" + time.Now().Format("150405000000")
	defer db.Del(t.Context(), keys(id)...)
	s := httptest.NewServer(newHandler(t.Context(), Store{db, time.Minute}, 1, 2))
	defer s.Close()
	for _, v := range []string{"1", "2"} {
		body, _ := request(t, s.URL+"/analyze", `{"device_id":"`+id+`","timestamp":"2026-12-01T00:00:00Z","cpu":1,"rps":`+v+`}`, 200)
		for i := 0; i < 2; i++ {
			got, status := request(t, s.URL+"/analyze?device_id="+id, "", 200)
			if got != body || status != "HIT" {
				t.Fatal("stale local result")
			}
		}
	}
	metrics, _ := request(t, s.URL+"/metrics", "", 200)
	if !strings.Contains(metrics, `stream_cache_reads_total{result="LOCAL"} 2`) {
		t.Fatal(metrics)
	}
}

func TestTrimIsolated(t *testing.T) {
	addr := os.Getenv("EMPTY_DISPOSABLE_REDIS")
	if addr == "" {
		t.Skip("requires separate disposable Redis")
	}
	db := redis.NewClient(&redis.Options{Addr: addr})
	defer db.Close()
	ctx := t.Context()
	if n, err := db.DBSize(ctx).Result(); err != nil || n != 0 {
		t.Fatal("requires empty Redis")
	}
	store := Store{db, time.Minute}
	for i := 0; i < 100; i++ {
		_, _, err := store.append(ctx, Event{Device: "eviction", Timestamp: time.Now(), RPS: float64(i)})
		if err != nil {
			t.Fatal(err)
		}
	}
	k := keys("eviction")
	raw := db.Get(ctx, k[0]).Val()
	if _, n, err := trimResults(ctx, db, 0, 96<<20); err != nil || n != 0 {
		t.Fatal(n, err)
	}
	if _, n, err := trimResults(ctx, db, 0, 1); err != nil || n != 1 {
		t.Fatal(n, err)
	}
	if raw == "" || db.Get(ctx, k[0]).Val() != raw || db.TTL(ctx, k[0]).Val() <= 0 {
		t.Fatal("window changed")
	}
	body, status, err := store.latest(ctx, "eviction")
	if err != nil || status != "MISS" || !strings.Contains(string(body), `"baseline_samples":50`) {
		t.Fatal(status, err)
	}
	t.Log("96 MiB threshold: no removal. Forced 1 byte threshold: result evicted, window unchanged, TTL positive, MISS rebuilt 50-point baseline")
}
