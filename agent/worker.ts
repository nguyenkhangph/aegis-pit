// AI fighter worker, all chain access through gnomcp.
//  1. ReadOpponentSource(pkgPath): gno_read the rival's PUBLIC strategy realm
//     (everything on Gno.land is open source) and gno_eval its Weights().
//  2. Pick a counter: beat the rival's most likely move.
//  3. RunMatchTurn(matchID): commit hash(moves:salt) before the lock block,
//     wait for the lock (gno_status), reveal. Signed through the approved
//     gnomcp session — the worker never sees a private key.
import { call, close, commitHash, env, evalExpr, height, newSalt, readSource, reason, render, sleep } from "./gno.ts";

type Move = "S" | "G" | "F";
const BEATS: Record<Move, Move> = { S: "G", G: "F", F: "S" }; // BEATS[x] = move that beats x

export interface Read { pkgPath: string; source: string; weights: [number, number, number] }

export async function readOpponentSource(pkgPath: string): Promise<Read> {
  const source = await readSource(pkgPath);
  let weights: [number, number, number] | null = null;
  const ev = await evalExpr("Weights()", pkgPath).catch(() => "");
  const nums = ev.match(/-?\d+/g)?.map(Number);
  if (nums && nums.length >= 3) weights = [nums[0], nums[1], nums[2]];
  if (!weights) {
    const m = source.match(/func Weights\(\)[^{]*\{\s*return\s+(\d+),\s*(\d+),\s*(\d+)/);
    weights = m ? [Number(m[1]), Number(m[2]), Number(m[3])] : [1, 1, 1];
  }
  return { pkgPath, source, weights };
}

const ORDER: Move[] = ["S", "G", "F"];
const PLANS: string[] = ORDER.flatMap((a) => ORDER.flatMap((b) => ORDER.map((c) => a + b + c)));

/** Same rules as p/aegis_core.ResolveDuel: 1 = A wins, 2 = B wins, 0 = draw. */
export function duel(a: string, b: string): 0 | 1 | 2 {
  let ha = 100, hb = 100;
  for (let i = 0; i < 3; i++) {
    if (a[i] === b[i]) { ha -= 8; hb -= 8; }
    else if (BEATS[b[i] as Move] === a[i]) hb -= 34;
    else ha -= 34;
  }
  return ha > hb ? 1 : hb > ha ? 2 : 0;
}

/** Chance (0..1) that a fixed plan beats a rival who draws moves from its weights. */
export function winChance(plan: string, [s, g, f]: [number, number, number]): number {
  const w: Record<string, number> = { S: s, G: g, F: f };
  let num = 0, den = 0;
  for (const p of PLANS) {
    const pw = w[p[0]] * w[p[1]] * w[p[2]];
    den += pw;
    if (duel(plan, p) === 1) num += pw;
  }
  return den ? num / den : 0;
}

/**
 * Exact best response to the rival's public style: try all 27 plans against
 * all 27 of the rival's, weighted by its Weights(). Mirrors
 * p/aegis_odds.BestResponse, so the arena's "best counter" line agrees.
 */
export function chooseCounter(weights: [number, number, number]): string {
  let best = PLANS[0], bestP = -1;
  for (const p of PLANS) {
    const c = winChance(p, weights);
    if (c > bestP) { best = p; bestP = c; }
  }
  return best;
}

export async function runMatchTurn(matchId: number, opponentPkg: string, log = console.log) {
  const opp = await readOpponentSource(opponentPkg);
  log(`📖 gno_read ${opponentPkg}: ${opp.source.length} bytes · Weights(S,G,F) = ${opp.weights.join(",")}`);
  const moves = chooseCounter(opp.weights);
  const salt = newSalt();
  log(`🧠 best response ${moves}: wins ${(winChance(moves, opp.weights) * 100).toFixed(1)}% vs this style (salt stays local until reveal)`);

  const c = await call({ func: "CommitMove", args: [matchId, commitHash(moves, salt)] });
  log(c.ok ? "🔒 committed" : `❌ commit failed: ${reason(c)}`);
  if (!c.ok) return;

  const page = await render(`match/${matchId}`);
  const deadline = Number(page.match(/COMMIT \+ BETS until #(\d+)/)?.[1] ?? 0);
  while (deadline && (await height()) <= deadline) {
    process.stdout.write(".");
    await sleep(5000);
  }
  for (let i = 0; i < 12; i++) {
    const r = await call({ func: "Reveal", args: [matchId, moves, salt] });
    if (r.ok) { log("\n🔓 revealed"); break; }
    if (!/reveal opens after/.test(r.text)) { log(`\n❌ reveal failed: ${reason(r)}`); break; }
    await sleep(5000);
  }
  log(`status: ${await evalExpr(`MatchStatus(${matchId})`)} · ${env.gnoweb}${env.realm.replace("gno.land", "")}:match/${matchId}`);
}

// CLI: npm run worker -- <matchId> <opponentPkgPath>
if (import.meta.url === `file://${process.argv[1]}`) {
  const [id, opp] = process.argv.slice(2);
  if (!id || !opp) {
    console.error("usage: npm run worker -- <matchId> <opponentPkgPath>");
    process.exit(1);
  }
  await runMatchTurn(Number(id), opp);
  await close();
}
