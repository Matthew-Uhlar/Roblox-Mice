--!strict
-- Remotes: thin server-side senders over src/shared/Net.luau. Payload shapes
-- follow the comments in Net.S2C; this module only adds typing and targeting.
--
-- Note for the client (Team C): payloads keyed by userId (Lobby.players,
-- PartyHud) use STRING keys, tostring(userId). Roblox converts non-sequential
-- numeric table keys to strings over remotes anyway, so we do it explicitly.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared:WaitForChild("Net")) :: any

local Remotes = {}

export type VoteOpenPayload = { kind: string, options: { any }, endsAt: number }
export type UpgradeOfferPayload = {
	offerId: number,
	cards: { any },
	rerollsLeft: number,
	queued: number?,
	source: string?, -- nil (level-up) | "chest" (Elite Camp) | "pantry" (Grandma's Pantry)
}
export type PlayerHudPayload = {
	hp: number,
	maxHp: number,
	level: number,
	xp: number,
	xpToNext: number,
	abilityReadyAt: number,
	downed: boolean,
	downedUntil: number?,
	secondWinds: number,
	secondWindReady: boolean?,
	rerolls: number?,
}
export type PartyEntry = {
	name: string,
	classId: string,
	hp: number,
	maxHp: number,
	downed: boolean,
	level: number,
	dead: boolean?,
	isBot: boolean?,
}
export type LobbyEntry = {
	name: string,
	classId: string,
	ready: boolean,
	inRun: boolean?,
	isBot: boolean?,
	botFill: boolean?,
	playAgain: boolean?,
	sittingOut: boolean?, -- un-readied: not in the next start
	needsReady: boolean?, -- AFK-capped (or sitting out): won't be auto-started
	squad: number?, -- v2: the squad this player would start in
	ability: string?, -- v2: chosen alternate ability (profile.classes[classId].ability)
	skin: string?, -- v2: chosen class skin (profile.classes[classId].skin)
	partyId: number?, -- v2: friends who came together share it
}
export type LobbySquad = {
	id: number,
	name: string,
	color: { number },
	members: { string }, -- tostring(id), humans and bots
}
export type LobbyPayload = {
	players: { [string]: LobbyEntry },
	squads: { LobbySquad }?, -- v2: the 4 squads the next start would seat
	seats: number?, -- v2: 12
	yourSquad: number?,
	startsAt: number?,
	runActive: boolean?,
	runInfo: { endsAt: number, stage: number, stages: number }?, -- while a match runs (QC-A minor 6)
	autoStart: boolean?,
	botFill: boolean?,
	botFillAny: boolean?,
	botCount: number?,
	-- Pressure board (GDD §3.7): the EFFECTIVE board, built by LobbyService
	pressure: {
		board: { [string]: number },
		points: number,
		leaderId: number?,
		unlocked: boolean,
		youUnlocked: boolean?,
	}?,
}
export type ResultsPayload = {
	outcome: string,
	cheeseEarned: number,
	xpEarned: number,
	cycle: number,
	stage: number,
	bossesKilled: number,
	duration: number,
	cheeseMult: number?,
	-- v2 squads
	result: string?, -- "extracted" | "lastHerd" | "eliminated" | "left" | "aborted" | "unfinished"
	squad: number?,
	classId: string?,
	classXp: number?,
	kills: number?,
	downs: number?,
	stagesCleared: number?,
	lastHerd: boolean?,
	placement: number?, -- 1..4 squad placement
	pressurePoints: number?,
	-- v4 (team M2)
	won: boolean?, -- Last Herd, or an extraction at stage >= 3 (stats.wins)
	bestStage: number?,
	championKills: number?,
	secured: number?, -- cheese secured mid-run (25% of champion / vault / boss rewards)
	rookie: boolean?,
	-- iteration 1 (P-9, P-8)
	mice: number?,
	championAssists: number?, -- champions the hero's squad hit
	pois: number?,
	rivalsDowned: number?,
	seconds: number?, -- seconds of waves and boss played
	rindsEarned: number?,
	breakdown: {
		runCheese: number, -- the payout before boosts
		secured: number,
		boostMult: number,
		cheese: number, -- = cheeseEarned
		firstExtraction: any?, -- from DataService.awardRun's result (team P), when given
		contracts: any?,
		passXp: number?,
		firstRunBonus: number?,
		classXp: number,
		accountXp: number,
		talentPoints: number?,
		stomps: number?,
	}?,
}

-- v4 (team M2) server -> client payloads
export type StormPayload = {
	cx: number,
	cz: number,
	r: number,
	toR: number,
	closeStart: number, -- world clock (see `now`)
	closeEnd: number,
	dps: number, -- fraction of max HP per second outside
	now: number, -- the world clock when sent
	serverNow: number,
	stage: number,
	step: number?,
}
export type PingShownPayload = {
	by: number,
	squad: number,
	kind: string, -- Ping kinds, or "chat" (QuickChat: `index` 1..8); iteration 7: "revive" (auto, by = the downed hero)
	x: number,
	z: number,
	t: number, -- server time
	index: number?,
	auto: boolean?, -- iteration 7 (team Systems): sent by the server, not a player
}
-- untilT: server time (nil = no Herd Call pending). Iteration 1 (P-14): while the
-- hero is dead, `spectate` = the hero id of the standing squadmate with the most HP
-- (the camera follows it; G) and `spectateName` its display name (U: "Spectating X");
-- re-sent when that squadmate goes down. The client may cycle to another squadmate.
export type RedeployPayload = { untilT: number?, spectate: number?, spectateName: string? }

-- v5 (docs/V5-PLAN.md): the hero's run wallet (Run/RunWallet.view)
export type WalletPayload = {
	rinds: number,
	whey: number,
	ranks: { [string]: number }, -- stat id -> rank (Config/RunShop.RANK_ORDER)
	buffs: { string }, -- whey buff ids bought this life ("class" = the class buff)
	ultimates: { string },
	rindsEarned: number,
	abilityRanks: { [string]: { a: number, b: number } }?, -- iteration 11: ability id -> track levels
	bundles: { string }?, -- iteration 11: held bundle ids (Config/Bundles)
}
-- v5: the stage's shops (sent at every stage start and to joiners). Stall pads on a
-- 0.55 R ring, the Class Stall near the centre (offers {"class"}), the Altar at the
-- centre (open from stage 3), the Swap Stand 10 studs east of it. Buying needs the
-- hero within RunWallet.STALL_RADIUS (10) of a stall / ALTAR_RADIUS (14) of the
-- Altar or Swap Stand, standing, in a live phase.
export type StallsPayload = {
	stalls: { { id: string, x: number, z: number, offers: { string }, class: boolean } },
	altar: { x: number, z: number, open: boolean },
	swap: { x: number, z: number },
}
-- Iteration 2:
--   Match adds wave (match-wide index 1..20), waves (20), wavesPerStage (5),
--   bossWave, horn = {stomped %, need % (0 = Off), at?, streak, ready}, tier.
--   Lobby adds tier (what the next start uses; 0 = Custom) and ladder = {tier,
--   name, effective, reward, gemTier, leaderId, tiers = {{id, key, name, points,
--   reward, gemTier}}, youUnlocked, youCleared, customUnlocked, skipWaveAt}.
--   Fx {t = "wave", index, total, stageWave, phase = "wave"|"lull"|"horn"|"done",
--   endsAt, stomped, skipAt, horns, horn = {skipped, rinds}?}; Fx {t = "gemDrop",
--   gem, tier, high?}. C2S SetTier(tier) (lobby leader), CallHorn() (half the wave
--   stomped, 10 s in), GiftRinds(targetUserId) (100 rinds, squad humans only).
-- Iteration 1 Fx events (S2C Fx, batched like the World's):
--   {t = "bossIntro", bossId, name, title?, lore?, tip?, stage, x, z}
--   {t = "bossKill", bossId, name, title?, lore?, tip?, stage, winnerSquad?, winnerBy?,
--    snatchSquad?, fled, x?, z?}  -- clients: 0.6 s slow-mo + chest burst (G)
--   {t = "stageClear", stage, stages, bossId, winnerSquad?, winnerName?, youWon,
--    stageCheese, brave, chestCheese, snatchCheese, securedFrac, epic?, donPaid?,
--    donLost?, blessingId?, blessingName?, wheyStage}  -- one per recipient squad (U banner)
export type AwardsPayload = {
	mvp: { id: number, name: string, isBot: boolean, squad: number?, classId: string?, score: number }?,
	accolades: { [string]: { string } }, -- tostring(userId) -> accolade ids (humans only)
	you: { id: number, accolades: { string }, score: number },
	final: boolean, -- false: sent when your squad went out mid-match
}
export type ToastKind = "info" | "good" | "bad"

-- v2 squad PvPvE (docs/ARCHITECTURE-v2.md "Network"). Built by RunDirector.
export type MatchSquad = {
	id: number,
	name: string,
	color: { number },
	members: { number },
	pending: number, -- the squad's pot (sum of member shares)
	alive: boolean, -- still in the run
	aliveCount: number, -- members standing right now
	extracted: boolean,
	eliminated: boolean,
	doubleOrNothing: boolean,
	kills: number,
	isYou: boolean,
	[string]: any,
}
export type MatchPayload = {
	phase: string, -- "Waves" | "Boss" | "RouteChoice" | "Extraction" | "Results"
	stage: number,
	squads: { MatchSquad },
	routeChooser: number?,
	[string]: any,
}
export type KillFeedEntry = {
	killer: number?,
	victim: number?,
	killerSquad: number?,
	victimSquad: number?,
	kind: string, -- "kill" | "down" | "bounty" | "bountyClaimed" | "eliminated" | "extracted" | "lastHerd"
	[string]: any,
}
export type InventoryPayload = {
	weapon: any?,
	armor: any?,
	trinket: any?,
	swapOffer: { item: any, slot: string, endsAt: number }?,
}
export type ExtractPayload = {
	endsAt: number,
	options: { string },
	votes: { [string]: number },
	yourChoice: string?,
	[string]: any,
}
export type ShopCartPayload = { poi: number, offers: { any }, prices: { number }, [string]: any }

local cache: { [string]: any } = {}

function Remotes.get(name: string): any
	local r = cache[name]
	if not r then
		r = Net.get(name)
		cache[name] = r
	end
	return r
end

local function isLive(p: Player): boolean
	return p.Parent == Players
end

function Remotes.fireAll(name: string, ...: any)
	Remotes.get(name):FireAllClients(...)
end

function Remotes.fireTo(player: Player, name: string, ...: any)
	if isLive(player) then
		Remotes.get(name):FireClient(player, ...)
	end
end

function Remotes.fireExcept(except: Player, name: string, ...: any)
	local r = Remotes.get(name)
	for _, p in Players:GetPlayers() do
		if p ~= except then
			r:FireClient(p, ...)
		end
	end
end

function Remotes.fireList(players: { Player }, name: string, ...: any)
	local r = Remotes.get(name)
	for _, p in players do
		if isLive(p) then
			r:FireClient(p, ...)
		end
	end
end

-- Sends to one player, a list, or everyone (nil).
local function send(target: (Player | { Player })?, name: string, ...: any)
	if target == nil then
		Remotes.fireAll(name, ...)
	elseif typeof(target) == "Instance" then
		Remotes.fireTo(target :: Player, name, ...)
	else
		Remotes.fireList(target :: { Player }, name, ...)
	end
end

-- Typed senders ----------------------------------------------------------------

function Remotes.runState(state: any, target: (Player | { Player })?)
	send(target, Net.S2C.RunState, state)
end

function Remotes.voteOpen(target: (Player | { Player })?, payload: VoteOpenPayload)
	send(target, Net.S2C.VoteOpen, payload)
end

-- counts is a dense array, one entry per option (zeros included).
function Remotes.voteTally(target: (Player | { Player })?, counts: { number })
	send(target, Net.S2C.VoteTally, counts)
end

function Remotes.voteClosed(target: (Player | { Player })?, winningIndex: number)
	send(target, Net.S2C.VoteClosed, winningIndex)
end

function Remotes.upgradeOffer(player: Player, payload: UpgradeOfferPayload)
	Remotes.fireTo(player, Net.S2C.UpgradeOffer, payload)
end

function Remotes.playerHud(player: Player, payload: PlayerHudPayload)
	Remotes.fireTo(player, Net.S2C.PlayerHud, payload)
end

function Remotes.partyHud(payload: { [string]: PartyEntry }, target: (Player | { Player })?)
	send(target, Net.S2C.PartyHud, payload)
end

function Remotes.lobby(payload: LobbyPayload, target: (Player | { Player })?)
	send(target, Net.S2C.Lobby, payload)
end

function Remotes.toast(target: (Player | { Player })?, text: string, kind: ToastKind?)
	send(target, Net.S2C.Toast, text, kind or "info")
end

function Remotes.results(player: Player, payload: ResultsPayload)
	Remotes.fireTo(player, Net.S2C.Results, payload)
end

function Remotes.profile(player: Player, view: any)
	Remotes.fireTo(player, Net.S2C.Profile, view)
end

function Remotes.fx(events: { any }, target: (Player | { Player })?)
	send(target, Net.S2C.Fx, events)
end

function Remotes.match(target: (Player | { Player })?, payload: MatchPayload)
	send(target, Net.S2C.Match, payload)
end

function Remotes.killFeed(target: (Player | { Player })?, entry: KillFeedEntry)
	send(target, Net.S2C.KillFeed, entry)
end

function Remotes.inventory(player: Player, payload: InventoryPayload)
	Remotes.fireTo(player, Net.S2C.Inventory, payload)
end

function Remotes.extract(player: Player, payload: ExtractPayload)
	Remotes.fireTo(player, Net.S2C.Extract, payload)
end

function Remotes.shopCart(player: Player, payload: ShopCartPayload)
	Remotes.fireTo(player, Net.S2C.ShopCart, payload)
end

function Remotes.snapshot(buf: buffer, target: (Player | { Player })?)
	send(target, Net.S2C.Snapshot, buf)
end

return Remotes
