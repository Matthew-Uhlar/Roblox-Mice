--!strict
-- Points of interest: pure logic (GDD §3.8, GDD-v2 §4). Config/Pois.luau holds the data.
--
-- Stage setup (RunDirector, ArenaBuilder and the headless sim share these, so the
-- parts and the simulation agree on every position):
--   Pois.rollStage(rng, mapId) -> {kindId}        Maps.rollPois + one rare roll per stage
--   Pois.layout(rng, mapId, radius?, safeZones?) -> {{kind, x, z, r, slot, champion?, lair?}}
--     (clear of safe zones; v3: three rings of slots + Mouse Champion sites / lairs)
--   Pois.squadCorners(R) -> {[squad] = {x, z, r}}   squad drop-in corners = safe zones
--
-- Live POIs are plain entities owned by Combat/World (world:addPoi / world:pois):
--   { id, kind, x, z, r, state = "idle" | "active" | "done", progress = 0..1,
--     usedBy = {participantId}, active = waves running, mode, pack?, traps? }
-- World.step calls Pois.update(world, dt, now), which drives:
--   channel  standing heroes in range fill `progress` (several fill it faster;
--            a hero hurt in the last HURT_PAUSE s does not count; with nobody in
--            range it decays). At 1: world-side reward + events, state "done".
--   camp     a hero in range wakes the pack (state "active"); the last elite's
--            death opens the chest (reward once, state "done").
--   hazard   traps arm when a mouse or a hero steps close, telegraph, then snap
--            everything in TRAP_RADIUS (both sides).
--   totem    (v2) capture-and-hold; the owner squad gets Config.TOTEM_DAMAGE_MULT
--            (World._refreshTotems -> world.squadDmg). Two squads inside hold it.
--   cart     (v2) Shop Cart: a hero standing in it CART_OPEN s gets a personal
--            poiReward "shop_cart_open"; RunDirector sells via world:takeCartOffer.
--   heist    (iteration 9) Cheese Vault heist: a squad starts it by standing inside;
--            fills over `channel` s while one of its standing heroes is inside and
--            no rival is; fails after Config.HEIST_GRACE s without one (retry after
--            HEIST_RETRY); mice surge every HEIST_SURGE_EVERY s. Fx {t="vault",
--            phase="start"|"surge"|"contested"|"fail"|"done", squad, heist, alerted,
--            alertR, startedAt, dur}; events poiAlert {heist, alerted}, heistFailed,
--            poiReward {kind="vault", heist, rinds, whey, members, voucher?}.
-- Every channel is CONTESTED (v2): only one squad progresses at a time (two
-- squads inside: hold; a new squad drains the old one's progress first), a
-- recently hurt hero does not channel, and the reward goes to that squad.
-- Nothing runs while the waves are not active (Boss, StageClear, votes).
--
-- World events (world:drainEvents):
--   {type="poiProgress", poi, kind, amount}            each 10% step
--   {type="poiActivated", poi, kind, by, x, z}         channel done / camp woken / chest opened
--   {type="poiReward", poi, kind, poiKind, by, x, z, ids, squad, cheese?, buff?, xp?,
--     revived?, cards?, items?}                          ids = the rewarded squad's members
--   v2: kind "armory" / "vault" (items, vault cheese), "totem_owner" {squad, prev},
--   "shop_cart_open" {offers, prices, sold}; {type="poiAlert", poi, kind, squad}
--   when a Cheese Vault channel starts; {type="totemLost", poi, squad, by}.
-- Fx: {t="poi", id, kind, x, z, r, state, active, p}, {t="poiProgress", id, p},
--     {t="poiDone", id, kind, x, z, by, squad, dur?, untilT?, chest?, cheese?, items?},
--     {t="trap", id, x, z, r}, v2: {t="vault", id, x, z, phase="start"|"contested"|"done",
--     squad, by?}, {t="totem", id, x, z, r, owner, prev, by, p}, {t="cart", id, x, z, by?, left}
--     and the trap telegraph {t="tele", shape="circle", style="trap", ...}.
--
-- Meta rewards (pending cheese, timed stat buffs, upgrade picks, discoveries) are
-- RunDirector's job; Pois.applyBuffs / Pois.epicCards are the shared helpers.

local Rng = require("../Util/Rng")
local Types = require("../Types")
local Maps = require("../Config/Maps")
local Config = require("../Config/Pois")
local UpgradeOffers = require("../Run/UpgradeOffers")

type Rng = Rng.Rng
type PlayerStats = Types.PlayerStats
type UpgradeDef = Types.UpgradeDef

export type LayoutEntry = {
	kind: string,
	x: number,
	z: number,
	r: number,
	slot: number,
	traps: { { x: number, z: number } }?, -- Mousetrap Field trap spots (ArenaBuilder builds them)
	champion: boolean?, -- v3: a Mouse Champion site (kind champion_site / champion_lair)
	lair: boolean?, -- v3: a Champion Lair
	-- iteration 4 objectives
	chain: number?, -- beacon: the chain id...
	link: number?, -- ...and this beacon's place in it (1 = first to light)
	tx: number?, -- caravan: its destination
	tz: number?,
	miniboss: boolean?, -- a miniboss camp (Combat/Champions patrols and respawns it)
}
export type Buff = {
	kind: string,
	stat: string,
	mul: number?,
	addFracMaxHp: number?,
	untilT: number,
}

local Pois = {}

Pois.PLAYER_PAD = 0.8 -- a hero counts as "in" a POI when its centre is within r + this

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Stage setup ------------------------------------------------------------------------

-- Every slot from the map's table, then ONE rare roll for the whole stage
-- (Config.RARES, mutually exclusive): a hit replaces a random slot.
-- iteration 9: `stage` (optional) drops specials whose def has a later minStage; a
-- special's `max` caps its count. Both still draw the same rng numbers.
function Pois.rollStage(rng: Rng, mapId: string, stage: number?): { string }
	local ids = Maps.rollPois(rng, mapId)
	local roll = rng:nextFloat()
	local acc = 0
	local taken: { [number]: boolean } = {}
	for _, rare in Config.RARES do
		acc += rare.chance
		if roll < acc then
			local i = rng:nextInt(1, #ids)
			ids[i] = rare.id
			taken[i] = true
			break
		end
	end
	-- v2 specials (Power Totem, Cheese Vault, Shop Cart), never on the rare's
	-- slot. Rolled after the rare, so the rare rates are unchanged. v3: `rolls`
	-- independent tries each (big maps hold several totems / vaults).
	-- iteration 5 #4: specials marked `side` roll on their own stream (seeded from the
	-- stage rng's state WITHOUT advancing it), so the older rolls and every later use
	-- of `rng` (positions, traps, packs) stay exactly as they were.
	local side = Rng.new(bit32.bxor((rng :: any).state, 0x70E3))
	for _, sp in Config.SPECIALS do
		local r = if (sp :: any).side then side else rng
		local spDef = Config.get(sp.id)
		local minStage = if spDef then spDef.minStage else nil
		local early = type(stage) == "number" and type(minStage) == "number" and stage < minStage
		local max = (sp :: any).max or math.huge
		local placed = 0
		for _ = 1, (sp :: any).rolls or 1 do
			if r:nextFloat() < sp.chance then
				local free = {}
				for i = 1, #ids do
					if not taken[i] then
						table.insert(free, i)
					end
				end
				if #free > 0 then
					local i = free[r:nextInt(1, #free)]
					if not early and placed < max then -- iteration 9 (the draw above always happens)
						ids[i] = sp.id
						taken[i] = true
						placed += 1
					end
				end
			end
		end
	end
	return ids
end

-- Arena radius of a map, by ArenaBuilder's rule (size >= 40, else 120).
function Pois.arenaRadius(mapId: string): number
	local def = Maps.get(mapId)
	return if def and type(def.size) == "number" and def.size >= 40 then def.size else 120
end

-- Trap spots inside a Mousetrap Field (deterministic for the rng).
function Pois.trapLayout(rng: Rng, x: number, z: number, r: number, n: number): { { x: number, z: number } }
	local out = {}
	local inner = math.max(0, r - Config.TRAP_RADIUS)
	for i = 1, n do
		-- one in the middle, the rest on a jittered ring
		if i == 1 then
			table.insert(out, { x = x, z = z })
		else
			local a = (i - 2) / math.max(1, n - 1) * math.pi * 2 + rng:range(-0.3, 0.3)
			local d = inner * rng:range(0.55, 1)
			table.insert(out, { x = x + math.cos(a) * d, z = z + math.sin(a) * d })
		end
	end
	return out
end

-- v2 squad safe corners = drop-in corners ({[squad] = {x, z, r}}): squads 1..4
-- at 225, 315, 45 and 135 degrees ((-,-), (+,-), (+,+), (-,+)), R - inset from
-- the centre, where inset = max(SAFE_ZONE_INSET, SAFE_ZONE_INSET_FRAC x R) and
-- r = max(SAFE_ZONE_R, SAFE_ZONE_R_FRAC x R): on a v3 350-stud map the corner is
-- 35 studs in with r 17.5; small (test) arenas keep the v2 20 / 13. RunDirector
-- and the headless sim use these for spawns and safe zones (ArenaBuilder should
-- build its corner pads here too). POIs keep SAFE_ZONE_PAD studs of clearance
-- from them, so no squad camps a POI inside its safe corner.
Pois.SAFE_ZONE_INSET = 20
Pois.SAFE_ZONE_INSET_FRAC = 0.1
Pois.SAFE_ZONE_R = 13
Pois.SAFE_ZONE_R_FRAC = 0.05
Pois.SAFE_ZONE_PAD = 4
Pois.CORNER_DEGREES = table.freeze({ 225, 315, 45, 135 })

function Pois.squadCorners(radius: number): { { x: number, z: number, r: number } }
	local R = if finite(radius) and radius > 0 then radius else 120
	local d = R - math.max(Pois.SAFE_ZONE_INSET, Pois.SAFE_ZONE_INSET_FRAC * R)
	local r = math.max(Pois.SAFE_ZONE_R, Pois.SAFE_ZONE_R_FRAC * R)
	local out = {}
	for i, deg in Pois.CORNER_DEGREES do
		local a = math.rad(deg)
		out[i] = { x = math.cos(a) * d, z = math.sin(a) * d, r = r }
	end
	return out
end

-- The squad safe zones (the same circles as the corners).
function Pois.defaultSafeZones(radius: number): { { x: number, z: number, r: number } }
	return Pois.squadCorners(radius)
end

-- v3 slot rings (fractions of R): slot i goes on ring ((i - 1) % #RINGS) + 1, so
-- the map is covered from the middle to the rim. Mouse Champion sites sit on
-- CHAMPION_RING (spread evenly; the first one between two squad corners) and
-- lairs on LAIR_RING. Regular POIs keep SAFE_ZONE_PAD clear of the sites too.
Pois.RINGS = table.freeze({
	table.freeze({ 0.28, 0.42 }),
	table.freeze({ 0.45, 0.62 }),
	table.freeze({ 0.65, 0.86 }),
})
Pois.CHAMPION_RING = table.freeze({ 0.42, 0.5 })
Pois.LAIR_RING = table.freeze({ 0.2, 0.25 })

local function clearOfZones(x: number, z: number, r: number, zones: { any }): boolean
	for _, zn in zones do
		local need = zn.r + r + Pois.SAFE_ZONE_PAD
		if (x - zn.x) ^ 2 + (z - zn.z) ^ 2 < need * need then
			return false
		end
	end
	return true
end

-- A spot at angle `a`, distance `d` that keeps clear of `zones`: slides along
-- the ring, then inward (to 0.2 R). No rng: callers with the same input agree.
local function clearSpot(a: number, d: number, r: number, zones: { any }, R: number): (number, number)
	local x, z = math.cos(a) * d, math.sin(a) * d
	if clearOfZones(x, z, r, zones) then
		return x, z
	end
	for step = 1, 24 do
		for _, sign in { 1, -1 } do
			local aa = a + sign * step * 0.04
			local xx, zz = math.cos(aa) * d, math.sin(aa) * d
			if clearOfZones(xx, zz, r, zones) then
				return xx, zz
			end
		end
	end
	local dd = d
	while dd > R * 0.2 do
		dd -= 2
		x, z = math.cos(a) * dd, math.sin(a) * dd
		if clearOfZones(x, z, r, zones) then
			return x, z
		end
	end
	return x, z
end

-- Slots on three rings between the boss pad and the rim (Pois.RINGS), evenly
-- spread with a little jitter; Mousetrap Fields get their trap spots too. Then
-- the map's Mouse Champion sites and lairs (Config/Maps championSites /
-- championLairs; entries with champion = true, lair = true). ArenaBuilder builds
-- the parts and World:addPoi runs the logic at exactly these points.
-- v2: a slot that would touch a squad safe zone (`safeZones`, default
-- Pois.defaultSafeZones(R)) or a champion site slides along its ring (then
-- inward) until clear. No extra rng is drawn, so callers that pass the same
-- arguments agree.
function Pois.layout(
	rng: Rng,
	mapId: string,
	radius: number?,
	safeZones: { any }?,
	stage: number? -- iteration 9: the match stage (Pois.rollStage); nil = no stage gate
): { LayoutEntry }
	local R = radius or Pois.arenaRadius(mapId)
	local zones = {}
	for _, zn in (if type(safeZones) == "table" then safeZones else Pois.defaultSafeZones(R)) do
		if type(zn) == "table" and finite(zn.x) and finite(zn.z) and finite(zn.r) then
			table.insert(zones, zn)
		end
	end
	local ids = Pois.rollStage(rng, mapId, stage)
	local out: { LayoutEntry } = {}
	-- v3 Mouse Champion sites (drawn first: the regular slots keep clear of them)
	local mapDef = Maps.get(mapId) :: any
	local nSites = if mapDef and finite(mapDef.championSites) then math.floor(mapDef.championSites) else 0
	local nLairs = if mapDef and finite(mapDef.championLairs) then math.floor(mapDef.championLairs) else 0
	local sites: { LayoutEntry } = {}
	local siteDef, lairDef = Config.get("champion_site"), Config.get("champion_lair")
	local sa0 = rng:range(-0.14, 0.14) -- site 1 between the squad 2 and 3 corners (0 degrees)
	for k = 1, nSites do
		local a = sa0 + (k - 1) / nSites * math.pi * 2 + rng:range(-0.1, 0.1)
		local d = R * rng:range(Pois.CHAMPION_RING[1], Pois.CHAMPION_RING[2])
		local sr = if siteDef then siteDef.radius else 12
		local x, z = clearSpot(a, d, sr, zones, R)
		table.insert(sites, {
			kind = "champion_site",
			x = x,
			z = z,
			r = sr,
			slot = 0,
			champion = true,
		})
	end
	local la0 = rng:range(0, math.pi * 2)
	for k = 1, nLairs do
		local a = la0 + (k - 1) / math.max(1, nLairs) * math.pi * 2
		local d = R * rng:range(Pois.LAIR_RING[1], Pois.LAIR_RING[2])
		local lr = if lairDef then lairDef.radius else 14
		local x, z = clearSpot(a, d, lr, zones, R)
		table.insert(sites, {
			kind = "champion_lair",
			x = x,
			z = z,
			r = lr,
			slot = 0,
			champion = true,
			lair = true,
		})
	end
	for _, s in sites do
		table.insert(zones, { x = s.x, z = s.z, r = s.r })
	end
	local a0 = rng:range(0, math.pi * 2)
	local rings = Pois.RINGS
	for i, kind in ids do
		local a = a0 + (i - 1) / #ids * math.pi * 2 + rng:range(-0.15, 0.15)
		local band = rings[(i - 1) % #rings + 1]
		local d = R * rng:range(band[1], band[2])
		local def = Config.get(kind)
		local r = if def then def.radius else 6
		local x, z = clearSpot(a, d, r, zones, R)
		local entry: LayoutEntry = { kind = kind, x = x, z = z, r = r, slot = i }
		if def and def.mode == "hazard" then
			entry.traps = Pois.trapLayout(rng, x, z, r, Config.TRAPS)
		end
		table.insert(out, entry)
	end
	for k, s in sites do
		s.slot = #ids + k
		table.insert(out, s)
	end
	Pois._layoutObjectives(rng, mapDef, R, zones, out)
	return out
end

-- Iteration 4 (drawn after everything else, so older layouts keep their spots):
-- a "beacon" slot grows into a chain of BEACON_LINKS on its ring; a caravan gets a
-- destination 0.3 R from the centre, about a third of the way round; Config/Maps
-- minibossCamps camps go between the squad corners at 0.62-0.72 R.
Pois.MINIBOSS_RING = table.freeze({ 0.62, 0.72 })
function Pois._layoutObjectives(rng: Rng, mapDef: any, R: number, zones: { any }, out: { LayoutEntry })
	for _, e in out do
		table.insert(zones, { x = e.x, z = e.z, r = e.r })
	end
	local chain = 0
	local n = #out
	for i = 1, n do
		local e = out[i]
		local a = math.atan2(e.z, e.x)
		local d = math.sqrt(e.x * e.x + e.z * e.z)
		if e.kind == "beacon" then
			chain += 1
			e.chain, e.link = chain, 1
			for k = 2, Config.BEACON_LINKS do
				local x, z = clearSpot(a + Config.BEACON_SPREAD * (k - 1), d, e.r, zones, R)
				if not clearOfZones(x, z, e.r, zones) then
					break -- no room (a tiny arena): a shorter chain, never an overlap
				end
				table.insert(zones, { x = x, z = z, r = e.r })
				table.insert(
					out,
					{ kind = "beacon", x = x, z = z, r = e.r, slot = #out + 1, chain = chain, link = k }
				)
			end
		elseif e.kind == "caravan" then
			local tx, tz = clearSpot(a + math.pi * 0.66, R * 0.3, e.r, zones, R)
			e.tx, e.tz = tx, tz
		end
	end
	local nb = if mapDef and finite(mapDef.minibossCamps) then math.floor(mapDef.minibossCamps) else 0
	local def = Config.get("miniboss_camp")
	local mr = if def then def.radius else 16
	for k = 1, nb do
		-- squad corners sit at 45 / 135 / 225 / 315 degrees: camps between them
		local a = (k - 1) * math.pi / 2 + rng:range(-0.2, 0.2)
		local x, z = clearSpot(a, R * rng:range(Pois.MINIBOSS_RING[1], Pois.MINIBOSS_RING[2]), mr, zones, R)
		if clearOfZones(x, z, mr, zones) then -- no room (a tiny arena): no camp, never an overlap
			table.insert(zones, { x = x, z = z, r = mr })
			table.insert(
				out,
				{ kind = "miniboss_camp", x = x, z = z, r = mr, slot = #out + 1, miniboss = true }
			)
		end
	end
end

-- Pure channel maths ------------------------------------------------------------------

-- Channel speed multiplier for `n` heroes channelling together.
function Pois.channelRate(n: number): number
	if n <= 0 then
		return 0
	end
	return math.min(1 + Config.MULTI_USER_BONUS * (n - 1), Config.MULTI_USER_MAX)
end

-- New progress after `dt`: `contributing` heroes channel, `inRange` heroes stand
-- inside (a hurt hero is in range but not contributing: progress holds), nobody
-- in range -> decay.
function Pois.advance(
	progress: number,
	channel: number,
	contributing: number,
	inRange: number,
	dt: number
): number
	if contributing > 0 then
		return math.min(1, progress + dt / math.max(0.05, channel) * Pois.channelRate(contributing))
	elseif inRange > 0 then
		return progress
	end
	return math.max(0, progress - Config.DECAY_RATE * dt)
end

-- Entities -----------------------------------------------------------------------------

-- A fresh entity for world:addPoi. `id` is assigned by the world.
function Pois.newEntity(id: number, spec: any, rng: Rng): any
	local kind = tostring(spec.kind)
	local def = Config.get(kind)
	local r = if finite(spec.r) and spec.r > 0 then spec.r elseif def then def.radius else 6
	local e = {
		id = id,
		kind = kind,
		x = if finite(spec.x) then spec.x else 0,
		z = if finite(spec.z) then spec.z else 0,
		r = r,
		state = "idle",
		progress = 0,
		usedBy = {},
		active = false,
		mode = if def then def.mode else "channel",
		channel = if def and def.channel then def.channel else 3,
		step = 0, -- last reported progress step
		pack = 0,
		traps = nil :: any,
		-- v2 contest state
		squad = nil :: number?, -- squad channelling (or owning / capturing a totem)
		contested = false,
		owner = nil :: number?, -- totem owner squad
		capSquad = nil :: number?, -- totem: squad whose capture progress this is
		lastKiller = nil :: number?, -- camp: hero who killed the latest elite
		announce = def ~= nil and def.announce == true,
		openT = {} :: { [number]: number }, -- cart: per-hero open timer
		opened = {} :: { [number]: boolean }, -- cart: opened for this hero (until they leave)
		offers = nil :: any, -- cart stock (rolled on first open)
		prices = nil :: any,
		sold = nil :: any,
		-- iteration 4 objectives
		chain = if finite(spec.chain) then spec.chain else nil,
		link = if finite(spec.link) then spec.link else nil,
		tx = if finite(spec.tx) then spec.tx else nil,
		tz = if finite(spec.tz) then spec.tz else nil,
		fromX = nil :: number?,
		fromZ = nil :: number?,
		pushBy = {} :: { [number]: number }, -- caravan: seconds pushed per squad
		fxAt = 0,
		woke = false, -- rescue: guards woken
		-- iteration 9 heist (mode "heist")
		heldAt = 0, -- last time an owner-squad hero stood inside
		surgeIn = 0, -- (iteration 9 QC) s of advancing progress until the next mouse surge
		surges = 0, -- (iteration 9 QC) surges this attempt (<= heistSurgeMax)
		heistTries = 0, -- (iteration 9 QC) heist attempts started (a retry delays its first surge)
		retryAt = 0, -- a failed heist can restart from this time
		startedAt = nil :: number?,
		alerted = nil :: { number }?, -- squads pinged when it started
		hrng = nil :: any, -- own stream (surge angles, voucher roll)
	}
	e.fromX, e.fromZ = e.x, e.z
	if e.mode == "heist" then
		-- seeded from the POI stream's state WITHOUT advancing it (older streams unchanged)
		e.hrng = Rng.new(bit32.bxor((rng :: any).state or 0, 0x4E15 + id))
	end
	if e.mode == "hazard" then
		local traps = {}
		local spots = if type(spec.traps) == "table" and #spec.traps > 0
			then spec.traps
			else Pois.trapLayout(rng, e.x, e.z, r, Config.TRAPS)
		for _, t in spots do
			table.insert(traps, { x = t.x, z = t.z, armAt = nil :: number?, readyAt = 0 })
		end
		e.traps = traps
	end
	return e
end

-- JSON-safe state Fx for one POI.
function Pois.stateFx(e: any): { [string]: any }
	return {
		t = "poi",
		id = e.id,
		kind = e.kind,
		x = e.x,
		z = e.z,
		r = e.r,
		state = e.state,
		active = e.active,
		p = math.floor(e.progress * 100 + 0.5) / 100,
		squad = e.squad,
		contested = e.contested == true,
		owner = e.owner,
		-- iteration 9 heist: start time and length (clients interpolate the 10% steps)
		startedAt = if e.mode == "heist" and e.state == "active" then e.startedAt else nil,
		dur = if e.mode == "heist" then e.channel else nil,
	}
end

-- Copy for world:pois() (bots, HUD, tests).
function Pois.copy(e: any): { [string]: any }
	local traps = nil
	if e.traps then
		traps = {}
		for _, t in e.traps do
			table.insert(traps, { x = t.x, z = t.z, armed = t.armAt ~= nil })
		end
	end
	return {
		id = e.id,
		kind = e.kind,
		x = e.x,
		z = e.z,
		r = e.r,
		state = e.state,
		progress = e.progress,
		usedBy = table.clone(e.usedBy),
		active = e.active,
		mode = e.mode,
		pack = e.pack,
		traps = traps,
		squad = e.squad,
		contested = e.contested == true,
		owner = e.owner,
		capSquad = e.capSquad,
		left = if e.mode == "cart" then (if e.offers then Pois.cartLeft(e) else 3) else nil,
		startedAt = e.startedAt, -- iteration 9 heist
		alerted = if e.alerted then table.clone(e.alerted) else nil,
		retryAt = if e.mode == "heist" then e.retryAt else nil,
	}
end

-- Update (called from World.step) ------------------------------------------------------

local function squadOfHero(p: any): number
	return p.squad or 1
end

-- Ids of every member of `squad` (downed and dead included); every participant
-- when squad is nil.
local function squadIds(w: any, squad: number?): { number }
	local ids = {}
	for _, p in w.playerList do
		if squad == nil or squadOfHero(p) == squad then
			table.insert(ids, p.id)
		end
	end
	return ids
end
Pois.squadIds = squadIds

local function markUser(e: any, id: number)
	if not table.find(e.usedBy, id) then
		table.insert(e.usedBy, id)
	end
end

local function reportProgress(w: any, e: any)
	local step = math.floor(e.progress / Config.PROGRESS_STEP + 1e-6)
	if step ~= e.step then
		e.step = step
		local p = step * Config.PROGRESS_STEP
		w:emit({ t = "poiProgress", id = e.id, p = math.floor(p * 100 + 0.5) / 100, squad = e.squad })
		w:event({ type = "poiProgress", poi = e.id, kind = e.kind, amount = p, squad = e.squad })
	end
end

local function setState(w: any, e: any, state: string)
	if e.state ~= state then
		e.state = state
		w:emit(Pois.stateFx(e))
	end
end

local function setContested(w: any, e: any, contested: boolean)
	if e.contested ~= contested then
		e.contested = contested
		w:emit(Pois.stateFx(e))
		if contested and e.announce and e.progress > 0 then
			w:emit({ t = "vault", id = e.id, x = e.x, z = e.z, phase = "contested", squad = e.squad })
		end
	end
end

-- Best channel speed bonus among the heroes channelling (gear: Treasure Nose).
local function channelMult(list: { any }): number
	local m = 1
	for _, p in list do
		local v = p.stats and p.stats.channelSpeedMult
		if finite(v) and v > m then
			m = v
		end
	end
	return m
end

-- The single squad among `list`, and whether two or more squads are present.
local function soleSquad(list: { any }): (number?, boolean)
	local sq: number? = nil
	for _, p in list do
		local s = squadOfHero(p)
		if sq == nil then
			sq = s
		elseif s ~= sq then
			return nil, true
		end
	end
	return sq, false
end

-- Gear rolled by the world's gear stream (World._rollGear); nil when unavailable.
local function rollGear(w: any, def: any): any?
	if type(w._rollGear) ~= "function" then
		return nil
	end
	local minRarity = nil
	if def and def.gearMinRarity and w.stage >= (def.gearMinStage or 1) then
		minRarity = def.gearMinRarity
	end
	if def and def.gearLateRarity and w.stage >= (def.gearLateStage or math.huge) then
		minRarity = def.gearLateRarity -- v3: Cheese Vault Epic+ from stage 3
	end
	return w:_rollGear(minRarity)
end

-- World-side reward of a finished channel / opened chest, then the events.
-- `fled`: an Elite Camp whose pack was still alive when the waves ended.
local function complete(w: any, e: any, by: number?, fled: boolean?, channellers: { any }?)
	local def = Config.get(e.kind)
	e.progress = 1
	e.state = "done"
	local now = w.now
	local squad = e.squad
	if squad == nil and by ~= nil then
		local p = w.players[by]
		squad = if p then squadOfHero(p) else nil
	end
	e.squad = squad
	local reward: { [string]: any } = {
		type = "poiReward",
		poi = e.id,
		kind = e.kind,
		poiKind = e.kind,
		by = by,
		x = e.x,
		z = e.z,
		ids = squadIds(w, squad),
		squad = squad,
		fled = if fled then true else nil,
	}
	local done: { [string]: any } =
		{ t = "poiDone", id = e.id, kind = e.kind, x = e.x, z = e.z, by = by, squad = squad }
	local kindOfReward = if def then def.reward else "none"
	if kindOfReward == "cheese" then
		reward.cheese = Config.cacheCheese(e.kind, w.cycle, w.stage)
		done.cheese = reward.cheese
	elseif kindOfReward == "buff" and def then
		if def.heal and def.heal > 0 then
			for _, p in w.playerList do
				if squad == nil or squadOfHero(p) == squad then
					w:healPlayer(p.id, def.heal)
				end
			end
		end
		local b = def.buff
		if b then
			reward.buff = {
				kind = e.kind,
				stat = b.stat,
				mul = b.mul,
				addFracMaxHp = b.addFracMaxHp,
				duration = b.duration,
				untilT = now + b.duration,
			}
			done.dur = b.duration
			done.untilT = now + b.duration
		end
	elseif kindOfReward == "crumbs" then
		local total = Config.fountainXp(w.cycle, w.stage)
		local n = Config.FOUNTAIN_CRUMBS
		for i = 1, n do
			local a = i / n * math.pi * 2
			local d = 2.5 + (i % 3) * 1.5
			w:spawnPickup(e.x + math.cos(a) * d, e.z + math.sin(a) * d, total / n)
		end
		reward.xp = total
	elseif kindOfReward == "revive" then
		local revived = 0
		for _, p in w.playerList do
			if squad == nil or squadOfHero(p) == squad then
				if p.downed or p.dead then
					revived += 1
					w:_revive(p, w.REVIVE_HP or 0.4, "statue")
				end
				p.secondWindUsed = false
			end
		end
		reward.revived = revived
	elseif kindOfReward == "elite_chest" then
		done.chest = true
		-- v2: an Elite Camp chest also spills gear (any squad can grab it);
		-- v3: def.gearItems items (2, Rare or better)
		local items = {}
		for i = 1, (def and def.gearItems) or 1 do
			local item = rollGear(w, def)
			if item and type(w.dropGear) == "function" then
				local a = i * 2.4
				w:dropGear(item, e.x + math.cos(a) * 1.5, e.z + math.sin(a) * 1.5)
				table.insert(items, item)
			end
		end
		if #items > 0 then
			reward.items = items
		end
	elseif kindOfReward == "epic_pick" then
		reward.cards = Config.EPIC_CARDS
	elseif kindOfReward == "gear" or kindOfReward == "vault" then
		-- Armory Crate / Cheese Vault: items go to the channellers (by first).
		local takers: { number } = {}
		if by then
			table.insert(takers, by)
		end
		for _, p in channellers or {} do
			if not table.find(takers, p.id) then
				table.insert(takers, p.id)
			end
		end
		local items = {}
		for i = 1, (def and def.gearItems) or 1 do
			local item = rollGear(w, def)
			if item then
				table.insert(items, item)
				local taker = if #takers > 0 then takers[(i - 1) % #takers + 1] else nil
				if taker and type(w.giveGear) == "function" then
					w:giveGear(taker, item)
				elseif type(w.dropGear) == "function" then
					w:dropGear(item, e.x, e.z)
				end
			end
		end
		reward.items = items
		done.items = #items
		if kindOfReward == "vault" then
			reward.kind = "vault" -- the contract's reward kind (poiKind = "cheese_vault")
			reward.cheese = Config.vaultCheese(w.cycle, w.stage)
			done.cheese = reward.cheese
			if e.mode == "heist" then
				Pois._payHeist(w, e, squad, reward, done)
			end
			w:emit({ t = "vault", id = e.id, x = e.x, z = e.z, phase = "done", squad = squad, by = by })
		end
	elseif kindOfReward == "beacon" then
		-- iteration 4: each link pays a little; the chain's last link pays the chain
		local last = (e.link or 1) >= Config.BEACON_LINKS
		reward.chain, reward.link, reward.chainDone = e.chain, e.link, if last then true else nil
		reward.cheese =
			math.floor(Config.cacheCheese("cheese_cache", w.cycle, w.stage) * (if last then 3 else 0.5))
		reward.whey = if last then 60 else 15
		done.cheese, done.chain, done.link = reward.cheese, e.chain, e.link
	elseif kindOfReward == "rescue" then
		reward.rescued = Config.RESCUE_FREED
		reward.whey = 40
		reward.cheese = Config.cacheCheese("cheese_cache", w.cycle, w.stage)
		done.cheese, done.rescued = reward.cheese, reward.rescued
	elseif kindOfReward == "escort" then
		reward.cheese = math.floor(Config.cacheCheese("cheese_cache", w.cycle, w.stage) * 2)
		reward.whey = 50
		reward.pushBy = table.clone(e.pushBy)
		done.cheese = reward.cheese
	end
	w:emit(Pois.stateFx(e))
	w:emit(done)
	if e.mode ~= "camp" then
		w:event({ type = "poiActivated", poi = e.id, kind = e.kind, by = by, x = e.x, z = e.z, squad = squad })
	end
	w:event(reward)
end

local function inRangeOf(w: any, e: any, now: number): ({ any }, { any })
	local inside, channelling = {}, {}
	local rr = e.r + Pois.PLAYER_PAD
	local r2 = rr * rr
	for _, p in w.standing do
		if not p.downed and not p.dead and (p.x - e.x) ^ 2 + (p.z - e.z) ^ 2 <= r2 then
			table.insert(inside, p)
			if now - (p.lastHurtAt or -math.huge) >= Config.HURT_PAUSE then
				table.insert(channelling, p)
			end
		end
	end
	return inside, channelling
end

local function announce(w: any, e: any)
	w:emit({ t = "vault", id = e.id, x = e.x, z = e.z, phase = "start", squad = e.squad })
	w:event({ type = "poiAlert", poi = e.id, kind = e.kind, squad = e.squad, x = e.x, z = e.z })
end

-- ===== (iteration 9, team Gameplay) Cheese Vault heist =====
-- The squad's pay (Config HEIST_*): every member gets heistRinds and HEIST_WHEY via the
-- World's rinds / whey events (kind "vault"), so RunDirector and the sim both pay it;
-- one voucher roll for the squad (reward.voucher = true: each member gets one).
function Pois._payHeist(w: any, e: any, squad: number?, reward: { [string]: any }, done: { [string]: any })
	local rinds = Config.heistRinds(w.stage)
	local members = 0
	for _, p in w.playerList do
		if squad ~= nil and squadOfHero(p) == squad then
			members += 1
			if type(w._grantRinds) == "function" then
				w:_grantRinds(p, rinds, "vault")
			end
			if type(w._grantWhey) == "function" then
				w:_grantWhey(p, Config.HEIST_WHEY, "vault")
			end
		end
	end
	reward.heist = true
	reward.rinds = rinds -- per member
	reward.whey = Config.HEIST_WHEY -- per member (already paid by the World)
	reward.members = members
	local roll = if e.hrng then e.hrng:nextFloat() else 1
	reward.voucher = if roll < Config.HEIST_VOUCHER_CHANCE then true else nil
	done.rinds, done.voucher = rinds, reward.voucher
end

-- Heroes of the robbing squad inside the ring "carry" the heist (World.setCarrying:
-- no cloaking while robbing); everyone else who carried it is cleared.
Pois.HEIST_CARRY = "vault_heist"
local function heistCarry(w: any, e: any, robbers: { any })
	if type(w.setCarrying) ~= "function" then
		return
	end
	local now: { [number]: boolean } = {}
	for _, p in robbers do
		now[p.id] = true
		if p.carrying ~= Pois.HEIST_CARRY then
			w:setCarrying(p.id, Pois.HEIST_CARRY)
		end
	end
	for id in e.robbers or {} do
		local p = w.players[id]
		if not now[id] and p and p.carrying == Pois.HEIST_CARRY then
			w:setCarrying(id, nil)
		end
	end
	e.robbers = now
end
Pois._heistCarry = heistCarry

-- (iteration 9 QC) max surges per heist attempt: ceil(channel / SURGE_EVERY) + 1 (20 s -> 5)
function Pois.heistSurgeMax(e: any): number
	return math.ceil(math.max(0.05, e.channel or 0) / Config.HEIST_SURGE_EVERY) + 1
end

local function heistSurge(w: any, e: any)
	local n = Config.HEIST_SURGE_BASE + math.max(1, w.stage or 1)
	-- (iteration 10, team Gameplay) the elites per surge are config (was 1 from stage 3)
	local elites = if (w.stage or 1) >= Config.HEIST_SURGE_ELITE_FROM then Config.HEIST_SURGE_ELITES else 0
	local cap = w.cap
	-- the surge is the vault's own, not refused by the wave cap, but (iteration 9 QC) a
	-- finite live-mouse cap: HEIST_SURGE_LIVE_CAP (= World.DEFAULT_CAP)
	w.cap = math.max(cap or 0, Config.HEIST_SURGE_LIVE_CAP)
	local spawned = 0
	local a0 = if e.hrng then e.hrng:range(0, math.pi * 2) else 0
	local ring = Config.HEIST_SURGE_RING
	for i = 1, n + elites do
		local a = a0 + i / (n + elites) * math.pi * 2
		local d = if e.hrng then e.hrng:range(ring[1], ring[2]) else ring[1]
		local ok, enemy =
			pcall(w.spawnEnemy, w, nil, e.x + math.cos(a) * d, e.z + math.sin(a) * d, i <= elites)
		if ok and enemy then
			spawned += 1
			if type(enemy) == "table" then
				e.surgeMice = e.surgeMice or {}
				table.insert(e.surgeMice, enemy) -- (iteration 10, team Gameplay) they hold the ring
			end
		end
	end
	w.cap = cap
	w:emit({ t = "vault", id = e.id, x = e.x, z = e.z, phase = "surge", squad = e.squad, n = spawned })
end

-- (iteration 10, team Gameplay) live surge mice of this attempt inside the ring (the list
-- drops the dead ones as it goes)
local function heistMiceInside(e: any): number
	local list = e.surgeMice
	if not list or #list == 0 then
		return 0
	end
	local n = 0
	local r2 = e.r * e.r
	for i = #list, 1, -1 do
		local m = list[i]
		if not m.alive then
			table.remove(list, i)
		elseif (m.x - e.x) ^ 2 + (m.z - e.z) ^ 2 <= r2 then
			n += 1
		end
	end
	return n
end
Pois._heistMiceInside = heistMiceInside

local function heistStart(w: any, e: any, sq: number, by: any, now: number)
	e.squad = sq
	e.progress = 0
	e.step = 0
	e.startedAt = now
	e.heldAt = now
	-- (iteration 9 QC) the first attempt surges at once, a retry one interval later
	e.heistTries = (e.heistTries or 0) + 1
	e.surgeIn = if e.heistTries > 1 then Config.HEIST_SURGE_EVERY else 0
	e.surges = 0
	e.surgeMice = {} -- (iteration 10, team Gameplay)
	table.clear(e.usedBy)
	markUser(e, by.id)
	-- rival squads with a standing hero within HEIST_ALERT_RADIUS get the ping
	local alerted: { number } = {}
	local r2 = Config.HEIST_ALERT_RADIUS * Config.HEIST_ALERT_RADIUS
	for _, p in w.standing do
		local s = squadOfHero(p)
		if s ~= sq and not table.find(alerted, s) and (p.x - e.x) ^ 2 + (p.z - e.z) ^ 2 <= r2 then
			table.insert(alerted, s)
		end
	end
	table.sort(alerted)
	e.alerted = alerted
	setState(w, e, "active")
	w:emit({
		t = "vault",
		id = e.id,
		x = e.x,
		z = e.z,
		phase = "start",
		squad = sq,
		by = by.id,
		heist = true,
		alerted = alerted,
		alertR = Config.HEIST_ALERT_RADIUS,
		startedAt = now,
		dur = e.channel,
	})
	w:event({
		type = "poiAlert",
		poi = e.id,
		kind = e.kind,
		squad = sq,
		x = e.x,
		z = e.z,
		heist = true,
		alerted = alerted,
	})
	w:event({ type = "poiActivated", poi = e.id, kind = e.kind, by = by.id, x = e.x, z = e.z, squad = sq })
end

local function heistFail(w: any, e: any, now: number)
	local sq = e.squad
	e.progress = 0
	e.step = 0
	e.squad = nil
	e.startedAt = nil
	e.alerted = nil
	e.retryAt = now + Config.HEIST_RETRY
	e.contested = false
	heistCarry(w, e, {})
	setState(w, e, "idle")
	w:emit({ t = "vault", id = e.id, x = e.x, z = e.z, phase = "fail", squad = sq, retryAt = e.retryAt })
	w:event({ type = "heistFailed", poi = e.id, kind = e.kind, squad = sq, x = e.x, z = e.z })
end

local function updateHeist(w: any, e: any, dt: number, now: number)
	if e.state == "done" then
		return
	end
	local inside = inRangeOf(w, e, now)
	if e.state ~= "active" then
		if now < e.retryAt or #inside == 0 then
			e.armSquad = nil
			return
		end
		local sq, contested = soleSquad(inside)
		setContested(w, e, contested)
		-- a squad arms it by standing inside HEIST_ARM s (no start by walking through)
		if not sq or contested then
			e.armSquad = nil
		elseif e.armSquad ~= sq then
			e.armSquad, e.armT = sq, 0
		else
			e.armT = (e.armT or 0) + dt
			if e.armT >= Config.HEIST_ARM then
				e.armSquad = nil
				heistStart(w, e, sq, inside[1], now)
			end
		end
		return
	end
	local owners, rivals = {}, 0
	for _, p in inside do
		if squadOfHero(p) == e.squad then
			table.insert(owners, p)
			markUser(e, p.id)
		else
			rivals += 1
		end
	end
	heistCarry(w, e, owners)
	if #owners > 0 then
		e.heldAt = now
	elseif now - e.heldAt >= Config.HEIST_GRACE then
		heistFail(w, e, now)
		return
	end
	-- (iteration 10, team Gameplay) surge mice inside the ring hold it like a rival
	local held = heistMiceInside(e) >= Config.HEIST_SURGE_HOLD
	setContested(w, e, rivals > 0 or held)
	if #owners > 0 and rivals == 0 and not held then
		e.progress = math.min(1, e.progress + dt / math.max(0.05, e.channel))
		-- (iteration 9 QC) surges only while progress advances (not contested / stalled),
		-- at most ceil(channel / SURGE_EVERY) + 1 per attempt
		e.surgeIn = (e.surgeIn or 0) - dt
		if e.surgeIn <= 0 and (e.surges or 0) < Pois.heistSurgeMax(e) then
			e.surgeIn += Config.HEIST_SURGE_EVERY
			e.surges = (e.surges or 0) + 1
			heistSurge(w, e)
		end
	end
	if e.progress >= 1 then
		heistCarry(w, e, {})
		complete(w, e, owners[1].id, nil, owners)
		return
	end
	reportProgress(w, e)
end
Pois._updateHeist = updateHeist
-- ===== end iteration 9 Cheese Vault heist =====

-- Contested channel (GDD-v2 §4): one squad at a time; two squads inside hold the
-- progress; a new squad first drains the old squad's progress (STEAL_RATE).
local function updateChannel(w: any, e: any, dt: number, now: number)
	if e.state == "done" then
		return
	end
	local inside, channelling = inRangeOf(w, e, now)
	local sq, contested = soleSquad(inside)
	local before = e.progress
	local beforeSquad = e.squad
	setContested(w, e, contested)
	if not contested then
		local mult = channelMult(channelling)
		if sq and e.squad and sq ~= e.squad and e.progress > 0 then
			if #channelling > 0 then
				local rate = Pois.channelRate(#channelling) * mult * Config.STEAL_RATE
				e.progress = math.max(0, e.progress - dt / math.max(0.05, e.channel) * rate)
				if e.progress <= 0 then
					e.squad = sq
					table.clear(e.usedBy)
				end
			end
		else
			if sq and #channelling > 0 then
				e.squad = sq
			end
			e.progress = Pois.advance(e.progress, e.channel / mult, #channelling, #inside, dt)
			for _, p in channelling do
				markUser(e, p.id)
			end
			if e.progress <= 0 and #inside == 0 then
				e.squad = nil
			end
		end
	end
	if e.progress >= 1 then
		local by = if #channelling > 0 then channelling[1].id else e.usedBy[1]
		complete(w, e, by, nil, channelling)
		return
	end
	if e.announce and e.progress > 0 and (before == 0 or beforeSquad ~= e.squad) then
		announce(w, e)
	end
	if e.progress > 0 and before == 0 then
		setState(w, e, "active")
	elseif e.progress <= 0 and before > 0 then
		setState(w, e, "idle")
	elseif beforeSquad ~= e.squad then
		w:emit(Pois.stateFx(e))
	end
	reportProgress(w, e)
end

local function wakeCamp(w: any, e: any, by: number)
	local n = Config.campPack(w.cycle, w.stage)
	local spawned = 0
	local cap = w.cap
	w.cap = math.huge -- the pack is the camp's own, never refused by the wave cap
	for i = 1, n do
		local a = i / n * math.pi * 2
		local x = e.x + math.cos(a) * Config.CAMP_SPREAD
		local z = e.z + math.sin(a) * Config.CAMP_SPREAD
		local ok, enemy = pcall(w.spawnEnemy, w, nil, x, z, true)
		if ok and enemy then
			enemy.poiId = e.id
			spawned += 1
		end
	end
	w.cap = cap
	e.pack = spawned
	markUser(e, by)
	local p = w.players[by]
	e.squad = if p then squadOfHero(p) else nil
	setState(w, e, "active")
	w:event({ type = "poiActivated", poi = e.id, kind = e.kind, by = by, x = e.x, z = e.z, squad = e.squad })
	if spawned == 0 then
		complete(w, e, by)
	end
end

local function updateCamp(w: any, e: any, now: number)
	if e.state ~= "idle" then
		return
	end
	local wave = w.wave
	if wave.duration - wave.elapsed < Config.CAMP_WAKE_CUTOFF then
		return -- too late in the waves to fight a pack (Config.CAMP_WAKE_CUTOFF)
	end
	local inside = inRangeOf(w, e, now)
	if #inside > 0 then
		wakeCamp(w, e, inside[1].id)
	end
end

-- Called by World._killEnemy for an enemy with poiId (any killer, traps included).
-- The chest goes to the squad of the hero who killed the last elite (else the waker's).
function Pois.onPackKill(w: any, enemy: any, by: any?)
	local e = w.poiById and w.poiById[enemy.poiId]
	if not e or e.state ~= "active" then
		return
	end
	e.pack = math.max(0, e.pack - 1)
	if by and type(by.id) == "number" and w.players[by.id] then
		e.lastKiller = by.id
	end
	if e.mode == "rescue" then
		return -- the cage opens through its channel once the guards are down
	end
	if e.pack == 0 and e.active then
		local killer = e.lastKiller or e.usedBy[1]
		local kp = killer and w.players[killer]
		e.squad = if kp then squadOfHero(kp) else e.squad
		complete(w, e, killer)
	end
end

local function updateHazard(w: any, e: any, now: number)
	local hpMult = w.mods.enemyHpMult or 1
	local dmgMult = w.mods.enemyDamageMult or 1
	local trig = Config.TRAP_TRIGGER
	for i, t in e.traps do
		if t.armAt then
			if now >= t.armAt then
				t.armAt = nil
				t.readyAt = now + Config.TRAP_REARM
				local r = Config.TRAP_RADIUS
				local victims = {}
				w:forEnemiesInCircle(t.x, t.z, r, function(en: any)
					if not en.isBoss then
						table.insert(victims, en)
					end
				end)
				for _, en in victims do
					w:damageEnemy(en, Config.TRAP_ENEMY_DAMAGE * hpMult, nil, false, true)
				end
				w:damagePlayersCircle(t.x, t.z, r, Config.TRAP_PLAYER_DAMAGE * dmgMult, "trap")
				w:emit({ t = "trap", id = e.id, n = i, x = t.x, z = t.z, r = r })
			end
		elseif now >= t.readyAt then
			local hit = false
			local pr = trig + Pois.PLAYER_PAD
			for _, p in w.standing do
				if (p.x - t.x) ^ 2 + (p.z - t.z) ^ 2 <= pr * pr then
					hit = true
					break
				end
			end
			if not hit then
				w:forEnemiesInCircle(t.x, t.z, trig, function(en: any)
					if not en.isBoss then
						hit = true
					end
				end)
			end
			if hit then
				t.armAt = now + Config.TRAP_DELAY
				w:telegraph(nil, {
					t = "tele",
					shape = "circle",
					x = t.x,
					z = t.z,
					r = Config.TRAP_RADIUS,
					delay = Config.TRAP_DELAY,
					style = "trap",
					poi = e.id,
				})
			end
		end
	end
end

-- Power Totem ---------------------------------------------------------------------------

local function totemFx(e: any, prev: number?, by: number?): { [string]: any }
	return {
		t = "totem",
		id = e.id,
		x = e.x,
		z = e.z,
		r = e.r,
		owner = e.owner,
		prev = prev,
		by = by,
		p = math.floor(e.progress * 100 + 0.5) / 100,
	}
end

local function setOwner(w: any, e: any, squad: number?, by: number?)
	local prev = e.owner
	if prev == squad then
		return
	end
	e.owner = squad
	if type(w._refreshTotems) == "function" then
		w:_refreshTotems()
	end
	w:emit(totemFx(e, prev, by))
	w:emit(Pois.stateFx(e))
	if squad then
		w:event({ type = "poiActivated", poi = e.id, kind = e.kind, by = by, x = e.x, z = e.z, squad = squad })
		w:event({
			type = "poiReward",
			poi = e.id,
			kind = "totem_owner",
			poiKind = e.kind,
			squad = squad,
			prev = prev,
			by = by,
			x = e.x,
			z = e.z,
			ids = squadIds(w, squad),
			mult = Config.totemMult(e.kind), -- iteration 5 #4: damage / whey / XP
			totem = Config.totemKind(e.kind), -- "power" | "whey" | "crumb"
		})
	else
		w:event({ type = "totemLost", poi = e.id, kind = e.kind, squad = prev, by = by, x = e.x, z = e.z })
	end
end

-- Capture-and-hold: one squad alone inside fills (neutral) or drains (someone
-- else's) the totem; two squads inside hold it. The owner keeps it until it is
-- neutralised: the buff lasts through the boss fight.
local function updateTotem(w: any, e: any, dt: number, now: number)
	local inside, channelling = inRangeOf(w, e, now)
	local sq, contested = soleSquad(inside)
	local before = e.progress
	setContested(w, e, contested)
	if not contested then
		if sq == nil then
			if e.owner == nil and e.progress > 0 then
				e.progress = math.max(0, e.progress - Config.TOTEM_DECAY * dt)
				if e.progress <= 0 then
					e.capSquad = nil
				end
			end
		elseif #channelling > 0 then
			local rate = dt
				/ math.max(0.05, e.channel)
				* Pois.channelRate(#channelling)
				* channelMult(channelling)
			local by = channelling[1].id
			if e.owner == sq then
				e.progress = math.min(1, e.progress + rate)
			elseif e.owner ~= nil then
				e.progress = math.max(0, e.progress - rate)
				if e.progress <= 0 then
					setOwner(w, e, nil, by)
					e.capSquad = sq
				end
			elseif e.capSquad ~= nil and e.capSquad ~= sq and e.progress > 0 then
				e.progress = math.max(0, e.progress - rate)
				if e.progress <= 0 then
					e.capSquad = sq
				end
			else
				e.capSquad = sq
				e.progress = math.min(1, e.progress + rate)
				for _, p in channelling do
					markUser(e, p.id)
				end
				if e.progress >= 1 then
					setOwner(w, e, sq, by)
				end
			end
		end
	end
	e.squad = e.owner or e.capSquad
	local state = if e.owner ~= nil or e.progress > 0 then "active" else "idle"
	setState(w, e, state)
	if before ~= e.progress then
		reportProgress(w, e)
	end
end

-- Shop Cart -------------------------------------------------------------------------------

local function cartStock(w: any, e: any)
	if e.offers then
		return
	end
	if type(w._cartStock) == "function" then
		e.offers, e.prices = w:_cartStock()
	else
		e.offers, e.prices = {}, {}
	end
	e.sold = {}
	for i = 1, #e.offers do
		e.sold[i] = false
	end
end

function Pois.cartLeft(e: any): number
	local n = 0
	for i = 1, #(e.offers or {}) do
		if not e.sold[i] then
			n += 1
		end
	end
	return n
end

-- A hero who stands in the cart (unhurt) for `channel` s opens it: a personal
-- poiReward {kind = "shop_cart_open", poi, by, offers, prices, sold}. They must
-- step out before it opens for them again.
local function updateCart(w: any, e: any, dt: number, now: number)
	if e.state == "done" then
		return
	end
	local inside, channelling = inRangeOf(w, e, now)
	local present: { [number]: boolean } = {}
	for _, p in inside do
		present[p.id] = true
	end
	for id in e.openT do
		if not present[id] then
			e.openT[id] = nil
			e.opened[id] = nil
		end
	end
	for _, p in channelling do
		if not e.opened[p.id] then
			local m = channelMult({ p })
			e.openT[p.id] = (e.openT[p.id] or 0) + dt * m
			if e.openT[p.id] >= e.channel then
				e.opened[p.id] = true
				cartStock(w, e)
				markUser(e, p.id)
				local offers = {}
				for i, it in e.offers do
					offers[i] = table.clone(it)
				end
				w:emit({ t = "cart", id = e.id, x = e.x, z = e.z, by = p.id, left = Pois.cartLeft(e) })
				w:event({
					type = "poiReward",
					poi = e.id,
					kind = "shop_cart_open",
					poiKind = e.kind,
					by = p.id,
					squad = squadOfHero(p),
					x = e.x,
					z = e.z,
					ids = { p.id },
					offers = offers,
					prices = table.clone(e.prices),
					sold = table.clone(e.sold),
				})
				setState(w, e, "active")
			end
		end
	end
end

-- Sells offer `index` of cart `e` (RunDirector charges the cheese first).
-- Returns the item, or nil when it is sold out / unknown.
function Pois.takeCartOffer(w: any, e: any, index: number): any?
	if not e or e.mode ~= "cart" or not e.offers or type(index) ~= "number" then
		return nil
	end
	local it = e.offers[index]
	if not it or e.sold[index] then
		return nil
	end
	e.sold[index] = true
	w:emit({ t = "cart", id = e.id, x = e.x, z = e.z, left = Pois.cartLeft(e) })
	if Pois.cartLeft(e) == 0 then
		e.state = "done"
		w:emit(Pois.stateFx(e))
	end
	return table.clone(it)
end

-- Iteration 4 objectives ------------------------------------------------------------------

-- A beacon lights only after the previous link of its chain is done.
local function updateBeacon(w: any, e: any, dt: number, now: number)
	if e.state == "done" then
		return
	end
	if e.chain and e.link and e.link > 1 then
		for _, o in w.poiList do
			if o.kind == "beacon" and o.chain == e.chain and o.link == e.link - 1 and o.state ~= "done" then
				return -- not this one's turn yet
			end
		end
	end
	updateChannel(w, e, dt, now)
end

-- Rescue: the first hero in range wakes RESCUE_GUARDS elite guards; the cage only
-- opens (a normal contested channel) once they are all dead.
local function updateRescue(w: any, e: any, dt: number, now: number)
	if e.state == "done" then
		return
	end
	if not e.woke then
		local inside = inRangeOf(w, e, now)
		if #inside == 0 then
			return
		end
		e.woke = true
		local spawned = 0
		local cap = w.cap
		w.cap = math.huge
		for i = 1, Config.RESCUE_GUARDS do
			local a = i / Config.RESCUE_GUARDS * math.pi * 2
			local ok, enemy = pcall(
				w.spawnEnemy,
				w,
				nil,
				e.x + math.cos(a) * Config.CAMP_SPREAD,
				e.z + math.sin(a) * Config.CAMP_SPREAD,
				true
			)
			if ok and enemy then
				enemy.poiId = e.id
				spawned += 1
			end
		end
		w.cap = cap
		e.pack = spawned
		setState(w, e, "active")
		w:event({ type = "poiActivated", poi = e.id, kind = e.kind, by = inside[1].id, x = e.x, z = e.z })
		return
	end
	if e.pack > 0 then
		return -- beat the guards first
	end
	updateChannel(w, e, dt, now)
end

-- Caravan: moves ESCORT_SPEED toward its destination while exactly one squad has a
-- standing hero within its radius + ESCORT_RANGE; contested or alone it holds. On
-- arrival the squad that pushed it longest is rewarded.
local function updateEscort(w: any, e: any, dt: number, now: number)
	if e.state == "done" or not e.tx or not e.tz then
		return
	end
	local rr = e.r + Config.ESCORT_RANGE
	local r2 = rr * rr
	local inside = {}
	for _, p in w.standing do
		if (p.x - e.x) ^ 2 + (p.z - e.z) ^ 2 <= r2 then
			table.insert(inside, p)
		end
	end
	local sq, contested = soleSquad(inside)
	setContested(w, e, contested)
	if contested or not sq then
		return
	end
	local dx, dz = e.tx - e.x, e.tz - e.z
	local d = math.sqrt(dx * dx + dz * dz)
	local step = Config.ESCORT_SPEED * dt
	e.squad = sq
	e.pushBy[sq] = (e.pushBy[sq] or 0) + dt
	for _, p in inside do
		markUser(e, p.id)
	end
	if e.state == "idle" then
		setState(w, e, "active")
		announce(w, e)
	end
	local total = math.sqrt((e.tx - e.fromX) ^ 2 + (e.tz - e.fromZ) ^ 2)
	if d <= step then
		e.x, e.z = e.tx, e.tz
		local best, bestT = sq, -1
		for q, t in e.pushBy do
			if t > bestT then
				best, bestT = q, t
			end
		end
		e.squad = best
		complete(w, e, inside[1].id)
		return
	end
	e.x += dx / d * step
	e.z += dz / d * step
	e.progress = if total > 0 then math.clamp(1 - (d - step) / total, 0, 0.999) else 0
	if now >= e.fxAt then
		e.fxAt = now + Config.ESCORT_FX_EVERY
		w:emit(Pois.stateFx(e))
	end
	reportProgress(w, e)
end

function Pois.update(w: any, dt: number, now: number)
	local list = w.poiList
	if not list or #list == 0 then
		return
	end
	local live = w.wave.active == true
	if live ~= w.poisLive then
		w.poisLive = live
		for _, e in list do
			e.active = live
			if not live and e.traps then
				for _, t in e.traps do
					t.armAt = nil -- a trap armed as the waves end never snaps
				end
			end
			w:emit(Pois.stateFx(e))
		end
		if not live then
			-- Waves over: a woken camp's pack flees (the boss start clears the
			-- field) and leaves its chest rather than losing it silently.
			for _, e in list do
				if e.mode == "camp" and e.state == "active" then
					e.pack = 0
					complete(w, e, e.lastKiller or e.usedBy[1], true)
				elseif e.mode == "heist" and e.robbers then
					heistCarry(w, e, {}) -- (iteration 9) robbers may cloak again
				end
			end
		end
		w.poiResyncAt = now + Config.RESYNC
	elseif live and now >= (w.poiResyncAt or 0) then
		-- periodic full state (a client that missed the first batch catches up).
		-- Only during waves: after them the old world keeps stepping through the
		-- boss and the votes, and a resync then would re-create marks the client
		-- already cleared for the next arena (ghost rings, FINAL-A m2).
		w.poiResyncAt = now + Config.RESYNC
		for _, e in list do
			w:emit(Pois.stateFx(e))
		end
	end
	if not live then
		return
	end
	for _, e in list do
		local mode = e.mode
		if mode == "channel" then
			updateChannel(w, e, dt, now)
		elseif mode == "camp" then
			updateCamp(w, e, now)
		elseif mode == "hazard" then
			updateHazard(w, e, now)
		elseif mode == "totem" then
			updateTotem(w, e, dt, now)
		elseif mode == "cart" then
			updateCart(w, e, dt, now)
		elseif mode == "beacon" then
			updateBeacon(w, e, dt, now)
		elseif mode == "rescue" then
			updateRescue(w, e, dt, now)
		elseif mode == "escort" then
			updateEscort(w, e, dt, now)
		elseif mode == "heist" then
			updateHeist(w, e, dt, now) -- iteration 9 (team Gameplay)
		end
	end
end

-- Meta helpers (RunDirector + headless sim) --------------------------------------------

-- Stats with the active timed buffs applied (a copy; `stats` is not touched).
-- Expired buffs (untilT <= now) are ignored. Same-kind buffs do not stack.
function Pois.applyBuffs(stats: PlayerStats, buffs: { Buff }?, now: number): PlayerStats
	if not buffs or #buffs == 0 then
		return stats
	end
	local out = table.clone(stats) :: any
	local seen: { [string]: boolean } = {}
	for _, b in buffs do
		if b.untilT > now and not seen[b.kind] then
			seen[b.kind] = true
			local v = out[b.stat]
			if type(v) == "number" then
				if b.mul then
					v *= b.mul
				end
				if b.addFracMaxHp then
					v += b.addFracMaxHp * (out.maxHp or 100)
				end
				out[b.stat] = v
			end
		end
	end
	return out :: PlayerStats
end

-- Adds or refreshes a buff (same kind: the later expiry wins). Drops expired ones.
function Pois.addBuff(buffs: { Buff }, buff: Buff, now: number)
	for i = #buffs, 1, -1 do
		local b = buffs[i]
		if b.untilT <= now or b.kind == buff.kind then
			table.remove(buffs, i)
		end
	end
	table.insert(buffs, buff)
end

-- True when any buff expired by `now` (the caller recomputes stats, then prunes).
function Pois.pruneBuffs(buffs: { Buff }, now: number): boolean
	local changed = false
	for i = #buffs, 1, -1 do
		if buffs[i].untilT <= now then
			table.remove(buffs, i)
			changed = true
		end
	end
	return changed
end

-- Grandma's Pantry: `count` Epic cards this hero can still take (Legendary then
-- Rare fill in when the Epic pool runs dry). Unique within the offer.
function Pois.epicCards(
	rng: Rng,
	classId: string,
	stacks: { [string]: number },
	count: number?
): { UpgradeDef }
	local want = count or Config.EPIC_CARDS
	local byRarity: { [string]: { UpgradeDef } } = { Epic = {}, Legendary = {}, Rare = {}, Common = {} }
	for _, def in UpgradeOffers.eligible(classId, stacks) do
		local bucket = byRarity[def.rarity]
		if bucket then
			table.insert(bucket, def :: any)
		end
	end
	local out: { UpgradeDef } = {}
	for _, rarity in { "Epic", "Legendary", "Rare", "Common" } do
		local bucket = byRarity[rarity]
		while #out < want and #bucket > 0 do
			table.insert(out, table.remove(bucket, rng:nextInt(1, #bucket)) :: UpgradeDef)
		end
	end
	return out
end

return Pois
