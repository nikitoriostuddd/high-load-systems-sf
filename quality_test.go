package main

import (
	"encoding/csv"
	"fmt"
	"math"
	"math/rand"
	"os"
	"strconv"
	"testing"
)

type score struct {
	tp, fp, tn, fn int
	delta, total   float64
}

func (s *score) observe(y, estimate float64, label, detected bool) {
	s.delta += math.Abs(y - estimate)
	s.total += y
	switch {
	case label && detected:
		s.tp++
	case label:
		s.fn++
	case detected:
		s.fp++
	default:
		s.tn++
	}
}

func (s score) report(t *testing.T, name string) {
	accuracy := 100 * (1 - s.delta/s.total)
	fpr := 100 * float64(s.fp) / float64(s.fp+s.tn)
	precision := 100 * float64(s.tp) / float64(s.tp+s.fp)
	recall := 100 * float64(s.tp) / float64(s.tp+s.fn)
	t.Logf("%-10s %7.3f %7.3f %7.3f %7.3f %7.3f %5d %5d %5d %5d", name, accuracy, fpr, precision, recall, 2*precision*recall/(precision+recall), s.tp, s.fp, s.tn, s.fn)
	if accuracy <= 70 || fpr >= 10 || s.tp == 0 {
		t.Errorf("%s failed quality checks", name)
	}
}

func TestSynthetic(t *testing.T) {
	var writer *csv.Writer
	if path := os.Getenv("QUALITY_CSV"); path != "" {
		f, err := os.Create(path)
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		writer = csv.NewWriter(f)
		defer func() {
			writer.Flush()
			if writer.Error() != nil {
				t.Fatal(writer.Error())
			}
		}()
		writer.Write([]string{"series", "index", "rps", "label", "forecast", "sigma", "detected"})
	}
	t.Log("Seed 20261225 + series index | 5050 samples per series | 50 warmup")
	t.Log("Series       1-WAPE    FPR%   Prec% Recall%     F1%    TP    FP    TN    FN")
	var total score
	for k, name := range []string{"steady", "trend", "seasonal"} {
		rng := rand.New(rand.NewSource(20261225 + int64(k)))
		var sub score
		history := []float64{}
		for i := 0; i < 5050; i++ {
			x := 500 + 18*rng.NormFloat64()
			if k == 1 {
				x += float64(i) * .055
			}
			if k == 2 {
				x += 50 * math.Sin(2*math.Pi*float64(i)/600)
			}
			label := i >= 50 && rng.Float64() < .04
			if label {
				x += float64(2*rng.Intn(2)-1) * (60 + 140*rng.Float64())
			}
			y := math.Round(x)
			r := (snapshot{Latest: Event{RPS: y}, Previous: history}).analyze()
			row := []string{name, strconv.Itoa(i), fmt.Sprint(y), fmt.Sprint(label)}
			if i < 50 {
				if r.Forecast != nil || r.Anomaly != nil {
					t.Fatal("warmup")
				}
				row = append(row, "", "", "")
			} else {
				sub.observe(y, *r.Forecast, label, *r.Anomaly)
				total.observe(y, *r.Forecast, label, *r.Anomaly)
				row = append(row, fmt.Sprint(*r.Forecast), fmt.Sprint(*r.Sigma), fmt.Sprint(*r.Anomaly))
				history = history[1:]
			}
			if writer != nil {
				writer.Write(row)
			}
			history = append(history, y)
		}
		sub.report(t, name)
	}
	total.report(t, "ALL")
}
