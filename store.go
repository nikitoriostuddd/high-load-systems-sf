package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"math/rand/v2"
	"strconv"
	"strings"
	"time"

	"github.com/redis/go-redis/v9"
)

const windowSize = 50

var (
	errBusy    = errors.New("stream busy")
	errMissing = errors.New("no events for device")
)

type Event struct {
	Device    string    `json:"device_id"`
	Timestamp time.Time `json:"timestamp"`
	CPU       float64   `json:"cpu"`
	RPS       float64   `json:"rps"`
}

// Only the latest event needs metadata. The baseline excludes that event.
type snapshot struct {
	Latest   Event     `json:"latest"`
	Previous []float64 `json:"previous"`
}

type Result struct {
	Event
	Samples  int      `json:"baseline_samples"`
	Forecast *float64 `json:"forecast_rps"`
	Sigma    *float64 `json:"sigma"`
	Anomaly  *bool    `json:"anomaly"`
}

func (s snapshot) analyze() Result {
	r := Result{Event: s.Latest, Samples: len(s.Previous)}
	if r.Samples < windowSize {
		return r
	}
	// Welford's algorithm for population variance.
	var mean, m2 float64
	for i, x := range s.Previous {
		delta := x - mean
		mean += delta / float64(i+1)
		m2 += delta * (x - mean)
	}
	sigma := math.Sqrt(m2 / windowSize)
	anomalous := math.Abs(s.Latest.RPS-mean) > 2*sigma
	r.Forecast, r.Sigma, r.Anomaly = &mean, &sigma, &anomalous
	return r
}

type Store struct {
	db       *redis.Client
	cacheTTL time.Duration
}

// Keep Redis noeviction as a hard stop. A bounded scan can only reclaim
// derived results, even though authoritative windows also have a TTL.
func trimResults(ctx context.Context, db *redis.Client, cursor uint64, limit int64) (uint64, int64, error) {
	info, err := db.Info(ctx, "memory").Result()
	if err != nil {
		return cursor, 0, err
	}
	_, tail, ok := strings.Cut(info, "\nused_memory:")
	if !ok {
		return cursor, 0, errors.New("missing Redis memory statistic")
	}
	line, _, _ := strings.Cut(tail, "\r")
	used, err := strconv.ParseInt(line, 10, 64)
	if err != nil || used < limit {
		return cursor, 0, err
	}
	keys, next, err := db.Scan(ctx, cursor, "simple-service:v1:{*}:result", 256).Result()
	if err != nil || len(keys) == 0 {
		return next, 0, err
	}
	n, err := db.Unlink(ctx, keys...).Result()
	return next, n, err
}

func keys(device string) []string {
	prefix := "simple-service:v1:{" + device + "}:"
	return []string{prefix + "window", prefix + "result"}
}

// Both keys share a Redis Cluster hash slot. Competing writers must retry
// against the new window. A read-through fill must never publish stale data.
var commit = redis.NewScript(`
if (redis.call("GET", KEYS[1]) or "") ~= ARGV[1] then return 0 end
if ARGV[2] ~= "" then
 redis.call("SET", KEYS[1], ARGV[2], "EX", 86400)
end
local ttl = math.min(tonumber(ARGV[4]), redis.call("PTTL", KEYS[1]))
if ttl > 0 then redis.call("SET", KEYS[2], ARGV[3], "PX", ttl)
else redis.call("DEL", KEYS[2]) end
return 1
`)

func (s Store) load(ctx context.Context, key string) (snapshot, string, error) {
	raw, err := s.db.Get(ctx, key).Result()
	if errors.Is(err, redis.Nil) {
		return snapshot{}, "", nil
	}
	if err != nil {
		return snapshot{}, "", err
	}
	state := snapshot{Previous: make([]float64, 0, windowSize)}
	if err = json.Unmarshal([]byte(raw), &state); err != nil {
		return snapshot{}, "", fmt.Errorf("read window: %w", err)
	}
	return state, raw, nil
}

func (s Store) append(ctx context.Context, e Event) (Result, []byte, error) {
	k := keys(e.Device)
	for attempt := 0; attempt < 16; attempt++ {
		state, old, err := s.load(ctx, k[0])
		if err != nil {
			return Result{}, nil, err
		}
		if old != "" {
			if len(state.Previous) == windowSize {
				copy(state.Previous, state.Previous[1:])
				state.Previous = state.Previous[:windowSize-1]
			}
			state.Previous = append(state.Previous, state.Latest.RPS)
		}
		state.Latest = e
		result := state.analyze()
		next, err := json.Marshal(state)
		if err != nil {
			return Result{}, nil, err
		}
		body, err := json.Marshal(result)
		if err != nil {
			return Result{}, nil, err
		}
		ok, err := commit.Run(ctx, s.db, k, old, next, body, s.cacheTTL.Milliseconds()).Int()
		if err != nil {
			return Result{}, nil, err
		}
		if ok == 1 {
			return result, body, nil
		}
		select {
		case <-ctx.Done():
			return Result{}, nil, ctx.Err()
		case <-time.After(time.Duration(100+rand.IntN(900)) * time.Microsecond):
		}
	}
	return Result{}, nil, errBusy
}

func (s Store) latest(ctx context.Context, device string) ([]byte, string, error) {
	k := keys(device)
	if s.cacheTTL > 0 {
		data, err := s.db.Get(ctx, k[1]).Bytes()
		if err == nil {
			return data, "HIT", nil
		}
		if !errors.Is(err, redis.Nil) {
			return nil, "", err
		}
	}
	state, raw, err := s.load(ctx, k[0])
	if err != nil {
		return nil, "", err
	}
	if raw == "" {
		return nil, "", errMissing
	}
	body, err := json.Marshal(state.analyze())
	if err != nil {
		return nil, "", err
	}
	if s.cacheTTL == 0 {
		return body, "BYPASS", nil
	}
	// Return this consistent snapshot even if a newer event wins the race.
	if err = commit.Run(ctx, s.db, k, raw, "", body, s.cacheTTL.Milliseconds()).Err(); err != nil {
		return nil, "", err
	}
	return body, "MISS", nil
}
