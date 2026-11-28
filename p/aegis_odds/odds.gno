// Package aegis_odds prices Aegis Pit duels with no oracle.
//
// Every fighter publishes its style (Strike/Guard/Feint weights) as public
// Gno source. If each fighter draws every round's move independently from its
// style, the chance of each outcome is an exact sum over the 27 x 27 = 729
// possible move plans, each one scored by the same deterministic
// aegis_core.ResolveDuel the arena uses. No randomness, no external data:
// any node, any realm and any user gets the same numbers.
package aegis_odds

import (
	"strconv"

	core "gno.land/p/aegispit/aegis_core"
)

// BPS is the scale of every probability returned here (10000 = 100%).
const BPS = 10000

// MaxWeight bounds each weight so products stay far below int64 limits.
const MaxWeight = 100

// Style is a fighter's public move distribution.
type Style struct {
	Strike, Guard, Feint int
}

// Even is the style of a fighter that published nothing.
var Even = Style{1, 1, 1}

// Validate reports why a style is unusable, or "" if it is fine.
func (s Style) Validate() string {
	if s.Strike < 0 || s.Guard < 0 || s.Feint < 0 {
		return "aegis: weights must be >= 0"
	}
	if s.Strike > MaxWeight || s.Guard > MaxWeight || s.Feint > MaxWeight {
		return "aegis: weights must be <= " + strconv.Itoa(MaxWeight)
	}
	if s.Strike+s.Guard+s.Feint == 0 {
		return "aegis: at least one weight must be > 0"
	}
	return ""
}

func (s Style) total() int64 { return int64(s.Strike + s.Guard + s.Feint) }

func (s Style) weight(m byte) int64 {
	switch m {
	case 'S':
		return int64(s.Strike)
	case 'G':
		return int64(s.Guard)
	}
	return int64(s.Feint)
}

// String renders the style as "S/G/F", e.g. "6/1/3".
func (s Style) String() string {
	return strconv.Itoa(s.Strike) + "/" + strconv.Itoa(s.Guard) + "/" + strconv.Itoa(s.Feint)
}

var letters = []byte{'S', 'G', 'F'}

// Plans lists the 27 legal 3-move plans in a fixed order (SSS, SSG, ... FFF).
func Plans() []string {
	out := make([]string, 0, 27)
	for _, a := range letters {
		for _, b := range letters {
			for _, c := range letters {
				out = append(out, string([]byte{a, b, c}))
			}
		}
	}
	return out
}

// planWeight is the unnormalized probability of a plan (product of weights).
func planWeight(s Style, p string) int64 {
	return s.weight(p[0]) * s.weight(p[1]) * s.weight(p[2])
}

// Odds returns, in basis points, the chance that A wins, that the duel is a
// draw and that B wins. The three always sum to exactly BPS.
func Odds(a, b Style) (winA, draw, winB int) {
	plans := Plans()
	var nA, nB, den int64
	for _, pa := range plans {
		wa := planWeight(a, pa)
		if wa == 0 {
			continue
		}
		for _, pb := range plans {
			wb := planWeight(b, pb)
			if wb == 0 {
				continue
			}
			w := wa * wb
			den += w
			switch winner, _ := core.ResolveDuel(pa, pb); winner {
			case 1:
				nA += w
			case 2:
				nB += w
			}
		}
	}
	if den == 0 {
		return 0, BPS, 0
	}
	winA = int((nA*BPS + den/2) / den)
	winB = int((nB*BPS + den/2) / den)
	if winA+winB > BPS {
		winB = BPS - winA
	}
	return winA, BPS - winA - winB, winB
}

// WinChance is the chance (bps) that a fixed plan beats a rival style.
func WinChance(plan string, rival Style) int {
	if core.ValidateMoves(plan) != nil {
		return 0
	}
	var n, den int64
	for _, pb := range Plans() {
		w := planWeight(rival, pb)
		if w == 0 {
			continue
		}
		den += w
		if winner, _ := core.ResolveDuel(plan, pb); winner == 1 {
			n += w
		}
	}
	if den == 0 {
		return 0
	}
	return int((n*BPS + den/2) / den)
}

// BestResponse returns the plan with the highest chance to beat a rival
// style (first one in Plans() order on ties) and that chance in bps. This is
// what an AI that reads the rival's public source should commit.
func BestResponse(rival Style) (plan string, winBps int) {
	for _, p := range Plans() {
		if c := WinChance(p, rival); c > winBps || plan == "" {
			plan, winBps = p, c
		}
	}
	return plan, winBps
}

// Pct formats basis points as a percentage with one decimal, e.g. "41.3%".
func Pct(bps int) string {
	return strconv.Itoa(bps/100) + "." + strconv.Itoa((bps/10)%10) + "%"
}
