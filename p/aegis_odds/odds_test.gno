package aegis_odds

import (
	"testing"

	"gno.land/p/nt/uassert/v0"
)

func TestPlans(t *testing.T) {
	p := Plans()
	uassert.Equal(t, 27, len(p))
	uassert.Equal(t, "SSS", p[0])
	uassert.Equal(t, "FFF", p[26])
}

func TestOddsSumAndSymmetry(t *testing.T) {
	a, d, b := Odds(Even, Even)
	uassert.Equal(t, BPS, a+d+b)
	uassert.Equal(t, a, b) // identical styles: perfectly fair

	iron := Style{2, 6, 2}
	viper := Style{6, 1, 3}
	a1, d1, b1 := Odds(iron, viper)
	a2, d2, b2 := Odds(viper, iron)
	uassert.Equal(t, BPS, a1+d1+b1)
	uassert.Equal(t, a1, b2) // swapping sides swaps the odds
	uassert.Equal(t, b1, a2)
	uassert.Equal(t, d1, d2)
	uassert.True(t, a1 > b1, "a guard-heavy style should be favoured against a striker")
}

func TestPureStyles(t *testing.T) {
	// Always-Guard vs always-Strike: Guard beats Strike every round.
	a, d, b := Odds(Style{0, 1, 0}, Style{1, 0, 0})
	uassert.Equal(t, BPS, a)
	uassert.Equal(t, 0, d)
	uassert.Equal(t, 0, b)
}

func TestBestResponse(t *testing.T) {
	plan, c := BestResponse(Style{1, 0, 0}) // rival always strikes
	uassert.Equal(t, BPS, c)               // some plan wins every single time
	uassert.Equal(t, BPS, WinChance(plan, Style{1, 0, 0}))
	uassert.Equal(t, BPS, WinChance("GGG", Style{1, 0, 0}))
	plan, c = BestResponse(Style{6, 1, 3})
	uassert.True(t, c > 5000, "a counter to Viper should win more often than not")
	uassert.Equal(t, 3, len(plan))
}

func TestValidate(t *testing.T) {
	uassert.Equal(t, "", Style{2, 6, 2}.Validate())
	uassert.NotEqual(t, "", Style{0, 0, 0}.Validate())
	uassert.NotEqual(t, "", Style{-1, 2, 2}.Validate())
	uassert.NotEqual(t, "", Style{101, 2, 2}.Validate())
}

func TestPct(t *testing.T) {
	uassert.Equal(t, "41.3%", Pct(4130))
	uassert.Equal(t, "0.5%", Pct(50))
	uassert.Equal(t, "100.0%", Pct(10000))
}
