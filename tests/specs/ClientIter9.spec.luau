-- Iteration 9 client maths (team Client): Ele-Phantom cloak visibility, the Herd
-- Formation chip / rings and the Cheese Vault heist bar (Util/HerdView), plus
-- the wiring checks (FxController hooks, icon / glyph, emblem, bootstrap).
local fs = require("@lune/fs")
local T = require("../lib/Test")
local HerdView = require("../../src/client/Util/HerdView")
local Formation = require("../../src/shared/Config/Formation")

T.describe("HerdView cloak", function()
	T.it("own squad ghosted, rivals shimmer within 18 studs, hidden beyond", function()
		T.eq(HerdView.cloakStrength(true, 500), HerdView.OWN)
		T.eq(HerdView.cloakStrength(false, 10), HerdView.RIVAL)
		T.eq(HerdView.cloakStrength(false, 18), HerdView.RIVAL)
		T.eq(HerdView.cloakStrength(false, 18.5), 1)
		T.truthy(HerdView.OWN < HerdView.RIVAL)
	end)
	T.it("texts for cloak / end reasons / refusals", function()
		T.eq(HerdView.cloakText("cloak", nil), "Cloaked")
		T.eq(HerdView.cloakText("cloak_end", "revealed"), "Revealed!")
		T.eq(HerdView.cloakText("cloak_end", "recast"), nil)
		T.truthy(string.find(HerdView.cloakText("cloak_refused", "rival") or "", "rival", 1, true))
		T.truthy(HerdView.cloakText("cloak_refused", "???"))
	end)
	T.it("the Mesh helper agrees with the contract when present", function()
		local src = fs.readFile("src/client/Visuals/Cloak.luau")
		T.truthy(string.find(src, "Cloak.REVEAL = 18", 1, true), "Visuals/Cloak reveal range = 18")
	end)
end)

T.describe("HerdView formation", function()
	T.it("lists the active links by name, with descriptions in the tooltip", function()
		local text, lines = HerdView.formationChip({ "shield_wall", "drill" }, 2, false, Formation)
		T.truthy(
			text and string.find(text, "Shield Wall", 1, true) and string.find(text, "Herd Drill", 1, true)
		)
		T.eq(#lines, 3)
		T.eq((HerdView.formationChip({}, 0, false, Formation)), nil)
		T.eq((HerdView.formationChip(nil, 0, false, nil)), nil)
		local b = HerdView.formationChip({}, 2, true, Formation)
		T.truthy(b and string.find(b, "broken", 1, true))
		local u = HerdView.formationChip({ "new_link" }, 1, false, nil)
		T.truthy(u and string.find(u, "new_link", 1, true), "unknown links show their id")
	end)
	T.it("rings only under your squad", function()
		T.eq((HerdView.ringFor({ "crossfire" }, false, true)), true)
		T.eq((HerdView.ringFor({ "crossfire" }, false, false)), false)
		local show, broken = HerdView.ringFor({}, true, true)
		T.eq(show, false)
		T.eq(broken, true)
	end)
end)

T.describe("HerdView heist", function()
	T.it("interpolates between 10% steps, freezes while contested", function()
		T.eq(HerdView.heistProgress(0.2, 0, 1, 20, false), 0.25)
		T.truthy(HerdView.heistProgress(0.2, 0, 10, 20, false) < 0.3, "never past the next step")
		T.eq(HerdView.heistProgress(0.2, 0, 10, 20, true), 0.2)
		T.eq(HerdView.heistProgress(1.4, 0, 1, 20, false), 1)
	end)
	T.it("own squad defends, rivals get the alert", function()
		local t, tone = HerdView.heistLine(true, true, false, 0.5, 20, "Red")
		T.truthy(string.find(t, "Defend the vault!", 1, true) and string.find(t, "10 s", 1, true))
		T.eq(tone, "own")
		t = HerdView.heistLine(true, false, false, 0, 20, "Red")
		T.truthy(string.find(t, "Get in the ring", 1, true))
		local _, tc = HerdView.heistLine(true, true, true, 0.5, 20, "Red")
		T.eq(tc, "contested")
		local r, tr = HerdView.heistLine(false, false, false, 0.5, 20, "Red")
		T.truthy(string.find(r, "Red squad", 1, true))
		T.eq(tr, "rival")
	end)
end)

T.describe("Iteration 9 wiring", function()
	T.it("FxController forwards cloak kinds and formation to SquadFx", function()
		local fx = fs.readFile("src/client/Controllers/FxController.luau")
		T.truthy(string.find(fx, "\n\tformation = function(ev)", 1, true))
		T.truthy(string.find(fx, "not V4.CLOAK[kind]", 1, true), "no disc at 0,0 for cloak kinds")
		T.truthy(
			string.find(fx, 'm:GetAttribute("Cloaked") ~= true', 1, true),
			"no outline on cloaked rivals"
		)
		T.truthy(
			string.find(
				fs.readFile("src/client/Controllers/SquadFx.luau"),
				'GetAttribute("Cloaked")',
				1,
				true
			)
		)
	end)
	T.it("icon, phone glyph, emblem and HUD bootstrap", function()
		T.truthy(string.find(fs.readFile("src/client/UI/Icons.luau"), '\tcloak = "ghost"', 1, true))
		T.truthy(string.find(fs.readFile("src/client/UI/Icons.luau"), "BUILD.ghost = function", 1, true))
		T.truthy(
			string.find(fs.readFile("src/client/Controllers/InputController.luau"), "\tcloak = ", 1, true)
		)
		T.truthy(fs.isFile("assets/ui/ui_class_ele_phantom.png"))
		T.truthy(string.find(fs.readFile("assets/models/manifest.json"), '"ui_class_ele_phantom"', 1, true))
		T.truthy(string.find(fs.readFile("src/client/UI/SkinSlices.luau"), '"ui_class_ele_phantom"', 1, true))
		T.truthy(string.find(fs.readFile("src/client/Main.client.luau"), '"HerdHudUI"', 1, true))
		local hudSizes = fs.readFile("src/client/Util/UiSizes.luau")
		for v in
			string.gmatch(string.match(hudSizes, "function UiSizes.herd(.-)\nend") or "", "[%a]+Text = (%d+)")
		do
			T.truthy(tonumber(v) >= 13, "herd HUD text >= 13 px")
		end
	end)
end)

return T.finish()
