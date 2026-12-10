--!strict
-- Iteration 11 (team Gameplay, docs/iter/11/PLAN.md §B): in-round rank titles. Pure data.
-- The hero's run level (Run/Leveling) earns a title at each threshold; the HUD hero
-- panel and the nameplate show it. Our own herd-themed names.

local RankTitles = {}

RankTitles.LIST = table.freeze({
	table.freeze({ level = 1, title = "Calf" }),
	table.freeze({ level = 5, title = "Trunkling" }),
	table.freeze({ level = 10, title = "Tusker" }),
	table.freeze({ level = 15, title = "Stomper" }),
	table.freeze({ level = 20, title = "Bull of the Herd" }),
	table.freeze({ level = 30, title = "Rumbler" }),
	table.freeze({ level = 40, title = "Thunderhide" }),
	table.freeze({ level = 50, title = "Mammoth" }),
	table.freeze({ level = 70, title = "Old Tusk" }),
	table.freeze({ level = 90, title = "Herd Legend" }),
})

-- The title for a run level (the highest threshold reached), and its index.
function RankTitles.forLevel(level: any): (string, number)
	local l = if type(level) == "number" and level == level then level else 1
	local best, idx = RankTitles.LIST[1].title, 1
	for i, t in RankTitles.LIST do
		if l >= t.level then
			best, idx = t.title, i
		end
	end
	return best, idx
end

-- The next threshold above `level` (nil at the top).
function RankTitles.nextAt(level: any): number?
	local l = if type(level) == "number" and level == level then level else 1
	for _, t in RankTitles.LIST do
		if t.level > l then
			return t.level
		end
	end
	return nil
end

return RankTitles
