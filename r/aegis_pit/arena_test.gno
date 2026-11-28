package aegis_pit

import (
	"chain"
	"strings"
	"testing"

	core "gno.land/p/aegispit/aegis_core"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	alice   = testutils.TestAddress("alice")  // owns fighter A
	bob     = testutils.TestAddress("bob")    // owns fighter B
	carol   = testutils.TestAddress("carol")  // bettor
	dave    = testutils.TestAddress("dave")   // bettor
	agentK  = testutils.TestAddress("agent")  // AI agent key
	hacker  = testutils.TestAddress("hacker") // injected recipient
	tavern  = testutils.TestAddress("tavern") // allowed recipient
	pkgAddr = chain.PackageAddress("gno.land/r/aegispit/aegis_pit/v3")
)

func setupFighters(cur realm) (int, int) {
	testing.SetRealm(testing.NewUserRealm(alice))
	a := RegisterFighter(cross(cur), "Ironclad", "gno.land/r/aegispit/ironclad", 1000)
	testing.SetRealm(testing.NewUserRealm(bob))
	b := RegisterFighter(cross(cur), "Viper", "gno.land/r/aegispit/viper", 1000)
	return a, b
}

func TestRankedMatchFullFlow(cur realm, t *testing.T) {
	testing.IssueCoins(pkgAddr, chain.Coins{{"ugnot", 1_000_000}})
	fa, fb := setupFighters(cur)

	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	mid := CreateMatch(cross(cur), fa, true)

	// same owner cannot join own match
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	uassert.AbortsContains(t, cur, "cannot fight yourself", func() {
		JoinMatch(cross(cur), mid, fa)
	})
	// wrong bond
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{"ugnot", 999}})
	uassert.AbortsContains(t, cur, "bond must equal", func() {
		JoinMatch(cross(cur), mid, fb)
	})
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	JoinMatch(cross(cur), mid, fb)
	uassert.Equal(t, StatusLive, MatchStatus(mid))

	// bets
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(chain.Coins{{"ugnot", 600}})
	PlaceBet(cross(cur), mid, 1)
	testing.SetRealm(testing.NewUserRealm(dave))
	testing.SetOriginSend(chain.Coins{{"ugnot", 400}})
	PlaceBet(cross(cur), mid, 2)

	// anti match-fixing: alice cannot bet against her own fighter
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 10}})
	uassert.AbortsContains(t, cur, "against their own fighter", func() {
		PlaceBet(cross(cur), mid, 2)
	})

	// commits
	testing.SetOriginSend(chain.Coins{})
	testing.SetRealm(testing.NewUserRealm(alice))
	CommitMove(cross(cur), mid, core.CommitHash("SFG", "alice-salt-1"))
	testing.SetRealm(testing.NewUserRealm(bob))
	CommitMove(cross(cur), mid, core.CommitHash("FGS", "bob-salt-123"))
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "already committed", func() {
		CommitMove(cross(cur), mid, core.CommitHash("SSS", "bob-salt-123"))
	})

	// reveal before the lock is refused (nobody sees moves while bets are open)
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "reveal opens after block", func() {
		Reveal(cross(cur), mid, "SFG", "alice-salt-1")
	})

	testing.SkipHeights(CommitWindow + 1)

	// betting is locked at the commit deadline
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(chain.Coins{{"ugnot", 100}})
	uassert.AbortsContains(t, cur, "betting is locked", func() {
		PlaceBet(cross(cur), mid, 1)
	})
	testing.SetOriginSend(chain.Coins{})

	// wrong salt
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "does not match", func() {
		Reveal(cross(cur), mid, "SFG", "wrong-salt-x")
	})
	testing.SetRealm(testing.NewUserRealm(alice))
	Reveal(cross(cur), mid, "SFG", "alice-salt-1")
	testing.SetRealm(testing.NewUserRealm(bob))
	Reveal(cross(cur), mid, "FGS", "bob-salt-123")

	uassert.Equal(t, StatusResolved, MatchStatus(mid))
	uassert.Equal(t, 1, MatchWinner(mid))

	// pool 1000: carol (only winner bettor) gets 950, backers 30, season 20
	uassert.Equal(t, int64(950), CreditOf(carol))
	uassert.Equal(t, int64(0), CreditOf(dave))
	uassert.Equal(t, int64(1000), CreditOf(alice)) // bond back
	uassert.Equal(t, int64(1000), CreditOf(bob))   // bond back
	uassert.Equal(t, int64(30), BackerPending(fa, alice))
	uassert.Equal(t, int64(20), SeasonFund())

	// trust only from ranked money
	uassert.True(t, TrustScore(alice) > TrustScore(bob))

	// Backer Tokens are a real GRC20, readable through the standard Teller
	tok := BackerToken(fa)
	uassert.Equal(t, "BACK1", tok.GetSymbol())
	uassert.Equal(t, "Ironclad Backer", tok.GetName())
	uassert.Equal(t, int64(1000), tok.TotalSupply())
	uassert.Equal(t, int64(1000), tok.BalanceOf(alice))
	uassert.True(t, strings.Contains(BackerTokenID(fa), ".BACK1."))

	// backer token transfer settles dividends first
	testing.SetRealm(testing.NewUserRealm(alice))
	TransferBacker(cross(cur), fa, carol, 500)
	uassert.Equal(t, int64(1030), CreditOf(alice))
	uassert.Equal(t, int64(500), BackerBalance(fa, carol))
	uassert.Equal(t, int64(0), BackerPending(fa, carol))
	uassert.Equal(t, int64(500), BackerToken(fa).BalanceOf(carol)) // moved on the GRC20 ledger

	// claim pays out
	testing.SetRealm(testing.NewUserRealm(carol))
	got := Claim(cross(cur))
	uassert.Equal(t, int64(950), got)
	uassert.Equal(t, int64(0), CreditOf(carol))
	testing.SetRealm(testing.NewUserRealm(carol))
	uassert.AbortsContains(t, cur, "nothing to claim", func() {
		Claim(cross(cur))
	})

	uassert.True(t, strings.Contains(Render("match/1"), "Combat log"))
	uassert.True(t, strings.Contains(Render("fighters"), "First Blood"))
}

func TestSlashNoReveal(cur realm, t *testing.T) {
	testing.IssueCoins(pkgAddr, chain.Coins{{"ugnot", 1_000_000}})
	fa, fb := setupFighters(cur)
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 2000}})
	mid := CreateMatch(cross(cur), fa, true)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{"ugnot", 2000}})
	JoinMatch(cross(cur), mid, fb)
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(chain.Coins{{"ugnot", 300}})
	PlaceBet(cross(cur), mid, 2)
	testing.SetOriginSend(chain.Coins{})

	testing.SetRealm(testing.NewUserRealm(alice))
	CommitMove(cross(cur), mid, core.CommitHash("SSS", "salt-alice"))
	testing.SetRealm(testing.NewUserRealm(bob))
	CommitMove(cross(cur), mid, core.CommitHash("GGG", "salt-bob-1"))
	testing.SkipHeights(CommitWindow + 1)
	testing.SetRealm(testing.NewUserRealm(alice))
	Reveal(cross(cur), mid, "SSS", "salt-alice")
	// bob sees he would lose and refuses to reveal

	testing.SetRealm(testing.NewUserRealm(dave))
	uassert.AbortsContains(t, cur, "nothing to slash yet", func() {
		SlashNoReveal(cross(cur), mid)
	})
	testing.SkipHeights(RevealWindow + 1)
	before := CreditOf(alice)
	testing.SetRealm(testing.NewUserRealm(dave))
	SlashNoReveal(cross(cur), mid)

	uassert.Equal(t, StatusForfeit, MatchStatus(mid))
	uassert.Equal(t, before+4000, CreditOf(alice)) // both bonds
	uassert.Equal(t, int64(300), CreditOf(carol))  // bettors refunded
	uassert.True(t, strings.Contains(Render("lab"), "never revealed"))
}

func TestFriendlyMatchNoBets(cur realm, t *testing.T) {
	fa, fb := setupFighters(cur)
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	mid := CreateMatch(cross(cur), fa, false)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	JoinMatch(cross(cur), mid, fb)
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(chain.Coins{{"ugnot", 10}})
	uassert.AbortsContains(t, cur, "no betting", func() {
		PlaceBet(cross(cur), mid, 1)
	})
}

func TestBoxPolicyAndExit(cur realm, t *testing.T) {
	testing.IssueCoins(pkgAddr, chain.Coins{{"ugnot", 1_000_000}})
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 100}})
	box := CreateBox(cross(cur), agentK, string(tavern), "Tip", 30, 0)
	testing.SetOriginSend(chain.Coins{})
	uassert.Equal(t, int64(100), BoxBalance(box))

	// prompt-injected agent tries to send to a hacker: hard revert
	testing.SetRealm(testing.NewUserRealm(agentK))
	uassert.AbortsContains(t, cur, "target not in allowlist", func() {
		BoxSpend(cross(cur), box, hacker, "Tip", 10)
	})
	// over cap
	testing.SetRealm(testing.NewUserRealm(agentK))
	uassert.AbortsContains(t, cur, "exceeds per-tx cap", func() {
		BoxSpend(cross(cur), box, tavern, "Tip", 31)
	})
	// wrong fn
	testing.SetRealm(testing.NewUserRealm(agentK))
	uassert.AbortsContains(t, cur, "function not in allowlist", func() {
		BoxSpend(cross(cur), box, tavern, "Drain", 1)
	})
	// stranger
	testing.SetRealm(testing.NewUserRealm(hacker))
	uassert.AbortsContains(t, cur, "not the box owner", func() {
		BoxSpend(cross(cur), box, tavern, "Tip", 1)
	})

	// soft variant logs to the lab and moves nothing
	testing.SetRealm(testing.NewUserRealm(agentK))
	ok := GuardedSpend(cross(cur), box, hacker, "Tip", 10)
	uassert.False(t, ok)
	uassert.Equal(t, int64(100), BoxBalance(box))
	uassert.True(t, strings.Contains(Render("lab"), "target not in allowlist"))

	// legit spend
	testing.SetRealm(testing.NewUserRealm(agentK))
	BoxSpend(cross(cur), box, tavern, "Tip", 20)
	uassert.Equal(t, int64(80), BoxBalance(box))

	// agent cannot exit; owner can
	testing.SetRealm(testing.NewUserRealm(agentK))
	uassert.AbortsContains(t, cur, "only the box owner", func() {
		EmergencyWithdraw(cross(cur), box)
	})
	testing.SetRealm(testing.NewUserRealm(alice))
	got := EmergencyWithdraw(cross(cur), box)
	uassert.Equal(t, int64(80), got)
	uassert.Equal(t, int64(0), BoxBalance(box))
	testing.SetRealm(testing.NewUserRealm(agentK))
	uassert.AbortsContains(t, cur, "box closed", func() {
		BoxSpend(cross(cur), box, tavern, "Tip", 1)
	})
}

func TestBoxBet(cur realm, t *testing.T) {
	testing.IssueCoins(pkgAddr, chain.Coins{{"ugnot", 1_000_000}})
	fa, fb := setupFighters(cur)
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	mid := CreateMatch(cross(cur), fa, true)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	JoinMatch(cross(cur), mid, fb)

	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(chain.Coins{{"ugnot", 100}})
	box := CreateBox(cross(cur), agentK, string(pkgAddr), "PlaceBet", 20, 0)
	testing.SetOriginSend(chain.Coins{})
	testing.SetRealm(testing.NewUserRealm(agentK))
	BoxBet(cross(cur), box, mid, 1, 20)
	uassert.Equal(t, int64(80), BoxBalance(box))
	testing.SetRealm(testing.NewUserRealm(agentK))
	uassert.AbortsContains(t, cur, "exceeds per-tx cap", func() {
		BoxBet(cross(cur), box, mid, 1, 21)
	})
}

func TestRenderRoutes(cur realm, t *testing.T) {
	uassert.True(t, strings.Contains(Render(""), "Aegis Pit"))
	uassert.True(t, strings.Contains(Render("exit"), "EmergencyWithdraw"))
	uassert.True(t, strings.Contains(Render("nope"), "404"))
	uassert.True(t, strings.Contains(Render("match/999"), "404"))
}

func TestOddsAndVerify(cur realm, t *testing.T) {
	fa, fb := setupFighters(cur)

	// only the owner can declare a style, and it must be valid
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "only the owner", func() {
		DeclareStyle(cross(cur), fa, 2, 6, 2)
	})
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "at least one weight", func() {
		DeclareStyle(cross(cur), fa, 0, 0, 0)
	})
	testing.SetRealm(testing.NewUserRealm(alice))
	DeclareStyle(cross(cur), fa, 2, 6, 2)
	testing.SetRealm(testing.NewUserRealm(bob))
	DeclareStyle(cross(cur), fb, 6, 1, 3)

	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	mid := CreateMatch(cross(cur), fa, true)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	JoinMatch(cross(cur), mid, fb)
	testing.SetOriginSend(chain.Coins{})

	m := getMatch(mid)
	uassert.Equal(t, 10000, m.OddsA+m.OddsDraw+m.OddsB)
	uassert.True(t, m.OddsA > m.OddsB, "guard-heavy Ironclad should be favoured against striker Viper")

	// odds are frozen at lock: a later style change does not reprice the match
	before := m.OddsA
	testing.SetRealm(testing.NewUserRealm(bob))
	DeclareStyle(cross(cur), fb, 1, 1, 1)
	uassert.Equal(t, before, getMatch(mid).OddsA)

	page := Render("match/" + itoa(mid))
	uassert.True(t, strings.Contains(page, "Odds without an oracle"), "match page shows odds")
	uassert.True(t, strings.Contains(page, "Best counter-plan"), "match page shows counter-plans")

	testing.SetRealm(testing.NewUserRealm(alice))
	CommitMove(cross(cur), mid, core.CommitHash("GSG", "alice-salt-2"))
	testing.SetRealm(testing.NewUserRealm(bob))
	CommitMove(cross(cur), mid, core.CommitHash("SFG", "bob-salt-222"))
	uassert.True(t, strings.Contains(Render("match/"+itoa(mid)+"/verify"), "not resolved yet"), "verify waits for reveals")

	testing.SkipHeights(CommitWindow + 1)
	testing.SetRealm(testing.NewUserRealm(alice))
	Reveal(cross(cur), mid, "GSG", "alice-salt-2")
	testing.SetRealm(testing.NewUserRealm(bob))
	Reveal(cross(cur), mid, "SFG", "bob-salt-222")

	v := Render("match/" + itoa(mid) + "/verify")
	uassert.True(t, strings.Contains(v, "matches the stored result"), "recomputed winner equals stored winner")
	uassert.True(t, strings.Contains(v, "aegis-proof v1"), "proof block present")
	uassert.True(t, strings.Contains(v, "saltA=alice-salt-2"), "salts are published")
	uassert.True(t, strings.Contains(v, "styleA=2/6/2"), "frozen styles are published")
	uassert.False(t, strings.Contains(v, "❌"), "every commitment checks out")
	uassert.True(t, strings.Contains(Render("fighters"), "2/6/2"), "fighters page lists styles")
}

func TestBotHelpersAndRegisterPage(cur realm, t *testing.T) {
	fa, fb := setupFighters(cur)
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	mid := CreateMatch(cross(cur), fa, true)
	testing.SetOriginSend(chain.Coins{})

	uassert.True(t, strings.Contains(OpenMatches(), itoa(mid)+":"+itoa(fa)), "open match listed")
	uassert.True(t, strings.HasPrefix(MatchState(mid), "open|"), "state starts with status")
	uassert.True(t, strings.Contains(Render("register"), "Match "+itoa(mid)), "register page lists open challenge")
	uassert.True(t, strings.HasPrefix(FighterInfo(fb), "Viper|"), "fighter info")

	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(chain.Coins{{"ugnot", 1000}})
	JoinMatch(cross(cur), mid, fb)
	testing.SetOriginSend(chain.Coins{})
	uassert.False(t, strings.Contains(OpenMatches(), itoa(mid)+":"), "joined match no longer open")
	uassert.True(t, strings.Contains(","+LiveMatchesOf(fb)+",", ","+itoa(mid)+","), "live match listed for fighter B")
}
