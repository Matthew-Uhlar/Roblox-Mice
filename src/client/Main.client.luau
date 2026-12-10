--!strict
-- Client bootstrap (StarterPlayerScripts.Client.Main). Requires and inits
-- every controller and UI in order. Each one is isolated: a require or init
-- error is logged and the rest still start. Inits run in their own thread
-- so one that yields (e.g. waiting for remotes) can't stall the others.

local StarterGui = game:GetService("StarterGui")

local Client = script.Parent
local Controllers = Client:WaitForChild("Controllers")
local UI = Client:WaitForChild("UI")

-- Order matters: State first (it wires the S2C remotes the UIs read), then
-- world controllers, then UI.
local MODULES: { { name: string, path: () -> Instance? } } = {
	{
		name = "State",
		path = function()
			return Controllers:FindFirstChild("State")
		end,
	},
	{
		name = "CameraController",
		path = function()
			return Controllers:FindFirstChild("CameraController")
		end,
	},
	{
		name = "HordeRenderer",
		path = function()
			return Controllers:FindFirstChild("HordeRenderer")
		end,
	},
	{
		name = "FxController",
		path = function()
			return Controllers:FindFirstChild("FxController")
		end,
	},
	{
		name = "BuildRenderer", -- iteration 6: Tinkerphant turrets / barricades
		path = function()
			return Controllers:FindFirstChild("BuildRenderer")
		end,
	},
	{
		name = "AimRenderer", -- iteration 7 (§B1): hold-to-aim ability preview
		path = function()
			return Controllers:FindFirstChild("AimRenderer")
		end,
	},
	{
		name = "GameFeel", -- iteration 7 (§B2): hit-stop, impact shakes, cast sounds
		path = function()
			return Controllers:FindFirstChild("GameFeel")
		end,
	},
	{
		name = "SoundController",
		path = function()
			return Controllers:FindFirstChild("SoundController")
		end,
	},
	{
		name = "HeroTags",
		path = function()
			return Controllers:FindFirstChild("HeroTags")
		end,
	},
	{
		name = "LobbyLook", -- iter 6 (team Look): lobby look swap puff
		path = function()
			return Controllers:FindFirstChild("LobbyLook")
		end,
	},
	{
		name = "ChatTags",
		path = function()
			return Controllers:FindFirstChild("ChatTags")
		end,
	},
	{
		name = "InputController",
		path = function()
			return Controllers:FindFirstChild("InputController")
		end,
	},
	{
		name = "HudUI",
		path = function()
			return UI:FindFirstChild("HudUI")
		end,
	},
	{
		name = "CombatHudUI",
		path = function()
			return UI:FindFirstChild("CombatHudUI")
		end,
	},
	{
		name = "HerdHudUI", -- iteration 9 (team Client): Cheese Vault heist bar + Herd Formation chip
		path = function()
			return UI:FindFirstChild("HerdHudUI")
		end,
	},
	{
		name = "RunShopUI",
		path = function()
			return UI:FindFirstChild("RunShopUI")
		end,
	},
	{
		name = "Toasts",
		path = function()
			return UI:FindFirstChild("Toasts")
		end,
	},
	{
		name = "LobbyUI",
		path = function()
			return UI:FindFirstChild("LobbyUI")
		end,
	},
	{
		name = "VoteUI",
		path = function()
			return UI:FindFirstChild("VoteUI")
		end,
	},
	{
		name = "UpgradeUI",
		path = function()
			return UI:FindFirstChild("UpgradeUI")
		end,
	},
	{
		name = "ShopUI",
		path = function()
			return UI:FindFirstChild("ShopUI")
		end,
	},
	{
		name = "ProgressUI",
		path = function()
			return UI:FindFirstChild("ProgressUI")
		end,
	},
	{
		name = "HeroUI",
		path = function()
			return UI:FindFirstChild("HeroUI")
		end,
	},
	{
		name = "GemsUI",
		path = function()
			return UI:FindFirstChild("GemsUI")
		end,
	},
	{
		name = "ResultsUI",
		path = function()
			return UI:FindFirstChild("ResultsUI")
		end,
	},
	{
		name = "ScoreboardUI",
		path = function()
			return UI:FindFirstChild("ScoreboardUI")
		end,
	},
	{
		name = "ExtractUI",
		path = function()
			return UI:FindFirstChild("ExtractUI")
		end,
	},
	{
		name = "ShopCartUI",
		path = function()
			return UI:FindFirstChild("ShopCartUI")
		end,
	},
	{
		name = "PerkTreeUI",
		path = function()
			return UI:FindFirstChild("PerkTreeUI")
		end,
	},
	{
		name = "SquadAlertsUI", -- iteration 7: death recap card + downed-squadmate arrows
		path = function()
			return UI:FindFirstChild("SquadAlertsUI")
		end,
	},
	{
		name = "ControlsUI", -- iteration 8: keybinds + phone smart-cast
		path = function()
			return UI:FindFirstChild("ControlsUI")
		end,
	},
	-- iteration 5 Phase B
	{
		name = "SettingsUI",
		path = function()
			return UI:FindFirstChild("SettingsUI")
		end,
	},
	{
		name = "GuideUI", -- in-game Guide (lobby "?" / in-run "?" / F1)
		path = function()
			return UI:FindFirstChild("GuideUI")
		end,
	},
	{
		name = "MeterUI",
		path = function()
			return UI:FindFirstChild("MeterUI")
		end,
	},
	{
		name = "Onboarding",
		path = function()
			return UI:FindFirstChild("Onboarding")
		end,
	},
}

-- Our HUD replaces the default health bar; the backpack would steal keys 1/2/3.
local function setCoreGui()
	for _ = 1, 10 do
		local ok = pcall(function()
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
		end)
		if ok then
			return
		end
		task.wait(0.5)
	end
end
task.spawn(setCoreGui)

-- v2: during a squad match Tab opens our scoreboard (iteration 5: and in every
-- run our damage meter), so the Roblox player list is hidden while a run is on
-- and restored in the lobby.
local playerListUnsub: (() -> ())? = nil
local function watchPlayerList()
	local okState, State = pcall(require, Controllers:WaitForChild("State"))
	if not okState or type(State) ~= "table" then
		return
	end
	-- iteration 5: hidden during EVERY run (Tab opens our damage meter there),
	-- shown again in the lobby.
	local last: boolean? = nil
	local function apply()
		local phase = State.phase()
		local inRun = phase ~= nil and phase ~= "Lobby"
		local want = not inRun and type(State.get("match")) ~= "table"
		if want ~= last then
			last = want
			pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, want)
			end)
		end
	end
	local unMatch = State.subscribe("match", apply)
	local unRun = State.subscribe("run", apply)
	apply()
	playerListUnsub = function()
		unMatch()
		unRun()
	end
end
task.spawn(watchPlayerList)

local loaded: { [string]: any } = {}

for _, entry in MODULES do
	local inst = entry.path()
	if not inst or not inst:IsA("ModuleScript") then
		warn("[Trunkfall] client module missing: " .. entry.name)
		continue
	end
	local ok, mod = pcall(require, inst)
	if not ok then
		warn("[Trunkfall] failed to require " .. entry.name .. ": " .. tostring(mod))
		continue
	end
	loaded[entry.name] = mod
	if type(mod) == "table" and type(mod.init) == "function" then
		-- task.spawn runs synchronously until the first yield, so init order holds.
		task.spawn(function()
			local okInit, err = xpcall(mod.init, debug.traceback)
			if not okInit then
				warn("[Trunkfall] " .. entry.name .. ".init failed:\n" .. tostring(err))
			end
		end)
	end
end

-- Clean up everything if the script is ever destroyed (e.g. hot reload in Studio).
script.Destroying:Connect(function()
	if playerListUnsub then
		playerListUnsub()
		playerListUnsub = nil
	end
	for _, entry in MODULES do
		local mod = loaded[entry.name]
		if type(mod) == "table" and type(mod.destroy) == "function" then
			pcall(mod.destroy)
		end
	end
end)
