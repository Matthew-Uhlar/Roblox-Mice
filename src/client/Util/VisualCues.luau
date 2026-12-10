--!strict
-- VisualCues (iteration 11, visuals only): pure maths for the objective arrow
-- and the Melt wall warnings. No Roblox APIs (Lune-tested, VisualIter11.spec).
--
--   pulse(t, amp?, hz?)                 UIScale factor 1 ± amp (gentle breathing)
--   bob(t, px?, hz?)                    px offset 0..px (arrow nudges toward the goal)
--   ringRadius(vw, vh, base)            arrow orbit radius in design px: clear of the
--                                       hero, inside the screen
--   arrowLabel(label, dist)             "Champion · 84m"
--   edgePin(sx, sy, behind, w, h, margin?, safeTop?, safeBottom?)
--                                       -> (x, y, angleDeg, onScreen)
--                                          off screen: clamped to the edge, angle
--                                          points at the target (0 = right, 90 = down);
--                                          on screen: the point itself, angle 90
--   stormDanger(dist, radius, band?)    0 (safe) .. 1 (outside): ramps up inside
--                                       the last `band` studs before the wall
--   stormWarnText(level, outside)       the warning line, nil when safe
--   scroll(t, speed, period)            wrapped offset 0..period (rising streaks)
--   dashCount(radius, low)              dashes in the next-circle ground ring

local Minimap = require("./Minimap")

local VisualCues = {}

VisualCues.PULSE_AMP = 0.08
VisualCues.PULSE_HZ = 1.1
VisualCues.BOB_PX = 10
VisualCues.BOB_HZ = 1.4
VisualCues.EDGE_MARGIN = 48
VisualCues.STORM_BAND = 14 -- studs inside the wall where the warning starts
VisualCues.NEAR_LEVEL = 0.25 -- danger level where the "wall is close" text shows
VisualCues.DASHES = 32
VisualCues.DASHES_LOW = 16

local TAU = math.pi * 2

local function finite(v: number, d: number): number
	if v ~= v or v == math.huge or v == -math.huge then
		return d
	end
	return v
end

function VisualCues.pulse(t: number, amp: number?, hz: number?): number
	local a = amp or VisualCues.PULSE_AMP
	return 1 + a * math.sin(finite(t, 0) * TAU * (hz or VisualCues.PULSE_HZ))
end

function VisualCues.bob(t: number, px: number?, hz: number?): number
	local p = px or VisualCues.BOB_PX
	return p * (0.5 + 0.5 * math.sin(finite(t, 0) * TAU * (hz or VisualCues.BOB_HZ)))
end

-- The orbit sits outside the hero (base, from UiSizes) but grows on big screens
-- and never leaves the screen: at most 38% of the short side.
function VisualCues.ringRadius(vw: number, vh: number, base: number): number
	local short = math.max(1, math.min(finite(vw, 0), finite(vh, 0)))
	local want = math.max(base + 30, short * 0.26)
	return math.floor(math.min(want, math.max(base, short * 0.38)))
end

function VisualCues.arrowLabel(label: string, dist: number): string
	return string.format("%s · %dm", label, math.max(0, math.floor(finite(dist, 0) + 0.5)))
end

function VisualCues.edgePin(
	sx: number,
	sy: number,
	behind: boolean,
	w: number,
	h: number,
	margin: number?,
	safeTop: number?,
	safeBottom: number?
): (number, number, number, boolean)
	local m = margin or VisualCues.EDGE_MARGIN
	local top, bottom = m + (safeTop or 0), h - m - (safeBottom or 0)
	if bottom < top then
		top, bottom = h / 2, h / 2
	end
	local onScreen = not behind and sx >= m and sx <= w - m and sy >= top and sy <= bottom
	if onScreen then
		return sx, sy, 90, true
	end
	-- off the safe area (or behind the camera): project onto the edge
	local x, y, ang = Minimap.edgeArrow(sx, sy, behind, w, h, m)
	if x == nil or y == nil or ang == nil then
		-- inside the margin box but under a HUD bar: push straight to the band
		x, y = sx, sy
		ang = if sy < top then -90 else 90
	end
	return math.clamp(x :: number, m, math.max(m, w - m)),
		math.clamp(y :: number, top, bottom),
		ang :: number,
		false
end

function VisualCues.stormDanger(dist: number, radius: number, band: number?): number
	local b = math.max(1e-3, band or VisualCues.STORM_BAND)
	local gap = finite(radius, 0) - finite(dist, 0) -- studs left before the wall
	if gap <= 0 then
		return 1
	elseif gap >= b then
		return 0
	end
	return 0.6 * (1 - gap / b)
end

function VisualCues.stormWarnText(level: number, outside: boolean): string?
	if outside then
		return "⚠ OUTSIDE THE MELT! Get inside the circle"
	elseif level >= VisualCues.NEAR_LEVEL then
		return "⚠ The Melt wall is close! Move inward"
	end
	return nil
end

function VisualCues.scroll(t: number, speed: number, period: number): number
	if period <= 0 then
		return 0
	end
	return (finite(t, 0) * speed) % period
end

function VisualCues.dashCount(radius: number, low: boolean): number
	local cap = if low then VisualCues.DASHES_LOW else VisualCues.DASHES
	-- one dash per ~9 studs of circumference, at least 8
	return math.clamp(math.floor(TAU * math.max(0, finite(radius, 0)) / 9), 8, cap)
end

return VisualCues
