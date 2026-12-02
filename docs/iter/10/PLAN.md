# Iteration 10 plan (lead), checked against docs/DIRECTION.md

Iteration 9 is publishing (run 46944748215). One item per pillar, 3 teams. Sources: DIRECTION.md, docs/iter/7/ZWL-NEXT.md (roster gaps), docs/research/zombie-world.md, the brainstorm (meaningful upgrades, bosses list).

## A. New class + status effects (team Classes)
- **Embertusk**, class 13: Liberty's last partial role, the **short-range flame tank** (ZWL-NEXT roster table: no tank burns, no burning damage over time). Our own design: a sturdy cone-flamer that stacks **Burn** on mice, holds ground with a heat shield, and gets tougher while surrounded.
- New shared **status effects** in World: `burn` (damage over time, stacks to 5, refresh on hit) and `chill` (slow, stacks to 3). They are server-authoritative, shown with Fx, and the same in PvP but capped (burn PvP damage ×0.5, chill PvP slow max 20%).
- Like every class: 7 abilities, passive, 3×9 talent tree with keystones, ascension flavours, gem unique, skins, bots, cheese/stomp unlock. Never Robux.
- One existing class gets a chill option (Ele Fonte frost variant) so status effects aren't a one-class system.

## B. Mechanic depth (team Gameplay)
- **Boss status interplay:** bosses resist burn/chill (half stacks) and have one telegraphed "cleanse" move. This gives meaningful choices, not +1% stats.
- **Vault heist reachable:** the sims show bots almost never finish heists. Make the human-led squad's bots join a heist the human starts, and tune hold time and surge size so a coordinated squad finishes about 50% of attempts in sims.
- **Champions per stage ≥2** (soft guard at 1.88): tune champion spawn timers.
- Keep all guards green. Treat the noisy sims as ±15.

## C. Graphics and animation (team Mesh)
- **Ability VFX meshes:** projectiles, cones, shields and status visuals (burn embers, chill frost) as procedural meshes (meshkit), pooled, honouring the Effects setting.
- **Boss attack animations:** wind-up / strike / recover keyframes for every boss telegraph on the mesh rigs.
- **Embertusk hero suit and weapon mesh**, plus its emblem and icon.
- **Per-biome lighting and atmosphere presets** (Lighting, Atmosphere, ColorCorrection per map), applied client-side.

## Video
Still waiting for the owner's Gemini key.

## Rules
Same as before. Re-read shared files, use labelled `iteration 10` blocks, no commits, no stash, no full check, concise reports.
