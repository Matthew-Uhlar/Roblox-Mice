--!strict
-- In-game Guide (owner request 2026-12: "a guide players can open to understand the
-- game, as a tab in the game"). Pure data, loads in Lune; UI/GuideUI draws it.
--
-- Every number in the text comes from the Config / Run module that owns it, or from
-- Guide.FACTS when the owner is a server or World module the client should not load
-- (GuideData.spec checks each FACT against its source). The class roster is built
-- from Config/Classes, so a new class shows up here by itself.
--
-- A section: { id, icon, title, body = {lines}, refs = {classes?, currencies?} }.
-- A line starting with "• " is a bullet. The "controls" section's body is the part
-- that does not change; GuideUI adds the live keybinds (Util/Keybinds), or the touch /
-- gamepad lines (Guide.TOUCH_CONTROLS / Guide.PAD_CONTROLS) on those devices.

local Classes = require("./Classes")
local RunShop = require("./RunShop")
local Pass = require("./Pass")
local Ascension = require("./Ascension")
local Gems = require("./Gems")
local Formation = require("./Formation")
local Squads = require("../Util/Squads")
local Waves = require("../Run/Waves")

local Guide = {}

export type Section = {
	id: string,
	icon: string,
	title: string,
	body: { string },
	refs: { classes: { string }?, currencies: { string }? }?,
}

-- Numbers owned by modules the client does not load (checked by GuideData.spec).
Guide.FACTS = table.freeze({
	stages = 4, -- RunState.CONFIG.STAGES_PER_CYCLE
	extractSeconds = 20, -- RunDirector.EXTRACT_SECONDS
	donMult = 2, -- MatchState.CONFIG.DON_POT_MULT
	braveExtracted = 2, -- MatchState.CONFIG.BRAVE_EXTRACTED
	bravePct = 25, -- MatchState.CONFIG.BRAVE_MULT (x1.25)
	lastHerdPct = 50, -- MatchState.CONFIG.LAST_HERD_MULT (x1.5)
	lootBagPct = 30, -- MatchState.CONFIG.LOOT_BAG_FRAC
	bountyStreak = 3, -- MatchState.CONFIG.BOUNTY_STREAK
	bountyCheese = 100, -- MatchState.CONFIG.BOUNTY_CHEESE
	pvpPct = 35, -- World.PVP_MULT
	reviveRange = 8, -- World.REVIVE_RANGE
	reviveTime = 3, -- World.REVIVE_TIME
	dropProtect = 9, -- World.DROP_PROTECT
	classMaxLevel = 30, -- Data/ClassProgress.MAX_LEVEL
})

local F = Guide.FACTS

-- Currency ids the Guide may reference; GuideData.spec ties each one to the field
-- that stores it (profile, gem state or run wallet).
Guide.CURRENCIES = table.freeze({
	cheese = "🧀 Cheese",
	goldenCheese = "✨ Golden Cheese",
	rinds = "🔶 Rinds",
	whey = "🥛 Whey",
	gems = "💎 Cheese Gems",
	dust = "Crumb Dust",
})

local function classLines(): { string }
	local free, paid = {}, {}
	for _, id in Classes.ORDER do
		local def = Classes.get(id)
		if def then
			local line = string.format("%s (%s)", def.name, def.role)
			table.insert(if Classes.isFree(id) then free else paid, line)
		end
	end
	return {
		"• Free from the start: " .. table.concat(free, ", ") .. ".",
		"• Unlock with cheese in the 🛒 Shop (or for free with enough lifetime stomps): "
			.. table.concat(paid, ", ")
			.. ".",
	}
end

local function join(a: { string }, b: { string }): { string }
	local out = table.clone(a)
	for _, s in b do
		table.insert(out, s)
	end
	return out
end

local ultimateRinds = RunShop.ULTIMATE_COST.rinds
local ultimateWhey = RunShop.ULTIMATE_COST.whey
local swapBack = RunShop.SWAP_RATE * RunShop.SWAP_BACK_RATE

Guide.SECTIONS = table.freeze({
	{
		id = "goal",
		icon = "🎯",
		title = "The goal",
		body = {
			string.format(
				"You are an elephant hero. Up to %d squads of %d share one map, fighting mouse hordes and each other. Empty seats fill with 🤖 bots, so you can always play.",
				Squads.MAX,
				Squads.SIZE
			),
			string.format(
				"A run is %d stages. Each stage has %d horde waves, then a boss wave.",
				F.stages,
				Waves.HORDE_WAVES
			),
			"• The Melt: a closing circle pushes everyone to the middle. Outside it you lose HP every second.",
			"• The cheese you earn is pending: it only counts once you get out alive.",
			string.format(
				"After each boss the Rind Gate opens for %d s and your squad votes:",
				F.extractSeconds
			),
			"• Extract: bank your share and leave with your rewards.",
			string.format(
				"• Stay: next stage, your share keeps growing (+%d%% if %d or more squads already left).",
				F.bravePct,
				F.braveExtracted
			),
			string.format(
				"• Double or Nothing: stay and get ×%d if your squad kills a champion or the boss next stage. Eliminated = the pot is lost.",
				F.donMult
			),
			string.format(
				"Finish the last stage and you extract automatically. The last squad standing on the final stage gets +%d%%.",
				F.lastHerdPct
			),
		},
		refs = { currencies = { "cheese" } },
	},
	{
		id = "controls",
		icon = "🎮",
		title = "Controls",
		body = {
			"• Move: WASD. Aim: the mouse. Right-drag turns the camera.",
			"• Gear swap prompt: F equips the new item, G keeps yours.",
			"• Number keys 1-9 pick upgrade cards and buy ranks in the V menu; R rerolls the cards.",
			"• F1 opens this guide. Change any key in ⚙ Settings › Controls.",
		},
	},
	{
		id = "herd",
		icon = "🐘",
		title = "Your herd & classes",
		body = join(
			{
				"Pick a class in the lobby. Each class has its own weapon, abilities, level, talent tree and skins.",
			},
			join(classLines(), {
				string.format(
					"• Stay close to your squad: within %d studs, a mix of roles forms Herd Formation links that give small bonuses (squads with a human only).",
					Formation.RADIUS
				),
				string.format(
					"• At 0 HP you are downed. A squadmate within %d studs revives you in %d s. A Second Wind gets you up alone, at most once per stage.",
					F.reviveRange,
					F.reviveTime
				),
			})
		),
		refs = { classes = table.clone(Classes.ORDER) },
	},
	{
		id = "abilities",
		icon = "⚡",
		title = "Abilities and upgrades",
		body = {
			"• Your weapon fires by itself. Abilities are on up to 4 slots; pick alternates on the 🐘 Hero screen.",
			"• Level up in the run by picking up crumbs: choose 1 of the upgrade cards.",
			string.format(
				"• V menu: spend rinds on %d stat ranks (Might, Hide, Plating and more). Ranks are kept if you die.",
				#RunShop.RANK_ORDER
			),
			"• Gear (weapon mod, armor, trinket) drops from POIs, champions, chests and loot bags. It lasts for this run only.",
			"• Perks: class levels give perk points for the class's talent tree (🐘 Hero › Level & Perks). Keystones at the top change how the class plays.",
		},
		refs = { currencies = { "rinds" } },
	},
	{
		id = "currencies",
		icon = "🧀",
		title = "Currencies",
		body = {
			"Kept between runs:",
			"• 🧀 Cheese: earned by extracting, contracts, quests and dailies. Buys classes, Herd Upgrades and cosmetics.",
			"• ✨ Golden Cheese: the premium currency (also from Prestige and the Herd Pass). Spend it on cosmetics and skins in the Shop.",
			string.format(
				"• 💎 Cheese Gems: free drops with 5 stats. Equip up to %d (sockets open at account level %s) in the Gem Vault.",
				#Gems.SOCKET_LEVELS,
				table.concat(Gems.SOCKET_LEVELS :: { any }, " and ")
			),
			string.format(
				"• Crumb Dust: upgrades gems. From salvaging gems, challenges and your first %d champion kills each day.",
				Gems.MINIBOSS_DUST.dailyKills
			),
			"This run only:",
			string.format(
				"• 🔶 Rinds: from kills (more each stage). Every %d rinds earned also gives 1 whey.",
				RunShop.WHEY_PER_RINDS
			),
			"• 🥛 Whey: from POIs, champions and surviving stages.",
		},
		refs = { currencies = { "cheese", "goldenCheese", "gems", "dust", "rinds", "whey" } },
	},
	{
		id = "stalls",
		icon = "🏪",
		title = "Stalls, Altar & Swap Stand",
		body = {
			"Stand on a pad and its menu opens. B (by default) lists what is still for sale.",
			string.format(
				"• Stalls: a buff for %d whey; the Class Stall's class buff costs %d. Once per life.",
				RunShop.BUFF_COST,
				RunShop.CLASS_BUFF_COST
			),
			string.format(
				"• Big Cheese Altar (stage %d+): an ultimate for %d rinds + %d whey, at most %d each.",
				RunShop.ALTAR_FROM_STAGE,
				ultimateRinds,
				ultimateWhey,
				RunShop.ULTIMATE_MAX
			),
			string.format(
				"• Swap Stand: %d rinds buy 1 whey; 1 whey sells back for %s rinds.",
				RunShop.SWAP_RATE,
				tostring(swapBack)
			),
			"• If you are knocked out (not just downed), your whey buffs and ultimates are lost.",
		},
		refs = { currencies = { "rinds", "whey" } },
	},
	{
		id = "bosses",
		icon = "👑",
		title = "Bosses and champions",
		body = {
			"• Mouse Champions appear during the waves at champion sites and lairs. Every damaging attack is telegraphed: watch the ground.",
			"• The squad that kills a champion gets gear, XP, pending cheese, whey and a timed squad buff.",
			"• The boss spawns in the centre after the waves. At half HP it switches attacks.",
			"• The killing blow wins the boss chest and picks the next route card: Low, Mid or High (a curse plus a blessing).",
		},
		refs = { currencies = { "whey", "cheese" } },
	},
	{
		id = "pvp",
		icon = "⚔",
		title = "PvP and squads",
		body = {
			string.format(
				"• No friendly fire. Your attacks also hit rival heroes, at %d%% damage.",
				F.pvpPct
			),
			string.format(
				"• %d s of protection at each drop-in; attacking a rival ends it. Early in each stage your squad's corner also cuts rival damage.",
				F.dropProtect
			),
			"• A squad is eliminated when nobody is left standing to revive.",
			string.format(
				"• An eliminated hero drops a loot bag: their gear and %d%% of their pending cheese. Anyone can grab it.",
				F.lootBagPct
			),
			string.format(
				"• A %d-down streak puts a bounty on you: whoever downs you gets +%d cheese.",
				F.bountyStreak,
				F.bountyCheese
			),
			"• Friends who join together play in the same squad. Bots are always marked 🤖.",
		},
		refs = { currencies = { "cheese" } },
	},
	{
		id = "progression",
		icon = "📈",
		title = "Progression",
		body = {
			"• Herd Upgrades (🛒 Shop): small permanent account bonuses, bought with cheese.",
			string.format(
				"• Talents: each class levels up to %d; levels give perk points for its talent tree.",
				F.classMaxLevel
			),
			string.format(
				"• Prestige: at level %d, reset the shown level for +1 perk point (up to P%d), a little PvE power, cheese and Golden Cheese. Nothing is lost.",
				F.classMaxLevel,
				Ascension.PERK_POINT_PRESTIGE_CAP
			),
			string.format(
				"• Ascension: %d nodes per class, unlocked by Prestige and stomps. Some give new elephant looks.",
				#Ascension.NODES
			),
			string.format(
				"• Herd Pass: %d-day seasons with %d tiers. Pass XP comes from play; the free track gives rewards to everyone.",
				Pass.SEASON_DAYS,
				Pass.TIERS
			),
			"• Difficulty: clear a tier to unlock the next one. Harder tiers pay more and drop better gems.",
		},
		refs = { currencies = { "cheese", "goldenCheese" } },
	},
} :: { Section })

-- Shown instead of the keyboard lines on phones / tablets.
Guide.TOUCH_CONTROLS = table.freeze({
	"• Move with the on-screen thumbstick.",
	"• Tap the big Ability button to aim at the nearest mouse; drag off it to aim by hand.",
	"• The smaller buttons next to it cast your other abilities.",
	"• 🛠 opens the upgrade menu. Tap the scoreboard strip at the top for the full board.",
	"• ⚙ Settings › Controls turns on Smart-cast (Ability 1 casts itself).",
	"• Tap ? to open this guide.",
})

-- Shown on a gamepad.
Guide.PAD_CONTROLS = table.freeze({
	"• Left stick moves, right stick aims (otherwise auto-aim).",
	"• X, Y, B: abilities 1-3. D-pad left: ability 4.",
	"• L1 equips new gear, R1 keeps yours. Select: scoreboard.",
})

function Guide.get(id: string): Section?
	for _, s in Guide.SECTIONS do
		if s.id == id then
			return s
		end
	end
	return nil
end

return Guide
