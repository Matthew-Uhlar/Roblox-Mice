--!strict
-- Phone UI shrink (iteration 11, owner request: "the UI takes too much of the
-- screen on mobile"). Pure maths, no Roblox APIs (Lune-tested,
-- tests/specs/UiIter11.spec.luau). Theme.screen applies it on top of
-- Layout.fitScale:
--
--   * Only phones and small tablets: a touch device without a keyboard
--     (Device.isMobile) whose fitted scale is below Layout.DENSE_SCALE, i.e. a
--     screen that already uses the roomy phone sizes. PCs, laptops (touch or
--     not) and big tablets get factor 1, so their UI is unchanged.
--   * The UIScale shrinks by FACTOR (boxes, panels, the HUD and menus all take
--     less screen; the design root grows by 1 / FACTOR, so every layout that fit
--     before still fits).
--   * Touch targets keep >= Layout.MIN_TOUCH_PX screen px: Layout.touchSize is
--     computed from the shrunk scale, so buttons grow in design px and stay as
--     tappable as before.
--   * The text floor shrinks less (TEXT_FLOOR): floored text renders at 94% of
--     its old minimum (12 -> 11.3 px HUD, 13 -> 12.2 px menus) so labels stay
--     readable and still fit their (shrunk) boxes.

local MobileScale = {}

MobileScale.FACTOR = 0.88
MobileScale.TEXT_FLOOR = 0.94
MobileScale.DENSE_SCALE = 0.75 -- = Layout.DENSE_SCALE (checked by the spec)
MobileScale.MIN_SCALE = 0.3 -- = Layout.MIN_SCALE

-- The shrink factor for a fitted scale on this device (1 = unchanged).
function MobileScale.factor(fitScale: number, mobile: boolean): number
	if not mobile or fitScale >= MobileScale.DENSE_SCALE - 1e-9 then
		return 1
	end
	return MobileScale.FACTOR
end

-- The UIScale to use: the fitted scale, shrunk on phones (never below MIN_SCALE).
function MobileScale.apply(fitScale: number, mobile: boolean): number
	local f = MobileScale.factor(fitScale, mobile)
	if f == 1 then
		return fitScale
	end
	return math.max(fitScale * f, MobileScale.MIN_SCALE)
end

-- The scale to hand Layout.textSize for the text floor. On shrunk screens the
-- floor is computed so floored text renders at TEXT_FLOOR of its usual minimum;
-- elsewhere it is the scale itself.
function MobileScale.textScale(scale: number, shrunk: boolean): number
	if not shrunk then
		return scale
	end
	return scale / MobileScale.TEXT_FLOOR
end

return MobileScale
