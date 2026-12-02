--!strict
-- Shared type contracts. Every team codes against these; change them only via
-- docs/ARCHITECTURE.md and tell the other owners.

export type Rgb = { number }
export type Rarity = "Common" | "Rare" | "Epic" | "Legendary"
export type Tier = "Low" | "Mid" | "High"

-- Final, aggregated stats for one player (computed by Run/Stats.luau).
export type PlayerStats = {
	maxHp: number,
	moveSpeed: number, -- studs/s (applied to Humanoid.WalkSpeed on the server)
	armor: number, -- flat damage reduction per hit (min 1 damage taken)
	regen: number, -- hp/s
	damageMult: number, -- multiplies all outgoing damage
	attackSpeedMult: number, -- >1 means faster weapon cooldowns
	cooldownMult: number, -- ability cooldown multiplier (<1 is better)
	areaMult: number,
	projectileBonus: number, -- extra projectiles added to weapon count
	pierceBonus: number,
	critChance: number, -- 0..1
	critMult: number, -- e.g. 1.5
	pickupRadius: number, -- studs
	xpMult: number,
	cheeseMult: number,
	luck: number, -- 0 = baseline; shifts upgrade rarity weights
	chain: number, -- extra chain targets on hit
	explodeOnKill: number, -- 0 = off, else explosion radius in studs
	lifesteal: number, -- 0..1 fraction of damage dealt healed
	extraOrbiters: number,
	-- v2 run-only gear (Config/Gear, Run/Gear; read by Combat/World). All optional.
	burnDps: number?, -- hits set the target burning for 3 s at this many dps (x damageMult)
	slowOnHit: number?, -- 0..1 slow applied by hits for 1.2 s
	projectileResist: number?, -- 0..0.75 less damage from projectiles
	heroDamageMult: number?, -- x damage dealt to enemy-squad heroes
	heroResist: number?, -- 0..0.8 less damage taken from enemy-squad heroes
	reviveSpeedMult: number?, -- x revive speed (as reviver or as the downed hero)
	extractBonus: number?, -- e.g. 0.15: Extract banks 115% (RunDirector reads it)
	channelSpeedMult: number?, -- x POI / loot-bag channel speed
	downedHitsBonus: number?, -- extra enemy hits needed to finish this hero while downed
	downedTimeBonus: number?, -- extra seconds on the downed timer
	thorns: number?, -- fraction of contact damage reflected to the mouse
	dodge: number?, -- 0..0.5 chance to ignore a hit
	gearApplied: boolean?, -- set by Run/Gear.apply: World must not apply gear again
	-- v4 (M1 Combat, optional)
	pveDamageMult: number?, -- x damage to mice, champions and bosses only (talents); default 1
	level: number?, -- hero level (World: mouse / champion / boss HP follow the average)
	-- v5 run shop (M1 Config/RunShop, World.setRunMods; optional)
	rindMult: number?, -- x rinds earned (default 1)
	wheyMult: number?, -- x whey earned (default 1)
	damageTakenMult: number?, -- x damage taken from mice, champions and bosses (default 1)
	pveResist: number?, -- 0..PVE_RESIST_MAX less damage from mice, champions and bosses (P runBonuses)
	-- iteration 2 (Ascension nodes, gem uniques; optional)
	luckyCrumb: number?, -- chance of x2 PvE damage per hit (Lucky Crumb)
	unshakable: number?, -- > 0: mouse / boss projectile slows do not apply (Unshakable)
	abilityAreaMult: number?, -- x ability area (Ascension node 2)
	abilityEcho: number?, -- the ability echoes ~0.5 s later at this x damage (Ascension node 5)
	healMult: number?, -- x healing received (gem unique Spring Source)
	metaHpMult: number?, -- x max HP already in these stats from meta layers (P's runBonus): PvP-capped at +25%
	abilityRepeat: number?, -- extra casts of the ability 0.35 s later (Cataclysm)
	herdguard: number?, -- > 0: squadmates near this hero take RunShop.HERDGUARD_MULT damage
	sizeMult: number?, -- cosmetic size (Titan; read by the renderer)
	buildHpMult: number?, -- (iteration 6) x turret / barricade HP (Tinkerphant passive)
	-- (iteration 7, team Classes) new class passives (Combat/World, Combat/Weapons)
	steadyAim: number?, -- Ele Vation: after Weapons.STEADY_TIME s standing still, + this weapon damage (and + STEADY_RANGE range)
	allyHealShare: number?, -- Elephaid: this share of the damage dealt heals the lowest-HP squadmate nearby
	-- (iteration 9, team Classes) Ele-Phantom (Combat/Weapons cloak)
	ambushBonus: number?, -- + this x damage on the first attack / cast out of cloak (heroes: Weapons.AMBUSH_PVP_MAX)
	-- (iteration 10, team Classes) status effects (Combat/World burn / chill) and Embertusk
	burnPower: number?, -- x the burn damage per stack this hero applies (default 1)
	crowdGuard: number?, -- Embertusk: less damage from mice / champions / bosses per mouse within World.CROWD_RADIUS (max World.CROWD_MAX mice)
}

-- World / enemy-side modifiers produced by curses and difficulty.
export type WorldMods = {
	enemyHpMult: number,
	enemyDamageMult: number,
	enemySpeedMult: number,
	enemyProjectileSpeedMult: number,
	spawnRateMult: number,
	eliteChance: number, -- 0..1
	bossDamageMult: number,
	bossHpMult: number,
	oneHitKO: boolean, -- players die to any hit (shields still block)
	fallingRocks: boolean, -- periodic telegraphed AoE on random spots
	healingMult: number,
	-- Pressure (GDD §3.7, Config/Pressure). Optional so older literals stay valid;
	-- Run/Stats.defaultWorldMods sets them and World reads them with defaults.
	eliteSpeedMult: number?, -- elite move speed multiplier (default 1)
	eliteSizeMult: number?, -- elite radius + the area of their attacks (default 1)
	lateSpawnMult: number?, -- spawn rate x this in the last Config/Pressure.LATE_SPAWN_WINDOW s of waves (default 1)
	rangedExtraProjectiles: number?, -- extra projectiles per ranged-mouse volley, integer (default 0)
	enemyXpMult: number?, -- XP in the crumbs mice drop (default 1; bosses' crumbs are not scaled)
	championEnraged: boolean?, -- iteration 8: Mouse Champions spawn enraged (difficulty tier 12)
}

export type WeaponKind = "melee_arc" | "bolt" | "spread" | "cone" | "orbit" | "lob" | "puddle"

export type WeaponDef = {
	kind: WeaponKind,
	damage: number,
	cooldown: number, -- seconds between auto-fires at attackSpeedMult 1
	range: number, -- targeting range / arc radius / lob distance
	count: number, -- projectiles or orbiters
	speed: number, -- projectile speed studs/s (0 for instant)
	pierce: number,
	area: number, -- radius (studs) for arcs/AoE/puddles, spread angle (deg) for spread/cone
	knockback: number,
	duration: number?, -- puddle / orbit lifetime
	pvpMult: number?, -- v4: x this hero's damage to enemy-squad heroes (default 1)
	-- (iteration 10, team Classes) status stacks each hit applies (Combat/World applyStatus)
	burn: number?,
	chill: number?,
}

export type AbilityKind =
	"dash"
	| "burst"
	| "ring"
	| "shield"
	| "puddle"
	| "hover"
	| "field"
	-- (iteration 6, team Builder) Tinkerphant: World "build" entities (Combat/World builds)
	| "turret"
	| "barricade"
	| "repair"
	-- (iteration 6, team Abilities) advanced abilities (Combat/Weapons)
	| "chain"
	| "vortex"
	| "leap"
	| "mark"
	-- (iteration 7, team Classes) Ele Vation / Elephaid / Trunkillery (Combat/Weapons)
	| "lance"
	| "tether"
	| "anchor"
	-- (iteration 9, team Classes) Ele-Phantom (Combat/Weapons)
	| "cloak"
	-- (iteration 10, team Classes) Embertusk (Combat/Weapons)
	| "heatshield"

export type AbilityDef = {
	id: string?, -- (R3) Config/ClassAbilities id; set on abilities returned with a classState
	kind: AbilityKind,
	name: string,
	description: string,
	cooldown: number,
	damage: number,
	area: number,
	distance: number?,
	duration: number?,
	hp: number?, -- (iteration 6) turret / barricade base HP (x stats.buildHpMult)
	heal: number?, -- (iteration 6) repair: squadmates heal this x max HP (builds x Weapons.REPAIR_BUILD_MULT)
	jumps: number?, -- (iteration 6) chain: extra targets after the first
	pull: number?, -- (iteration 6) vortex: studs pulled toward the centre per tick
	ascended: boolean?, -- (iteration 6) the Ascension-node-6 signature ability (flashier fx)
	-- (iteration 7, team Classes)
	breakRange: number?, -- tether: the link breaks beyond this
	revive: number?, -- tether: instantly revives one downed squadmate (1); leap: revive progress share on landing
	rangeMult: number?, -- anchor: x weapon range while dug in
	damageMult: number?, -- anchor: x weapon damage while dug in
	areaMult: number?, -- anchor: x weapon area while dug in
	armorAdd: number?, -- anchor: + armour while dug in
	backward: boolean?, -- leap: jump AWAY from the aim point (Recoil Hop)
	anchorBonus: number?, -- field: x damage when cast while dug in (Grand Bombardment)
	-- (iteration 9, team Classes)
	cloakSpeed: number?, -- cloak: x move speed while cloaked
	-- (iteration 10, team Classes) status effects (Combat/World applyStatus)
	burn: number?, -- burn stacks each hit of this ability applies (heatshield: per pulse)
	chill: number?, -- chill stacks each hit of this ability applies
	guard: number?, -- heatshield: less damage taken while it lasts (heroes: Weapons.HEAT_PVP_MAX)
}

export type ClassDef = {
	id: string,
	name: string,
	role: string,
	description: string,
	color: Rgb?, -- {r, g, b} 0..255 (plain table so configs load in Lune)
	unlockCost: number, -- 0 = free
	baseStats: { [string]: number }, -- overrides on top of Stats.DEFAULT
	weapon: WeaponDef,
	ability: AbilityDef,
	passiveText: string,
	noPassUnlock: boolean?, -- (iteration 6) never granted by a Robux pass (Founders): cheese / stomps only
}

export type StatDelta = {
	add: { [string]: number }?, -- additive to PlayerStats fields
	mul: { [string]: number }?, -- multiplicative to PlayerStats fields
	weapon: { [string]: number }?, -- additive deltas on WeaponDef numeric fields
	heal: number?, -- instant heal as fraction of max hp
}

export type UpgradeDef = {
	id: string,
	name: string,
	description: string,
	rarity: Rarity,
	maxStacks: number,
	classOnly: string?, -- limit to one class id
	delta: StatDelta,
}

export type ModifierDef = {
	id: string,
	name: string,
	description: string,
	tier: Tier,
	kind: "curse" | "blessing",
	-- curses: fields of WorldMods to set/multiply; blessings: StatDelta for every player
	world: { [string]: number | boolean }?,
	delta: StatDelta?,
}

export type MapDef = {
	id: string,
	name: string,
	cheese: string,
	groundColor: Rgb?, -- {r, g, b} 0..255 (plain table so configs load in Lune)
	accentColor: Rgb?, -- {r, g, b} 0..255 (plain table so configs load in Lune)
	size: number, -- arena radius in studs
	obstacleCount: number,
	poiSlots: number,
	poiTable: { { id: string, weight: number } },
	enemyPool: { string }, -- enemy ids that spawn here
	championSites: number?, -- v3: Mouse Champion sites (Pois.layout, Config/Champions)
	championLairs: number?, -- v3: Champion Lairs (a tougher champion once a stage)
	minibossCamps: number?, -- iteration 4: roaming miniboss camps (2-4)
}

export type BossDef = {
	id: string,
	name: string,
	title: string,
	hp: number,
	speed: number,
	radius: number,
	contactDamage: number,
	patterns: { string }, -- ids from Combat/BossPatterns
	phase2Patterns: { string }?,
	color: Rgb?, -- {r, g, b} 0..255 (plain table so configs load in Lune)
	lore: string?, -- iteration 1: one cartoon line for the boss intro card (UI)
	tip: string?, -- iteration 1: "Watch for ..." tip for the intro card
}

export type EnemyDef = {
	id: string,
	name: string,
	hp: number,
	speed: number,
	radius: number,
	contactDamage: number,
	xp: number,
	behavior: "chase" | "ranged" | "fuse" | "tank",
	flee: boolean?, -- v2: runs away from heroes instead of chasing (golden carrier mice)
	carrier: boolean?, -- v2: drops a gear item when killed (Combat/World)
	lifetime: number?, -- v2: escapes (despawns, no drop) after this many seconds
	rangedRange: number?,
	rangedCooldown: number?,
	projectileSpeed: number?,
	projectileDamage: number?,
	fuseRadius: number?,
	fuseDamage: number?,
}

-- Route card offered at the start of a stage.
export type RouteCard = {
	tier: Tier,
	mapId: string,
	bossId: string,
	curseId: string?,
	blessingId: string?,
	rewardMult: number,
	cleanse: boolean,
	epicChance: number,
	-- iteration 8 (team Gameplay): the High card's cleanse choices (active run-long curse
	-- ids, oldest first); `cleansed` (the chosen card) = the curse it removed
	cleanseIds: { string }?,
	cleansed: string?,
	-- iteration 8: this stage's boss is the rare Epic variant (Config/Bosses.EPIC)
	epicBoss: boolean?,
}

export type RunPhase =
	"Lobby"
	| "RouteVote"
	| "Waves"
	| "Boss"
	| "StageClear"
	| "BankVote" -- continue / double-or-nothing
	| "CycleVote" -- go home / next cycle
	| "Results"

-- Public, replicated view of the run (sent to clients on change).
export type PublicRunState = {
	phase: RunPhase,
	cycle: number, -- 1-based
	stageInCycle: number, -- 1..4
	mapId: string?,
	bossId: string?,
	pendingCheese: number,
	bankedCheese: number,
	doubleOrNothing: boolean,
	activeCurses: { string },
	activeBlessings: { string },
	phaseEndsAt: number?, -- workspace:GetServerTimeNow() based
	outcome: ("Win" | "Wipe")?,
	pressure: { [string]: number }?, -- the run's Pressure board, modId -> rank (GDD §3.7)
	pressurePoints: number?, -- total Pressure points of that board
}

-- Combat world snapshot entry (encoded by Combat/SnapshotCodec).
export type EnemySnap = {
	id: number, -- 1..65535
	kind: number, -- index into Enemies.ORDER (bosses use 200 + index into Bosses.ORDER)
	x: number,
	z: number,
	hpFrac: number, -- 0..1
	flags: number, -- bit0 elite, bit1 telegraphing, bit2 stunned, bit3 minion, bits4-5 size step (SnapshotCodec)
}

-- Visual event emitted by the combat world each step (sent reliably in batches).
export type FxEvent = {
	t: string, -- "proj" | "hit" | "die" | "tele" | "slam" | "heal" | "down" | "revive" | "pickup" | "boom"
	[string]: any,
}

-- Persistent player profile (Data/ProfileSchema owns defaults + migrations).
-- Team D owns this block. Fields marked (v2) were added by Team D; the rest are v1.
export type Profile = {
	version: number,
	cheese: number,
	goldenCheese: number, -- (v2) premium cosmetic currency: Robux packs, daily day 6, Cheese Club
	xp: number, -- account XP inside the current level
	level: number, -- account level (1-based)
	unlockedClasses: { [string]: boolean },
	selectedClass: string,
	talents: { [string]: number }, -- talentId -> level
	cosmetics: { [string]: boolean },
	equipped: { trail: string?, hat: string?, tint: string? },
	secondWindTokens: number,
	rerollTokens: number,
	daily: { lastClaimDay: number, streak: number },
	stats: {
		runs: number,
		wins: number,
		deepestCycle: number,
		bossesKilled: number,
		fastestCycle1: number?,
		-- (v2) leaderboard values: runs that used a Second Wind *token* are excluded
		ranked: {
			wins: number,
			deepestCycle: number,
			fastestCycle1: number?,
			heroDowns: number?, -- (v5) distinct enemy HUMAN heroes downed per match, ranked runs
			lastHerd: number?, -- (v5) Last Herd Standing finishes in ranked runs
		},
		heroDowns: number?, -- (v5) distinct enemy HUMAN heroes downed per match (PvP), all runs
		lastHerd: number?, -- (v5) Last Herd Standing finishes, all runs
	},
	purchaseHistory: { [string]: boolean }, -- receipt PurchaseId -> processed
	purchaseOrder: { string }, -- (v2) PurchaseIds oldest-first, used to prune purchaseHistory
	boosts: {
		cheese2xUntil: number, -- unix seconds; personal Cheese Rush product
		feastPending: number, -- (v2) bought Cheese Feasts not yet started on a server
	},
	club: { lastDailyDay: number, monthsGranted: { [string]: boolean } }, -- (v2) Cheese Club grants
	ads: { day: number, count: number }, -- (v2) rewarded-ad rewards granted today
	lastRun: { cheese: number, adClaimed: boolean }, -- (v2) for the rewarded-ad +50% bonus
	firstRunDay: number, -- (v2) day number of the last "first run of the day" bonus
	-- (v3) what each game pass granted, so perks can be revoked if the pass is no longer owned
	passGrants: { [string]: { cosmetics: { [string]: boolean }, classes: { [string]: boolean } } }?,
	settings: { [string]: any },
	-- (v4) Pressure board (GDD §3.7): unlocked by the first Go Home win; highest
	-- points cleared on a win; the board this player last set as party leader.
	pressure: { unlocked: boolean, highestCleared: number, board: { [string]: number } },
	-- (v4) rare POIs this player has discovered (GDD §3.8): discoveries[poiId] = true
	discoveries: { [string]: boolean },
	-- (v5, R3) per-class progression (GDD-v2 §5, Data/ClassProgress). Optional in the
	-- type so older literals stay valid; ProfileSchema always fills them.
	classes: { [string]: ClassState }?,
	ownedSkins: { [string]: boolean }?, -- paid class skins (pass or Golden Cheese), Config/ClassSkins
	respecTokens: number?, -- Perk Respec Tokens (Robux convenience; respec also costs cheese)
}

-- (v5, R3) profile.classes[classId]. Mastery is derived from level.
export type ClassState = {
	xp: number, -- class XP inside the current level
	level: number, -- 1..Data/ClassProgress.MAX_LEVEL
	perks: { [string]: boolean }, -- perkId -> taken (Config/ClassPerks)
	ability: string?, -- chosen Config/ClassAbilities id (nil = base ability); = slot 1
	abilities: { string }?, -- (iteration 5) equipped ability ids in slot order (Data/ClassProgress.loadout)
	skin: string?, -- chosen Config/ClassSkins id (nil = default look)
	stars: number?, -- (v6) Mastery Stars (after level 30; the first adds the 30th perk point)
	starXp: number?, -- (v6) XP toward the next Mastery Star (Data/ClassProgress.STAR_XP)
	stomps: number?, -- (v7) lifetime stomps with this class (Data/Evolution)
	evo: number?, -- (v7, unused since iteration 2) old evolution stage
	prestige: number?, -- (v7) Prestige 0..99 (Data/ClassProgress; replaced Mastery Stars)
	pxp: number?, -- (v7) XP toward the next Prestige / the displayed re-climb
	prestigePaid: number?, -- (v7) highest Prestige already rewarded
	look: string?, -- (v7) chosen ascension look ("bull" | "matriarch" | "ancient")
	presets: { { [string]: boolean } }?, -- (v10, iteration 7 team Systems) 2 saved perk sets (talent presets)
}

return {}
