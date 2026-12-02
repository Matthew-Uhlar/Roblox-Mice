--!strict
-- Iteration 9 client maths (team Client): Ele-Phantom's cloak (who sees what),
-- the Herd Formation buff chip and the Cheese Vault heist bar. Pure: no Roblox
-- APIs, Lune-tested (tests/specs/ClientIter9.spec.luau).
--
-- Rendering contract (lead): a model with attribute "Cloaked" = true is drawn
-- translucent to its own squad, as a faint shimmer to rivals within REVEAL
-- studs and not at all beyond (Visuals/Cloak.strengthFor mirrors this).
-- Formation: Fx {t="formation", id, links = {linkId}, mates, broken}
-- (Config/Formation). Heist: Fx {t="vault", phase="start"|"contested"|"surge"|
-- "done"|"fail", heist, squad, alerted, startedAt, dur} plus poi / poiProgress.

local HerdView = {}

HerdView.REVEAL = 18 -- Weapons.CLOAK_SHIMMER
HerdView.OWN = 0.6 -- own squad: clearly ghosted
HerdView.RIVAL = 0.9 -- rivals in range: barely there
HerdView.HIDDEN = 1

-- Cloak strength (0..1, 1 = hidden) for a viewer.
function HerdView.cloakStrength(ownSquad: boolean, distance: number): number
	if ownSquad then
		return HerdView.OWN
	end
	return if distance <= HerdView.REVEAL then HerdView.RIVAL else HerdView.HIDDEN
end

-- Floating text for a cloak Fx on the local hero (nil = none).
local END_TEXT: { [string]: string } = {
	revealed = "Revealed!",
	damage = "Cloak broken!",
	storm = "The storm reveals you!",
	objective = "Cloak dropped",
	expired = "Visible",
	attack = "Ambush!",
	cast = "Ambush!",
}
local REFUSED_TEXT: { [string]: string } = {
	objective = "Can't cloak: carrying an objective",
	don = "Can't cloak on Double or Nothing",
	storm = "Can't cloak in the storm",
	rival = "Can't cloak: rival too close",
}
function HerdView.cloakText(kind: string, reason: any): string?
	if kind == "cloak" then
		return "Cloaked"
	elseif kind == "cloak_end" then
		return END_TEXT[tostring(reason)]
	elseif kind == "cloak_refused" then
		return REFUSED_TEXT[tostring(reason)] or "Can't cloak now"
	end
	return nil
end

-- The HUD chip for the local hero's formation: (text or nil = hidden, tooltip lines).
-- `defs` = Config/Formation (optional: unknown links show their id).
function HerdView.formationChip(
	links: { any }?,
	mates: number?,
	broken: boolean?,
	defs: any?
): (string?, { string })
	local lines: { string } = {}
	if broken == true and (mates or 0) > 0 then
		return "🐘 Herd broken (PvP)", { "Herd Formation bonuses pause while you fight rival heroes." }
	end
	if type(links) ~= "table" or #links == 0 then
		return nil, lines
	end
	local names: { string } = {}
	local all = if type(defs) == "table" and type(defs.LINKS) == "table" then defs.LINKS else nil
	for _, id in links do
		local def = if all then all[tostring(id)] else nil
		table.insert(names, if type(def) == "table" and def.name then tostring(def.name) else tostring(id))
		if type(def) == "table" and def.description then
			table.insert(lines, tostring(def.name) .. ": " .. tostring(def.description))
		end
	end
	table.insert(
		lines,
		string.format("%d squadmate%s in formation", mates or 0, if mates == 1 then "" else "s")
	)
	return "🐘 Herd: " .. table.concat(names, " · "), lines
end

-- Ring under a hero: (show, broken). Own squad only, links or a broken formation.
function HerdView.ringFor(links: { any }?, broken: boolean?, ownSquad: boolean): (boolean, boolean)
	if not ownSquad then
		return false, false
	end
	local has = type(links) == "table" and #links > 0
	return has, broken == true and not has
end

-- Heist progress shown between the server's 10% poiProgress steps: grows at
-- 1/dur per second from the last report `p` (at clock `at`), never past the next
-- step, frozen while contested.
function HerdView.heistProgress(
	p: number,
	at: number,
	now: number,
	dur: number,
	contested: boolean,
	step: number?
): number
	p = math.clamp(p, 0, 1)
	if contested or dur <= 0 then
		return p
	end
	local cap = math.min(1, p + (step or 0.1) - 0.005)
	return math.clamp(p + math.max(0, now - at) / dur, p, cap)
end

-- The heist bar line: (text, tone) where tone is "own" | "contested" | "rival".
function HerdView.heistLine(
	own: boolean,
	inRing: boolean,
	contested: boolean,
	p: number,
	dur: number,
	squadName: string
): (string, string)
	if not own then
		return string.format("⚠ %s squad is robbing the Cheese Vault! Stop them!", squadName), "rival"
	end
	if contested then
		return "⚔ Rival in the vault ring! Clear them to keep robbing", "contested"
	end
	local left = math.max(0, math.ceil((1 - math.clamp(p, 0, 1)) * dur))
	if not inRing then
		return string.format("🧀 Defend the vault! Get in the ring · %d s", left), "own"
	end
	return string.format("🧀 Defend the vault! %d s", left), "own"
end

return HerdView
