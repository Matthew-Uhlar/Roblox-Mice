-- In-game Guide data (Config/Guide, drawn by UI/GuideUI): every section is complete,
-- ids are unique, referenced classes / currencies exist, and every FACT matches the
-- module that owns the number.
local T = require("../lib/Test")
local fs = require("@lune/fs")
local Guide = require("../../src/shared/Config/Guide")
local Classes = require("../../src/shared/Config/Classes")
local ProfileSchema = require("../../src/shared/Data/ProfileSchema")
local GemsData = require("../../src/shared/Data/Gems")
local RunWallet = require("../../src/shared/Run/RunWallet")
local RunState = require("../../src/shared/Run/RunState")
local MatchState = require("../../src/shared/Run/MatchState")
local World = require("../../src/shared/Combat/World")
local ClassProgress = require("../../src/shared/Data/ClassProgress")
local Settings = require("../../src/shared/Data/Settings")

T.describe("Guide sections", function()
	T.it("has unique ids and a title, icon and body in every section", function()
		T.truthy(#Guide.SECTIONS >= 9, "all nine topics")
		local seen = {}
		for _, s in Guide.SECTIONS do
			T.truthy(type(s.id) == "string" and s.id ~= "", "id")
			T.falsy(seen[s.id], "duplicate id " .. s.id)
			seen[s.id] = true
			T.truthy(type(s.title) == "string" and s.title ~= "", "title of " .. s.id)
			T.truthy(type(s.icon) == "string" and s.icon ~= "", "icon of " .. s.id)
			T.truthy(#s.body > 0, "body of " .. s.id)
			for _, line in s.body do
				T.truthy(type(line) == "string" and #line > 0, "empty line in " .. s.id)
				T.falsy(string.find(line, "%%[ds]"), "unformatted number in " .. s.id)
				T.falsy(string.find(line, "nil", 1, true), "nil in " .. s.id .. ": " .. line)
			end
			T.eq(Guide.get(s.id), s)
		end
		for _, id in
			{
				"goal",
				"controls",
				"herd",
				"abilities",
				"currencies",
				"stalls",
				"bosses",
				"pvp",
				"progression",
			}
		do
			T.truthy(seen[id], "section " .. id)
		end
		T.eq(Guide.get("nope"), nil)
		for _, list in { Guide.TOUCH_CONTROLS, Guide.PAD_CONTROLS } do
			T.truthy(#list > 0)
			for _, line in list do
				T.truthy(#line > 0)
			end
		end
	end)

	T.it("references only real classes and currencies", function()
		local profile = ProfileSchema.default() :: any
		local gems = GemsData.default() :: any
		local wallet = RunWallet.new() :: any
		local stored = {
			cheese = profile.cheese,
			goldenCheese = profile.goldenCheese,
			gems = profile.gems,
			dust = gems.dust,
			rinds = wallet.rinds,
			whey = wallet.whey,
		}
		for id, name in Guide.CURRENCIES do
			T.truthy(stored[id] ~= nil, "currency " .. id .. " is stored somewhere")
			T.truthy(#name > 0)
		end
		for _, s in Guide.SECTIONS do
			local refs = s.refs
			if refs then
				for _, c in refs.classes or {} do
					T.truthy(Classes.get(c), "class " .. c .. " in " .. s.id)
				end
				for _, c in refs.currencies or {} do
					T.truthy(Guide.CURRENCIES[c], "currency " .. c .. " in " .. s.id)
				end
			end
		end
		-- the roster lists every class by name
		local herd = table.concat((Guide.get("herd") :: any).body, "\n")
		for _, id in Classes.ORDER do
			local def = Classes.get(id) :: any
			T.truthy(string.find(herd, def.name, 1, true), "roster lists " .. def.name)
		end
	end)

	T.it("FACTS match the modules that own them", function()
		local F = Guide.FACTS
		local MC = MatchState.CONFIG
		T.eq(F.stages, RunState.CONFIG.STAGES_PER_CYCLE)
		T.eq(F.stages, MC.STAGES)
		T.eq(F.donMult, MC.DON_POT_MULT)
		T.eq(F.braveExtracted, MC.BRAVE_EXTRACTED)
		T.near(1 + F.bravePct / 100, MC.BRAVE_MULT, 1e-9)
		T.near(1 + F.lastHerdPct / 100, MC.LAST_HERD_MULT, 1e-9)
		T.near(F.lootBagPct / 100, MC.LOOT_BAG_FRAC, 1e-9)
		T.eq(F.bountyStreak, MC.BOUNTY_STREAK)
		T.eq(F.bountyCheese, MC.BOUNTY_CHEESE)
		T.near(F.pvpPct / 100, World.PVP_MULT, 1e-9)
		T.eq(F.reviveRange, World.REVIVE_RANGE)
		T.eq(F.reviveTime, World.REVIVE_TIME)
		T.eq(F.dropProtect, World.DROP_PROTECT)
		T.eq(F.classMaxLevel, ClassProgress.MAX_LEVEL)
		-- RunDirector is a server module (needs Roblox): read the constant from source
		local src = fs.readFile("src/server/Services/RunDirector.luau")
		local secs = string.match(src, "RunDirector%.EXTRACT_SECONDS = (%d+)")
		T.eq(tonumber(secs), F.extractSeconds, "RunDirector.EXTRACT_SECONDS")
	end)

	T.it("the fixed keys it names are not remappable defaults", function()
		-- F1 opens the guide only while no action is bound to it (GuideUI checks
		-- the live map); by default nothing is.
		local d = Settings.decodeBinds(nil)
		for action, key in d do
			T.truthy(key ~= "F1", action .. " defaults to F1")
		end
		local text = table.concat((Guide.get("controls") :: any).body, "\n")
		T.truthy(string.find(text, "F1", 1, true), "controls mention F1")
	end)
end)

T.finish()
