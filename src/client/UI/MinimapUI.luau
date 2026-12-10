--!strict
-- Circular 2D minimap (no ViewportFrame): a player-centred radar drawn with
-- pooled Frames, refreshed at 10 Hz. It plots
--   * squad-mates (squad colour, clamped to the rim when far, so you can
--     always find them),
--   * enemy heroes in sight (Minimap.SIGHT studs; diamonds in their squad colour),
--   * POIs (Fx `poi`: kind colour, dimmed when done),
--   * the boss (Fx `boss` id -> HordeRenderer.position; crown, clamped),
--   * the Rind Gate portal (Fx `portal`; clamped),
--   * loot bags (Fx `bag` / `bagGone`), gear on the ground (Fx `gear` /
--     `gearGone`, rarity colour) and golden carrier mice (Fx `carrier` /
--     `carrierEscape`, followed through HordeRenderer.position),
--   * bounty holders (a pulsing target ring, plus a world BillboardGui over
--     their hero so everyone can see who carries it).
--   * v3 Mouse Champions (Match.champions): a distinct icon per champion with
--     a small HP ring, bigger and gold for lair champions, clamped to the rim;
--     Champion Sites / Lairs (Fx `poi` kinds champion_site / champion_lair) as
--     small rings,
--   * off-screen edge arrows (own ScreenGui) for live champions within
--     ARROW_RANGE studs, pooled and refreshed with the radar (10 Hz).
--   * v4 storm ("The Melt", State "storm"; Fx t = "storm" also feeds it): the
--     current safe ring as red dots, the next ring as white dots while it
--     closes, and the safe centre clamped to the rim when off the radar,
--   * v4 squad pings (State "pings"): a pulsing marker in the ping colour,
--     clamped to the rim.
-- Iteration 5 (A2): the radar turns with the free camera yaw (up = screen up);
-- the N compass orbits the rim and a tap on it resets the camera to north.
-- Each refresh also publishes the known world marks (State.setMarks) for the
-- objective arrow and context pings.
-- v3 big maps: the radar range scales with the arena radius
-- (Minimap.rangeFor; radius from RunState / Match, else Config/Maps size by mapId).
-- Hero positions come from characters (humans) and the workspace.Bots models
-- (bots: attribute BotId). Squads come from State "match" (v2) or the party (v1).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Client = script.Parent.Parent
local Theme = require(script.Parent.Theme)
local Remotes = require(Client.Util.Remotes)
local Minimap = require(Client.Util.Minimap)
local CameraMath = require(Client.Util.CameraMath)
local State = require(Client.Controllers.State)

local HudMath = require(Client.Util.HudMath)

-- Lazy: CameraController (resetYaw for the N compass).
local camCtl: any = nil
local function cameraController(): any
	if camCtl == nil then
		local ok, mod = pcall(function()
			return require(Client.Controllers:FindFirstChild("CameraController") :: any) :: any
		end)
		camCtl = if ok and type(mod) == "table" then mod else false
	end
	return camCtl or nil
end

local MinimapUI = {}
local STORM_DOTS = 40

local C = Theme.C
local make = Theme.make

local PoiDefs: any = nil
do
	local ok, mod = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Pois"))
	end)
	if ok then
		PoiDefs = mod
	end
end

local function sharedConfig(name: string): any
	local ok, mod = pcall(function()
		return require(
			ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild(name) :: any
		)
	end)
	return if ok then mod else nil
end
local ChampDefs: any = sharedConfig("Champions")
local MapDefs: any = sharedConfig("Maps")
local SquadColors: any = sharedConfig("SquadColors")

local ARROW_RANGE = 250 -- studs: edge arrows for champions this close
local MAX_ARROWS = 3

local UPDATE_EVERY = 0.1
local BOT_SCAN_EVERY = 1
local MAX_BILLBOARDS = 4

export type Handle = { frame: Frame, destroy: () -> () }

local function champColor(champId: string): Color3
	local d = if ChampDefs and type(ChampDefs.defs) == "table" then ChampDefs.defs[champId] else nil
	local c = d and d.color
	if type(c) == "table" and tonumber(c[1]) and tonumber(c[2]) and tonumber(c[3]) then
		return Color3.fromRGB(c[1], c[2], c[3])
	end
	return C.orange
end

local function isSiteKind(kind: string): boolean
	return kind == "champion_site" or kind == "champion_lair"
end

local function poiName(kind: string): string
	local def = if PoiDefs and type(PoiDefs.get) == "function" then PoiDefs.get(kind) else nil
	local n = def and def.name
	if type(n) == "string" and n ~= "" then
		return n
	end
	return (string.gsub(kind, "_", " "))
end

local function poiColor(kind: string): Color3
	local def = if PoiDefs and type(PoiDefs.get) == "function" then PoiDefs.get(kind) else nil
	local c = def and def.color
	if type(c) == "table" and tonumber(c[1]) and tonumber(c[2]) and tonumber(c[3]) then
		return Color3.fromRGB(c[1], c[2], c[3])
	end
	return C.cheese
end

-- Builds the minimap into `parent` (top-right corner). `size` = diameter
-- (v3: 120 design px on PC, 132 on phones; Util/UiSizes.hud).
function MinimapUI.build(parent: Instance, size: number, margin: number?): Handle
	local radius = size / 2
	local conns: { any } = {}

	local holder = make("Frame", {
		Name = "Minimap",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(margin or 14), 0, 10),
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = C.rind,
		BackgroundTransparency = 0.2,
		Visible = false,
		Parent = parent,
	}) :: Frame
	Theme.round().Parent = holder
	Theme.goldStroke(3).Parent = holder
	Theme.gradient(holder, Color3.fromRGB(150, 130, 100), Color3.fromRGB(255, 240, 210), 90)
	Theme.dropShadow(holder, 5, 0.55)

	-- Range rings and a faint cross.
	for _, f in { 0.66, 0.33 } do
		local ring = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(f, f),
			BackgroundTransparency = 1,
			Parent = holder,
		})
		Theme.round().Parent = ring
		Theme.stroke(C.gold, 1, 0.7).Parent = ring
	end
	for _, v in { true, false } do
		make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = if v then UDim2.new(0, 1, 0.9, 0) else UDim2.new(0.9, 0, 0, 1),
			BackgroundColor3 = C.gold,
			BackgroundTransparency = 0.8,
			BorderSizePixel = 0,
			Parent = holder,
		})
	end
	-- iteration 5 (A2): the radar turns with the camera; the N compass orbits
	-- the rim and a tap / click on it snaps the camera back to north-up.
	local north = make("TextButton", {
		Name = "North",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(22, 18),
		BackgroundColor3 = C.shade,
		BackgroundTransparency = 0.55,
		AutoButtonColor = false,
		Font = Theme.FONT,
		TextSize = Theme.TYPE.micro,
		TextColor3 = C.goldLight,
		Text = "N",
		ZIndex = 9,
		Parent = holder,
	}) :: TextButton
	Theme.round().Parent = north
	Theme.textStroke(C.shade, 1).Parent = north
	north.Activated:Connect(function()
		local cc = cameraController()
		if cc and cc.resetYaw then
			cc.resetYaw()
		end
	end)
	Theme.tooltip(north, "North. Click to turn the camera back (N key; hold R3 on a gamepad).")

	local layer = make("Frame", {
		Name = "Markers",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 2,
		Parent = holder,
	}) :: Frame

	-- Self marker (centre).
	local me = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(12, 12),
		BackgroundColor3 = C.white,
		ZIndex = 8,
		Parent = layer,
	})
	Theme.round().Parent = me
	Theme.stroke(C.goldDeep, 2).Parent = me

	------------------------------------------------------------------
	-- Marker pools
	------------------------------------------------------------------
	type Pool = { items: { GuiObject }, used: number, make: () -> GuiObject }
	local pools: { [string]: Pool } = {}

	local function pool(kind: string, factory: () -> GuiObject)
		pools[kind] = { items = {}, used = 0, make = factory }
	end
	local function dot(d: number, z: number): () -> GuiObject
		return function()
			local f = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(d, d),
				BorderSizePixel = 0,
				ZIndex = z,
				Parent = layer,
			})
			Theme.round().Parent = f
			Theme.stroke(C.white, 1.5).Parent = f
			return f
		end
	end
	pool("mate", dot(10, Minimap.LAYER.mate + 2))
	-- v4 storm ring + ping markers
	local function plain(d: number, color: Color3, z: number): () -> GuiObject
		return function()
			local f = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(d, d),
				BackgroundColor3 = color,
				BorderSizePixel = 0,
				ZIndex = z,
				Parent = layer,
			})
			Theme.round().Parent = f
			return f
		end
	end
	-- iteration 11: thicker ring, and the next circle reads as outlined white dots
	pool("storm", plain(5, Color3.fromRGB(255, 60, 40), 3))
	pool("stormNext", function()
		local f = plain(4, C.white, 3)()
		Theme.stroke(Color3.fromRGB(40, 20, 10), 1).Parent = f
		return f
	end)
	pool("stormCentre", function()
		local f = plain(10, C.white, 4)()
		Theme.stroke(Color3.fromRGB(255, 70, 50), 2).Parent = f
		return f
	end)
	pool("ping", function()
		local f = make("TextLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(16, 16),
			BackgroundColor3 = C.gold,
			BorderSizePixel = 0,
			Font = Theme.FONT,
			Text = "!",
			TextSize = 12,
			TextColor3 = C.ink,
			ZIndex = 9,
			Parent = layer,
		})
		Theme.round().Parent = f
		Theme.stroke(C.brownDark, 1.5).Parent = f
		return f
	end)
	pool("enemy", function()
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(9, 9),
			Rotation = 45,
			BorderSizePixel = 0,
			ZIndex = Minimap.LAYER.enemy + 2,
			Parent = layer,
		})
		Theme.stroke(C.shade, 1.5).Parent = f
		return f
	end)
	pool("poi", function()
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(7, 7),
			Rotation = 45,
			BorderSizePixel = 0,
			ZIndex = Minimap.LAYER.poi + 2,
			Parent = layer,
		})
		Theme.corner(2).Parent = f
		return f
	end)
	pool("boss", function()
		return Theme.icon("crown", 18, C.red, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			ZIndex = Minimap.LAYER.boss + 2,
			Parent = layer,
		})
	end)
	pool("portal", function()
		return Theme.icon("portal", 18, Color3.fromRGB(150, 110, 255), {
			AnchorPoint = Vector2.new(0.5, 0.5),
			ZIndex = Minimap.LAYER.portal + 2,
			Parent = layer,
		})
	end)
	pool("bag", function()
		return Theme.icon("coin", 12, C.gold, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			ZIndex = Minimap.LAYER.poi + 3,
			Parent = layer,
		})
	end)
	pool("gear", function()
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(6, 6),
			Rotation = 45,
			BorderSizePixel = 0,
			ZIndex = Minimap.LAYER.poi + 3,
			Parent = layer,
		})
		Theme.stroke(C.white, 1).Parent = f
		return f
	end)
	pool("carrier", function()
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(8, 8),
			BackgroundColor3 = C.gold,
			BorderSizePixel = 0,
			ZIndex = Minimap.LAYER.enemy + 2,
			Parent = layer,
		})
		Theme.round().Parent = f
		Theme.stroke(C.shade, 1.5).Parent = f
		return f
	end)
	pool("bounty", function()
		return Theme.icon("target", 20, C.red, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			ZIndex = Minimap.LAYER.bounty + 2,
			Parent = layer,
		})
	end)

	-- (iteration 9, team Client) a Cheese Vault being robbed: a cheese in a ring in the
	-- robbing squad's colour, kept on the rim when off-map (it is a PvP hotspot)
	pool("heist", function()
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(18, 18),
			BackgroundColor3 = C.shade,
			BackgroundTransparency = 0.2,
			ZIndex = Minimap.LAYER.poi + 4,
			Parent = layer,
		})
		Theme.round().Parent = f
		Theme.stroke(C.gold, 2).Parent = f
		local icon = Theme.icon("cheese", 12, C.gold, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = f,
		})
		for _, d in icon:GetDescendants() do
			if d:IsA("GuiObject") then
				d.ZIndex = Minimap.LAYER.poi + 5
			end
		end
		icon.ZIndex = Minimap.LAYER.poi + 5
		return f
	end)

	pool("site", function()
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(9, 9),
			BackgroundTransparency = 1,
			ZIndex = Minimap.LAYER.site + 2,
			Parent = layer,
		})
		Theme.round().Parent = f
		Theme.stroke(C.orange, 1.5).Parent = f
		return f
	end)

	-- Champion markers: one pool per (champId, lair); each marker carries an HP
	-- ring (Theme.radial) under an inner disc and the champion's icon.
	local hpRings: { [GuiObject]: any } = {}
	local function champPool(champId: string, lair: boolean): string
		local key = "ch_" .. champId .. (if lair then "_L" else "")
		if pools[key] then
			return key
		end
		local s = Minimap.champSize(lair)
		local col = if lair then C.gold else champColor(champId)
		pool(key, function()
			local z = Minimap.LAYER.champion + 2
			local f = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(s + 6, s + 6),
				BackgroundColor3 = C.shade,
				BackgroundTransparency = 0.25,
				BorderSizePixel = 0,
				ZIndex = z,
				Parent = layer,
			})
			Theme.round().Parent = f
			if lair then
				Theme.stroke(C.goldLight, 1.5).Parent = f
			end
			hpRings[f] = Theme.radial(f, C.hp, 0)
			local inner = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(s + 1, s + 1),
				BackgroundColor3 = C.rind,
				BorderSizePixel = 0,
				ZIndex = z + 3,
				Parent = f,
			})
			Theme.round().Parent = inner
			local icon = Theme.icon(Minimap.champIcon(champId), s - 3, col, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Parent = inner,
			})
			for _, d in icon:GetDescendants() do
				if d:IsA("GuiObject") then
					d.ZIndex = z + 4
				end
			end
			icon.ZIndex = z + 4
			return f
		end)
		return key
	end

	local function place(kind: string, px: number, py: number): GuiObject
		local p = pools[kind]
		p.used += 1
		local m = p.items[p.used]
		if not m then
			m = p.make()
			p.items[p.used] = m
		end
		m.Position = UDim2.new(0.5, px, 0.5, py)
		m.Visible = true
		return m
	end
	local function beginFrame()
		for _, p in pools do
			p.used = 0
		end
	end
	local function endFrame()
		for _, p in pools do
			for i = p.used + 1, #p.items do
				p.items[i].Visible = false
			end
		end
	end

	------------------------------------------------------------------
	-- World data from Fx
	------------------------------------------------------------------
	-- heist (iteration 9): the squad robbing a Cheese Vault (Fx vault start / poi state)
	local pois: { [number]: { kind: string, x: number, z: number, done: boolean, active: boolean, heist: number? } } =
		{}
	local bossId: number? = nil
	local bossX, bossZ = 0, 0
	local portal: { x: number, z: number }? = nil
	local bags: { [number]: { x: number, z: number } } = {}
	local groundGear: { [number]: { x: number, z: number, rarity: string } } = {}
	local carriers: { [number]: { x: number, z: number, untilT: number? } } = {}

	table.insert(
		conns,
		Remotes.on(Remotes.S2C.Fx, function(batch)
			if type(batch) ~= "table" then
				return
			end
			for _, ev in batch do
				if type(ev) ~= "table" then
					continue
				end
				local t = ev.t
				if t == "poi" then
					local id = tonumber(ev.id)
					if id then
						pois[id] = {
							kind = tostring(ev.kind),
							x = tonumber(ev.x) or 0,
							z = tonumber(ev.z) or 0,
							done = ev.state == "done",
							active = ev.active == true,
							heist = if ev.startedAt ~= nil and ev.state == "active"
								then tonumber(ev.squad)
								else nil,
						}
					end
				elseif t == "vault" then -- (iteration 9, team Client) Cheese Vault heist marker
					local e = pois[tonumber(ev.id) or -1]
					if e then
						local ph = tostring(ev.phase or "")
						if ph == "start" and ev.heist == true then
							e.heist = tonumber(ev.squad)
						elseif ph == "done" or ph == "fail" then
							e.heist = nil
						end
					end
				elseif t == "poiDone" then
					local e = pois[tonumber(ev.id) or -1]
					if e then
						e.done = true
					end
				elseif t == "boss" then
					bossId = tonumber(ev.id)
					bossX, bossZ = tonumber(ev.x) or bossX, tonumber(ev.z) or bossZ
				elseif t == "bag" then
					local id = tonumber(ev.id)
					if id then
						bags[id] = { x = tonumber(ev.x) or 0, z = tonumber(ev.z) or 0 }
					end
				elseif t == "bagGone" then
					bags[tonumber(ev.id) or -1] = nil
				elseif t == "gear" then
					local id = tonumber(ev.id)
					if id then
						local item = if type(ev.item) == "table" then ev.item else {}
						groundGear[id] = {
							x = tonumber(ev.x) or 0,
							z = tonumber(ev.z) or 0,
							rarity = tostring(item.rarity or "Common"),
						}
					end
				elseif t == "gearGone" then
					groundGear[tonumber(ev.id) or -1] = nil
				elseif t == "carrier" then
					local id = tonumber(ev.id)
					if id then
						carriers[id] =
							{ x = tonumber(ev.x) or 0, z = tonumber(ev.z) or 0, untilT = tonumber(ev.untilT) }
					end
				elseif t == "carrierEscape" then
					carriers[tonumber(ev.id) or -1] = nil
				elseif t == "storm" then
					State.setStorm(ev)
				elseif t == "portal" then
					if ev.phase == "close" then
						portal = nil
					else
						portal = { x = tonumber(ev.x) or 0, z = tonumber(ev.z) or 0 }
					end
				end
			end
		end)
	)

	local updateArrows: (champs: { any }, cx: number, cz: number, haveHero: boolean) -> ()

	local horde: any = nil
	local function hordeRenderer(): any
		if horde == nil then
			local ok, mod = pcall(require, Client.Controllers.HordeRenderer)
			horde = if ok then mod else false
		end
		return horde or nil
	end

	------------------------------------------------------------------
	-- Hero positions
	------------------------------------------------------------------
	local botModels: { [number]: Model } = {}
	local nextBotScan = 0
	local function scanBots(now: number)
		if now < nextBotScan then
			return
		end
		nextBotScan = now + BOT_SCAN_EVERY
		table.clear(botModels)
		local folder = workspace:FindFirstChild("Bots")
		if folder then
			for _, m in folder:GetChildren() do
				local id = m:GetAttribute("BotId")
				if m:IsA("Model") and type(id) == "number" then
					botModels[id] = m
				end
			end
		end
	end

	local function rootOf(id: number): BasePart?
		local p = Players:GetPlayerByUserId(id)
		if p then
			local char = p.Character
			local r = char and char:FindFirstChild("HumanoidRootPart")
			return if r and r:IsA("BasePart") then r else nil
		end
		return nil
	end

	local function heroPos(id: number): (number?, number?, Instance?)
		local r = rootOf(id)
		if r then
			local pos = r.Position
			return pos.X, pos.Z, r.Parent
		end
		local m = botModels[id]
		if m and m.Parent then
			local ok, cf = pcall(m.GetPivot, m)
			if ok then
				return cf.Position.X, cf.Position.Z, m
			end
		end
		return nil, nil, nil
	end

	------------------------------------------------------------------
	-- World bounty markers (BillboardGui over the hero, pooled)
	------------------------------------------------------------------
	local billboards: { BillboardGui } = {}
	local function billboard(i: number): BillboardGui
		local b = billboards[i]
		if b then
			return b
		end
		local lp = Players.LocalPlayer
		local gui = make("BillboardGui", {
			Name = "TrunkfallBounty",
			AlwaysOnTop = true,
			LightInfluence = 0,
			Size = UDim2.fromOffset(120, 54),
			StudsOffsetWorldSpace = Vector3.new(0, 9, 0),
			MaxDistance = 220,
			ResetOnSpawn = false,
			Enabled = false,
			Parent = lp and lp:FindFirstChildOfClass("PlayerGui"),
		}) :: BillboardGui
		Theme.icon("target", 30, C.red, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0),
			Parent = gui,
		})
		local label = make("TextLabel", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.fromScale(0.5, 1),
			Size = UDim2.fromOffset(120, 20),
			BackgroundTransparency = 1,
			Font = Theme.FONT,
			Text = "BOUNTY +100",
			TextColor3 = C.red,
			TextSize = 16,
			Parent = gui,
		})
		Theme.textStroke(C.white, 1.5).Parent = label
		billboards[i] = gui
		return gui
	end

	------------------------------------------------------------------
	-- Champion edge arrows (own ScreenGui, pooled, refreshed at 10 Hz)
	------------------------------------------------------------------
	local arrowGui: ScreenGui? = nil
	local arrows: { { frame: Frame, icon: Frame, label: TextLabel, key: string } } = {}
	local function arrowAt(i: number, key: string, color: Color3)
		local a = arrows[i]
		if a and a.key == key then
			return a
		end
		if not arrowGui then
			local lp = Players.LocalPlayer
			arrowGui = make("ScreenGui", {
				Name = "TrunkfallChampArrows",
				ResetOnSpawn = false,
				IgnoreGuiInset = true,
				DisplayOrder = 4,
				Parent = lp and lp:FindFirstChildOfClass("PlayerGui"),
			}) :: ScreenGui
		end
		if a == nil then
			local f = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(34, 34),
				BackgroundTransparency = 1,
				Visible = false,
				Parent = arrowGui,
			}) :: Frame
			local label = Theme.label({
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(40, 14),
				TextSize = Theme.TYPE.micro,
				TextColor3 = C.cream,
				Text = "",
				ZIndex = 3,
				Parent = f,
			})
			Theme.textStroke(C.shade, 1.5).Parent = label
			a = { frame = f, icon = f, label = label, key = "" }
			arrows[i] = a
		end
		local arrow = a :: any
		if arrow.icon ~= arrow.frame then
			arrow.icon:Destroy()
		end
		arrow.icon = Theme.icon("arrow", 20, color, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = arrow.frame,
		})
		arrow.key = key
		return arrow
	end
	local function hideArrows(from: number)
		for i = from, #arrows do
			arrows[i].frame.Visible = false
		end
	end
	updateArrows = function(champs: { any }, cx: number, cz: number, haveHero: boolean)
		local cam = workspace.CurrentCamera
		if not haveHero or not cam then
			hideArrows(1)
			return
		end
		local vp = cam.ViewportSize
		local near = Minimap.nearChampions(champs, cx, cz, ARROW_RANGE, nil)
		local used = 0
		for _, n in near do
			if used >= MAX_ARROWS then
				break
			end
			local ch = n.ch
			local wp = Vector3.new(ch.liveX or ch.x, 3, ch.liveZ or ch.z)
			local sp, _onScreen = cam:WorldToViewportPoint(wp)
			local ax, ay, ang = Minimap.edgeArrow(sp.X, sp.Y, sp.Z < 0, vp.X, vp.Y, 30)
			if ax and ay and ang then
				used += 1
				local col = if ch.lair then C.gold else champColor(ch.champId)
				local a = arrowAt(used, ch.champId .. (if ch.lair then "_L" else ""), col)
				a.frame.Position = UDim2.fromOffset(ax, ay)
				a.icon.Rotation = ang + 90
				a.label.Text = string.format("%dm", math.floor(n.d + 0.5))
				-- the distance sits on the inner side of the arrow
				local r = math.rad(ang)
				a.label.Position = UDim2.new(0.5, -math.cos(r) * 22, 0.5, -math.sin(r) * 16)
				a.frame.Visible = true
			end
		end
		hideArrows(used + 1)
	end

	------------------------------------------------------------------
	-- Update loop
	------------------------------------------------------------------
	local acc = 0
	local function update(now: number)
		scanBots(now)
		beginFrame()
		local lp = Players.LocalPlayer
		local myRoot = lp and rootOf(lp.UserId)
		local cx, cz = 0, 0
		if myRoot then
			cx, cz = myRoot.Position.X, myRoot.Position.Z
		end
		local range = Minimap.rangeFor(Minimap.arenaRadius(State.get("run"), State.get("match"), MapDefs))
		-- iteration 5: rotate with the camera (up on the radar = up on screen)
		local yaw = 0
		local cam = workspace.CurrentCamera
		if cam then
			local look = cam.CFrame.LookVector
			yaw = CameraMath.yawFromLook(look.X, look.Z)
		end
		local nx, ny = Minimap.northAt(radius - 10, yaw)
		north.Position = UDim2.new(0.5, nx, 0.5, ny)
		local meId = State.localUserId()
		local match = State.get("match")
		local mine = State.mySquad()
		local bountyCount = 0
		local holders: { [string]: boolean } = {}
		for _, k in State.bountyHolders() do
			holders[k] = true
		end

		local function plotHero(id: number, color: Color3, isMate: boolean)
			local x, z, model = heroPos(id)
			if not x or not z then
				return
			end
			-- (iteration 9, team Client) a cloaked rival Ele-Phantom is not on your radar
			if not isMate and model and model:GetAttribute("Cloaked") == true then
				return
			end
			local bounty = holders[tostring(id)] == true
			if not isMate and not Minimap.inSight(x, z, cx, cz) and not bounty then
				return
			end
			local px, py, clamped = Minimap.project(x, z, cx, cz, range, radius, nil, yaw)
			if clamped and not isMate and not bounty then
				return
			end
			local m = place(if isMate then "mate" else "enemy", px, py)
			m.BackgroundColor3 = color
			if bounty then
				place("bounty", px, py)
				if model and bountyCount < MAX_BILLBOARDS then
					bountyCount += 1
					local bb = billboard(bountyCount)
					bb.Adornee = if model:IsA("Model")
						then (model :: Model).PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
						else model :: any
					bb.Enabled = true
				end
			end
		end

		if type(match) == "table" and type(match.squads) == "table" then
			for _, s in match.squads do
				local c = if SquadColors then SquadColors.rgb(s.id) else s.color
				local col = Color3.fromRGB(c[1], c[2], c[3])
				local isMate = s.id == mine
				if not s.extracted then
					for _, id in s.members do
						if id ~= meId then
							plotHero(id, col, isMate)
						end
					end
				end
			end
		else
			local party = State.get("party")
			if type(party) == "table" then
				for id in party do
					if id ~= meId then
						plotHero(id, C.cheese, true)
					end
				end
			end
		end
		for i = bountyCount + 1, #billboards do
			billboards[i].Enabled = false
			billboards[i].Adornee = nil
		end

		for _, p in pois do
			if p.heist ~= nil and not p.done then -- (iteration 9) heist marker, rim-clamped
				local px, py = Minimap.project(p.x, p.z, cx, cz, range, radius, nil, yaw)
				local m = place("heist", px, py)
				local st = m:FindFirstChildOfClass("UIStroke")
				if st then
					local c = if SquadColors then SquadColors.rgb(p.heist) else nil
					st.Color = if type(c) == "table" then Color3.fromRGB(c[1], c[2], c[3]) else C.gold
					st.Thickness = 2 + math.abs(math.sin(os.clock() * 4)) * 1.5
				end
			end
			if isSiteKind(p.kind) then
				local px, py, clamped = Minimap.project(p.x, p.z, cx, cz, range, radius, nil, yaw)
				if not clamped then
					local m = place("site", px, py)
					local st = m:FindFirstChildOfClass("UIStroke")
					if st then
						st.Color = if p.kind == "champion_lair" then C.gold else C.orange
						st.Transparency = if p.active then 0 else 0.45
					end
					m.Size = if p.kind == "champion_lair"
						then UDim2.fromOffset(12, 12)
						else UDim2.fromOffset(9, 9)
				end
			elseif p.active or p.done then
				local px, py, clamped = Minimap.project(p.x, p.z, cx, cz, range, radius, nil, yaw)
				if not clamped then
					local m = place("poi", px, py)
					m.BackgroundColor3 = poiColor(p.kind)
					m.BackgroundTransparency = if p.done then 0.65 else 0
				end
			end
		end
		for _, b in bags do
			local px, py, clamped = Minimap.project(b.x, b.z, cx, cz, range, radius, nil, yaw)
			if not clamped then
				place("bag", px, py)
			end
		end
		for _, g in groundGear do
			local px, py, clamped = Minimap.project(g.x, g.z, cx, cz, range, radius, nil, yaw)
			if not clamped then
				place("gear", px, py).BackgroundColor3 = Theme.rarityColor(g.rarity)
			end
		end
		local hr = hordeRenderer()
		local serverNow = State.serverNow()
		for id, cr in carriers do
			if cr.untilT and serverNow > cr.untilT + 1 then
				carriers[id] = nil
				continue
			end
			local x, z = cr.x, cr.z
			if hr and type(hr.position) == "function" then
				local ok, hx, hz = pcall(hr.position, id)
				if ok and hx and hz then
					x, z = hx, hz
				end
			end
			local px, py, clamped = Minimap.project(x, z, cx, cz, range, radius, nil, yaw)
			if not clamped then
				place("carrier", px, py)
			end
		end
		local pt = portal
		if pt then
			local px, py = Minimap.project(pt.x, pt.z, cx, cz, range, radius, nil, yaw)
			place("portal", px, py)
		end
		local bid = bossId
		if bid and State.get("boss") ~= nil then
			local h = hordeRenderer()
			local bx, bz = nil, nil
			if h and type(h.position) == "function" then
				local ok, x, z = pcall(h.position, bid)
				if ok then
					bx, bz = x, z
				end
			end
			if bx == nil then
				bx, bz = bossX, bossZ
			end
			local px, py = Minimap.project(bx :: number, bz :: number, cx, cz, range, radius, nil, yaw)
			place("boss", px, py)
		end
		local champs = if type(match) == "table" and type(match.champions) == "table"
			then match.champions
			else {}
		for _, ch in champs do
			local x, z = ch.x, ch.z
			if hr and type(hr.position) == "function" and ch.id then
				local ok, hx, hz = pcall(hr.position, ch.id)
				if ok and hx and hz then
					x, z = hx, hz
				end
			end
			ch.liveX, ch.liveZ = x, z
			local px, py = Minimap.project(x, z, cx, cz, range, radius, nil, yaw)
			local m = place(champPool(ch.champId, ch.lair), px, py)
			local ring = hpRings[m]
			if ring then
				ring.set(ch.hpFrac)
			end
		end
		-- v4 storm ring (inside the radar only) and the safe centre
		local storm = State.get("storm")
		if type(storm) == "table" then
			local sNow = State.serverNow()
			local r = HudMath.stormRadius(storm, sNow)
			for _, pt in HudMath.ringPoints(storm.cx, storm.cz, r, STORM_DOTS) do
				local px, py, clamped = Minimap.project(pt[1], pt[2], cx, cz, range, radius, nil, yaw)
				if not clamped then
					place("storm", px, py)
				end
			end
			if storm.toR < r - 1 then
				for _, pt in HudMath.ringPoints(storm.cx, storm.cz, storm.toR, STORM_DOTS) do
					local px, py, clamped = Minimap.project(pt[1], pt[2], cx, cz, range, radius, nil, yaw)
					if not clamped then
						place("stormNext", px, py)
					end
				end
			end
			local px, py, clamped = Minimap.project(storm.cx, storm.cz, cx, cz, range, radius, nil, yaw)
			if clamped then
				place("stormCentre", px, py)
			end
		end
		-- v4 squad pings
		for _, pg in State.livePings() do
			if pg.chat == nil then
				local px, py = Minimap.project(pg.x, pg.z, cx, cz, range, radius, nil, yaw)
				local m = place("ping", px, py) :: TextLabel
				m.BackgroundColor3 = Color3.fromRGB(pg.color[1], pg.color[2], pg.color[3])
				m.Text = if pg.kind == "enemy" then "!" elseif pg.kind == "help" then "+" else "•"
			end
		end
		endFrame()
		updateArrows(champs, cx, cz, myRoot ~= nil)
		-- publish what the radar knows (objective arrow, context pings)
		local poiList = {}
		for _, pp in pois do
			if not isSiteKind(pp.kind) then
				table.insert(poiList, { x = pp.x, z = pp.z, done = pp.done, label = poiName(pp.kind) })
			end
		end
		State.setMarks({
			pois = poiList,
			portal = portal,
			boss = if bid and State.get("boss") ~= nil then { x = bossX, z = bossZ } else nil,
			champions = champs,
			heroX = if myRoot then cx else nil,
			heroZ = if myRoot then cz else nil,
		})
	end

	local function reset()
		hideArrows(1)
		table.clear(pois)
		table.clear(bags)
		table.clear(groundGear)
		table.clear(carriers)
		bossId = nil
		portal = nil
		for _, b in billboards do
			b.Enabled = false
			b.Adornee = nil
		end
	end

	table.insert(
		conns,
		RunService.RenderStepped:Connect(function(dt)
			local phase = State.phase()
			local show = phase ~= nil and phase ~= "Lobby" and phase ~= "Results"
			holder.Visible = show
			if not show then
				hideArrows(1)
				if phase == "Lobby" or phase == nil then
					reset()
				end
				return
			end
			acc += dt
			if acc < UPDATE_EVERY then
				return
			end
			acc = 0
			update(os.clock())
		end)
	)

	return {
		frame = holder,
		destroy = function()
			for _, c in conns do
				c:Disconnect()
			end
			table.clear(conns)
			for _, b in billboards do
				b:Destroy()
			end
			table.clear(billboards)
			if arrowGui then
				arrowGui:Destroy()
			end
			holder:Destroy()
		end,
	}
end

return MinimapUI
