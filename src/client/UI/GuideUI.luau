--!strict
-- In-game Guide (owner request 2026-12): a scrollable "how the game works" panel.
-- Text lives in Shared Config/Guide (pure, GuideData.spec); this file only draws it.
--
--   * Section tabs along the top (a horizontal scroller, so they fit phones), the
--     chosen section below in a vertical scroller.
--   * Controls: the fixed keys from Config/Guide plus every remappable action with
--     its live key (Util/Keybinds + State.binds); touch / gamepad lines instead on
--     those devices (Device.mode).
--   * Opened from the lobby bar's "?" (UI/LobbyUI), the "?" button this module
--     shows during a run (top-right, left of the minimap), and F1 on a keyboard
--     while no remappable action is bound to F1.
-- GuideUI.open(sectionId?) / close() / toggle().

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Client = script.Parent.Parent
local Theme = require(script.Parent.Theme)
local Keybinds = require(Client.Util.Keybinds)
local Device = require(Client.Util.Device)
local UiSizes = require(Client.Util.UiSizes)
local State = require(Client.Controllers.State)

local GuideUI = {}

local C = Theme.C
local SCREEN = "TrunkfallGuide"
local OPEN_KEY = "F1"

local Guide: any = nil
do
	local ok, mod = pcall(function()
		return require(
			ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Guide") :: any
		)
	end)
	if ok and type(mod) == "table" then
		Guide = mod
	else
		warn("[Trunkfall] GuideUI: Config/Guide missing: " .. tostring(mod))
	end
end

local screen: any = nil
local modal: Frame? = nil
local runButton: TextButton? = nil
local unsubs: { () -> () } = {}
local conns: { RBXScriptConnection } = {}
local current = "goal"
local render: () -> () = function() end

function GuideUI.open(sectionId: string?)
	if not modal then
		return
	end
	if sectionId and Guide and Guide.get(sectionId) then
		current = sectionId
	end
	modal.Visible = true
	Theme.popIn(modal)
	render()
end

function GuideUI.close()
	if modal then
		modal.Visible = false
	end
end

function GuideUI.toggle()
	if modal and modal.Visible then
		GuideUI.close()
	else
		GuideUI.open()
	end
end

-- Lines for the Controls section on this device.
local function controlLines(base: { string }): { string }
	local mode = Device.mode()
	if mode == "touch" then
		return table.clone(Guide.TOUCH_CONTROLS)
	elseif mode == "gamepad" then
		return table.clone(Guide.PAD_CONTROLS)
	end
	local out = table.clone(base)
	local cfg = State.bindsCfg()
	if cfg then
		table.insert(out, "Your keys:")
		local map = State.binds()
		for _, action in cfg.BIND_ACTIONS :: { string } do
			table.insert(
				out,
				string.format("• %s: %s", Keybinds.LABEL[action] or action, Keybinds.keyLabel(map[action]))
			)
		end
	end
	return out
end

-- True while some remappable action uses F1 (then F1 is that action's key).
local function f1Taken(): boolean
	for _, key in State.binds() do
		if key == OPEN_KEY then
			return true
		end
	end
	return false
end

function GuideUI.init()
	if screen or not Guide then
		return
	end
	-- menu text floor (Theme.MENU_SCREENS) for this screen too
	Theme.MENU_SCREENS[SCREEN] = true
	screen = Theme.screen(SCREEN, 42)
	local touch = Theme.TOUCH
	local W, H = 620, 640
	local m = Theme.panel({
		Name = "Guide",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		Visible = false,
		Parent = screen.root,
	})
	table.insert(unsubs, Theme.fitFrame(screen, m, W, H, 10))
	modal = m
	local title = Theme.label({
		Position = UDim2.fromOffset(16, 6),
		Size = UDim2.new(1, -(touch + 40), 0, 38),
		TextSize = 26,
		TextColor3 = C.ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "📖 Guide",
		Parent = m,
	})
	Theme.header(title)
	Theme.button("✕", C.red, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 6),
		Size = UDim2.fromOffset(touch, touch),
		TextColor3 = C.white,
		Parent = m,
	}, GuideUI.close)

	-- section tabs: one horizontal row that scrolls on narrow screens
	local top = math.max(52, touch + 12)
	local tabRow = Theme.scroller({
		Position = UDim2.fromOffset(14, top),
		Size = UDim2.new(1, -28, 0, touch + 10),
		ScrollingDirection = Enum.ScrollingDirection.X,
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollBarThickness = 6,
		Parent = m,
	})
	Theme.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Top).Parent =
		tabRow
	local tabs: { [string]: TextButton } = {}
	for i, s in Guide.SECTIONS :: { any } do
		local id = s.id
		local b = Theme.pill(s.icon .. " " .. s.title, C.creamDark, {
			LayoutOrder = i,
			Size = UDim2.fromOffset(0, touch),
			AutomaticSize = Enum.AutomaticSize.X,
			TextSize = 16,
			TextWrapped = false,
			Parent = tabRow,
		}, function()
			current = id
			render()
		end)
		Theme.padding(12, 0).Parent = b
		tabs[id] = b
	end

	-- the chosen section
	local bodyTop = top + touch + 18
	local scroll = Theme.scroller({
		Position = UDim2.fromOffset(14, bodyTop),
		Size = UDim2.new(1, -28, 1, -(bodyTop + 12)),
		Parent = m,
	})
	Theme.list(Enum.FillDirection.Vertical, 8, Enum.HorizontalAlignment.Left).Parent = scroll
	Theme.padding(4, 4).Parent = scroll
	local lineLabels: { TextLabel } = {}
	local heading = Theme.label({
		LayoutOrder = 0,
		Size = UDim2.new(1, -14, 0, 32),
		TextSize = 24,
		TextColor3 = C.ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = scroll,
	})

	local function lineLabel(i: number): TextLabel
		local l = lineLabels[i]
		if not l then
			l = Theme.label({
				LayoutOrder = i,
				Size = UDim2.new(1, -14, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				TextSize = 16,
				Font = Theme.FONT_BODY,
				TextColor3 = C.brown,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				Parent = scroll,
			})
			lineLabels[i] = l
		end
		return l
	end

	render = function()
		local s = Guide.get(current) or Guide.SECTIONS[1]
		current = s.id
		for id, b in tabs do
			b.BackgroundColor3 = if id == current then C.cheese else C.creamDark
		end
		heading.Text = s.icon .. " " .. s.title
		local lines: { string } = if s.id == "controls" then controlLines(s.body) else s.body
		for i, text in lines do
			local l = lineLabel(i)
			l.Visible = true
			l.Text = text
			-- bullets read as body text, other lines as small sub-headings
			local bullet = string.sub(text, 1, #"• ") == "• "
			l.Font = if bullet then Theme.FONT_BODY else Theme.FONT
			l.TextColor3 = if bullet then C.brown else C.ink
		end
		for i = #lines + 1, #lineLabels do
			lineLabels[i].Visible = false
		end
		scroll.CanvasPosition = Vector2.zero
		local tab = tabs[current]
		if tab then
			-- keep the chosen tab in view on narrow screens
			local x = tab.AbsolutePosition.X - tabRow.AbsolutePosition.X + tabRow.CanvasPosition.X
			local maxX = math.max(0, tabRow.AbsoluteCanvasSize.X - tabRow.AbsoluteWindowSize.X)
			if
				x < tabRow.CanvasPosition.X
				or x + tab.AbsoluteSize.X > tabRow.CanvasPosition.X + tabRow.AbsoluteWindowSize.X
			then
				tabRow.CanvasPosition = Vector2.new(math.clamp(x - 8, 0, maxX), 0)
			end
		end
	end

	-- in-run "?" button (the lobby has its own on the lobby bar)
	local dense = Theme.dense()
	local Z = UiSizes.hud(dense, touch)
	local btn = Theme.pill("?", C.cream, {
		Name = "GuideButton",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(Z.margin + Z.minimap + 8), 0, 10),
		Size = UDim2.fromOffset(touch, touch),
		TextSize = 24,
		Visible = false,
		Parent = screen.root,
	}, GuideUI.toggle)
	Theme.tooltip(btn, "Guide: how the game works" .. (if Device.mode() == "kbm" then " (F1)." else "."))
	runButton = btn
	local function phase()
		if runButton then
			runButton.Visible = not State.inLobby()
		end
	end
	table.insert(unsubs, State.subscribe("run", phase))
	phase()

	table.insert(
		conns,
		UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
			if processed or input.KeyCode ~= Enum.KeyCode.F1 or f1Taken() then
				return
			end
			GuideUI.toggle()
		end)
	)
	table.insert(
		unsubs,
		State.onBinds(function()
			if modal and modal.Visible and current == "controls" then
				render()
			end
		end)
	)
	local modeConn = Device.modeChanged:Connect(function()
		if modal and modal.Visible and current == "controls" then
			render()
		end
	end)
	table.insert(unsubs, function()
		modeConn:Disconnect()
	end)
end

function GuideUI.destroy()
	for _, u in unsubs do
		u()
	end
	table.clear(unsubs)
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	if screen then
		screen.destroy()
		screen = nil
	end
	modal = nil
	runButton = nil
end

return GuideUI
