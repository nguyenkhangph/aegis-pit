import { describe, expect, it } from "vitest";
import { parseFighters, parseMatch } from "./chain";
import fightersV3 from "./testdata/fighters.md?raw";
import fightersV2 from "./testdata/fighters_v2.md?raw";
import matchV3 from "./testdata/match.md?raw";
import matchV2 from "./testdata/match_v2.md?raw";

const files: Record<string, string> = { "match.md": matchV3, "match_v2.md": matchV2, "fighters.md": fightersV3, "fighters_v2.md": fightersV2 };
const md = (f: string) => files[f];

describe("realm page parsers", () => {
  it("reads a v3 match page with odds", () => {
    const m = parseMatch(1, md("match.md"));
    expect([m.nameA, m.nameB, m.movesA, m.movesB]).toEqual(["Ironclad", "Viper", "GSG", "SFG"]);
    expect(m.rounds.at(-1)).toEqual({ a: "G", b: "G", hpA: 92, hpB: 24 });
    expect(m.odds).toEqual({ a: "48.6%", draw: "21.6%", b: "29.7%" });
    expect(m.counters?.a).toBe("GGG");
    expect(m.verifiable).toBe(true);
    expect(m.bond).toBe(1000);
  });
  it("reads a v2 match page without odds", () => {
    const m = parseMatch(2, md("match_v2.md"));
    expect(m.phase).toBe("RESOLVED");
    expect(m.mode).toBe("RANKED");
    expect(m.rounds).toHaveLength(3);
    expect(m.odds).toBeUndefined();
    expect(m.note).toMatch(/refunded/);
  });
  it("reads both fighters table layouts", () => {
    const v3 = parseFighters(md("fighters.md"));
    expect(v3.find((f) => f.name === "Ironclad")?.style).toBe("2/6/2");
    const v2 = parseFighters(md("fighters_v2.md"));
    expect(v2).toHaveLength(2);
    expect(v2[0]).toMatchObject({ name: "Ironclad", record: "2/0/0", trust: 550, token: "BACK1", style: "" });
  });
});
