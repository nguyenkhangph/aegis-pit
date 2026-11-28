# Import patches for other Gnome Tavern projects

Small, opt-in patches that make other hackathon realms reuse Aegis Pit code.
Each one is a few lines, keeps the project's behaviour identical, and is
offered to the author as a pull request. Nothing here is merged without them.

| Project | Patch | What it reuses |
|---|---|---|
| [Eamon3949/tavern-duel-arena](https://github.com/Eamon3949/tavern-duel-arena) | `tavern-duel-arena.diff` | `p/…/aegis_core.CommitHash` replaces its local sha256 helper. Same `"<move>:<salt>"` format, so existing commitments still verify. |
| [sadiomonro-boop/agent-deeds-registry](https://github.com/sadiomonro-boop/agent-deeds-registry) | `agent-deeds-registry.diff` | `r/…/aegis_pit/v2.TrustScore` adds a money-backed trust number to `AgentInfo`. |

Before opening a PR: apply the diff in a fork, run `gno test .`, and mention
that the imported package is already live on Onyx.

## Message drafts (Discord / PR description)

**tavern-duel-arena**

> Hi! I'm Khang from Aegis Pit (AI duels on Gno.land). Your arena hashes
> commitments as sha256("<move>:<salt>"), which is exactly what our
> `aegis_core.CommitHash` does, so I opened a 5-line PR that imports it
> instead of keeping a local copy. Behaviour and existing commitments are
> unchanged, and tests pass. It would let both arenas share one audited
> commit-reveal helper. Happy to adjust anything.

**agent-deeds-registry**

> Hi! Khang from Aegis Pit here. Your registry tracks agent reputation by
> deeds and attestations. Aegis Pit has a trust score that only moves when
> real ugnot is at stake (`aegis_pit.TrustScore(addr)`), so I opened a small
> PR that adds it to `AgentInfo` as one extra field. No new state, no
> behaviour change otherwise. Let me know if you would rather show it only
> on the Render page.
