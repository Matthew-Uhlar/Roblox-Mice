# Iteration 9 · Ele-Phantom (team Classes)

The 12th class is a stealth striker with the new ability kind `cloak`. Spec: `tests/specs/CombatPhantom.spec.luau`.

## Class
- id `ele_phantom`, display name "Ele-Phantom", role "Infiltrator", colour {75, 60, 105}; class gear accent violet.
- Unlock: 6000 cheese, the same price as the other iteration-7 classes, or 200,000 account stomps (`Config/Evolutions`). It has `noPassUnlock`, so it is never sold for Robux. Its skins are earned only (`ClassSkins.NO_PAID`).
- Weapon: `melee_arc` with damage 20, cooldown 0.8, range 9, area 7 and pvpMult 0.8.
- Passive **Ambush**: `stats.ambushBonus = 0.6`, plus `moveSpeed = 17`. Ambush is the first attack or cast out of cloak: +60% damage to mice, champions and bosses, and at most +25% to heroes (`Weapons.AMBUSH_PVP_MAX`). The hero cap is fixed when the attack fires, through `pvpScale`, the same mechanism as Steady Trunk.

## Abilities (`Config/ClassAbilities`)
| slot / gate | id | kind |
|---|---|---|
| base L1 | `ele_phantom_fade` | `cloak` (6 s, x1.15 speed, cd 14) |
| L5 | `ele_phantom_shadow_dash` | `dash` |
| L15 | `ele_phantom_smoke_bomb` | `field` (also reveals) |
| L25 | `ele_phantom_night_veil` | `cloak` (4 s, x1.3 speed, cd 10) |
| P3 | `ele_phantom_shadow_strike` | `leap` |
| P10 | `ele_phantom_hex_mark` | `mark` (also reveals) |
| node 6 (ascended) | `ele_phantom_phantom_herd` | `cloak` with `area = 20`: the caster plus squadmates within 20 who are allowed to cloak |

`AbilityDef.cloakSpeed` is the move-speed multiplier while cloaked. When `area > 0`, the cloak covers the squad.

## Cloak rules (Combat/Weapons `cloak`, Combat/World)
- **Hidden:** rivals neither see nor auto-target a cloaked hero beyond `CLOAK_SHIMMER = 18` studs. This applies to `World.targetsFor`, to BotBrain foes, and to the Fx filter. Area hits still land. Mice, champions and bosses still target the hero.
- **Breaks on:**
  - the weapon firing (`attack`)
  - any other cast (`cast`)
  - taking damage (`damage`)
  - going down (`down`)
  - being outside the storm circle (`storm`)
  - a rival `mark` or `field` whose area covers the hero, such as Spotter Flare, Tripwire Net, Mint Mark, Smoke Bomb or Hex Mark (`revealed`, `by` = the revealer)
  - picking up an objective or going Double or Nothing (`objective`)
  - recasting the cloak (`recast`, which is not counted as a cast)
  - expiry (`expired`)
- **Can't start:** in each case the cast is refused and no cooldown is spent.
  - `objective`: the hero is carrying an objective
  - `don`: the squad is on Double or Nothing
  - `storm`: the hero is outside the circle
  - `rival`: a standing rival hero is within 12 studs (PvP only)
- **While cloaked:** the auto-weapon holds fire on plain mice. It fires only at a visible rival hero, a boss or a champion: that shot is the ambush. Orbiters rest while the hero is cloaked.

### World API (for Gameplay / RunDirector)
- `world:setCarrying(id, tag?)`: call this when a hero picks up a carried objective, and pass nil when it is dropped. While a tag is set, the hero can't cloak, and setting it breaks an active cloak. **Gameplay:** call it from the Cheese Vault heist or from any future carried objective.
- `world:setDoubleOrNothing(squad, on)`: `RunDirector.K.markDoN` already calls it.
- `world:cloakView()` returns `{[id] = {x, z, squad}}`, or nil when nobody is cloaked.

## For the client team
**State fields:**
- `world:getPlayer(id)` returns `cloaked` (bool), `cloakUntil` (world time) and `carrying` (tag or nil). Its `walkSpeed` already includes the cloak speed.
- `world:getPlayers()` gives each hero `cloaked` and `noAmbush`.
- Attributes: the character (humans) and the bot model both carry `Cloaked` (bool), set by CombatService and BotService.
  - Own squad: draw the hero translucent.
  - Rivals: draw a shimmer outline only within 18 studs of the local hero, and hide the hero beyond that.

**Fx events** are `t = "ability"`. None of them carries x or z.
- `{kind="cloak", id=<cloaked hero>, by=<caster>, dur, r=18, speed, ascended?}`. Phantom Herd sends one of these per hero.
- `{kind="cloak_end", id, reason, by?}`. `reason` is one of: `expired`, `attack`, `cast`, `damage`, `revealed`, `storm`, `objective`, `down`, `recast`.
- `{kind="cloak_refused", id, reason}`. `reason` is one of: `objective`, `don`, `storm`, `rival`. Show it as a HUD toast for your own hero.

**Assets still to make (Mesh):**
- weapon mesh `wpn_ele_phantom`, a curved tusk blade
- `ui_class_ele_phantom`
- cosmetic icons for the 4 skins: Shade (`shade_hood`), Moonlit (`moon_mask`), Smokewalker (`smoke_scarf`), Phantom Lord (`phantom_crown`)
- FxController handlers and a colour for the 3 cloak Fx kinds
- Rig, BotAnimator and InputController entries if wanted

Server part-built gear already exists in `server/Visuals/ClassGear` (hat, back, weapon and the 4 accessories). The GameFeel pitch is set to -0.2.

## Position privacy (what is filtered, what still leaks)
**Filtered:**
- **Fx:** CombatService `sendFx` passes `world:cloakView()` to `FxFilter.forViewer`. A rival beyond 18 studs receives no Fx whose `id` or `target` is the cloaked hero, such as heal beams, heal-share pulses, tether links onto it, or hurt flashes. The only exceptions are the position-free cloak Fx.
- **Snapshot:** it carries only enemies, never heroes.
- **PartyHud:** each squad sees only its own members.
- **Double-or-Nothing markers:** a DoN squad can't cloak.

**Targeting:** auto-aim and bot target selection ignore the hidden hero.

**Residual leak:** Roblox replicates every player character and every bot model's root CFrame to every client. An exploiter can therefore still read the true position of a cloaked hero. Hiding it on the client is cosmetic. Enforcement is server-side: no auto-targeting beyond the shimmer, and bots don't see the hero. Hiding the replication itself would need per-client streaming control, which Roblox doesn't expose for characters, and it would break the in-range shimmer. Not done.

## Bots (BotBrain)
- **When a bot cloaks:**
  - to ambush a visible, pickable rival 14–45 studs away (the stalk mark), then it walks at the mark
  - to ambush a boss or champion within 40 studs
  - to slip away when low on HP with a rival around
- **What a bot never does:**
  - cloak with a rival within 13 studs
  - cloak toward a protected, rookie-safe or `noAmbush` hero
  - cloak with any such hero within 60 studs
  - cloak outside the circle
  - recast while cloaked
  - cast other abilities while cloaked, unless the target is within 12 studs
- **Hidden rivals:** bots ignore cloaked rivals beyond 18 studs.
- **Sources:** `noAmbush` (rookie, rookie squad, fresh revive) comes from `World.getPlayers`. BotService and Headless copy `cloaked` and `noAmbush`.
