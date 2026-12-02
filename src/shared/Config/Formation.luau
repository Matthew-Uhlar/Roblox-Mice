--!strict
-- Iteration 9 (team Gameplay, PLAN §B): Herd Formation, squad synergy. Pure data +
-- pure helpers; Combat/World runs it (World._updateFormation, every TICK s).
--
-- A standing hero's FORMATION = itself + its standing squadmates within RADIUS
-- studs. Each LINK whose role mix the formation meets adds a small stat bonus;
-- links stack. Formation roles are per class (ROLES; a class missing from the map
-- counts as DEFAULT_ROLE, so a new class works before it is listed).
--
-- Only squads with a human get links (all-bot filler squads do not).
-- PvE-focused, capped in PvP like other long-term power:
--   * the layer is a meta layer (damage counts PvE only, World._layerStats);
--   * a hero who dealt or took hero damage in the last PVP_LOCK s gets no links
--     (the formation reads "broken" until the fight cools down).
--
-- Client data (World.getPlayer / getPlayers): formLinks {linkId} (LINK_ORDER, empty =
-- none), formMates (standing squadmates in range), formBroken (PvP lock). Fx on
-- change: {t="formation", id, links = {linkId}, mates, broken}.

local Formation = {}

Formation.RADIUS = 20 -- studs between the hero and a squadmate
Formation.TICK = 1 -- s between recomputes (not per step)
Formation.PVP_LOCK = 4 -- s without links after any hero-vs-hero damage dealt / taken
Formation.MIN_FULL = 3 -- "full herd" needs a squad of at least this many heroes

Formation.DEFAULT_ROLE = "striker"
Formation.ROLES = table.freeze({
	elephante = "tank",
	tinkerphant = "tank",
	trunkillery = "tank",
	elephaid = "healer",
	filet = "healer",
	le_fante = "striker",
	ellie_fawn = "striker",
	ele_vation = "striker",
	ele_fonte = "striker",
	jumbo = "support",
	fizzante = "support",
	ele_phantom = "striker", -- (iteration 9, team Classes' assassin)
	embertusk = "tank", -- (iteration 10, team Classes) the flame tank
} :: { [string]: string })

export type LinkDef = {
	id: string,
	name: string,
	description: string,
	delta: { add: { [string]: number }?, mul: { [string]: number }? },
}

-- Applied in this order (fixed, so the stat layer is deterministic).
Formation.LINK_ORDER = { "shield_wall", "crossfire", "drill", "full_herd" }
Formation.LINKS = table.freeze({
	-- tank + healer in the formation
	shield_wall = {
		id = "shield_wall",
		name = "Shield Wall",
		description = "Tank + healer: -8% damage taken from mice and bosses",
		-- a % cut, not flat armor: flat armor zeroes small mouse hits on low-HP heroes
		delta = { mul = { damageTakenMult = 0.92 } },
	},
	-- striker + support in the formation
	crossfire = {
		id = "crossfire",
		name = "Crossfire",
		description = "Striker + support: +5% crit chance",
		delta = { add = { critChance = 0.05 } },
	},
	-- 3+ distinct classes in the formation
	drill = {
		id = "drill",
		name = "Herd Drill",
		description = "3+ different classes: +6% attack speed",
		delta = { mul = { attackSpeedMult = 1.06 } },
	},
	-- every hero of the squad (MIN_FULL+) standing in the formation
	full_herd = {
		id = "full_herd",
		name = "Full Herd",
		description = "The whole squad together: +8% damage to mice and bosses",
		delta = { add = { pveDamageMult = 0.08 } },
	},
} :: { [string]: LinkDef })

function Formation.roleOf(classId: any): string
	if type(classId) == "string" then
		return Formation.ROLES[classId] or Formation.DEFAULT_ROLE
	end
	return Formation.DEFAULT_ROLE
end

-- The links of one formation. `classes`: the class id of every hero in it (the hero
-- itself included; nil entries allowed as "?"); `squadSize`: heroes in the squad
-- (standing or not). A lone hero has no links.
function Formation.links(classes: { any }, squadSize: number): { string }
	local n = #classes
	if n < 2 then
		return {}
	end
	local roles: { [string]: boolean } = {}
	local distinct: { [string]: boolean } = {}
	local nDistinct = 0
	for _, c in classes do
		roles[Formation.roleOf(c)] = true
		local key = if type(c) == "string" then c else "?"
		if not distinct[key] then
			distinct[key] = true
			nDistinct += 1
		end
	end
	local out = {}
	for _, id in Formation.LINK_ORDER do
		local ok = false
		if id == "shield_wall" then
			ok = roles.tank == true and roles.healer == true
		elseif id == "crossfire" then
			ok = roles.striker == true and roles.support == true
		elseif id == "drill" then
			ok = nDistinct >= 3
		elseif id == "full_herd" then
			ok = squadSize >= Formation.MIN_FULL and n >= squadSize
		end
		if ok then
			table.insert(out, id)
		end
	end
	return out
end

-- One StatDelta {add, mul} for a list of link ids (nil when empty).
function Formation.delta(links: { string }): { add: { [string]: number }, mul: { [string]: number } }?
	if #links == 0 then
		return nil
	end
	local add, mul = {}, {}
	for _, id in links do
		local def = Formation.LINKS[id]
		if def then
			for k, v in def.delta.add or {} do
				add[k] = (add[k] or 0) + v
			end
			for k, v in def.delta.mul or {} do
				mul[k] = (mul[k] or 1) * v
			end
		end
	end
	return { add = add, mul = mul }
end

return Formation
