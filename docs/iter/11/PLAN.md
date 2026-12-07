# Iteration 11 plan (lead), from the gameplay video notes (docs/research/zwl-video-notes.md)

## A. Ability upgrade ranks (team Gameplay), the main item
- In the V menu, each equipped ability gets 2 upgrade tracks bought with rinds in the round (reset each run, kept on death like stat ranks). Costs rise steeply (about 10 → 7,500 over 6 levels, scaled to our rind income of 8–15k per run).
- Tracks change how the ability plays, not "+1%": more hits, wider area, a shield on cast, a refund on kill, a status stack. Defined per ability in a new `Config/AbilityRanks.luau`; every class's 7 abilities need 2 tracks.
- PvP: ability-rank damage counts like other in-round power (allowed), but capped by the existing PvP caps.
- Bots buy them. UI: a row under each ability in the V menu with level pips and the next cost.

## B. Bundle pickups and rank titles (team Gameplay)
- Rare drops from elites and champions: a run-long bundle (e.g. +rinds per kill, +whey per kill, +XP) with one small downside (e.g. slightly slower regen). Max 3 held; shown on the HUD.
- In-round rank titles at hero level thresholds (our own names), shown on the hero panel and nameplate.
- Best Solo for the current tier shown on the round HUD.

## C. Graphics (team Mesh)
- Visual QA at 0 errors every iteration (`scripts/visual-qa.py`).
- Skin accessories on the Herd Suit (currently only the R15 avatar wears them).
- Ability-rank visuals: abilities look stronger as they are upgraded (size, colour, extra pieces).
- Remove about 1,000 hidden triangles; crystal-style rind drops that linger.

## Review each iteration (owner, 2026-12-06)
Run visual-qa.py and the runtime emulator, read the report and the contact sheets, and fix clipping and functional bugs before publishing.
