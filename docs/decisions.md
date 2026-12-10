
## 2026-11-23: Cheese economy slower and pricier; Robux cheese boosts kept (owner)
- Owner asked for a much longer cheese grind. Chosen: earned cheese ×0.6 everywhere and cheese-shop prices ×1.5 for the upper half of Herd Upgrade tracks and the pricier class unlocks; early items unchanged.
- The lead flagged that Cheese Rush (2×) and Cheese Feast (+50%) then shorten a power grind for Robux. The owner chose to keep both unchanged. This is a deliberate owner exception to the "no pay-to-win" guideline for cheese speed only; Robux still never buys gems, dust, prestige, ascension or challenges directly.

## 2026-12-02: Ele-Phantom cloak is visual + targeting, not secret (iteration 9 QC)
Roblox replicates every character's position to every client, so an exploiter can always read a cloaked hero's position. The cloak's real protection is server-side: rivals' targeting (`targetsFor`), bots, auto-aim and Fx filtering ignore cloaked heroes, and clients hide the model and its effects. Balance must not depend on the position being secret (the ambush bonus is already capped in PvP). A server-owned proxy body with a fuzzed position was rejected as too costly for now.

## 2026-12-02: Herd Formation breaks on the 1 s tick after PvP, not instantly (iteration 9 QC)
Hero-vs-hero damage breaks both heroes' formations at the next 1 s formation tick, so crossfire (+5% crit) and drill (+6% attack speed) can apply for up to 1 s of a PvP exchange. An instant break was tried; it pushed the noisy ladder guards (eliminations, Medium clears) below their thresholds, and the bonuses are small. Revisit if PvP data shows formation squads winning openers.

## 2026-12-10: Bundles are for player heroes only, with economy-only downsides (iteration 11)
When rival bots could pick up bundles, Medium clears fell from 78% to 64%, and removing the combat downsides only brought it back to 69%. Bots therefore never get bundles, and every downside is economy-only (rinds, whey, XP or pickup range). Bots still buy ability ranks.

## 2026-12-10: Ability ranks in PvP (iteration 11)
Ability-rank damage against heroes is capped at +15% (every delayed hit, shield bursts included, carries the cast's cap), and aftershocks never touch heroes: no damage, no cloak reveal, no chain or mark targeting.
