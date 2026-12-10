--!strict
-- BossAnim (iteration 10, team Mesh, client): keyframed wind-up / strike /
-- recover animation of the boss mesh pieces for every telegraph clip
-- (Rig.clipFor: slam / charge / breath / volley / summon / roulette, and the
-- bosses' own defaults hop / spin / sway).
--
--   BossAnim.track(bossId, piece) -> Track?   once per piece at build (cached)
--   BossAnim.pose(track, st) -> CFrame        every frame: rotation about the
--                                             piece's joint for the Rig state
--                                             (st.windup, st.strike, st.variant)
--   BossAnim.angle(entry, clip, st) -> number (tests)
--
-- A clip is a keyframe profile shared by every boss: `wind` keys over the
-- telegraph's wind-up (st.windup 0..1) and `strike` keys over the strike
-- (st.strike 0..1, Rig.step: 0.45 s), whose tail is the recover (overshoot and
-- settle back to rest). Each key is { t, w, s }: the angle at time t is
-- w * entry.wind + s * entry.strike, eased (smoothstep) between keys. Per boss,
-- BOSS[id][clip] names the pieces that move in that clip and their swing
-- (axis in the joint frame, wind / strike in radians); a clip a boss has no
-- entry for uses its base set (Rig.BOSS_TELE[id]). Pieces must exist on the
-- mesh (tests/specs/MeshIter10.spec.luau).

local BossAnim = {}

local IDENT = CFrame.identity
local ANG = CFrame.Angles

export type Key = { number }
export type Clip = { wind: { Key }, strike: { Key } }
export type Entry = { axis: string, wind: number, strike: number }
export type Track = { [string]: Entry }

-- stylua: ignore
BossAnim.CLIPS = {
	-- anticipation dip, raise and hold; a hard crash, a bounce, settle
	slam = {
		wind = { { 0, 0, 0 }, { 0.25, -0.15, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.16, 0, 1 }, { 0.45, 0, 0.85 }, { 0.7, 0, -0.15 }, { 1, 0, 0 } },
	},
	-- coil back, then a long lunge held through the charge, recover
	charge = {
		wind = { { 0, 0, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.22, 0, 1 }, { 0.6, 0, 0.75 }, { 1, 0, 0 } },
	},
	-- rear back, then a sustained exhale with a shudder, recover
	breath = {
		wind = { { 0, 0, 0 }, { 0.6, 1.1, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.14, 0, 0.8 }, { 0.35, 0, 1 }, { 0.5, 0, 0.85 }, { 0.65, 0, 1 }, { 0.85, 0, 0.25 }, { 1, 0, 0 } },
	},
	-- three quick throws, recover
	volley = {
		wind = { { 0, 0, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.1, 0, 1 }, { 0.2, 0.5, 0 }, { 0.3, 0, 1 }, { 0.4, 0.5, 0 }, { 0.5, 0, 1 }, { 0.75, 0, 0.1 }, { 1, 0, 0 } },
	},
	-- rise and spread wide, then a stamp, recover
	summon = {
		wind = { { 0, 0, 0 }, { 0.7, 1.2, 0 }, { 1, 1.1, 0 } },
		strike = { { 0, 1.1, 0 }, { 0.2, 0, 1 }, { 0.55, 0, 0.5 }, { 1, 0, 0 } },
	},
	-- a slow build while the wheel turns, a pointed stop, recover
	roulette = {
		wind = { { 0, 0, 0 }, { 0.5, 0.6, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.3, 0, 1 }, { 0.6, 0, 0.9 }, { 1, 0, 0 } },
	},
	-- wind-up twist, a full follow-through, recover
	spin = {
		wind = { { 0, 0, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.55, 0, 1 }, { 0.8, 0, 0.3 }, { 1, 0, 0 } },
	},
	-- squat, launch, a squash on landing, settle
	hop = {
		wind = { { 0, 0, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.25, 0, 1 }, { 0.6, 0, -0.35 }, { 0.8, 0, 0.1 }, { 1, 0, 0 } },
	},
	-- float and sway while channelling, recoil on the cast, settle
	sway = {
		wind = { { 0, 0, 0 }, { 0.35, 0.7, 0 }, { 0.7, 0.85, 0 }, { 1, 1, 0 } },
		strike = { { 0, 1, 0 }, { 0.18, 0, 1 }, { 0.5, 0, 0.4 }, { 1, 0, 0 } },
	},
} :: { [string]: Clip }

local function e(axis: string, wind: number, strike: number): Entry
	return { axis = axis, wind = wind, strike = strike }
end

-- Per boss, per clip: the pieces that swing (Rig.BOSS_TELE[id] otherwise).
BossAnim.BOSS = {
	giant_tree = {
		-- (iteration 11) strike 1.4 -> 1.1: the raised branches went through the canopy
		slam = { armL = e("z", 1.1, -1.1), armR = e("z", -1.1, 1.1), extra = e("x", -0.2, 0.25) },
		charge = { armL = e("x", 0.6, -1.0), armR = e("x", 0.6, -1.0), extra = e("x", -0.15, 0.2) },
		volley = { armR = e("x", 1.2, -1.5), extra = e("y", 0.3, -0.5) },
		summon = { armL = e("z", 1.3, 0.2), armR = e("z", -1.3, -0.2), extra = e("y", 0.4, 0.8) },
	},
	froggus = {
		hop = { legFL = e("x", -0.2, 0.8), legFR = e("x", -0.2, 0.8), crown = e("x", 0.3, -0.4) },
		charge = { legFL = e("x", -0.25, 0.6), legFR = e("x", -0.25, 0.6), crown = e("z", 0.2, -0.3) },
		breath = { crown = e("x", 0.4, -0.2), legFL = e("x", -0.2, 0.1), legFR = e("x", -0.2, 0.1) },
		volley = { crown = e("x", 0.3, -0.4), legFL = e("x", -0.3, 0.2), legFR = e("x", -0.3, 0.2) },
		summon = { legFL = e("z", 0.5, -0.3), legFR = e("z", -0.5, 0.3), crown = e("y", 0.8, 1.6) },
	},
	serpent_sisters = {
		summon = { head = e("x", 0.6, -0.4), headL = e("z", 0.6, -0.3), headR = e("z", -0.6, 0.3) },
		volley = { head = e("x", 0.5, -0.7), headL = e("x", 0.4, -0.6), headR = e("x", 0.4, -0.6) },
		charge = { head = e("x", 0.7, -1.0), headL = e("y", 0.4, -0.6), headR = e("y", -0.4, 0.6) },
		slam = { head = e("x", 0.6, -0.9), headL = e("x", 0.5, -0.8), headR = e("x", 0.5, -0.8) },
		spin = { headL = e("y", 0.5, 1.2), headR = e("y", -0.5, -1.2), head = e("x", 0.2, -0.2) },
	},
	my_grandma = {
		volley = { armR = e("x", 1.2, -1.4), armL = e("x", 0.3, -0.2), head = e("x", 0.15, -0.1) },
		slam = { armR = e("x", 1.4, -1.8), armL = e("z", 0.3, -0.2), head = e("x", 0.25, -0.15) },
		charge = { armR = e("x", 0.9, -1.4), armL = e("x", 0.9, -1.4), head = e("x", 0.1, -0.2) },
		breath = { armL = e("x", 0.8, -0.6), armR = e("x", 0.8, -0.6), head = e("x", 0.3, -0.25) },
	},
	floating_witch = {
		roulette = { wheel = e("y", 4.0, 7.0) },
		volley = { wheel = e("y", 2.0, 5.0) },
		sway = { wheel = e("y", 3.0, 6.0) },
		charge = { wheel = e("y", 2.5, 8.0) },
		summon = { wheel = e("y", 4.5, 9.0) },
	},
	corndog_bunny = {
		hop = { earL = e("z", 0.5, -0.4), earR = e("z", -0.5, 0.4), armR = e("x", 0.6, -0.8) },
		breath = { armR = e("x", 1.2, -1.6), earL = e("x", 0.3, -0.2), earR = e("x", 0.3, -0.2) },
		volley = { armR = e("x", 1.2, -1.8), earL = e("z", 0.3, -0.2), earR = e("z", -0.3, 0.2) },
		slam = { armR = e("x", 1.3, -1.9), earL = e("z", 0.4, -0.3), earR = e("z", -0.4, 0.3) },
	},
	spider_machine = {
		slam = {
			legFL = e("x", 0.8, 0),
			legFR = e("x", 0.8, 0),
			leg2L = e("x", 0.4, -0.15),
			leg2R = e("x", 0.4, -0.15),
		},
		volley = { legFL = e("x", 0.5, 0), legFR = e("x", 0.5, 0), eye = e("x", 0.2, -0.3) },
		summon = {
			leg3L = e("z", -0.4, -0.1),
			leg3R = e("z", 0.4, 0.1),
			legBL = e("z", -0.4, -0.1),
			legBR = e("z", 0.4, 0.1),
		},
		spin = {
			legFL = e("y", 0.3, -0.5),
			legFR = e("y", -0.3, 0.5),
			legBL = e("y", 0.3, -0.5),
			legBR = e("y", -0.3, 0.5),
		},
		charge = {
			legFL = e("x", 0.6, 0),
			legFR = e("x", 0.6, 0),
			legBL = e("x", -0.4, 0.5),
			legBR = e("x", -0.4, 0.5),
		},
	},
	green_gorilla = {
		slam = { armL = e("x", 1.5, -1.8), armR = e("x", 1.5, -1.8) },
		charge = { armL = e("x", -0.5, 1.0), armR = e("x", -0.5, 1.0) },
		volley = { armR = e("x", 1.4, -1.9), armL = e("x", 0.2, -0.3) },
		summon = { armL = e("z", 0.8, -0.6), armR = e("z", -0.8, 0.6) },
	},
	paper_dinosaur = {
		charge = { tail = e("y", 0.4, -0.6), legFL = e("x", -0.3, 0.5), legFR = e("x", -0.3, 0.5) },
		slam = { legFL = e("x", -0.5, 0.7), legFR = e("x", -0.5, 0.7), tail = e("x", -0.2, 0.3) },
		spin = { tail = e("y", 0.6, -1.2), legFL = e("x", -0.1, 0.2), legFR = e("x", -0.1, 0.2) },
		volley = { tail = e("y", 0.3, -0.5), legFL = e("x", -0.2, 0.3), legFR = e("x", -0.2, 0.3) },
	},
	hematite_snake = {
		charge = { head = e("x", 0.7, -1.0), extra = e("y", 2.0, 4.0) },
		slam = { head = e("x", 0.8, -1.2), extra = e("y", 1.5, 3.0) },
		volley = { head = e("x", 0.5, -0.7), extra = e("y", 2.5, 5.0) },
		spin = { head = e("y", 0.4, -0.8), extra = e("y", 3.0, 6.0) },
	},
	ice_dragon = {
		breath = { wingL = e("z", -0.5, 0.3), wingR = e("z", 0.5, -0.3), tail = e("y", 0.3, -0.2) },
		charge = { wingL = e("z", -0.7, 1.0), wingR = e("z", 0.7, -1.0), tail = e("y", 0.4, -0.6) },
		volley = { wingL = e("z", -0.4, 0.6), wingR = e("z", 0.4, -0.6), tail = e("y", 0.2, -0.3) },
		slam = {
			wingL = e("z", -0.9, 1.1),
			wingR = e("z", 0.9, -1.1),
			legFL = e("x", -0.3, 0.4),
			legFR = e("x", -0.3, 0.4),
		},
	},
	void_cat = {
		sway = { tail = e("y", 0.7, -1.1), extra = e("y", 1.5, 3.0) },
		volley = { tail = e("y", 0.5, -0.8), extra = e("y", 2.0, 4.0) },
		summon = { tail = e("x", 0.5, -0.4), extra = e("y", 2.5, 5.0) },
		breath = { tail = e("y", 0.4, -0.6), extra = e("y", 1.0, 2.0) },
	},
	zoomzola = {
		spin = { wheel = e("y", 4.0, 8.0), legFL = e("x", 0.5, -0.5), legFR = e("x", 0.5, -0.5) },
		charge = { wheel = e("y", 6.0, 10.0), legFL = e("x", 0.7, -0.35), legFR = e("x", 0.7, -0.35) },
		volley = { wheel = e("y", 3.0, 6.0), legFL = e("x", 0.3, -0.25), legFR = e("x", 0.3, -0.25) },
		slam = { wheel = e("y", 2.0, 5.0), legFL = e("x", 0.8, -0.6), legFR = e("x", 0.8, -0.6) },
	},
} :: { [string]: { [string]: { [string]: Entry } } }

local Rig: any = nil
do
	local inst = script and script.Parent and script.Parent:FindFirstChild("Rig")
	if inst and inst:IsA("ModuleScript") then
		local ok, mod = pcall(require, inst)
		Rig = if ok and type(mod) == "table" then mod else nil
	end
end

-- Every boss's base set (iteration 8 telegraph poses), used for clips it has no entry for.
function BossAnim.base(bossId: string): { [string]: Entry }?
	return if Rig and Rig.BOSS_TELE then Rig.BOSS_TELE[bossId] else nil
end

local cache: { [string]: Track | false } = {}

-- The piece's entries by clip ("default" = the base set), or nil if it never moves.
function BossAnim.track(bossId: string, piece: string?): Track?
	if not piece then
		return nil
	end
	local key = bossId .. "/" .. piece
	local c = cache[key]
	if c ~= nil then
		return c or nil
	end
	local t: Track = {}
	local any = false
	local base = BossAnim.base(bossId)
	if base and base[piece] then
		t.default = base[piece]
		any = true
	end
	for clip, set in BossAnim.BOSS[bossId] or {} do
		if set[piece] then
			t[clip] = set[piece]
			any = true
		end
	end
	-- a clip the boss authored without this piece holds it still
	for clip in BossAnim.BOSS[bossId] or {} do
		if t[clip] == nil and t.default ~= nil then
			t[clip] = false :: any
		end
	end
	cache[key] = if any then t else false
	return if any then t else nil
end

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function sample(keys: { Key }, x: number): (number, number)
	local n = #keys
	if x <= keys[1][1] then
		return keys[1][2], keys[1][3]
	end
	for i = 2, n do
		local b = keys[i]
		if x <= b[1] then
			local a = keys[i - 1]
			local f = smooth((x - a[1]) / math.max(1e-6, b[1] - a[1]))
			return a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f
		end
	end
	return keys[n][2], keys[n][3]
end

-- The swing angle (radians) of an entry in `clip` for a Rig state.
function BossAnim.angle(entry: Entry, clip: string, st: any): number
	local profile = BossAnim.CLIPS[clip] or BossAnim.CLIPS.slam
	local w, s
	if st.strike > 0 then
		w, s = sample(profile.strike, st.strike)
	elseif st.windup > 0 then
		w, s = sample(profile.wind, st.windup)
	else
		return 0
	end
	return w * entry.wind + s * entry.strike
end

function BossAnim.pose(track: Track, st: any): CFrame
	if st.windup <= 0 and st.strike <= 0 then
		return IDENT
	end
	local clip = st.variant or "slam"
	local entry = track[clip]
	if entry == nil then
		entry = track.default
	end
	if not entry then
		return IDENT
	end
	local a = BossAnim.angle(entry, clip, st)
	if a == 0 then
		return IDENT
	end
	if entry.axis == "x" then
		return ANG(a, 0, 0)
	elseif entry.axis == "y" then
		return ANG(0, a, 0)
	end
	return ANG(0, 0, a)
end

return BossAnim
