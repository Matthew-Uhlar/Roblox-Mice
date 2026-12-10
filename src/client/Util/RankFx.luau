--!strict
-- RankFx (iteration 11, team Mesh, client): pure maths for ability-rank
-- visuals. The ability cast Fx event carries `rk = { a, b }`, the caster's two
-- upgrade track levels (0..6 each, Config/AbilityRanks); missing / malformed
-- `rk` reads as 0, 0 (older servers, enemy casts). FxController uses this to
-- make upgraded abilities look stronger: taller / bigger flourishes, a more
-- saturated, brighter colour, and extra pieces as the levels rise.
-- Visual only: the ground ring keeps the true radius (gameplay reads it).
--
--   RankFx.parse(rk) -> (a, b)             clamped integers 0..MAX
--   RankFx.power(a, b) -> number           0..1 (both tracks maxed = 1)
--   RankFx.sizeMult(a, b) -> number        1 .. 1 + SIZE_GAIN
--   RankFx.extraPieces(a, b) -> number     0..4: +1 per track at 3 and at 6
--   RankFx.saturate(h, s, v, a, b) -> (h, s, v)   HSV in 0..1
--   RankFx.countMult(a, b) -> number       particle-count multiplier
-- No Roblox types: runs under Lune (tests/specs/MeshIter11.spec.luau).

local RankFx = {}

RankFx.MAX = 6
RankFx.SIZE_GAIN = 0.35 -- +35% at 6 / 6
RankFx.SAT_GAIN = 0.6 -- share of the missing saturation added at 6 / 6
RankFx.VAL_GAIN = 0.2 -- share of the missing brightness added at 6 / 6
RankFx.COUNT_GAIN = 0.75 -- +75% particles at 6 / 6
RankFx.STEPS = { 3, 6 } -- per-track levels that each add one extra piece

local function level(v: any): number
	local n = tonumber(v)
	if n == nil or n ~= n then
		return 0
	end
	return math.clamp(math.floor(n), 0, RankFx.MAX)
end

function RankFx.parse(rk: any): (number, number)
	if type(rk) ~= "table" then
		return 0, 0
	end
	return level(rk[1] or rk.a), level(rk[2] or rk.b)
end

function RankFx.power(a: number, b: number): number
	return (level(a) + level(b)) / (2 * RankFx.MAX)
end

function RankFx.sizeMult(a: number, b: number): number
	return 1 + RankFx.SIZE_GAIN * RankFx.power(a, b)
end

function RankFx.countMult(a: number, b: number): number
	return 1 + RankFx.COUNT_GAIN * RankFx.power(a, b)
end

function RankFx.extraPieces(a: number, b: number): number
	local n = 0
	for _, lv in { level(a), level(b) } do
		for _, step in RankFx.STEPS do
			if lv >= step then
				n += 1
			end
		end
	end
	return n
end

function RankFx.saturate(h: number, s: number, v: number, a: number, b: number): (number, number, number)
	local t = RankFx.power(a, b)
	local s2 = math.clamp(s + (1 - s) * RankFx.SAT_GAIN * t, 0, 1)
	local v2 = math.clamp(v + (1 - v) * RankFx.VAL_GAIN * t, 0, 1)
	return h, s2, v2
end

return RankFx
