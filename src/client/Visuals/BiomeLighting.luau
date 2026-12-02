--!strict
-- BiomeLighting (iteration 10, team Mesh, client): applies the per-biome
-- Lighting / Atmosphere / ColorCorrection preset (Shared.Config.BiomeLighting)
-- for the current map, locally, under the player's graphics settings.
--
--   BiomeLighting.init(lowSpec)    FxController.init calls it once
--   BiomeLighting.apply()          re-apply now (mood or settings changed)
--   BiomeLighting.current() -> string?   the biome last applied
--
-- The server's LightingService sets the map mood and the Lighting attribute
-- "Mood" (map id or "lobby"); this module follows that attribute and the State
-- "gfx" settings (Effects, Decor) and writes the client's grade on top: the
-- server's TrunkfallAtmosphere / TrunkfallGrade instances (created locally when
-- missing), Lighting brightness / exposure / ambients / colour shift and
-- GlobalShadows. Local writes never replicate; a server re-apply is followed by
-- a new Mood, or by a run phase change (a new stage re-applies the same mood),
-- so the client re-grades a moment later. Tweens over
-- Config.TWEEN s on full settings, instant on low ones and in the headless
-- emulator (game attribute TrunkfallHeadless).

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BiomeLighting = {}

BiomeLighting.SETTLE = 0.25 -- s after a Mood change before re-grading (server writes land first)

local Config: any = nil
local function config(): any
	if Config == nil then
		local ok, mod = pcall(function()
			local shared = ReplicatedStorage:FindFirstChild("Shared")
			local cfg = shared and shared:FindFirstChild("Config")
			local inst = cfg and cfg:FindFirstChild("BiomeLighting")
			return if inst and inst:IsA("ModuleScript") then require(inst) :: any else nil
		end)
		Config = if ok and type(mod) == "table" then mod else false
	end
	return Config or nil
end

local StateMod: any = nil
local function state(): any
	if StateMod == nil then
		local ok, st = pcall(function()
			local controllers = script.Parent.Parent and script.Parent.Parent:FindFirstChild("Controllers")
			local inst = controllers and controllers:FindFirstChild("State")
			return if inst and inst:IsA("ModuleScript") then require(inst) :: any else nil
		end)
		StateMod = if ok and type(st) == "table" then st else false
	end
	return StateMod or nil
end

local lowSpec = false
local started = false
local applied: string? = nil
local lastSig = ""
local seq = 0
local tweens: { any } = {}

local function rgb(t: { number }): Color3
	return Color3.fromRGB(t[1] or 255, t[2] or 255, t[3] or 255)
end

local function headless(): boolean
	local ok, v = pcall(function()
		return game:GetAttribute("TrunkfallHeadless")
	end)
	return ok and v == true
end

local function ensure(className: string, name: string): Instance
	local inst = Lighting:FindFirstChild(name)
	if inst and inst.ClassName == className then
		return inst
	end
	inst = Instance.new(className)
	inst.Name = name
	inst.Parent = Lighting
	return inst
end

local function gfx(): (string, string)
	local st = state()
	if st and type(st.gfx) == "function" then
		local ok, g = pcall(st.gfx)
		if ok and type(g) == "table" then
			return tostring(g.fx or "full"), tostring(g.decor or "full")
		end
	end
	return "full", "full"
end

local function set(inst: Instance, props: { [string]: any }, time: number)
	if time > 0 then
		local ok = pcall(function()
			local TweenService = game:GetService("TweenService")
			local tw = TweenService:Create(inst, TweenInfo.new(time, Enum.EasingStyle.Sine), props)
			table.insert(tweens, tw)
			tw:Play()
		end)
		if ok then
			return
		end
	end
	for k, v in props do
		pcall(function()
			(inst :: any)[k] = v
		end)
	end
end

function BiomeLighting.current(): string?
	return applied
end

-- `onlyIfChanged`: skip when the mood and settings are what was applied last.
function BiomeLighting.apply(onlyIfChanged: boolean?)
	local cfg = config()
	if not cfg then
		return
	end
	local mood0 = Lighting:GetAttribute("Mood")
	local fx0, decor0 = gfx()
	local sig = tostring(mood0) .. "|" .. fx0 .. "|" .. decor0
	if onlyIfChanged and sig == lastSig then
		return
	end
	lastSig = sig
	for _, tw in tweens do
		pcall(function()
			tw:Cancel()
		end)
	end
	table.clear(tweens)
	local id = if type(mood0) == "string" then mood0 else nil
	local r = cfg.resolve(cfg.get(id), fx0, lowSpec or decor0 == "low")
	local time = if headless() then 0 else r.tween
	set(Lighting, {
		Brightness = r.brightness,
		ExposureCompensation = r.exposure,
		Ambient = rgb(r.ambient),
		OutdoorAmbient = rgb(r.outdoor),
		ColorShift_Top = rgb(r.shiftTop),
	}, time)
	Lighting.GlobalShadows = r.shadows
	set(ensure("Atmosphere", "TrunkfallAtmosphere"), {
		Density = r.density,
		Offset = r.offset,
		Haze = r.haze,
		Glare = r.glare,
		Color = rgb(r.atmosphereColor),
		Decay = rgb(r.decay),
	}, time)
	local cc = ensure("ColorCorrectionEffect", "TrunkfallGrade") :: ColorCorrectionEffect
	cc.Enabled = true
	set(cc, {
		Brightness = r.ccBrightness,
		Contrast = r.contrast,
		Saturation = r.saturation,
		TintColor = rgb(r.tint),
	}, time)
	applied = if id and cfg.PRESETS[id] then id else cfg.DEFAULT
end

local pendingForce = false
local function later(onlyIfChanged: boolean?)
	seq += 1
	local my = seq
	pendingForce = pendingForce or not onlyIfChanged
	task.delay(BiomeLighting.SETTLE, function()
		if my == seq then
			local force = pendingForce
			pendingForce = false
			local ok, err = pcall(BiomeLighting.apply, not force)
			if not ok then
				warn("[Trunkfall] BiomeLighting: " .. tostring(err))
			end
		end
	end)
end

function BiomeLighting.init(low: boolean?)
	if started then
		return
	end
	started = true
	lowSpec = low == true
	Lighting:GetAttributeChangedSignal("Mood"):Connect(function()
		later(false)
	end)
	local st = state()
	if st and type(st.subscribe) == "function" then
		-- (the first call applies the current mood)
		st.subscribe("gfx", function()
			later(true)
		end, true)
		local lastPhase: any = nil
		st.subscribe("run", function(run)
			local phase = if type(run) == "table" then run.phase else nil
			if phase ~= lastPhase then
				lastPhase = phase
				later(false)
			end
		end)
	else
		later(false)
	end
end

return BiomeLighting
