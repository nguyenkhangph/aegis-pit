#!/usr/bin/env node
// Independent verifier for Aegis Pit matches.
//
// It shares no code with the realm: the duel rules, the sha256 check and the
// odds are re-implemented here from the rules printed on the verify page.
// Node 18+, no dependencies.
//
//   node scripts/verify.mjs 3                      # fetch match #3 from Onyx and check it
//   node scripts/verify.mjs --realm gno.land/r/<addr>/aegis_pit/v3 3
//   node scripts/verify.mjs --file proof.txt       # check a proof block you copied
//   pbpaste | node scripts/verify.mjs -            # ...or piped on stdin
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

const RPC = process.env.GNO_RPC ?? "https://rpc.onyx.testnets.gno.land:443";
const DEFAULT_REALM = process.env.AEGIS_REALM ?? "gno.land/r/g1tjs9agmvxqn4r245avwht57j8jgy5sapxq96ym/aegis_pit/v3";

// ---- rules (as published on the verify page) ----
const START_HP = 100, ROUND_DMG = 34, CHIP_DMG = 8;
const beats = (a, b) => (a === "S" && b === "F") || (a === "F" && b === "G") || (a === "G" && b === "S");

function duel(a, b) {
  let ha = START_HP, hb = START_HP;
  const log = [];
  for (let i = 0; i < 3; i++) {
    if (a[i] === b[i]) { ha -= CHIP_DMG; hb -= CHIP_DMG; }
    else if (beats(a[i], b[i])) hb -= ROUND_DMG;
    else ha -= ROUND_DMG;
    ha = Math.max(ha, 0); hb = Math.max(hb, 0);
    log.push([a[i], b[i], ha, hb]);
  }
  return { winner: ha > hb ? 1 : hb > ha ? 2 : 0, log };
}

const sha256 = (s) => createHash("sha256").update(s).digest("hex");

const PLANS = [];
for (const x of "SGF") for (const y of "SGF") for (const z of "SGF") PLANS.push(x + y + z);

function odds(sa, sb) {
  const w = (st, p) => [...p].reduce((acc, m) => acc * st["SGF".indexOf(m)], 1);
  let nA = 0n, nB = 0n, den = 0n;
  for (const pa of PLANS) for (const pb of PLANS) {
    const wt = BigInt(w(sa, pa) * w(sb, pb));
    if (wt === 0n) continue;
    den += wt;
    const r = duel(pa, pb).winner;
    if (r === 1) nA += wt; else if (r === 2) nB += wt;
  }
  if (den === 0n) return [0, 10000, 0];
  const bps = (n) => Number((n * 10000n + den / 2n) / den);
  let a = bps(nA), b = bps(nB);
  if (a + b > 10000) b = 10000 - a;
  return [a, 10000 - a - b, b];
}

// ---- input ----
async function render(realm, path) {
  const data = Buffer.from(`${realm}:${path}`).toString("hex");
  const url = `${RPC.replace(/:443$/, "")}/abci_query?path=%22vm/qrender%22&data=0x${data}`;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`RPC ${res.status}`);
  const j = await res.json();
  const rb = j.result?.response?.ResponseBase;
  if (rb?.Error) throw new Error(`realm error: ${JSON.stringify(rb.Error)} ${rb.Log ?? ""}`);
  return Buffer.from(rb?.Data ?? "", "base64").toString("utf8");
}

async function readInput(argv) {
  let realm = DEFAULT_REALM;
  const args = [...argv];
  const i = args.indexOf("--realm");
  if (i >= 0) { realm = args[i + 1]; args.splice(i, 2); }
  const f = args.indexOf("--file");
  if (f >= 0) return readFileSync(args[f + 1], "utf8");
  if (args[0] === "-") return readFileSync(0, "utf8");
  const id = Number(args[0]);
  if (!Number.isInteger(id) || id < 1) {
    console.error("usage: node scripts/verify.mjs [--realm <path>] <matchID> | --file <proof.txt> | -");
    process.exit(2);
  }
  console.log(`fetching ${realm}:match/${id}/verify from ${RPC}`);
  return render(realm, `match/${id}/verify`);
}

function parseProof(text) {
  const start = text.indexOf("aegis-proof v1");
  if (start < 0) throw new Error("no 'aegis-proof v1' block found (is the match resolved?)");
  const p = {};
  for (const line of text.slice(start).split("\n").slice(1)) {
    const m = line.trim().match(/^(\w+)=(.*)$/);
    if (!m) break;
    p[m[1]] = m[2];
  }
  return p;
}

// ---- checks ----
const proof = parseProof(await readInput(process.argv.slice(2)));
let failed = 0;
const check = (ok, label) => { console.log(`${ok ? "PASS" : "FAIL"}  ${label}`); if (!ok) failed++; };

console.log(`\nmatch #${proof.match} · ${proof.realm}\n`);
for (const side of ["A", "B"]) {
  const h = sha256(`${proof["moves" + side]}:${proof["salt" + side]}`);
  check(/^[SGF]{3}$/.test(proof["moves" + side]), `moves${side} ${proof["moves" + side]} are 3 of S/G/F`);
  check(h === proof["commit" + side].toLowerCase(), `sha256("${proof["moves" + side]}:${proof["salt" + side]}") = commit${side} ${h.slice(0, 12)}…`);
}
const { winner, log } = duel(proof.movesA, proof.movesB);
for (const [i, [a, b, ha, hb]] of log.entries()) console.log(`      round ${i + 1}: ${a} vs ${b} → HP ${ha} / ${hb}`);
check(winner === Number(proof.winner), `recomputed winner ${winner} equals on-chain winner ${proof.winner}`);

if (proof.styleA && proof.styleB) {
  const st = (s) => s.split("/").map(Number);
  const [a, d, b] = odds(st(proof.styleA), st(proof.styleB));
  check(
    a === Number(proof.oddsA) && d === Number(proof.oddsDraw) && b === Number(proof.oddsB),
    `odds from styles ${proof.styleA} vs ${proof.styleB} = ${a}/${d}/${b} bps (on chain ${proof.oddsA}/${proof.oddsDraw}/${proof.oddsB})`,
  );
}

console.log(failed ? `\n${failed} check(s) FAILED` : "\nAll checks passed: this result is reproducible without trusting anyone.");
process.exit(failed ? 1 : 0);
