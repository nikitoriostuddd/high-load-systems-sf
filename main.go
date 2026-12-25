package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	_ "net/http/pprof"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"github.com/redis/go-redis/v9"
)

func env(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func main() {
	// DefaultServeMux is used only by the optional loopback listener.
	if os.Getenv("PPROF") == "1" {
		go func() {
			debug := http.Server{Addr: "127.0.0.1:6060", ReadHeaderTimeout: 2 * time.Second}
			log.Print(debug.ListenAndServe())
		}()
	}
	ttl, err := time.ParseDuration(env("CACHE_TTL", "1m"))
	if err != nil || ttl < 0 || ttl > 24*time.Hour || (ttl > 0 && ttl < time.Millisecond) {
		log.Fatal("CACHE_TTL must be 0 or 1ms..24h")
	}
	db := redis.NewClient(&redis.Options{
		Addr:        env("REDIS_ADDR", "127.0.0.1:6379"),
		Password:    os.Getenv("REDIS_PASSWORD"),
		DialTimeout: 500 * time.Millisecond, ReadTimeout: time.Second, WriteTimeout: time.Second,
		ContextTimeoutEnabled: true, MaxRetries: -1,
	})
	defer db.Close()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	if threshold := os.Getenv("TRIM_RESULTS_AT"); threshold != "" {
		limit, err := strconv.ParseInt(threshold, 10, 64)
		if err != nil || limit <= 0 {
			log.Fatal("invalid TRIM_RESULTS_AT")
		}
		go func() {
			t := time.NewTicker(5 * time.Second)
			defer t.Stop()
			var cursor uint64
			for {
				select {
				case <-ctx.Done():
					return
				case <-t.C:
					next, n, err := trimResults(ctx, db, cursor, limit)
					if err != nil {
						log.Print(err)
					} else if n > 0 {
						log.Printf("trimmed %d cached results", n)
					}
					cursor = next
				}
			}
		}()
	}
	server := &http.Server{
		Addr:              env("HTTP_ADDR", "127.0.0.1:8080"),
		Handler:           newHandler(ctx, Store{db, ttl}, 32, 64),
		ReadHeaderTimeout: 2 * time.Second, ReadTimeout: 4 * time.Second,
		WriteTimeout: 7 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16384,
	}
	stop, release := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer release()
	done := make(chan error, 1)
	go func() {
		log.Printf("listening on %s, cache TTL %s", server.Addr, ttl)
		done <- server.ListenAndServe()
	}()
	select {
	case err := <-done:
		if !errors.Is(err, http.ErrServerClosed) {
			log.Fatal(err)
		}
	case <-stop.Done():
		drain, finish := context.WithTimeout(context.Background(), 8*time.Second)
		defer finish()
		if err := server.Shutdown(drain); err != nil {
			log.Print(err)
		}
	}
}
