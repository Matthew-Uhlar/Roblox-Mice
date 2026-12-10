--!strict
-- Settings panel (iteration 5 Phase B #3): Effects (Full / Reduced / Off) and
-- Decor (Full / Low), applied live (State.setGfx -> State "gfx": FxController
-- drives Visuals/Particles + Juice, CameraController drives DetailLevel +
-- GroundScatter) and saved with SetSetting("fx" | "decor", value).
-- Opened from the lobby bar's ⚙ button (LobbyUI) and the in-run ⚙ on the
-- damage meter strip (MeterUI): SettingsUI.open() / close() / toggle().
-- Iteration 7 (§B2): Screen shake and Cast sounds (Full / Low / Off,
-- Util/GameFeel), State.setFeel: saved when the server allowlists the key,
-- else kept for the session.
-- Iteration 11: Camera angle and Camera distance steppers (Util/CameraSettings):
-- State "camPick" applies at once (CameraController), saved with a debounced
-- SetSetting("camPitch" | "camDist", value). The rows sit in a scroller, so the
-- panel still works when the screen caps its height (phones).

local Client = script.Parent.Parent
local Theme = require(script.Parent.Theme)
local AnimatedIcon = require(script.Parent.AnimatedIcon)
local GfxSettings = require(Client.Util.GfxSettings)
local GameFeel = require(Client.Util.GameFeel)
local CameraSettings = require(Client.Util.CameraSettings)
local Remotes = require(Client.Util.Remotes)
local State = require(Client.Controllers.State)

local SettingsUI = {}

local C = Theme.C
local make = Theme.make

local screen: any = nil
local modal: Frame? = nil
local unsubs: { () -> () } = {}
local render: () -> () = function() end

-- iteration 11: camera settings. Applied at once (State "camPick"); the save
-- waits SEND_DELAY s so quick − / + taps send one SetSetting per key (the
-- server rate-limits SetSetting to 2/s).
local SEND_DELAY = 0.6
local sendTokens: { [string]: number } = {}
function SettingsUI.camera(): CameraSettings.Cam
	return CameraSettings.fromProfile(State.get("profile"), State.get("camPick"))
end

function SettingsUI.setCamera(key: string, value: any)
	local v = CameraSettings.sanitize(key, value)
	if not v then
		return
	end
	local cur = State.get("camPick")
	local pickT = if type(cur) == "table" then table.clone(cur) else {}
	pickT[key] = v
	State.set("camPick", pickT)
	local token = (sendTokens[key] or 0) + 1
	sendTokens[key] = token
	task.delay(SEND_DELAY, function()
		if sendTokens[key] == token and Remotes.C2S.SetSetting then
			Remotes.fire(Remotes.C2S.SetSetting, key, v)
		end
	end)
end

function SettingsUI.open()
	if modal then
		modal.Visible = true
		Theme.popIn(modal)
		render()
	end
end

function SettingsUI.close()
	if modal then
		modal.Visible = false
	end
end

function SettingsUI.toggle()
	if modal and modal.Visible then
		SettingsUI.close()
	else
		SettingsUI.open()
	end
end

function SettingsUI.init()
	if screen then
		return
	end
	screen = Theme.screen("TrunkfallSettings", 40)
	local touch = Theme.TOUCH
	local rowH = math.max(90, touch + 40) -- live readability fix (was 84 / touch + 36)
	local y0 = math.max(52, touch + 12)
	local ROWS = 8 -- iteration 7: + Screen shake, Cast sounds, Models, Ability casting; 11: + camera x2
	local W, H = 520, y0 + ROWS * (rowH + 10) + 14
	local m = Theme.panel({
		Name = "Settings",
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
		Size = UDim2.new(1, -(touch + 200), 0, 38),
		TextSize = 26,
		TextColor3 = C.ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "⚙ Settings",
		Parent = m,
	})
	Theme.header(title)
	-- iteration 8: ⌨ Controls (keybinds, phone smart-cast): UI/ControlsUI
	Theme.button("⌨ Controls", C.creamDark, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(touch + 20), 0, 6),
		Size = UDim2.fromOffset(150, touch),
		TextSize = 16,
		Parent = m,
	}, function()
		local ok, Controls = pcall(require, script.Parent:FindFirstChild("ControlsUI") :: any)
		if ok and type(Controls) == "table" then
			SettingsUI.close()
			Controls.open()
		end
	end)
	Theme.button("✕", C.red, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 6),
		Size = UDim2.fromOffset(touch, touch),
		TextColor3 = C.white,
		Parent = m,
	}, SettingsUI.close)
	-- iteration 11: the rows scroll when the screen caps the panel's height
	local list = Theme.scroller({
		Name = "Rows",
		Position = UDim2.fromOffset(0, y0),
		Size = UDim2.new(1, 0, 1, -(y0 + 4)),
		Parent = m,
	})
	local function rowY(i: number): number
		return (i - 1) * (rowH + 10)
	end

	type Row = {
		key: string,
		feel: boolean?,
		values: { string },
		labels: { [string]: string },
		buttons: { [string]: TextButton },
	}
	local rows: { Row } = {}
	-- a row card with its icon, name and sub line; returns the card and the
	-- control holder under the sub line
	local function card(y: number, key: string, name: string, sub: string): (Frame, Frame)
		local f = make("Frame", {
			Position = UDim2.fromOffset(14, y),
			Size = UDim2.new(1, -28, 0, rowH),
			BackgroundColor3 = C.cream,
			Parent = list,
		}) :: Frame
		Theme.corner(10).Parent = f
		Theme.stroke(C.brown, 2).Parent = f
		Theme.skinCard(f)
		-- animated row icon in place of the name's emoji, once uploaded
		local icon = AnimatedIcon.new(AnimatedIcon.forMenu("settings." .. key), 24, {
			Position = UDim2.fromOffset(8, 3),
			ZIndex = 2,
			Parent = f,
		})
		Theme.label({
			Position = UDim2.fromOffset(if icon then 38 else 10, 4),
			Size = UDim2.new(1, if icon then -48 else -20, 0, 22),
			TextSize = 18,
			TextColor3 = C.ink,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = if icon then AnimatedIcon.Math.stripLead(name) else name,
			Parent = f,
		})
		Theme.label({
			Position = UDim2.fromOffset(10, 26),
			Size = UDim2.new(1, -20, 0, 24),
			TextSize = 14, -- live readability fix: was 12 in a 16 box
			Font = Theme.FONT_BODY,
			TextColor3 = C.brown,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Text = sub,
			Parent = f,
		})
		local holder = make("Frame", {
			Position = UDim2.fromOffset(10, 52),
			Size = UDim2.new(1, -20, 1, -58),
			BackgroundTransparency = 1,
			Parent = f,
		}) :: Frame
		return f, holder
	end
	local function row(
		y: number,
		key: string,
		name: string,
		sub: string,
		values: { string },
		labels: { [string]: string },
		feel: boolean?
	)
		local _, holder = card(y, key, name, sub)
		Theme.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Left).Parent = holder
		local r: Row = { key = key, feel = feel, values = values, labels = labels, buttons = {} }
		for i, v in values do
			r.buttons[v] = Theme.pill(labels[v] or v, C.creamDark, {
				LayoutOrder = i,
				Size = UDim2.new(1 / #values, -8, 1, 0),
				TextSize = 16,
				Parent = holder,
			}, function()
				if feel then
					State.setFeel(key, v)
				else
					State.setGfx(key, v)
				end
			end)
		end
		table.insert(rows, r)
	end
	row(
		rowY(1),
		"fx",
		"✨ Effects",
		"Particles and pops. Danger zones always show.",
		GfxSettings.FX,
		GfxSettings.FX_LABEL
	)
	row(
		rowY(2),
		"decor",
		"🌿 Decor",
		"Floor scatter and props. Low runs faster.",
		GfxSettings.DECOR,
		GfxSettings.DECOR_LABEL
	)
	row(
		rowY(3),
		"shake",
		"📳 Screen shake",
		"Camera shake and hit-stop on big hits.",
		GameFeel.SHAKE,
		GameFeel.SHAKE_LABEL,
		true
	)
	row(
		rowY(4),
		"castSfx",
		"🔊 Cast sounds",
		"Ability sounds, yours and your squad's.",
		GameFeel.CAST,
		GameFeel.CAST_LABEL,
		true
	)
	-- iteration 7 (team Mesh): mesh creatures or the classic part models
	row(
		rowY(5),
		"models",
		"🐭 Models",
		"Detailed meshes or Classic blocky models.",
		GfxSettings.MODELS,
		GfxSettings.MODELS_LABEL
	)
	-- iteration 7 (team Client, QC): cast on press, or hold to aim and cast on release
	row(
		rowY(6),
		"castMode",
		"🎯 Ability casting",
		"Quick: cast on press. Hold to aim: preview, cast on release.",
		GameFeel.CAST_MODE,
		GameFeel.CAST_MODE_LABEL,
		true
	)

	-- iteration 11: Camera angle / Camera distance steppers (− value +, Reset)
	type Stepper = { key: string, minus: TextButton, plus: TextButton, reset: TextButton, value: TextLabel }
	local steppers: { Stepper } = {}
	local function stepper(y: number, key: string, name: string, sub: string)
		local _, holder = card(y, key, name, sub)
		local bw = math.max(touch, 52)
		local function step(dir: number)
			SettingsUI.setCamera(key, CameraSettings.step(key, (SettingsUI.camera() :: any)[key], dir))
		end
		local minus = Theme.pill("−", C.creamDark, {
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.new(0, bw, 1, 0),
			TextSize = 20,
			Parent = holder,
		}, function()
			step(-1)
		end)
		local value = Theme.label({
			Position = UDim2.fromOffset(bw + 8, 0),
			Size = UDim2.new(1, -(3 * bw + 40), 1, 0),
			TextSize = 18,
			TextColor3 = C.ink,
			Text = "",
			Parent = holder,
		})
		local plus = Theme.pill("+", C.creamDark, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -(bw + 16), 0, 0),
			Size = UDim2.new(0, bw, 1, 0),
			TextSize = 20,
			Parent = holder,
		}, function()
			step(1)
		end)
		local reset = Theme.pill("Reset", C.creamDark, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.new(0, bw + 8, 1, 0),
			TextSize = 14,
			Parent = holder,
		}, function()
			SettingsUI.setCamera(
				key,
				if key == "camPitch" then CameraSettings.DEFAULT_PITCH else CameraSettings.DEFAULT_DIST
			)
		end)
		table.insert(steppers, { key = key, minus = minus, plus = plus, reset = reset, value = value })
	end
	stepper(rowY(7), "camPitch", "🎥 Camera angle", "Higher looks more straight down. Default 55°.")
	stepper(
		rowY(8),
		"camDist",
		"🔭 Camera distance",
		"Starting zoom, default 100%. Scroll or pinch still zooms."
	)
	list.CanvasSize = UDim2.fromOffset(0, rowY(ROWS + 1) + 4)
	list.AutomaticCanvasSize = Enum.AutomaticSize.None

	render = function()
		local g = State.gfx()
		local fl = State.feel()
		for _, r in rows do
			local cur = if r.feel then (fl :: any)[r.key] else (g :: any)[r.key]
			for v, b in r.buttons do
				b.BackgroundColor3 = if v == cur then C.cheese else C.creamDark
				b.Text = (if v == cur then "✔ " else "") .. (r.labels[v] or v)
			end
		end
		local cam = SettingsUI.camera() :: any
		for _, st in steppers do
			local cur = cam[st.key]
			st.value.Text = CameraSettings.label(st.key, cur)
			st.minus.BackgroundColor3 = if CameraSettings.canStep(st.key, cur, -1)
				then C.creamDark
				else C.cream
			st.plus.BackgroundColor3 = if CameraSettings.canStep(st.key, cur, 1) then C.creamDark else C.cream
			st.reset.BackgroundColor3 = if CameraSettings.isDefault(st.key, cur) then C.cream else C.cheese
		end
	end
	table.insert(unsubs, State.subscribe("gfx", render, true))
	table.insert(unsubs, State.subscribe("profile", render))
	table.insert(unsubs, State.subscribe("feel", render))
	table.insert(unsubs, State.subscribe("camPick", render))
end

function SettingsUI.destroy()
	for _, u in unsubs do
		u()
	end
	table.clear(unsubs)
	if screen then
		screen.destroy()
		screen = nil
	end
	modal = nil
end

return SettingsUI
