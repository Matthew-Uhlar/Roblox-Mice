# Zombie World Liberty gameplay video: notes

Video: https://youtu.be/eetAIASZnx4 ("Zombie World Liberty Guide: Anguish solo Dt 5 asc"; a solo run on a high difficulty with the stealth-assassin hero at ascension 5).
Method: the owner's Game From Video connector (Gemini, 1 frame per second), in 5-minute segments. The free plan allows 2 segments a month, so 0:00–10:00 is covered (December 2026); later segments need January's quota or a Pro plan. An earlier direct download attempt (yt-dlp) was blocked by YouTube's bot check.
Rule: we take mechanics only, never names, art, sounds or text.

## Segment 1, 0:00–5:00

**On screen**
- 0:00–0:24: lobby and loading.
- 0:25: a pre-game **jewel screen**: a grid of 10 round jewel icons in two rows of 5 (top row purple, bottom row blue). Text says how many more can be activated ("5 more"); clicking one marks it Activated. No costs shown. So a player picks **up to 5 active jewels per run** from the inventory before the match.
- 0:29: **hero selection**: 12 portraits in two rows of 6; selecting one shows a tooltip with a description and attributes (range, damage, role). No locks visible for this account.
- 0:30 onward: the match. Top-down camera following the hero, RTS mouse controls, hotkey abilities.

**HUD layout (percent of screen)**
- Wave tracker top-left (wave n / total), with an elapsed timer under it.
- Resource counters top-right (two currencies); under them a panel with the player name, total kills and a best score ("Best Solo").
- Minimap bottom-left.
- Hero panel bottom-centre: portrait, shield / life / energy bars, kills, rank.
- Ability bar bottom-right: **7 ability icons**.

**Mechanics and numbers**
- Hero starts with shields 1010 / life 1010 / energy 200. Abilities cost energy (70 / 200 seen mid-fight).
- Kills pay both currencies at once: +5 primary, +1 secondary, +15 XP per ordinary kill.
- The HUD tracks kills and a hero rank (starts at 1).
- Floating text on pickups / level events names a per-hero stat and its rank, e.g. "<hero> Ramp Up Power [1]", "<hero> Life [6]": stat ranks are per hero and counted in levels.
- Abilities seen: a rapid multi-dash slash (about 2 s) and a large fire explosion (about 1 s).
- Enemy deaths are gory (we keep ours cartoon, no blood).
- Pace: waves start immediately; the first minutes are constant fighting with ability use on cooldown/energy.

**What this confirms or changes for us**
- Jewels: Liberty lets a player **activate 5** from a larger inventory before the match. We use 2 personal sockets (owner decision, iteration 4): keep, but a pre-run "choose your gems" step is a possible addition.
- 7 abilities on the bar: matches our 7 abilities per class (iteration 6), though we equip up to 4 at once.
- Energy as an ability resource: **we don't have it** (cooldowns only).
- Shields as a separate bar over life: **we don't have a regenerating shield layer** as a core stat.
- "Best Solo" on the HUD: we record Best Solo on the ladder; showing it in the round HUD is cheap.

## Segment 2, 5:00–10:00

**On screen**
- Continuous fighting; by 9:30 the hero has 3,756 kills, life 3,676 and shields 15,255 (shields grow far beyond life on this hero), and its rank shows a **title** ("Executor" on this hero), not a number.
- Banked currencies around 14,180 and 28,894: income outpaces spending mid-run, so big late purchases exist.
- Dead enemies leave small coloured crystals for about 5 s.

**In-round upgrade menu (the command card), 7:56**
- Besides general stat ranks, the menu sells **upgrades for each ability** (one or more per hotkey Q/W/E/R), each with its own level and rising cost. Costs seen: 10, 40, 100, 125, 400, 7,500. Examples of what they change (our wording): more hits on the multi-slash; a higher minimum for an empower effect; bonus damage each time the ambush lands; shields restored when a ramp-up buff is refreshed.
- One ability pulls enemies within 20 range, deals 30% weapon damage and grants 20 shields per enemy pulled: **shield gain tied to an ability**, scaling with crowd size.
- A "ramp up" mechanic: a stacking buff that is refreshed by fighting and has its own upgrades (power, restore).

**Map shop, 9:26**
- A stationary structure labelled as a shop near the north inner wall. Standing next to it puts its upgrades on the command card.
- Seen: 450 for +6% weapon range (melee too), 900 for +6% vision radius. The shop has numbered upgrades (at least 5), so each shop sells several different buffs.

**Pickups, 8:05**
- A dropped item gives a bundle with a **downside**: "+5 minerals per kill, +1 (secondary) per kill, +15% exp, sight range slightly reduced".

**Boss, 8:10**
- Fires a fan of 5 or more slow glowing projectiles to dodge.

**Not seen in 0:00–10:00:** the end of the match, rewards, gem drops, the centre late-game store in use.

## Review (against docs/research/zombie-world.md, docs/iter/7/ZWL-NEXT.md and our code)

Confirmed and already in our game: two kill currencies, the V-menu stat ranks, map buff shops, hero levels, 7 abilities, bosses with projectile fans, Best Solo, lifetime kills, shared wave tracker and timer.

Missing or thinner in ours, by priority:
1. **Ability upgrade ranks bought in the round (High).** Liberty's main in-round sink is per-ability upgrades with steep costs (10 → 7,500). Ours sells only general stat ranks. This is the largest depth gap and also fixes our "rinds have nothing to buy late" problem.
2. **Bundle pickups with a trade-off (High).** Rare drops that give economy/XP boosts for the run with a small downside. Fits the brainstorm's "meaningful upgrades" rule.
3. **Rank titles (Medium).** The in-round hero rank shows a title that changes at level thresholds. Cheap, adds feel.
4. **Shield layer (Medium).** A second bar over life that abilities refill. We have Iron Hide-style shields on a few abilities, but no general shield stat. Bigger rework; consider one class at a time.
5. **Energy (Low).** An ability resource besides cooldowns. Large balance change for little gain on phone controls; not planned.
6. **Pre-run gem activation, 5 of 10 (Low).** Owner already chose 2 personal sockets.
7. **Vision radius as a stat (Low).** Our camera is fixed; not applicable.

Still to watch: 10:00 to the end (late-game store, bosses, the match end and rewards).
