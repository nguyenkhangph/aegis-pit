import { useEffect, useState } from "react";
import { gnoweb, type ChainFighter, type ChainMatch, type ChainState } from "./chain";

const MOVE: Record<string, string> = { S: "Strike", G: "Guard", F: "Feint" };
const BEATS: Record<string, string> = { S: "F", F: "G", G: "S" };
const reduced = () => typeof window !== "undefined" && window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

function styleWords(style: string) {
  const [s, g, f] = style.split("/").map(Number);
  if (!s && !g && !f) return "";
  if (s === g && g === f) return "an even mix";
  const top = [["strikes", s], ["guards", g], ["feints", f]].sort((x, y) => Number(y[1]) - Number(x[1]))[0][0];
  return `mostly ${top}`;
}

function Meter({ hp, side }: { hp: number; side: "a" | "b" }) {
  const blocks = 25;
  const lit = Math.round((hp / 100) * blocks);
  return (
    <div className={`meter ${side}`} role="meter" aria-valuemin={0} aria-valuemax={100} aria-valuenow={hp} aria-label={`${hp} HP`}>
      {Array.from({ length: blocks }, (_, i) => <i key={i} className={(side === "a" ? i < lit : blocks - 1 - i < lit) ? "on" : ""} />)}
      <b>{hp}</b>
    </div>
  );
}

function Corner({ side, name, f, moves }: { side: "a" | "b"; name: string; f?: ChainFighter; moves: string }) {
  return (
    <div className={`corner ${side}`}>
      <h2 className="fname">{name}</h2>
      <p className="fmeta">
        {f?.style ? <>Style {f.style}, {styleWords(f.style)}. </> : null}
        {f ? <>Record {f.record.replace(/\//g, "–")}, trust {f.trust}.</> : null}
      </p>
      <div className="tiles" aria-label={`revealed moves ${moves || "hidden"}`}>
        {(moves || "???").split("").map((m, i) => <span key={i} title={MOVE[m] ?? "hidden until reveal"}>{m}</span>)}
      </div>
    </div>
  );
}

/** The live main event: the newest match on chain, replayed round by round once. */
export function MainEvent({ chain, error }: { chain: ChainState | null; error: string }) {
  const m = chain?.matches[0];
  const [step, setStep] = useState(0);
  useEffect(() => {
    if (!m) return;
    if (reduced()) { setStep(m.rounds.length); return; }
    setStep(0);
    const timers = m.rounds.map((_, i) => setTimeout(() => setStep(i + 1), 900 + i * 900));
    return () => timers.forEach(clearTimeout);
  }, [m?.id, m?.rounds.length]);

  if (!m) {
    return (
      <section className="bout empty-bout" aria-busy={!error}>
        <p>{error ? `The realm could not be read right now (${error}). The practice ring below still works.` : "Reading the realm on Onyx…"}</p>
      </section>
    );
  }
  const fa = chain?.fighters.find((f) => f.name === m.nameA);
  const fb = chain?.fighters.find((f) => f.name === m.nameB);
  const shown = m.rounds.slice(0, step);
  const hpA = shown.at(-1)?.hpA ?? 100;
  const hpB = shown.at(-1)?.hpB ?? 100;
  const done = step >= m.rounds.length && m.rounds.length > 0;
  const last = m.rounds.at(-1);
  const verdict = !last ? m.phase.toLowerCase()
    : last.hpA > last.hpB ? `${m.nameA} wins, ${last.hpA} to ${last.hpB}.`
    : last.hpB > last.hpA ? `${m.nameB} wins, ${last.hpB} to ${last.hpA}.` : `Draw at ${last.hpA} each.`;

  return (
    <section className="bout" aria-labelledby="bout-title">
      <p id="bout-title" className="bout-title">
        Latest bout on Onyx: match {m.id}, {m.mode.toLowerCase()}, {m.bond.toLocaleString()} ugnot bond each
      </p>
      <div className="ring">
        <Corner side="a" name={m.nameA} f={fa} moves={m.movesA} />
        <div className="vs" aria-hidden="true">VS</div>
        <Corner side="b" name={m.nameB} f={fb} moves={m.movesB} />
        <Meter hp={hpA} side="a" />
        <Meter hp={hpB} side="b" />
      </div>
      <ol className="rounds">
        {m.rounds.map((r, i) => {
          const res = r.a === r.b ? "Mirror, both lose 8" : BEATS[r.a] === r.b ? `${MOVE[r.a]} beats ${MOVE[r.b]}, ${m.nameB} loses 34` : `${MOVE[r.b]} beats ${MOVE[r.a]}, ${m.nameA} loses 34`;
          return (
            <li key={i} className={i < step ? "hit" : ""}>
              <span className="rn">Round {i + 1}</span>
              <span className="mv a">{MOVE[r.a]}</span>
              <span className="mv b">{MOVE[r.b]}</span>
              <span className="res">{res}</span>
            </li>
          );
        })}
      </ol>
      <div className="verdict" aria-live="polite">{done ? verdict : " "}</div>
      {m.odds && (
        <div className="odds">
          <div className="oddsbar" aria-hidden="true">
            <span className="a" style={{ flexBasis: m.odds.a }} />
            <span className="d" style={{ flexBasis: m.odds.draw }} />
            <span className="b" style={{ flexBasis: m.odds.b }} />
          </div>
          <p>
            Before the bout the realm priced it from both fighters' public code: {m.nameA} {m.odds.a}, draw {m.odds.draw}, {m.nameB} {m.odds.b}.
            {m.counters ? ` Best counter to ${m.nameB}'s style is ${m.counters.a} (${m.counters.aPct}).` : ""}
          </p>
        </div>
      )}
      <div className="actions">
        {m.verifiable && <a className="btn primary" href={gnoweb(`match/${m.id}/verify`)} target="_blank" rel="noreferrer">Verify this result</a>}
        <a className={`btn ${m.verifiable ? "" : "primary"}`} href={gnoweb(`match/${m.id}`)} target="_blank" rel="noreferrer">Open match {m.id} on gnoweb</a>
      </div>
    </section>
  );
}

export function FightRecord({ chain }: { chain: ChainState }) {
  return (
    <section className="record" aria-labelledby="rec-h">
      <h2 id="rec-h">Fight record</h2>
      <table>
        <thead><tr><th scope="col">Match</th><th scope="col">Bout</th><th scope="col">Final HP</th><th scope="col">Pool</th><th scope="col">Status</th><th scope="col"><span className="sr">Links</span></th></tr></thead>
        <tbody>
          {chain.matches.map((m: ChainMatch) => {
            const l = m.rounds.at(-1);
            const aWon = l && l.hpA > l.hpB, bWon = l && l.hpB > l.hpA;
            return (
              <tr key={m.id}>
                <td className="num">{m.id}</td>
                <td><span className={aWon ? "won a" : "a"}>{m.nameA}</span> <span className="vs-s">v</span> <span className={bWon ? "won b" : "b"}>{m.nameB}</span></td>
                <td className="num">{l ? `${l.hpA}–${l.hpB}` : "–"}</td>
                <td className="num">{(m.poolA + m.poolB).toLocaleString()} ugnot</td>
                <td>{m.phase.toLowerCase()}</td>
                <td className="links">
                  {m.verifiable && <a href={gnoweb(`match/${m.id}/verify`)} target="_blank" rel="noreferrer">verify</a>}
                  <a href={gnoweb(`match/${m.id}`)} target="_blank" rel="noreferrer">gnoweb</a>
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </section>
  );
}

function StyleBar({ style }: { style: string }) {
  const [s, g, f] = style.split("/").map(Number);
  const t = s + g + f;
  if (!t) return <span className="muted">not declared</span>;
  return (
    <span className="stylebar" title={`Strike ${s}, Guard ${g}, Feint ${f}`}>
      <i className="s" style={{ flexGrow: s }} /><i className="g" style={{ flexGrow: g }} /><i className="f" style={{ flexGrow: f }} />
    </span>
  );
}

export function Roster({ chain }: { chain: ChainState }) {
  return (
    <section className="roster" aria-labelledby="ros-h">
      <h2 id="ros-h">Fighters</h2>
      <ul>
        {chain.fighters.map((f) => (
          <li key={f.id}>
            <strong>{f.name}</strong>
            <span className="num">{f.record.replace(/\//g, "–")}</span>
            {f.style ? <StyleBar style={f.style} /> : <span className="muted">style not declared</span>}
            <span>Owner trust {f.trust}</span>
            <span>{f.token} backers paid {f.paid}</span>
            <a href={`https://onyx.testnets.gno.land${f.source.replace("gno.land", "")}$source`} target="_blank" rel="noreferrer">Read its strategy</a>
          </li>
        ))}
      </ul>
      <p className="legend"><i className="s" /> Strike <i className="g" /> Guard <i className="f" /> Feint. Every strategy is public Gno code, so rivals and bettors read it before the bout.</p>
    </section>
  );
}
