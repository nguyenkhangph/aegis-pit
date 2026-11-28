package mystrategy

import "testing"

func TestPlan(t *testing.T) {
	p := Plan("seed-1")
	if len(p) != 3 {
		t.Fatalf("plan must be 3 moves, got %q", p)
	}
	if Plan("seed-1") != p {
		t.Fatal("plan must be deterministic")
	}
}
