--!strict
-- HerdHudUI (iteration 9, team Client): two small in-run HUD pieces.
--   Cheese Vault heist bar   the channel progress (interpolated between the
--                            server's 10% poiProgress steps), the robbing squad
--                            and its colour, "Defend the vault!" for that squad,
--                            "⚔ Rival in the ring" while contested, and for an
--                            alerted rival squad "⚠ <squad> is robbing the vault".
--                            (The rivals' alert TOAST is the server's,
--                            RunDirector.onHeistEvent; the minimap marker is
--                            MinimapUI's.)
--   Herd Formation chip      the local hero's active formation bonuses
--                            (Config/Formation names; tooltip = what each does).
-- Top-centre (bar slot 1 on PC, under the header on phones), hidden while the
-- Rind Gate window is open. Reads Net.S2C.Fx: poi / poiProgress / vault /
-- formation (Util/HerdView does the maths). Sizes: Util/UiSizes.herd.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Client = script.Parent.Parent
local Theme = require(script.Parent.Theme)
local Remotes = require(Client.Util.Remotes)
local UiSizes = require(Client.Util.UiSizes)
local Defs = require(Client.Util.Defs)
local HerdView = require(Client.Util.HerdView)
local State = require(Client.Controllers.State)

local HerdHudUI = {}

local C = Theme.C
local VAULT_KIND = "cheese_vault"
local NEAR = 45 -- studs past the ring where a bystander still sees the bar

type Heist = {
	x: number,
	z: number,
	r: number,
	squad: number?,
	p: number,
	at: number,
	dur: number,
	contested: boolean,
	active: boolean,
	alerted: { [number]: boolean },
}

local screen: any = nil
local unsubs: { () -> () } = {}
local renderConn: RBXScriptConnection? = nil
local heists: { [number]: Heist } = {}
local form: { links: { string }, mates: number, broken: boolean }? = nil

local function squadColor(sq: number?): Color3
	local SC = Defs.module("SquadColors")
	if sq and SC and type(SC.rgb) == "function" then
		local ok, c = pcall(SC.rgb, sq)
		if ok and type(c) == "table" then
			return Color3.fromRGB(c[1] or 255, c[2] or 255, c[3] or 255)
		end
	end
	return C.gold
end

local function squadName(sq: number?): string
	local SC = Defs.module("SquadColors")
	if sq and SC and type(SC.name) == "function" then
		local ok, n = pcall(SC.name, sq)
		if ok and type(n) == "string" then
			return n
		end
	end
	return "A rival"
end

local function onFx(batch: any)
	if type(batch) ~= "table" then
		return
	end
	local myId = State.localUserId()
	for _, ev in batch do
		if type(ev) ~= "table" then
			continue
		end
		local t = ev.t
		local id = tonumber(ev.id)
		if t == "poi" and ev.kind == VAULT_KIND and id then
			local h = heists[id]
			local active = ev.state == "active" and ev.startedAt ~= nil
			local p = tonumber(ev.p) or 0
			heists[id] = {
				x = tonumber(ev.x) or 0,
				z = tonumber(ev.z) or 0,
				r = tonumber(ev.r) or 9,
				squad = if active then tonumber(ev.squad) else nil,
				p = p,
				at = os.clock(),
				dur = tonumber(ev.dur) or (if h then h.dur else 20),
				contested = ev.contested == true,
				active = active,
				alerted = if h and active then h.alerted else {},
			}
		elseif t == "poiProgress" and id and heists[id] then
			local h = heists[id]
			h.p = tonumber(ev.p) or h.p
			h.at = os.clock()
		elseif t == "vault" and id and ev.heist ~= false then
			local h = heists[id]
			local phase = tostring(ev.phase or "")
			if phase == "start" and ev.heist == true then
				local alerted: { [number]: boolean } = {}
				if type(ev.alerted) == "table" then
					for _, s in ev.alerted do
						alerted[tonumber(s) or -1] = true
					end
				end
				heists[id] = {
					x = tonumber(ev.x) or 0,
					z = tonumber(ev.z) or 0,
					r = if h then h.r else 9,
					squad = tonumber(ev.squad),
					p = 0,
					at = os.clock(),
					dur = tonumber(ev.dur) or (if h then h.dur else 20),
					contested = false,
					active = true,
					alerted = alerted,
				}
			elseif h and phase == "contested" then
				h.contested = true
			elseif h and (phase == "done" or phase == "fail") then
				h.active = false
				h.squad = nil
			end
		elseif t == "formation" and id ~= nil and id == myId then
			local links: { string } = {}
			if type(ev.links) == "table" then
				for _, l in ev.links do
					table.insert(links, tostring(l))
				end
			end
			form = { links = links, mates = tonumber(ev.mates) or 0, broken = ev.broken == true }
		end
	end
end

function HerdHudUI.init()
	if screen then
		return
	end
	screen = Theme.screen("TrunkfallHerdHud", 13)
	local root: Frame = screen.root
	local dense = Theme.dense()
	local touch = Theme.TOUCH
	local Z = UiSizes.herd(dense, touch)
	local topY = if dense
		then UiSizes.barSlotY(dense, touch, Theme.SLIM, 1)
		else UiSizes.underHeader(dense, touch)

	local bar = Theme.card({
		Name = "HeistBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, topY),
		Size = UDim2.fromOffset(Z.barW, Z.barH),
		Visible = false,
		Parent = root,
	}, { stroke = 2, accent = C.gold })
	local barText = Theme.label({
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -20, 1, -Z.fillH - 2),
		TextSize = Z.barText,
		TextColor3 = C.cream,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "",
		Parent = bar,
	})
	Theme.textStroke(C.shade, 1.5).Parent = barText
	local fillBack = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.new(1, -16, 0, Z.fillH),
		BackgroundColor3 = C.shade,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Parent = bar,
	}) :: Frame
	Theme.round().Parent = fillBack
	local fill = Theme.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = C.gold,
		BorderSizePixel = 0,
		Parent = fillBack,
	}) :: Frame
	Theme.round().Parent = fill
	local barStroke = bar:FindFirstChildOfClass("UIStroke")

	local chip = Theme.card({
		Name = "HerdChip",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, topY),
		Size = UDim2.fromOffset(Z.chipW, Z.chipH),
		Visible = false,
		Parent = root,
	}, { stroke = 1, accent = Color3.fromRGB(255, 214, 92) })
	local chipText = Theme.label({
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 1, 0),
		TextSize = Z.chipText,
		TextColor3 = Color3.fromRGB(255, 226, 140),
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "",
		Parent = chip,
	})
	Theme.textStroke(C.shade, 1.5).Parent = chipText
	local chipTip = ""
	pcall(Theme.tooltip, chip, function()
		return chipTip
	end)

	table.insert(unsubs, Remotes.on(Remotes.S2C.Fx, onFx).Disconnect)
	table.insert(
		unsubs,
		State.subscribe("run", function(run: any)
			local phase = if type(run) == "table" then run.phase else nil
			if phase ~= "Waves" and phase ~= "Boss" and phase ~= "StageClear" then
				table.clear(heists)
				form = nil
			end
		end)
	)

	renderConn = RunService.RenderStepped:Connect(function()
		local run = State.get("run")
		local inRun = type(run) == "table"
			and run.phase ~= nil
			and run.phase ~= "Lobby"
			and run.phase ~= "Results"
		if not inRun or State.get("extract") ~= nil then
			bar.Visible = false
			chip.Visible = false
			return
		end
		-- the heist that concerns you most: your squad's, then an alert, then the nearest
		local lp = Players.LocalPlayer
		local hrp = lp and lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
		local pos = if hrp and hrp:IsA("BasePart") then hrp.Position else nil
		local mySq = State.mySquad()
		local best: Heist? = nil
		local bestScore = -math.huge
		for _, h in heists do
			if h.active and h.squad ~= nil then
				local d = if pos then math.sqrt((pos.X - h.x) ^ 2 + (pos.Z - h.z) ^ 2) else math.huge
				local own = mySq ~= nil and h.squad == mySq
				local alerted = mySq ~= nil and h.alerted[mySq] == true
				if own or alerted or d <= h.r + NEAR then
					local score = (if own then 2000 elseif alerted then 1000 else 0) - math.min(d, 999)
					if score > bestScore then
						best, bestScore = h, score
					end
				end
			end
		end
		local now = os.clock()
		if best then
			local h = best :: Heist
			local own = mySq ~= nil and h.squad == mySq
			local inRing = pos ~= nil and (pos.X - h.x) ^ 2 + (pos.Z - h.z) ^ 2 <= (h.r + 1) ^ 2
			local p = HerdView.heistProgress(h.p, h.at, now, h.dur, h.contested)
			local text, tone = HerdView.heistLine(own, inRing, h.contested, p, h.dur, squadName(h.squad))
			local col = squadColor(h.squad)
			barText.Text = text
			barText.TextColor3 = if tone == "rival"
				then Color3.fromRGB(255, 150, 130)
				elseif tone == "contested" then Color3.fromRGB(255, 190, 120)
				else C.cream
			fill.Size = UDim2.fromScale(math.clamp(p, 0, 1), 1)
			fill.BackgroundColor3 = col
			if barStroke then
				barStroke.Color = col
				barStroke.Thickness = if tone ~= "own" then 2 + math.abs(math.sin(now * 5)) * 1.5 else 2
			end
			bar.Visible = true
		else
			bar.Visible = false
		end
		-- the formation chip (under the heist bar when both show)
		local f = form
		local text, lines = nil, {}
		if f then
			text, lines = HerdView.formationChip(f.links, f.mates, f.broken, Defs.module("Formation"))
		end
		if text then
			chipText.Text = text
			chipTip = table.concat(lines, "\n")
			chip.Position = UDim2.new(0.5, 0, 0, topY + (if bar.Visible then Z.barH + Z.gap else 0))
			chipText.TextColor3 = if f and f.broken
				then Color3.fromRGB(255, 150, 130)
				else Color3.fromRGB(255, 226, 140)
			chip.Visible = true
		else
			chip.Visible = false
		end
	end)
end

function HerdHudUI.destroy()
	for _, u in unsubs do
		pcall(u)
	end
	table.clear(unsubs)
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	if screen then
		pcall(screen.destroy)
	end
	screen = nil
	table.clear(heists)
	form = nil
end

return HerdHudUI
