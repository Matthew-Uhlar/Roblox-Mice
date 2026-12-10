-- Iteration 11 client UI maths (owner requests): camera angle / distance
-- settings (Util/CameraSettings, Data/Settings keys), the phone UI shrink
-- (Util/MobileScale on top of Layout.fitScale) and the corner toast stack
-- (UiSizes.toast / toastSpot, ToastQueue.lifetime / caption).
local T = require("../lib/Test")
local CameraSettings = require("../../src/client/Util/CameraSettings")
local MobileScale = require("../../src/client/Util/MobileScale")
local Layout = require("../../src/client/Util/Layout")
local UiSizes = require("../../src/client/Util/UiSizes")
local ToastQueue = require("../../src/client/Util/ToastQueue")
local Settings = require("../../src/shared/Data/Settings")
local ProfileSchema = require("../../src/shared/Data/ProfileSchema")

local TOPBAR = 58
local VIEWPORTS = {
	{ name = "iPhone SE 667x375", w = 667, h = 375 - TOPBAR, mobile = true },
	{ name = "Android 740x360", w = 740, h = 360 - TOPBAR, mobile = true },
	{ name = "Phone 844x390", w = 844, h = 390 - TOPBAR, mobile = true },
	{ name = "iPad 1024x768", w = 1024, h = 768 - TOPBAR, mobile = true },
	{ name = "iPad Pro 1366x1024", w = 1366, h = 1024 - TOPBAR, mobile = true },
	{ name = "Laptop 1366x768", w = 1366, h = 768 - TOPBAR, mobile = false },
	{ name = "PC 1920x1080", w = 1920, h = 1080 - TOPBAR, mobile = false },
	{ name = "PC 2560x1440", w = 2560, h = 1440 - TOPBAR, mobile = false },
	{ name = "Small PC window 1100x620", w = 1100, h = 620, mobile = false },
}

T.describe("CameraSettings (camera angle / distance)", function()
	T.it("defaults are exactly today's camera: 55° pitch, 60 / 66 studs", function()
		T.eq(CameraSettings.pitchRad(CameraSettings.DEFAULT_PITCH), math.rad(55))
		T.eq(CameraSettings.pitchRad(nil), math.rad(55))
		T.eq(CameraSettings.zoomFor(nil, false), 60)
		T.eq(CameraSettings.zoomFor(nil, true), 66)
		T.eq(CameraSettings.zoomFor("100", true), 66)
		local cs = CameraSettings.fromProfile(nil, nil)
		T.eq(cs.camPitch, "55")
		T.eq(cs.camDist, "100")
		T.eq(CameraSettings.MIN_ZOOM, 34)
		T.eq(CameraSettings.MAX_ZOOM, 118)
	end)
	T.it("ranges are clamped: pitch 40-70°, distance 70-140%, zoom inside the clamp", function()
		T.eq(CameraSettings.pitch("90"), "55", "unknown -> default")
		T.eq(CameraSettings.pitch(60), "60", "numbers accepted")
		T.eq(CameraSettings.dist("bogus"), "100")
		T.eq(CameraSettings.step("camPitch", "70", 1), "70", "top end holds")
		T.eq(CameraSettings.step("camPitch", "40", -1), "40", "bottom end holds")
		T.eq(CameraSettings.step("camPitch", "55", 1), "60")
		T.eq(CameraSettings.step("camDist", "100", -1), "90")
		T.falsy(CameraSettings.canStep("camDist", "140", 1))
		T.truthy(CameraSettings.canStep("camDist", "140", -1))
		for _, v in CameraSettings.PITCH do
			local r = CameraSettings.pitchRad(v)
			T.truthy(r >= math.rad(40) - 1e-9 and r <= math.rad(70) + 1e-9, v)
		end
		for _, v in CameraSettings.DIST do
			for _, mobile in { false, true } do
				local z = CameraSettings.zoomFor(v, mobile)
				T.truthy(z >= CameraSettings.MIN_ZOOM and z <= CameraSettings.MAX_ZOOM, v)
			end
		end
		T.eq(CameraSettings.clampZoom(5), 34, "scroll / pinch share the clamp")
		T.eq(CameraSettings.clampZoom(500), 118)
		T.eq(CameraSettings.clampZoom(0 / 0), 60)
	end)
	T.it("a local pick wins over the saved profile value", function()
		local p = { settings = { camPitch = "45", camDist = "120" } }
		T.deepEq(CameraSettings.fromProfile(p, nil), { camPitch = "45", camDist = "120" })
		T.deepEq(CameraSettings.fromProfile(p, { camPitch = "65" }), { camPitch = "65", camDist = "120" })
		T.deepEq(
			CameraSettings.fromProfile({ settings = { camPitch = "x" } }, {}),
			{ camPitch = "55", camDist = "100" }
		)
		T.eq(CameraSettings.label("camPitch", "55"), "55°")
		T.truthy(CameraSettings.isDefault("camPitch", nil))
		T.falsy(CameraSettings.isDefault("camDist", "120"))
		T.eq(CameraSettings.label("camDist", "120"), "120%")
	end)
	T.it("saved through the existing settings table (Data/Settings), no migration", function()
		T.deepEq(table.clone(Settings.STRING_KEYS.camPitch), CameraSettings.PITCH)
		T.deepEq(table.clone(Settings.STRING_KEYS.camDist), CameraSettings.DIST)
		T.eq(Settings.DEFAULTS.camPitch, CameraSettings.DEFAULT_PITCH)
		T.eq(Settings.DEFAULTS.camDist, CameraSettings.DEFAULT_DIST)
		T.truthy(table.find(Settings.KEYS, "camPitch"))
		T.truthy(table.find(Settings.KEYS, "camDist"))
		local ok, v = Settings.validate("camPitch", "55")
		T.eq(ok, true)
		T.eq(v, nil, "default stored as nil")
		T.eq(select(2, Settings.validate("camDist", "130")), "130")
		T.eq((Settings.validate("camDist", "999")), false)
		T.eq((Settings.validate("camPitch", 60)), false, "strings only")
		local p = ProfileSchema.migrate({ settings = { camPitch = "65", camDist = "80" } })
		T.eq(p.settings.camPitch, "65")
		T.eq(p.settings.camDist, "80")
		T.deepEq(CameraSettings.fromProfile(p, nil), { camPitch = "65", camDist = "80" })
	end)
end)

T.describe("MobileScale (phone UI shrink)", function()
	T.it("matches Layout's constants", function()
		T.eq(MobileScale.DENSE_SCALE, Layout.DENSE_SCALE)
		T.eq(MobileScale.MIN_SCALE, Layout.MIN_SCALE)
	end)
	T.it("PCs, laptops and big tablets are byte-for-byte unchanged", function()
		for _, v in VIEWPORTS do
			local fit = Layout.fitScale(v.w, v.h)
			if not v.mobile then
				T.eq(MobileScale.apply(fit, false), fit, v.name)
				T.eq(MobileScale.factor(fit, false), 1, v.name)
				T.eq(MobileScale.textScale(fit, false), fit, v.name)
			elseif Layout.dense(fit) then
				T.eq(MobileScale.apply(fit, true), fit, v.name .. " (dense tablet)")
			end
		end
	end)
	T.it("phones shrink ~12%, stay non-dense, keep 48 px touch targets and readable text", function()
		local shrunkAny = false
		for _, v in VIEWPORTS do
			local fit = Layout.fitScale(v.w, v.h)
			if not v.mobile or Layout.dense(fit) then
				continue
			end
			shrunkAny = true
			local s = MobileScale.apply(fit, true)
			T.near(s / fit, MobileScale.FACTOR, 1e-9, v.name)
			T.falsy(Layout.dense(s), v.name .. " keeps the phone sizes")
			local touch = Layout.touchSize(s, true)
			T.truthy(touch * s >= Layout.MIN_TOUCH_PX - 1e-6, v.name .. " touch target " .. touch * s)
			T.truthy(Layout.slimSize(s, true) * s >= 44, v.name .. " slim target")
			local ts = MobileScale.textScale(s, true)
			local px = Layout.textSize(12, ts, true) * s
			T.truthy(px >= 11, string.format("%s floored HUD text %.1f px", v.name, px))
			local menuPx = Layout.textSize(12, ts, true, true) * s
			T.truthy(
				menuPx >= 11,
				string.format("%s floored menu text (growth cap may bind) %.1f px", v.name, menuPx)
			)
			-- the compact design area still fits the (bigger) root
			T.truthy(v.w / s >= Layout.COMPACT_W and v.h / s >= Layout.COMPACT_H, v.name .. " root")
			print(string.format("  %s: scale %.3f -> %.3f, touch %d design", v.name, fit, s, touch))
		end
		T.truthy(shrunkAny)
	end)
	T.it("phone popups still hold their floored text at the shrunk scale", function()
		for _, v in VIEWPORTS do
			local fit = Layout.fitScale(v.w, v.h)
			if not v.mobile or Layout.dense(fit) then
				continue
			end
			local s = MobileScale.apply(fit, true)
			local ts = MobileScale.textScale(s, true)
			local touch = Layout.touchSize(s, true)
			local slim = Layout.slimSize(s, true)
			local function fits(name: string, h: number, text: number, lines: number?)
				local px = Layout.textSize(text, ts, true)
				T.truthy(
					px * (lines or 1) <= h + 1.01,
					string.format("%s %s: floored %d x%d in %d", v.name, name, px, lines or 1, h)
				)
			end
			local e = UiSizes.extract(false, touch, slim)
			fits("extract band", e.bandH, e.bandText)
			fits("extract reward", e.rewardH, e.rewardText, 2)
			fits("extract risk", e.riskH, e.riskText)
			local vt = UiSizes.vote(false, touch, slim)
			fits("vote map", vt.mapH, vt.mapText)
			fits("vote line", vt.lineH, vt.lineText)
			local u = UiSizes.upgrade(false)
			fits("upgrade name", u.nameH, u.nameText)
			fits("upgrade desc", u.descH, u.descText, 3)
			local t = UiSizes.toast(false)
			fits("toast", t.lineH, t.text)
		end
	end)
end)

T.describe("Corner toasts", function()
	T.it("smaller toasts, at most 3 on screen", function()
		for _, dense in { true, false } do
			local t = UiSizes.toast(dense)
			T.truthy(t.maxVisible <= 3)
			T.truthy(t.w <= 270)
		end
		T.truthy(UiSizes.toast(true).text <= 13)
	end)
	T.it("in a run they sit top-right, left of the minimap, clear of the header", function()
		for _, v in VIEWPORTS do
			local fit = Layout.fitScale(v.w, v.h)
			local s = MobileScale.apply(fit, v.mobile)
			local dense = Layout.dense(s)
			local touch = Layout.touchSize(s, v.mobile)
			local rootW = v.w / s
			local spot = UiSizes.toastSpot(dense, touch, rootW, false)
			local h = UiSizes.hud(dense, touch)
			local left = rootW - spot.right - spot.w
			local headerRight = (rootW + h.headerW) / 2
			T.truthy(
				left >= headerRight,
				string.format("%s: toast left %d vs header %d", v.name, left, headerRight)
			)
			T.truthy(rootW - spot.right <= rootW - h.margin - h.minimap, v.name .. ": left of the minimap")
			T.eq(spot.top, 10)
			T.truthy(spot.w >= 170, v.name .. " width " .. spot.w)
			-- nowhere near the screen centre: the stack ends above the middle
			local t = UiSizes.toast(dense)
			local stackH = t.maxVisible * (2 * t.lineH + 2 * t.padY + t.gap)
			T.truthy(spot.top + stackH < (v.h / s) / 2, v.name .. " stays in the top half")
		end
	end)
	T.it("in the lobby they sit under the Squads panel", function()
		local spot = UiSizes.toastSpot(true, 52, 1600, true)
		T.eq(spot.right, 14)
		T.truthy(spot.top > UiSizes.LOBBY_PANEL_BOTTOM)
	end)
	T.it("low-priority toasts go quicker; repeats merge as ×n", function()
		local base = 2.4
		T.truthy(ToastQueue.lifetime("info", base) < ToastQueue.lifetime("reward", base))
		T.truthy(ToastQueue.lifetime("critical", base) > ToastQueue.lifetime("reward", base))
		T.near(ToastQueue.lifetime("info", base), 1.68, 1e-9)
		T.near(ToastQueue.lifetime("reward", base, 3), 3.0, 1e-9)
		T.near(ToastQueue.lifetime("reward", base, 50), base + ToastQueue.MERGE_CAP, 1e-9, "capped")
		T.eq(ToastQueue.caption("Cheese found", "info", 1), "🧀 Cheese found")
		T.eq(ToastQueue.caption("⚠ Down!", "critical", 2), "⚠ Down!  ×2")
		local q = ToastQueue.new()
		T.eq(q:push("Gear dropped", "reward"), "queued")
		T.eq(q:push("Gear dropped", "reward"), "merged")
		local e = q:pop(0)
		T.eq(e and e.count, 2)
	end)
	T.it("the HUD header's first row is centred in the top-bar band", function()
		for _, k in { 1, 0.75, 0.45 } do
			local rowH = 30
			local y = UiSizes.topbarHeaderY(TOPBAR, k, rowH, 6)
			-- screen px from the top of the screen: inset + y * scale
			local top = TOPBAR + y * k
			T.near(top, (TOPBAR - rowH * k) / 2, 1e-6)
			T.truthy(top >= 0 and top + rowH * k <= TOPBAR + 1e-6, "inside the band")
		end
		T.eq(UiSizes.topbarHeaderY(0, 1, 30, 6), 6, "no inset: authored Y")
		T.near(TOPBAR + UiSizes.topbarHeaderY(TOPBAR, 1, 80, 6), 0, 1e-6, "too tall: top-aligned")
	end)
end)

T.finish()
