--!strict
-- RindDrop (iteration 11, team Mesh, client): pure maths for the crystal drop
-- look of ground pickups (Fx `pickup` / `pickupTaken`; FxController draws the
-- vfx_rind mesh through Visuals/AbilityMeshes, else the old cheese block).
-- Gameplay is unchanged: the server still owns the pickup and its magnet; the
-- client only makes each drop pop out, land and linger visibly for a beat
-- before it may fly to the taker (Liberty: "dead enemies leave small coloured
-- crystals").
--
--   RindDrop.tier(xp) -> number                 1..#TIERS by the drop's value
--   RindDrop.look(xp) -> (rgb {r,g,b}, scale)   colour + mesh scale of that tier
--   RindDrop.hop(t) -> (height, landed)         pop-out arc above the ground
--   RindDrop.flyDelay(age) -> number            s to wait before flying (linger)
--   RindDrop.bob(now, phase) -> number          idle bob once landed
-- No Roblox types: runs under Lune (tests/specs/MeshIter11.spec.luau).

local RindDrop = {}

-- value floors (xp) -> cheese gold, amber, teal, violet; bigger tiers are bigger
RindDrop.TIERS = {
	{ min = 0, rgb = { 255, 205, 70 }, scale = 1.0 },
	{ min = 2, rgb = { 255, 150, 50 }, scale = 1.15 },
	{ min = 5, rgb = { 80, 220, 200 }, scale = 1.3 },
	{ min = 15, rgb = { 190, 120, 255 }, scale = 1.5 },
}
RindDrop.HOP_TIME = 0.32 -- s: the pop-out arc
RindDrop.HOP_HEIGHT = 1.6 -- studs at the arc's top
RindDrop.LINGER = 0.45 -- s a drop shows on the ground at least before it flies
RindDrop.BOB = 0.2 -- studs

function RindDrop.tier(xp: any): number
	local v = tonumber(xp) or 0
	local t = 1
	for i, e in RindDrop.TIERS do
		if v >= e.min then
			t = i
		end
	end
	return t
end

function RindDrop.look(xp: any): ({ number }, number)
	local e = RindDrop.TIERS[RindDrop.tier(xp)]
	return e.rgb, e.scale
end

-- Height above the ground at age t (s) and whether the drop has landed.
function RindDrop.hop(t: number): (number, boolean)
	if t >= RindDrop.HOP_TIME then
		return 0, true
	end
	local f = math.max(0, t) / RindDrop.HOP_TIME
	return 4 * RindDrop.HOP_HEIGHT * f * (1 - f), false
end

-- Seconds a taken drop still waits (on the ground) before its fly starts.
function RindDrop.flyDelay(age: number): number
	return math.max(0, RindDrop.LINGER - math.max(0, age))
end

function RindDrop.bob(now: number, phase: number): number
	return math.sin(now * 3 + phase) * RindDrop.BOB
end

return RindDrop
