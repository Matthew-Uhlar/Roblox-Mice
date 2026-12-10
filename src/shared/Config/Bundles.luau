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
Bundles.ELITE_CHANCE = 0.01 -- per elite mouse killed by a hero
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
		delta = { add = { rindMult = 0.2 }, mul = { xpMult = 0.92 } },
		upside = "+20% rinds",
		downside = "-8% XP",
	},
	whey_flask = {
		id = "whey_flask",
		name = "Whey Flask",
		icon = "🍶",
		delta = { add = { rindMult = -0.08 }, mul = { wheyMult = 1.25 } },
		upside = "+25% whey",
		downside = "-8% rinds",
	},
	crumb_almanac = {
		id = "crumb_almanac",
		name = "Crumb Almanac",
		icon = "📒",
		delta = { mul = { xpMult = 1.15, wheyMult = 0.9 } },
		upside = "+15% XP",
		downside = "-10% whey",
	},
	peddler_pack = {
		id = "peddler_pack",
		name = "Peddler's Pack",
		icon = "🎒",
		delta = { add = { rindMult = 0.1 }, mul = { wheyMult = 1.1, pickupRadius = 0.9 } },
		upside = "+10% rinds, +10% whey",
		downside = "-10% pickup range",
	},
	lucky_rind = {
		id = "lucky_rind",
		name = "Lucky Rind",
		icon = "🍀",
		delta = { add = { rindMult = 0.12, regen = -0.2 }, mul = { xpMult = 1.08 } },
		upside = "+12% rinds, +8% XP",
		downside = "-0.2 HP/s regen",
	},
} :: { [string]: BundleDef })

function Bundles.get(id: any): BundleDef?
	return if type(id) == "string" then Bundles.DEFS[id] else nil
end

-- "+20% rinds, but -8% XP"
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
