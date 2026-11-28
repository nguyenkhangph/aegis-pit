// House fighter: keeps the arena busy so there is always a bout to watch or bet on.
//
// Every tick (default 30 s) it:
//  1. joins any open challenge from another fighter with the house fighter,
//  2. for each live house match: reads the rival's PUBLIC strategy, commits the
//     exact best response before the lock block, reveals after it,
//  3. slashes a rival who never revealed,
//  4. keeps one open house challenge on the board.
// All chain access goes through gnomcp with the approved session, so the bot
// never holds a key. Salts live only in agent/.house.json until the reveal.
//
//   HOUSE_FIGHTER=1 HOUSE_BOND=1000 npm run house          # loop
//   npm run house -- --once                                 # one tick (cron friendly)
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { call, close, commitHash, env, evalExpr, newSalt, reason, sleep } from "./gno.ts";
import { chooseCounter, readOpponentSource, winChance } from "./worker.ts";

const HOUSE = Number(process.env.HOUSE_FIGHTER ?? 1);
const BOND = Number(process.env.HOUSE_BOND ?? 1000);
const TICK = Number(process.env.HOUSE_TICK_MS ?? 30_000);
const STATE = new URL("./.house.json", import.meta.url);

type Secrets = Record<string, { moves: string; salt: string }>;
const load = (): Secrets => (existsSync(STATE) ? JSON.parse(readFileSync(STATE, "utf8")) : {});
const save = (s: Secrets) => writeFileSync(STATE, JSON.stringify(s, null, 2));

/** gno_eval prints `("a|b|c" string)`; return the string inside. */
export const evalString = (out: string) => out.match(/"((?:[^"\\]|\\.)*)"/)?.[1] ?? "";

export interface MatchState {
  status: string; a: number; b: number; ranked: boolean; bond: number;
  commitDeadline: number; revealDeadline: number;
  committedA: boolean; committedB: boolean; revealedA: boolean; revealedB: boolean; height: number;
}
export function parseState(s: string): MatchState {
  const p = s.split("|");
  const n = (i: number) => Number(p[i]);
  const b = (i: number) => p[i] === "1";
  return { status: p[0], a: n(1), b: n(2), ranked: b(3), bond: n(4), commitDeadline: n(5), revealDeadline: n(6),
    committedA: b(7), committedB: b(8), revealedA: b(9), revealedB: b(10), height: n(11) };
}

const ids = (csv: string) => csv.split(",").filter(Boolean);

export async function tick(log = console.log) {
  const secrets = load();

  // 1. answer challenges
  for (const pair of ids(evalString(await evalExpr("OpenMatches()")))) {
    const [mid, a] = pair.split(":").map(Number);
    if (a === HOUSE) continue;
    const st = parseState(evalString(await evalExpr(`MatchState(${mid})`)));
    const r = await call({ func: "JoinMatch", args: [mid, HOUSE], send: st.bond });
    log(r.ok ? `⚔️  joined match ${mid} (bond ${st.bond})` : `   could not join ${mid}: ${reason(r)}`);
  }

  // 2 + 3. play live house matches
  let hasOpen = false;
  for (const mid of ids(evalString(await evalExpr("OpenMatches()")))) if (mid.endsWith(`:${HOUSE}`)) hasOpen = true;
  for (const id of ids(evalString(await evalExpr(`LiveMatchesOf(${HOUSE})`)))) {
    const st = parseState(evalString(await evalExpr(`MatchState(${id})`)));
    const weA = st.a === HOUSE;
    const committed = weA ? st.committedA : st.committedB;
    const revealed = weA ? st.revealedA : st.revealedB;
    const rivalRevealed = weA ? st.revealedB : st.revealedA;

    if (!committed && st.height <= st.commitDeadline) {
      const rival = evalString(await evalExpr(`FighterInfo(${weA ? st.b : st.a})`)).split("|");
      const read = await readOpponentSource(rival[1]);
      const declared = rival[2];
      if (declared && declared !== read.weights.join("/")) log(`   ⚠️  ${rival[0]} declared ${declared} but its source says ${read.weights.join("/")}; trusting the source`);
      const moves = chooseCounter(read.weights);
      const salt = newSalt();
      const r = await call({ func: "CommitMove", args: [id, commitHash(moves, salt)] });
      if (r.ok) { secrets[id] = { moves, salt }; save(secrets); }
      log(r.ok ? `🔒 match ${id}: committed best response to ${rival[0]} (${(winChance(moves, read.weights) * 100).toFixed(1)}% to win)` : `   commit ${id} failed: ${reason(r)}`);
    } else if (committed && !revealed && st.height > st.commitDeadline && st.height <= st.revealDeadline) {
      const sec = secrets[id];
      if (!sec) { log(`   match ${id}: no local salt, cannot reveal`); continue; }
      const r = await call({ func: "Reveal", args: [id, sec.moves, sec.salt] });
      log(r.ok ? `🔓 match ${id}: revealed ${sec.moves}` : `   reveal ${id} failed: ${reason(r)}`);
      if (r.ok) { delete secrets[id]; save(secrets); }
    } else if (st.height > st.revealDeadline && !rivalRevealed) {
      const r = await call({ func: "SlashNoReveal", args: [id] });
      log(r.ok ? `🔪 match ${id}: rival never revealed, bond slashed` : `   slash ${id} failed: ${reason(r)}`);
    } else {
      log(`⏳ match ${id}: waiting (block ${st.height}, lock ${st.commitDeadline}, reveal until ${st.revealDeadline})`);
    }
  }

  // 4. keep a challenge on the board
  if (!hasOpen) {
    const r = await call({ func: "CreateMatch", args: [HOUSE, true], send: BOND });
    log(r.ok ? `📣 opened a new ranked challenge (bond ${BOND})` : `   could not open a challenge: ${reason(r)}`);
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const once = process.argv.includes("--once");
  console.log(`house fighter #${HOUSE} on ${env.realm}${once ? " (one tick)" : `, every ${TICK / 1000}s`}`);
  try {
    do {
      await tick().catch((e) => console.error("tick failed:", e instanceof Error ? e.message : e));
      if (!once) await sleep(TICK);
    } while (!once);
  } finally {
    await close();
  }
}
