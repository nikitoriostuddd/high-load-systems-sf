package main

import (
	"context"
	"encoding/json"
	"errors"
	"hash/fnv"
	"io"
	"log"
	"net/http"
	"regexp"
	"strconv"
	"sync"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

var validID = regexp.MustCompile("^[A-Za-z0-9_-]{1,64}$")

type job struct {
	ctx   context.Context
	event Event
	reply chan outcome
}
type outcome struct {
	body []byte
	err  error
}

type service struct {
	localTTL               time.Duration
	local                  [256]localEntry
	store                  Store
	queues                 []chan job
	requests               *prometheus.CounterVec
	duration               *prometheus.HistogramVec
	cache                  *prometheus.CounterVec
	events, anomalies      prometheus.Counter
	forecastSum, forecasts prometheus.Counter
}

// Optional, bounded-staleness front cache for read-heavy workloads.
// Each slot holds at most one device. The default is off.
type localEntry struct {
	sync.Mutex
	device  string
	body    []byte
	expires time.Time
	version uint64
}

func (s *service) slot(device string) *localEntry {
	h := fnv.New32a()
	h.Write([]byte(device))
	return &s.local[h.Sum32()%uint32(len(s.local))]
}

func (s *service) read(ctx context.Context, device string) ([]byte, string, error) {
	if s.localTTL <= 0 || s.store.cacheTTL <= 0 {
		return s.store.latest(ctx, device)
	}
	e := s.slot(device)
	e.Lock()
	start := time.Now()
	if e.device == device && start.Before(e.expires) {
		body := e.body
		e.Unlock()
		return body, "LOCAL", nil
	}
	version := e.version
	e.Unlock()
	body, status, err := s.store.latest(ctx, device)
	if err == nil && status == "HIT" {
		e.Lock()
		if version == e.version {
			e.device, e.body, e.expires = device, body, start.Add(s.localTTL)
			e.version++
		}
		e.Unlock()
	}
	return body, status, err
}

func newHandler(ctx context.Context, store Store, workers, capacity int) http.Handler {
	reg := prometheus.NewRegistry()
	s := &service{
		store:       store,
		queues:      make([]chan job, workers),
		requests:    prometheus.NewCounterVec(prometheus.CounterOpts{Name: "stream_requests_total", Help: "Analyze requests by method and status."}, []string{"method", "code"}),
		duration:    prometheus.NewHistogramVec(prometheus.HistogramOpts{Name: "stream_request_duration_seconds", Help: "Time including queue and Redis.", Buckets: []float64{.001, .002, .005, .01, .025, .05, .1, .25, .5, 1, 2}}, []string{"method"}),
		cache:       prometheus.NewCounterVec(prometheus.CounterOpts{Name: "stream_cache_reads_total", Help: "Successful reads by cache outcome."}, []string{"result"}),
		events:      prometheus.NewCounter(prometheus.CounterOpts{Name: "stream_events_total", Help: "Committed events."}),
		anomalies:   prometheus.NewCounter(prometheus.CounterOpts{Name: "stream_anomalies_total", Help: "Events outside two standard deviations."}),
		forecastSum: prometheus.NewCounter(prometheus.CounterOpts{Name: "stream_forecast_rps_sum_total", Help: "Sum of device RPS forecasts after warmup."}),
		forecasts:   prometheus.NewCounter(prometheus.CounterOpts{Name: "stream_forecasts_total", Help: "Committed events with a full baseline."}),
	}
	reg.MustRegister(s.requests, s.duration, s.cache, s.events, s.anomalies, s.forecastSum, s.forecasts)
	for _, method := range []string{"GET", "POST"} {
		s.requests.WithLabelValues(method, "200")
		s.requests.WithLabelValues(method, "400")
		s.duration.WithLabelValues(method)
	}
	for _, result := range []string{"HIT", "MISS", "BYPASS", "LOCAL"} {
		s.cache.WithLabelValues(result)
	}
	for i := range s.queues {
		s.queues[i] = make(chan job, capacity)
		go s.worker(ctx, s.queues[i])
	}
	mux := http.NewServeMux()
	mux.Handle("GET /metrics", promhttp.HandlerFor(reg, promhttp.HandlerOpts{DisableCompression: true}))
	mux.HandleFunc("GET /livez", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusOK) })
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 500*time.Millisecond)
		defer cancel()
		if store.db.Ping(ctx).Err() != nil {
			failure(w, 503, "Redis unavailable")
			return
		}
		w.WriteHeader(http.StatusOK)
	})
	if d, err := time.ParseDuration(env("LOCAL_TTL", "0")); err == nil && d > 0 && d <= 100*time.Millisecond && d <= store.cacheTTL {
		s.localTTL = d
	}
	mux.HandleFunc("POST /analyze", s.handle)
	mux.HandleFunc("GET /analyze", s.handle)
	return mux
}

func (s *service) worker(ctx context.Context, q <-chan job) {
	for {
		select {
		case <-ctx.Done():
			return
		case j := <-q:
			if j.ctx.Err() != nil {
				continue
			}
			result, body, err := s.store.append(j.ctx, j.event)
			if err == nil {
				if s.localTTL > 0 {
					e := s.slot(j.event.Device)
					e.Lock()
					e.version++
					e.body = nil
					e.device = ""
					e.Unlock()
				}
				s.events.Inc()
				if result.Forecast != nil {
					s.forecastSum.Add(*result.Forecast)
					s.forecasts.Inc()
				}
				if result.Anomaly != nil && *result.Anomaly {
					s.anomalies.Inc()
				}
			}
			j.reply <- outcome{body, err}
		}
	}
}

func (s *service) submit(ctx context.Context, e Event) ([]byte, error) {
	hash := fnv.New32a()
	hash.Write([]byte(e.Device))
	q := s.queues[int(hash.Sum32()%uint32(len(s.queues)))]
	j := job{ctx, e, make(chan outcome, 1)}
	select {
	case q <- j:
	default:
		return nil, errBusy
	}
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case out := <-j.reply:
		return out.body, out.err
	}
}

func failure(w http.ResponseWriter, code int, message string) int {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(map[string]string{"error": message})
	return code
}

func decodeEvent(w http.ResponseWriter, r *http.Request) (Event, error) {
	var in struct {
		Device    string    `json:"device_id"`
		Timestamp time.Time `json:"timestamp"`
		CPU       *float64  `json:"cpu"`
		RPS       *float64  `json:"rps"`
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&in); err != nil {
		return Event{}, err
	}
	if err := dec.Decode(new(any)); err != io.EOF {
		if err != nil {
			return Event{}, err
		}
		return Event{}, errors.New("multiple JSON objects")
	}
	if !validID.MatchString(in.Device) || in.Timestamp.IsZero() || in.CPU == nil || in.RPS == nil || *in.CPU < 0 || *in.CPU > 100 || *in.RPS < 0 || *in.RPS > 1e12 {
		return Event{}, errors.New("invalid event")
	}
	return Event{in.Device, in.Timestamp.UTC(), *in.CPU, *in.RPS}, nil
}

func (s *service) handle(w http.ResponseWriter, r *http.Request) {
	start := time.Now()
	code := s.analyze(w, r)
	s.requests.WithLabelValues(r.Method, strconv.Itoa(code)).Inc()
	s.duration.WithLabelValues(r.Method).Observe(time.Since(start).Seconds())
}

func (s *service) analyze(w http.ResponseWriter, r *http.Request) int {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	var err error
	if r.Method == http.MethodPost {
		event, problem := decodeEvent(w, r)
		if problem != nil {
			var tooLarge *http.MaxBytesError
			if errors.As(problem, &tooLarge) {
				return failure(w, 413, "body exceeds 4096 bytes")
			}
			return failure(w, 400, "expected device_id, RFC3339 timestamp, cpu (0..100), rps (0..1e12)")
		}
		var out []byte
		out, err = s.submit(ctx, event)
		if err == nil {
			w.Write(out)
			return 200
		}
	} else {
		device := r.URL.Query().Get("device_id")
		if !validID.MatchString(device) {
			return failure(w, 400, "invalid device_id")
		}
		var body []byte
		var status string
		body, status, err = s.read(ctx, device)
		if err == nil {
			s.cache.WithLabelValues(status).Inc()
			if status == "LOCAL" {
				w.Header().Set("X-Cache-Layer", "local")
				status = "HIT"
			}
			w.Header().Set("X-Cache", status)
			w.Write(body)
			return 200
		}
	}
	switch {
	case errors.Is(err, errMissing):
		return failure(w, 404, errMissing.Error())
	case errors.Is(err, errBusy):
		w.Header().Set("Retry-After", "1")
		return failure(w, 429, errBusy.Error())
	case errors.Is(err, context.DeadlineExceeded):
		return failure(w, 504, "request timed out")
	default:
		log.Printf("analyze failed: %v", err)
		return failure(w, 503, "storage unavailable")
	}
}
