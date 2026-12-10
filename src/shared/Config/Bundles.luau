--!strict
-- Iteration 11 (team Gameplay, docs/iter/11/PLAN.md §B): bundle pickups. Pure data.
--
-- A rare drop from elite mice and champions (World._killEnemy rolls it for the killer):
-- a run-long economy / XP boost with one small downside. At most MAX_HELD per hero;
-- kept on death, reset each run (Run/RunWallet.bundles). The deltas join the hero's
-- run layer (RunWallet.deltas -> World.setRunMods). Never sold, never for Robux.

local Types = require("../Types")

type StatDelta = Types.StatDelta

local Bundles = {}

Bundles.MAX_HELD = 3
Bundles.ELITE_CHANCE = 0.02 -- per elite mouse killed by a hero
Bundles.CHAMPION_CHANCE = 0.2 -- per champion killed by a hero (not minibosses / escorts)

export type BundleDef = {
	id: string,
	name: string,
	icon: string,
	delta: StatDelta,
	upside: string,
	downside: string,
}

Bundles.ORDER = { "rind_satchel", "whey_flask", "crumb_almanac", "peddler_pack", "lucky_rind" }
Bundles.DEFS = table.freeze({
	rind_satchel = {
		id = "rind_satchel",
		name = "Rind Satchel",
		icon = "👜",
		delta = { add = { rindMult = 0.2 }, mul = { pickupRadius = 0.85 } },
		upside = "+20% rinds",
		downside = "-15% pickup range",
	},
	whey_flask = {
		id = "whey_flask",
		name = "Whey Flask",
		icon = "🍶",
		delta = { mul = { wheyMult = 1.25, moveSpeed = 0.97 } },
		upside = "+25% whey",
		downside = "-3% move speed",
	},
	crumb_almanac = {
		id = "crumb_almanac",
		name = "Crumb Almanac",
		icon = "📒",
		delta = { mul = { xpMult = 1.15, maxHp = 0.96 } },
		upside = "+15% XP",
		downside = "-4% max HP",
	},
	peddler_pack = {
		id = "peddler_pack",
		name = "Peddler's Pack",
		icon = "🎒",
		delta = { add = { rindMult = 0.1 }, mul = { wheyMult = 1.1, cooldownMult = 1.04 } },
		upside = "+10% rinds, +10% whey",
		downside = "+4% ability cooldowns",
	},
	lucky_rind = {
		id = "lucky_rind",
		name = "Lucky Rind",
		icon = "🍀",
		delta = { add = { rindMult = 0.12 }, mul = { xpMult = 1.08, attackSpeedMult = 0.97 } },
		upside = "+12% rinds, +8% XP",
		downside = "-3% attack speed",
	},
} :: { [string]: BundleDef })

function Bundles.get(id: any): BundleDef?
	return if type(id) == "string" then Bundles.DEFS[id] else nil
end

-- "+20% rinds, but -15% pickup range"
function Bundles.text(id: any): string
	local d = Bundles.get(id)
	return if d then d.upside .. ", but " .. d.downside else ""
end

-- One bundle id from a [0, 1) roll (deterministic for the caller's Rng).
function Bundles.pick(u: number): string
	local n = #Bundles.ORDER
	local i = math.clamp(math.floor((if u == u then u else 0) * n) + 1, 1, n)
	return Bundles.ORDER[i]
end

return Bundles
