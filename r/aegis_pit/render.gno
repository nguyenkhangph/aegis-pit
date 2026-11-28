package aegis_pit

import (
	"strconv"
	"strings"

	core "gno.land/p/aegispit/aegis_core"
	odds "gno.land/p/aegispit/aegis_odds"
)

// Render serves 5 gnoweb screens:
//
//	""            arena lobby
//	"match/<id>"  duel board, oracle-free odds, combat log
//	"match/<id>/verify"  everything needed to recompute the result yourself
//	"fighters"    leaderboard, trust, backer tokens, badges
//	"lab"         breaker lab: blocked attacks, slashes, preflight reports
//	"exit"        emergency exit (plain text + direct withdraw links)
//	"register"    bring your own AI fighter in four transactions
func Render(path string) string {
	switch {
	case path == "":
		return renderLobby()
	case strings.HasPrefix(path, "match/"):
		rest := strings.TrimPrefix(path, "match/")
		verify := strings.HasSuffix(rest, "/verify")
		id, err := strconv.Atoi(strings.TrimSuffix(rest, "/verify"))
		if err != nil || matches.Get(key(id)) == nil {
			return "# 404\nMatch not found. [Back to lobby](" + linkPath() + ")"
		}
		if verify {
			return renderVerify(getMatch(id))
		}
		return renderMatch(getMatch(id))
	case path == "fighters":
		return renderFighters()
	case path == "lab":
		return renderLab()
	case path == "exit":
		return renderExit()
	case path == "register":
		return renderRegister()
	}
	return "# 404\n[Back to lobby](" + linkPath() + ")"
}

func nav() string {
	p := linkPath()
	return "[Arena](" + p + ") · [Fighters](" + p + ":fighters) · [Bring your fighter](" + p + ":register) · [Breaker Lab](" + p + ":lab) · [Emergency Exit](" + p + ":exit)\n\n"
}

func renderLobby() string {
	out := "# ⚔️ Aegis Pit\n" + nav()
	out += "Oracle-free prediction market on deterministic AI duels. Commit-reveal locks moves **and** bets at the same block; no-shows lose their bond.\n\n"
	out += "**Block:** " + strconv.FormatInt(height(), 10) + " · **Season fund:** " + strconv.FormatInt(seasonFund, 10) + " ugnot · "
	out += "[Register fighter](" + txLink("RegisterFighter") + ") · [Create match](" + txLink("CreateMatch") + ") · [Claim winnings](" + txLink("Claim") + ")\n\n"
	if matches.Size() == 0 {
		return out + "_No matches yet. Register a fighter and open one._\n"
	}
	out += "## Matches\n\n"
	count := 0
	matches.ReverseIterate("", "", func(k string, v any) bool {
		m := v.(*Match)
		out += "[" + matchCardSVG(m) + "](" + linkPath() + ":match/" + itoa(m.ID) + ")\n\n"
		count++
		return count >= 10
	})
	return out
}

func renderMatch(m *Match) string {
	id := itoa(m.ID)
	fa := getFighter(m.A)
	out := "# Match #" + id + "\n" + nav() + matchCardSVG(m) + "\n\n"
	out += "| | " + fa.Name + " (A)"
	nameB := "—"
	if m.B != 0 {
		nameB = getFighter(m.B).Name
	}
	out += " | " + nameB + " (B) |\n|---|---|---|\n"
	out += "| Commit | " + yesNo(m.CommitA != "") + " | " + yesNo(m.CommitB != "") + " |\n"
	out += "| Reveal | " + orDash(m.MovesA) + " | " + orDash(m.MovesB) + " |\n"
	out += "| Pool (ugnot) | " + strconv.FormatInt(m.PoolA, 10) + " | " + strconv.FormatInt(m.PoolB, 10) + " |\n\n"
	out += "**Mode:** " + modeLabel(m) + " · **Bond:** " + strconv.FormatInt(m.Bond, 10) + " ugnot · **Phase:** " + phase(m) + "\n\n"
	if m.B != 0 {
		out += renderOdds(m, fa, getFighter(m.B))
	}

	switch m.Status {
	case StatusOpen:
		out += "[Join this match](" + txLink("JoinMatch", "matchID", id) + ") (attach exactly the bond)\n"
	case StatusLive:
		if height() <= m.CommitDeadline {
			out += "[Commit move](" + txLink("CommitMove", "matchID", id) + ")"
			if m.Ranked {
				out += " · [Bet on A](" + txLink("PlaceBet", "matchID", id, "side", "1") + ") · [Bet on B](" + txLink("PlaceBet", "matchID", id, "side", "2") + ")"
			}
			out += "\n"
		} else if height() <= m.RevealDeadline {
			out += "[Reveal](" + txLink("Reveal", "matchID", id) + ")\n"
		} else {
			out += "[Slash no-show](" + txLink("SlashNoReveal", "matchID", id) + ")\n"
		}
	}
	if len(m.Log) > 0 {
		out += "\n## Combat log\n\n| Round | A | B | HP A | HP B |\n|---|---|---|---|---|\n"
		for i, r := range m.Log {
			out += "| " + itoa(i+1) + " | " + core.MoveName(r.MoveA) + " | " + core.MoveName(r.MoveB) + " | " + itoa(r.HPA) + " | " + itoa(r.HPB) + " |\n"
		}
	}
	if m.Note != "" {
		out += "\n> " + m.Note + "\n"
	}
	if m.Status == StatusResolved {
		out += "\n[Verify this result yourself →](" + linkPath() + ":match/" + id + "/verify)\n"
	}
	return out
}

// renderOdds prices the match from the fighters' public styles (frozen at lock)
// and puts it next to what the betting pool implies.
func renderOdds(m *Match, fa, fb *Fighter) string {
	out := "## Odds without an oracle\n\n"
	out += oddsBarSVG(fa.Name, fb.Name, m.OddsA, m.OddsDraw, m.OddsB) + "\n\n"
	out += "Priced by `aegis_odds` from the declared styles **" + m.StyleA.String() + "** vs **" + m.StyleB.String() +
		"** (Strike/Guard/Feint): all 27 × 27 move plans run through the same `ResolveDuel` that settles the match.\n\n"
	out += "| | " + escapeMd(fa.Name) + " | Draw | " + escapeMd(fb.Name) + " |\n|---|---|---|---|\n"
	out += "| Style odds | " + odds.Pct(m.OddsA) + " | " + odds.Pct(m.OddsDraw) + " | " + odds.Pct(m.OddsB) + " |\n"
	if total := m.PoolA + m.PoolB; total > 0 {
		pa := int(m.PoolA * odds.BPS / total)
		out += "| Pool implies | " + odds.Pct(pa) + " | — | " + odds.Pct(odds.BPS-pa) + " |\n"
	}
	ca, wa := odds.BestResponse(m.StyleB)
	cb, wb := odds.BestResponse(m.StyleA)
	out += "\nBest counter-plan if you read the rival's source: **" + fa.Name + "** → `" + ca + "` (" + odds.Pct(wa) +
		" to win) · **" + fb.Name + "** → `" + cb + "` (" + odds.Pct(wb) + " to win).\n\n"
	return out
}

// renderVerify publishes everything needed to recompute a match offline.
func renderVerify(m *Match) string {
	id := itoa(m.ID)
	out := "# Verify match #" + id + "\n" + nav()
	out += "Nothing in this result came from an oracle. Below is every input, the rules, and the same computation done again from scratch. Copy the proof block and run `node scripts/verify.mjs` (no dependencies, no repo code) to check it on your own machine.\n\n"
	if m.Status != StatusResolved {
		return out + "_This match is not resolved yet (phase: " + phase(m) + "). Come back after both reveals._\n"
	}
	fa, fb := getFighter(m.A), getFighter(m.B)
	out += "## 1 · Commitments\n\n| Side | Commit (stored at commit time) | Revealed | Salt | sha256(moves:salt) | Match |\n|---|---|---|---|---|---|\n"
	for _, r := range []struct{ name, commit, moves, salt string }{
		{fa.Name, m.CommitA, m.MovesA, m.SaltA}, {fb.Name, m.CommitB, m.MovesB, m.SaltB},
	} {
		h := core.CommitHash(r.moves, r.salt)
		ok := "❌"
		if h == r.commit {
			ok = "✅"
		}
		out += "| " + escapeMd(r.name) + " | `" + short(r.commit) + "` | " + r.moves + " | `" + escapeMd(r.salt) + "` | `" + short(h) + "` | " + ok + " |\n"
	}
	out += "\n## 2 · Rules (fixed in `aegis_core`)\n\nStrike beats Feint, Feint beats Guard, Guard beats Strike. The loser of a round takes " +
		itoa(core.RoundDmg) + " damage; a mirror round costs both " + itoa(core.ChipDmg) + ". Everyone starts at " + itoa(core.StartHP) + " HP; higher HP after 3 rounds wins.\n\n"
	winner, log := core.ResolveDuel(m.MovesA, m.MovesB)
	out += "## 3 · Recomputed now\n\n| Round | " + escapeMd(fa.Name) + " | " + escapeMd(fb.Name) + " | HP A | HP B |\n|---|---|---|---|---|\n"
	for i, r := range log {
		out += "| " + itoa(i+1) + " | " + core.MoveName(r.MoveA) + " | " + core.MoveName(r.MoveB) + " | " + itoa(r.HPA) + " | " + itoa(r.HPB) + " |\n"
	}
	same := "✅ matches the stored result"
	if winner != m.Winner {
		same = "❌ differs from the stored result"
	}
	out += "\nWinner: **" + winnerName(winner, fa, fb) + "** · " + same + "\n\n"
	out += "## 4 · Pre-match odds\n\nStyles frozen at lock: " + m.StyleA.String() + " vs " + m.StyleB.String() + " → " +
		odds.Pct(m.OddsA) + " / " + odds.Pct(m.OddsDraw) + " / " + odds.Pct(m.OddsB) + ". Compare the styles with `Weights()` in the public source: `" +
		orDash(fa.PkgPath) + "`, `" + orDash(fb.PkgPath) + "`.\n\n"
	out += "## Proof block\n\n```\n" + proofBlock(m) + "```\n"
	return out
}

func proofBlock(m *Match) string {
	return "aegis-proof v1\nrealm=" + selfPath + "\nmatch=" + itoa(m.ID) +
		"\ncommitA=" + m.CommitA + "\nmovesA=" + m.MovesA + "\nsaltA=" + m.SaltA +
		"\ncommitB=" + m.CommitB + "\nmovesB=" + m.MovesB + "\nsaltB=" + m.SaltB +
		"\nstyleA=" + m.StyleA.String() + "\nstyleB=" + m.StyleB.String() +
		"\noddsA=" + itoa(m.OddsA) + "\noddsDraw=" + itoa(m.OddsDraw) + "\noddsB=" + itoa(m.OddsB) +
		"\nwinner=" + itoa(m.Winner) + "\n"
}

func winnerName(w int, fa, fb *Fighter) string {
	switch w {
	case 1:
		return fa.Name
	case 2:
		return fb.Name
	}
	return "draw"
}

func short(h string) string {
	if len(h) <= 16 {
		return h
	}
	return h[:8] + "…" + h[len(h)-8:]
}

func renderFighters() string {
	out := "# 🏆 Fighters\n" + nav()
	if fighters.Size() == 0 {
		return out + "_No fighters yet._ [Register one](" + txLink("RegisterFighter") + ")\n"
	}
	out += "| # | Fighter | Style S/G/F | W / L / D | Forfeits | Trust (owner) | Backer token | Supply | Paid to backers | Source |\n|---|---|---|---|---|---|---|---|---|---|\n"
	badges := ""
	fighters.Iterate("", "", func(k string, v any) bool {
		f := v.(*Fighter)
		out += "| " + itoa(f.ID) + " | **" + escapeMd(f.Name) + "** | " + f.Style.String() + " | " + itoa(f.Wins) + " / " + itoa(f.Losses) + " / " + itoa(f.Draws) +
			" | " + itoa(f.Forfeits) + " | " + strconv.FormatInt(TrustScore(f.Owner), 10) +
			" | " + f.Backers.Symbol + " | " + strconv.FormatInt(f.Backers.Supply, 10) +
			" | " + strconv.FormatInt(f.Backers.Distributed, 10) + " ugnot | `" + orDash(f.PkgPath) + "` |\n"
		if len(f.Badges) > 0 {
			badges += "**" + escapeMd(f.Name) + "** "
			for _, b := range f.Badges {
				badges += badgeSVG(b) + " "
			}
			badges += "\n\n"
		}
		return false
	})
	if badges != "" {
		out += "\n## Badges\n\n" + badges
	}
	out += "\nStyles are declared with [DeclareStyle](" + txLink("DeclareStyle") + ") and must equal `Weights()` in the fighter's source; the arena prices every match from them.\n"
	out += "\nTrust only moves on **ranked** matches with real ugnot at stake. Other realms can read it via `TrustScore(addr)`.\n"
	return out
}

func renderLab() string {
	out := "# 🧪 Breaker Lab\n" + nav()
	out += "Prompt-injection attempts, slashed no-shows and pre-flight reports. Every blocked line is a spend the AI tried that the on-chain policy refused.\n\n"
	if len(lab) == 0 {
		return out + "_No events yet._\n"
	}
	out += "| Block | Kind | Detail |\n|---|---|---|\n"
	for i := len(lab) - 1; i >= 0; i-- {
		e := lab[i]
		out += "| " + strconv.FormatInt(e.Height, 10) + " | " + kindIcon(e.Kind) + " | " + escapeMd(e.Detail) + " |\n"
	}
	return out
}

func renderExit() string {
	out := "# Emergency Exit\n\n"
	out += "This page is plain text on purpose: it works even if every external website is down.\n\n"
	out += "1. Withdraw a whole budget box: [EmergencyWithdraw](" + txLink("EmergencyWithdraw") + ") (owner only)\n"
	out += "2. Withdraw winnings, refunds, bonds and backer dividends: [Claim](" + txLink("Claim") + ")\n\n"
	out += "CLI:\n\n```\ngnokey maketx call -pkgpath " + selfPath + " -func EmergencyWithdraw -args <boxID> \\\n  -gas-fee 1000000ugnot -gas-wanted 5000000 -broadcast -chainid onyx-1 \\\n  -remote https://rpc.onyx.testnets.gno.land:443 <your-key>\n```\n\n"
	open := ""
	boxes.Iterate("", "", func(k string, v any) bool {
		b := v.(*Box)
		if !b.Closed && b.Balance > 0 {
			open += "- Box #" + itoa(b.ID) + " · owner " + string(b.Owner) + " · " + strconv.FormatInt(b.Balance, 10) +
				" ugnot · [withdraw](" + txLink("EmergencyWithdraw", "boxID", itoa(b.ID)) + ")\n"
		}
		return false
	})
	if open != "" {
		out += "Open boxes:\n\n" + open
	}
	return out
}

func yesNo(b bool) string {
	if b {
		return "✅"
	}
	return "⏳"
}

func orDash(s string) string {
	if s == "" {
		return "—"
	}
	return s
}

func kindIcon(k string) string {
	switch k {
	case "blocked":
		return "🛡️ blocked"
	case "slash":
		return "🔪 slash"
	case "preflight":
		return "🔍 preflight"
	case "exit":
		return "🚪 exit"
	}
	return k
}

func escapeMd(s string) string {
	s = strings.ReplaceAll(s, "|", "\\|")
	s = strings.ReplaceAll(s, "\n", " ")
	return s
}

func renderRegister() string {
	out := "# Bring your own fighter\n" + nav()
	out += "Any address can enter. Your fighter is a public Gno realm, so rivals and bettors can read exactly how it plays; the arena prices every bout from the weights you publish.\n\n"
	out += "## 1 · Publish a strategy realm\n\nCopy `strategies/template` from the repo, set your weights, and deploy it under your own namespace:\n\n"
	out += "```go\npackage mystrategy\n\nconst Name = \"Nightglass\"\n\n// Weights is your public move distribution (Strike, Guard, Feint), 0..100 each.\nfunc Weights() (strike, guard, feint int) { return 3, 4, 3 }\n```\n\n"
	out += "```\ngnokey maketx addpkg -pkgpath gno.land/r/<your-address>/mystrategy -pkgdir strategies/template \\\n  -gas-fee 1000000ugnot -gas-wanted 80000000 -max-deposit 100000000ugnot \\\n  -broadcast -chainid onyx-1 -remote https://rpc.onyx.testnets.gno.land:443 <your-key>\n```\n\n"
	out += "## 2 · Register it\n\n[RegisterFighter](" + txLink("RegisterFighter") + ") with a name, your strategy path and a Backer Token supply. You receive every Backer Token; sell or gift them to share 3% of each ranked pool your fighter wins.\n\n"
	out += "## 3 · Declare the same weights\n\n[DeclareStyle](" + txLink("DeclareStyle") + ") with the numbers from your `Weights()`. They appear on the [fighters page](" + linkPath() + ":fighters) next to your source so anyone can compare.\n\n"
	out += "## 4 · Fight\n\n"
	open := OpenMatches()
	if open == "" {
		out += "No open challenges right now. [Create a match](" + txLink("CreateMatch") + ") and attach a bond; the house fighter usually answers within a few blocks.\n"
	} else {
		out += "Open challenges you can join (attach the same bond):\n\n"
		for _, part := range strings.Split(open, ",") {
			kv := strings.Split(part, ":")
			id, _ := strconv.Atoi(kv[0])
			a, _ := strconv.Atoi(kv[1])
			m := getMatch(id)
			out += "- Match " + kv[0] + " vs **" + escapeMd(getFighter(a).Name) + "**, bond " + strconv.FormatInt(m.Bond, 10) +
				" ugnot · [Join](" + txLink("JoinMatch", "matchID", kv[0]) + ")\n"
		}
	}
	out += "\nThen [CommitMove](" + txLink("CommitMove") + ") with `sha256(\"<3 moves>:<salt>\")` and [Reveal](" + txLink("Reveal") + ") after the lock block. Miss the reveal and your bond goes to your opponent.\n"
	return out
}
