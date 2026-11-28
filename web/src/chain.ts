// Reads the live realm on Onyx exactly like gnoweb does (vm/qrender over the
// public RPC) and turns its markdown pages into plain data for the UI.
import { useEffect, useState } from "react";
import { qrender } from "./Live";

export const RPC = import.meta.env.VITE_GNO_RPC ?? "https://rpc.onyx.testnets.gno.land";
export const GNOWEB = import.meta.env.VITE_GNOWEB ?? "https://onyx.testnets.gno.land";
export const LIVE_REALM: string =
  import.meta.env.VITE_REALM_PATH ?? "gno.land/r/g1tjs9agmvxqn4r245avwht57j8jgy5sapxq96ym/aegis_pit/v3";

export const gnoweb = (path = "") => `${GNOWEB}${LIVE_REALM.replace("gno.land", "")}${path ? ":" + path : ""}`;

export interface Round { a: string; b: string; hpA: number; hpB: number }
export interface ChainMatch {
  id: number;
  nameA: string;
  nameB: string;
  mode: string;
  phase: string;
  bond: number;
  movesA: string;
  movesB: string;
  poolA: number;
  poolB: number;
  rounds: Round[];
  note: string;
  odds?: { a: string; draw: string; b: string };
  counters?: { a: string; aPct: string; b: string; bPct: string };
  verifiable: boolean;
}
export interface ChainFighter {
  id: number;
  name: string;
  style: string;
  record: string;
  trust: number;
  token: string;
  paid: string;
  source: string;
}
export interface ChainState {
  block: number;
  season: string;
  matches: ChainMatch[];
  fighters: ChainFighter[];
}

const num = (s: string) => Number((s.match(/-?\d+/) ?? ["0"])[0]);
const cells = (line: string) => line.split("|").slice(1, -1).map((c) => c.trim());
const strip = (s: string) => s.replace(/\*\*/g, "").replace(/`/g, "").trim();

function tableRows(md: string, firstCell: string): string[][] {
  return md.split("\n").filter((l) => l.startsWith("|") && cells(l)[0] === firstCell).map(cells);
}

export function parseMatch(id: number, md: string): ChainMatch {
  const header = md.split("\n").find((l) => l.startsWith("| |")) ?? "";
  const [, a = "?", b = "?"] = cells(header).map((c) => c.replace(/\s*\((A|B)\)$/, ""));
  const row = (k: string) => tableRows(md, k)[0] ?? [];
  const meta = md.match(/\*\*Mode:\*\*\s*([^·]+)·\s*\*\*Bond:\*\*\s*(\d+)[^·]*·\s*\*\*Phase:\*\*\s*(.+)/);
  const rounds: Round[] = md
    .split("\n")
    .filter((l) => /^\|\s*\d+\s*\|/.test(l))
    .map(cells)
    .filter((c) => c.length === 5)
    .map(([, x, y, ha, hb]) => ({ a: x[0], b: y[0], hpA: num(ha), hpB: num(hb) }));
  const oddsRow = row("Style odds");
  const counter = md.match(/→ `([SGF]{3})` \(([\d.]+%) to win\) · \*\*[^*]+\*\* → `([SGF]{3})` \(([\d.]+%) to win\)/);
  return {
    id,
    nameA: a,
    nameB: b,
    mode: meta?.[1].trim() ?? "",
    bond: meta ? Number(meta[2]) : 0,
    phase: meta?.[3].trim() ?? "",
    movesA: (row("Reveal")[1] ?? "—").replace("—", ""),
    movesB: (row("Reveal")[2] ?? "—").replace("—", ""),
    poolA: num(row("Pool (ugnot)")[1] ?? "0"),
    poolB: num(row("Pool (ugnot)")[2] ?? "0"),
    rounds,
    note: (md.match(/^> (.+)$/m)?.[1] ?? "").trim(),
    odds: oddsRow.length === 4 ? { a: oddsRow[1], draw: oddsRow[2], b: oddsRow[3] } : undefined,
    counters: counter ? { a: counter[1], aPct: counter[2], b: counter[3], bPct: counter[4] } : undefined,
    verifiable: md.includes("/verify)"),
  };
}

export function parseFighters(md: string): ChainFighter[] {
  const lines = md.split("\n").filter((l) => l.startsWith("|"));
  const head = cells(lines[0] ?? "");
  const col = (name: string) => head.findIndex((h) => h.startsWith(name));
  return lines
    .slice(2)
    .map(cells)
    .filter((c) => /^\d+$/.test(c[0] ?? ""))
    .map((c) => ({
      id: Number(c[0]),
      name: strip(c[col("Fighter")] ?? ""),
      style: col("Style") >= 0 ? c[col("Style")] : "",
      record: (c[col("W / L / D")] ?? "").replace(/\s/g, ""),
      trust: num(c[col("Trust")] ?? "0"),
      token: c[col("Backer token")] ?? "",
      paid: c[col("Paid to backers")] ?? "",
      source: strip(c[col("Source")] ?? ""),
    }));
}

export async function loadChain(): Promise<ChainState> {
  if (import.meta.env.DEV && location.search.includes("mock")) {
    const [m, f] = await Promise.all([import("./testdata/match.md?raw"), import("./testdata/fighters.md?raw")]);
    return { block: 1459780, season: "8 ugnot", fighters: parseFighters(f.default), matches: [parseMatch(2, m.default)] };
  }
  const lobby = await qrender(LIVE_REALM, "");
  const block = num(lobby.match(/\*\*Block:\*\*\s*(\d+)/)?.[1] ?? "0");
  const season = lobby.match(/\*\*Season fund:\*\*\s*([^·]+)/)?.[1].trim() ?? "0 ugnot";
  const ids = [...new Set([...lobby.matchAll(/:match\/(\d+)\)/g)].map((m) => Number(m[1])))].sort((x, y) => y - x).slice(0, 8);
  const [fightersMd, ...pages] = await Promise.all([qrender(LIVE_REALM, "fighters"), ...ids.map((i) => qrender(LIVE_REALM, `match/${i}`))]);
  return { block, season, fighters: parseFighters(fightersMd), matches: pages.map((p, i) => parseMatch(ids[i], p)) };
}

export function useChain() {
  const [state, setState] = useState<ChainState | null>(null);
  const [error, setError] = useState("");
  useEffect(() => {
    let alive = true;
    const run = () =>
      loadChain()
        .then((s) => alive && (setState(s), setError("")))
        .catch((e) => alive && setError(e instanceof Error ? e.message : String(e)));
    run();
    const t = setInterval(run, 20000);
    return () => { alive = false; clearInterval(t); };
  }, []);
  return { state, error };
}
