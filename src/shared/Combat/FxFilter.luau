--!strict
-- FxFilter: per-client culling of a step's Fx batch (bandwidth, Testing team #7).
-- Pure; CombatService calls FxFilter.forViewer once per tracked player per step.
--
-- Point events far from the viewer (> RADIUS studs; plain damage numbers
-- > HIT_RADIUS) are dropped: damage numbers,
-- deaths, explosions, melee swings, chains, crumb spawns, slams and hurt flashes of
-- OTHER players. Projectiles are dropped only when their whole path (x, z) ->
-- (x + vx*ttl, z + vz*ttl) stays out of range, so a shot that will fly into view is
-- always sent. Mousetrap snaps (`trap`) are point events too. Everything else
-- (telegraphs, zones, boss / phase / enrage events, orbit, revive, down,
-- pickupTaken, projEnd, surge, clear, POI state `poi` / `poiProgress` /
-- `poiDone`, `portal`, ...) is always sent: those are rare, or carry state the
-- client must not miss (POI progress is already quantised to 10% steps).
-- Merging damage numbers per enemy already happens in World.damageEnemy; hurt /
-- dodge flashes are already one per hero per i-frame window (World.IFRAMES).
-- Other heroes' melee / chain / boom / hurt / dodge Fx: NEAR_RADIUS (the attacker
-- and the victim always see their own).
--
-- v2 (squads, gear, contested POIs): `dodge` is a point event (culled like
-- `hurt`). Always sent, because they carry state or feed the kill feed / map:
-- `heroKill`, `squadOut`, `protect`, `gear` / `gearGone` / `gearEquip` (ground
-- items), `bag` / `bagGone` / `bagProgress` (loot bags), `carrier` /
-- `carrierEscape` (golden mice: a map ping), `vault` (Cheese Vault announcement
-- to every squad), `totem` (Power Totem owner), `cart` (Shop Cart stock).
-- FxFilter.ALWAYS lists them for the clients' benefit; anything not in
-- POINT_CULL is always sent anyway.

local FxFilter = {}

FxFilter.RADIUS = 100 -- studs; ~ the far corners at max zoom (default zoom shows ~65)
FxFilter.HIT_RADIUS = 60 -- damage numbers are unreadable further out
-- v2 (12 heroes): other heroes' cosmetic Fx (melee swings, chain arcs, their
-- explosions, hurt / dodge flashes, PvP hit numbers) only within this radius (~the
-- default zoom). The attacker and the victim always get their own.
FxFilter.NEAR_RADIUS = 60
FxFilter.SNAPSHOT_RADIUS = 110 -- enemies further away are not sent (bosses always are)
FxFilter.BOSS_KIND = 200 -- EnemySnap.kind >= this is a boss body
FxFilter.CHAMPION_KIND = 100 -- v3: kinds 100..199 are Mouse Champions (always sent, like bosses:
-- 2-6 bodies at most; the minimap and the champion markers need them anywhere)

local POINT_CULL: { [string]: boolean } = {
	hit = true,
	die = true,
	boom = true,
	melee = true,
	pickup = true,
	slam = true,
	hurt = true,
	trap = true, -- Mousetrap Field snap (the telegraph before it is always sent)
	dodge = true, -- v2 gear dodge flash
	tk = true, -- (iteration 6, team Talents) mechanic Fx; "state" has no x: always sent
	status = true, -- (iteration 10, team Classes) burn / chill stacks rose
	status_end = true, -- (iteration 10 QC) enemies carry x / z; heroes' have none (always sent)
}

FxFilter.ALWAYS = table.freeze({
	"heroKill",
	"squadOut",
	"protect",
	"gear",
	"gearGone",
	"gearEquip",
	"bag",
	"bagGone",
	"bagProgress",
	"carrier",
	"carrierEscape",
	"vault",
	"totem",
	"cart",
	"poi",
	"poiProgress",
	"poiDone",
	"portal",
	"champ", -- v3 Mouse Champion spawn / enrage / dead (map marker, announcement)
	"rally", -- v3 Captain Whiskers' rally circle
	"storm", -- v4 The Melt: the circle (ring, timer, minimap)
})

-- (iteration 9 QC) Fx sent only to the hero's own squad (fx.squad = that squad; a
-- viewer with no known squad gets none): Herd Formation links changed (id = the hero).
FxFilter.SQUAD_ONLY = table.freeze({ formation = true })

-- Cosmetic Fx of a hero (fx.id = that hero). Mouse explosions (fuse "boom", no
-- id) keep RADIUS.
local NEAR_CULL: { [string]: boolean } = {
	melee = true,
	chain = true,
	boom = true,
	hurt = true,
	dodge = true,
	tk = true, -- (iteration 6, team Talents)
}

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Distance from (px, pz) to the segment (ax, az) -> (bx, bz).
local function segDist(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	local dx, dz = bx - ax, bz - az
	local l2 = dx * dx + dz * dz
	local t = if l2 > 1e-9 then math.clamp(((px - ax) * dx + (pz - az) * dz) / l2, 0, 1) else 0
	local cx, cz = ax + dx * t, az + dz * t
	return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
end
FxFilter.segDist = segDist

-- Should this event reach a viewer standing at (vx, vz)? `viewerId` keeps the
-- viewer's own events (their hurt flash) regardless of distance.
function FxFilter.relevant(fx: any, vx: number, vz: number, radius: number, viewerId: number?): boolean
	local t = fx.t
	if viewerId ~= nil and fx.id == viewerId and (t == "hurt" or t == "melee" or t == "dodge") then
		return true
	end
	-- v2: your own hits on a rival hero always show (the PvP feedback)
	if viewerId ~= nil and t == "hurt" and fx.by == viewerId then
		return true
	end
	if viewerId ~= nil and fx.id == viewerId and NEAR_CULL[t] then
		return true -- your own swings, chains and explosions
	end
	if NEAR_CULL[t] and fx.id ~= nil then
		radius = math.min(radius, FxFilter.NEAR_RADIUS)
	end
	if POINT_CULL[t] then
		if not finite(fx.x) or not finite(fx.z) then
			return true
		end
		local pad = if finite(fx.r) then fx.r else 0
		local lim = if t == "hit" and not fx.crit then math.min(radius, FxFilter.HIT_RADIUS) else radius
		return (fx.x - vx) ^ 2 + (fx.z - vz) ^ 2 <= (lim + pad) ^ 2
	elseif t == "chain" then
		if not (finite(fx.x1) and finite(fx.z1) and finite(fx.x2) and finite(fx.z2)) then
			return true
		end
		return segDist(vx, vz, fx.x1, fx.z1, fx.x2, fx.z2) <= radius
	elseif t == "proj" then
		if not (finite(fx.x) and finite(fx.z) and finite(fx.vx) and finite(fx.vz) and finite(fx.ttl)) then
			return true
		end
		local ttl = math.clamp(fx.ttl, 0, 30)
		local pad = if finite(fx.r) then fx.r else 0
		return segDist(vx, vz, fx.x, fx.z, fx.x + fx.vx * ttl, fx.z + fx.vz * ttl) <= radius + pad
	end
	return true
end

-- (iteration 9, team Classes) Ele-Phantom cloak: a rival must not learn where a cloaked
-- hero is. `hide` = World.cloakView() ({[id] = {x, z, squad}}); an Fx whose `id` or
-- `target` is a cloaked hero of another squad farther than CLOAK_SHIMMER from the viewer
-- is dropped, except the position-free cloak Fx (CLOAK_KEEP). Own squad: always sent.
-- (iteration 9 QC) vx / vz nil = a viewer at an unknown position: infinitely far away.
FxFilter.CLOAK_SHIMMER = 18 -- = Combat/Weapons.CLOAK_SHIMMER (FxFilter stays dependency-free)
FxFilter.CLOAK_KEEP = table.freeze({ cloak = true, cloak_end = true, cloak_refused = true })

local function hiddenKey(key: any, vx: number?, vz: number?, hide: { [any]: any }, viewerSquad: any): boolean
	local h = if key ~= nil then hide[key] else nil
	if not h or h.squad == viewerSquad then
		return false
	end
	if vx == nil or vz == nil then
		return true -- (iteration 9 QC) unknown viewer position = infinitely far
	end
	local r = FxFilter.CLOAK_SHIMMER
	return (h.x - vx) ^ 2 + (h.z - vz) ^ 2 > r * r
end
FxFilter.hiddenKey = hiddenKey

function FxFilter.hiddenFx(fx: any, vx: number?, vz: number?, hide: { [any]: any }, viewerSquad: any): boolean
	if fx.t == "ability" and FxFilter.CLOAK_KEEP[fx.kind] then
		return false
	end
	-- (iteration 9 QC) keys checked inline (no per-fx table)
	return hiddenKey(fx.id, vx, vz, hide, viewerSquad) or hiddenKey(fx.target, vx, vz, hide, viewerSquad)
end

-- (iteration 9 QC) `pickupTaken` by = a hidden cloaked hero: a copy without `by` (the
-- crumb still vanishes for the viewer, the taker is not revealed). Cached per fx.
local anonCache: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
local function anonPickup(fx: any): any
	local c = anonCache[fx]
	if not c then
		c = table.clone(fx)
		c.by = nil
		anonCache[fx] = c
	end
	return c
end

-- The part of `batch` worth sending to a viewer at (vx, vz). Returns the same
-- table when nothing was culled (no copy). An unknown viewer position skips the
-- distance culling only.
-- (iteration 9) `hide` / `viewerSquad`: the cloak filter above (nil = off).
-- (iteration 9 QC) SQUAD_ONLY Fx reach only fx.squad == viewerSquad.
function FxFilter.forViewer(
	batch: { any },
	vx: number?,
	vz: number?,
	radius: number?,
	viewerId: number?,
	hide: { [any]: any }?,
	viewerSquad: any?
): { any }
	-- (iteration 9 QC) unknown position: no distance culling, but cloak / squad filters still apply
	local known = finite(vx) and finite(vz)
	local px: number? = if known then vx else nil
	local pz: number? = if known then vz else nil
	local r = radius or FxFilter.RADIUS
	local out: { any }? = nil
	for i, fx in batch do
		local sent = fx
		local keep = (not known or FxFilter.relevant(fx, vx :: number, vz :: number, r, viewerId))
			and not (FxFilter.SQUAD_ONLY[fx.t] and (viewerSquad == nil or fx.squad ~= viewerSquad))
			and not (hide and FxFilter.hiddenFx(fx, px, pz, hide, viewerSquad))
		if keep and hide and fx.t == "pickupTaken" and hiddenKey(fx.by, px, pz, hide, viewerSquad) then
			sent = anonPickup(fx)
		end
		if (not keep or sent ~= fx) and not out then
			out = table.move(batch, 1, i - 1, 1, {})
		end
		if keep and out then
			table.insert(out, sent)
		end
	end
	return out or batch
end

-- Snapshot entries for a viewer at (vx, vz): bosses and champions always, other enemies
-- within `radius` (default SNAPSHOT_RADIUS). Same table when nothing is culled.
function FxFilter.snapshotForViewer(snaps: { any }, vx: number?, vz: number?, radius: number?): { any }
	if not finite(vx) or not finite(vz) then
		return snaps
	end
	local r = radius or FxFilter.SNAPSHOT_RADIUS
	local r2 = r * r
	local out: { any }? = nil
	for i, e in snaps do
		local keep = (e.kind or 0) >= FxFilter.CHAMPION_KIND
			or not (finite(e.x) and finite(e.z))
			or (e.x - (vx :: number)) ^ 2 + (e.z - (vz :: number)) ^ 2 <= r2
		if not keep and not out then
			out = table.move(snaps, 1, i - 1, 1, {})
		elseif keep and out then
			table.insert(out, e)
		end
	end
	return out or snaps
end

return FxFilter
