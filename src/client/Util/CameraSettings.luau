--!strict
-- Camera angle and distance settings (iteration 11, owner request). Pure maths,
-- no Roblox APIs (Lune-tested, tests/specs/UiIter11.spec.luau).
--
--   Camera angle    "camPitch": the top-down camera's pitch in degrees,
--                   40..70 in 5° steps, default 55 (the fixed pitch before).
--   Camera distance "camDist": percent of the device's base zoom (60 studs on
--                   PC, 66 on phones), 70..140 in 10% steps, default 100.
--
-- Values are strings (profile.settings string keys, Data/Settings.STRING_KEYS):
-- the default is stored as nil, so no profile migration. A local pick (State
-- "camPick") wins over the saved value. Scroll / pinch / stick zoom still move
-- the zoom freely inside the same clamp (MIN_ZOOM..MAX_ZOOM); a new distance
-- pick resets the zoom to it.

local CameraSettings = {}

CameraSettings.PITCH = { "40", "45", "50", "55", "60", "65", "70" }
CameraSettings.DIST = { "70", "80", "90", "100", "110", "120", "130", "140" }
CameraSettings.DEFAULT_PITCH = "55"
CameraSettings.DEFAULT_DIST = "100"

CameraSettings.MIN_ZOOM = 34
CameraSettings.MAX_ZOOM = 118
CameraSettings.BASE_ZOOM_PC = 60
CameraSettings.BASE_ZOOM_MOBILE = 66

export type Cam = { camPitch: string, camDist: string }

local function pick(list: { string }, v: any, default: string): string
	local s = if type(v) == "number" then tostring(math.floor(v + 0.5)) else v
	if type(s) == "string" and table.find(list, s) then
		return s
	end
	return default
end

function CameraSettings.pitch(v: any): string
	return pick(CameraSettings.PITCH, v, CameraSettings.DEFAULT_PITCH)
end

function CameraSettings.dist(v: any): string
	return pick(CameraSettings.DIST, v, CameraSettings.DEFAULT_DIST)
end

-- Sanitises one key's value ("camPitch" | "camDist"); nil for an unknown key.
function CameraSettings.sanitize(key: string, v: any): string?
	if key == "camPitch" then
		return CameraSettings.pitch(v)
	elseif key == "camDist" then
		return CameraSettings.dist(v)
	end
	return nil
end

function CameraSettings.list(key: string): { string }?
	if key == "camPitch" then
		return CameraSettings.PITCH
	elseif key == "camDist" then
		return CameraSettings.DIST
	end
	return nil
end

-- The next value one step `dir` (+1 / -1) from `cur`, clamped to the ends.
function CameraSettings.step(key: string, cur: any, dir: number): string
	local list = CameraSettings.list(key) or {}
	local v = CameraSettings.sanitize(key, cur) or ""
	local i = table.find(list, v) or 1
	local j = math.clamp(i + (if dir > 0 then 1 elseif dir < 0 then -1 else 0), 1, math.max(#list, 1))
	return list[j] or v
end

-- Whether `cur` can step in `dir` (greys out the − / + buttons at the ends).
function CameraSettings.canStep(key: string, cur: any, dir: number): boolean
	return CameraSettings.step(key, cur, dir) ~= CameraSettings.sanitize(key, cur)
end

function CameraSettings.isDefault(key: string, v: any): boolean
	if key == "camPitch" then
		return CameraSettings.pitch(v) == CameraSettings.DEFAULT_PITCH
	end
	return CameraSettings.dist(v) == CameraSettings.DEFAULT_DIST
end

-- Effective settings: the local pick wins, then profile.settings, then defaults.
function CameraSettings.fromProfile(profile: any, localPick: any): Cam
	local s = if type(profile) == "table" and type(profile.settings) == "table" then profile.settings else {}
	local p = if type(localPick) == "table" then localPick else {}
	return {
		camPitch = CameraSettings.pitch(if p.camPitch ~= nil then p.camPitch else s.camPitch),
		camDist = CameraSettings.dist(if p.camDist ~= nil then p.camDist else s.camDist),
	}
end

-- The one zoom clamp (setting, scroll wheel, pinch, gamepad stick clicks).
function CameraSettings.clampZoom(z: number): number
	if z ~= z then
		return CameraSettings.BASE_ZOOM_PC
	end
	return math.clamp(z, CameraSettings.MIN_ZOOM, CameraSettings.MAX_ZOOM)
end

-- Pitch in radians for a setting value (default: exactly math.rad(55)).
function CameraSettings.pitchRad(v: any): number
	return math.rad(tonumber(CameraSettings.pitch(v)) :: number)
end

-- Zoom (studs) for a distance value on this device (default: exactly 60 / 66).
function CameraSettings.zoomFor(v: any, mobile: boolean): number
	local base = if mobile then CameraSettings.BASE_ZOOM_MOBILE else CameraSettings.BASE_ZOOM_PC
	local pct = tonumber(CameraSettings.dist(v)) :: number
	if pct == 100 then
		return base
	end
	return CameraSettings.clampZoom(base * pct / 100)
end

-- Short value text for the stepper ("55°", "100%"); phones have little room.
function CameraSettings.label(key: string, v: any): string
	if key == "camPitch" then
		return CameraSettings.pitch(v) .. "°"
	end
	return CameraSettings.dist(v) .. "%"
end

return CameraSettings
