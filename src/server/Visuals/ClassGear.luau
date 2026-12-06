--!strict
-- ClassGear (R4 Graphics): part-built class gear shared by BotModel (part elephants)
-- and HeroDecor (player avatars).
--
--   ClassGear.hat(parent, top: CFrame, s, classId, colors) -> {BasePart}
--       `top` = centre of the top of the head, -Z forward; s = head height.
--   ClassGear.face(parent, face: CFrame, s, classId, colors) -> {BasePart}
--       `face` = centre of the front of the head (class goggles etc.).
--   ClassGear.back(parent, back: CFrame, s, classId, colors) -> {BasePart}
--       `back` = centre of the upper back surface, -Z = toward the body.
--   ClassGear.accessory(parent, at: {top, face, back, neck}, s, accessoryId, colors) -> {BasePart}
--       Config/ClassSkins.ACCESSORIES ids (built from parts by attach point).
--   ClassGear.colors(classId, skinId?) -> {body, accent, trim}
--   ClassGear.weapon(parent, grip: CFrame, s, classId, colors) -> ({BasePart}, length)
--       v3 held weapon prop: `grip` = the hand (or trunk tip), the weapon runs
--       along grip +Y; parts[1] is the handle (HeroDecor / BotModel weld the rest
--       to it and the client swings it). length = handle-to-tip studs.
--
-- Parts are created anchored; HeroDecor un-anchors and welds them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Build = require(script.Parent.Build)

local ClassGear = {}

local rad = math.rad
local V3 = Vector3.new
local CF = CFrame.new
local ANG = CFrame.Angles
local M = Enum.Material
local rgb = Color3.fromRGB

export type Colors = { body: Color3, accent: Color3, trim: Color3 }

local function optional(path: { string }): any
	local ok, mod = pcall(function()
		local cur: Instance = ReplicatedStorage:WaitForChild("Shared")
		for _, seg in path do
			local nxt = cur:FindFirstChild(seg)
			if not nxt then
				return nil
			end
			cur = nxt
		end
		return if cur:IsA("ModuleScript") then require(cur) :: any else nil
	end)
	return if ok then mod else nil
end

local Classes: any = optional({ "Config", "Classes" })
local ClassSkins: any = optional({ "Config", "ClassSkins" })

local DEFAULT_ACCENT: { [string]: Color3 } = {
	elephante = rgb(200, 60, 50),
	ele_fonte = rgb(230, 245, 255),
	ellie_fawn = rgb(140, 95, 50),
	le_fante = rgb(250, 240, 230),
	filet = rgb(250, 250, 250),
	jumbo = rgb(120, 80, 50),
	fizzante = rgb(90, 210, 255),
	tinkerphant = rgb(70, 90, 140), -- (iteration 6) overall blue
	ele_vation = rgb(90, 110, 70), -- (iteration 7, team Classes) field green
	elephaid = rgb(220, 50, 60), -- red cross
	trunkillery = rgb(110, 115, 70), -- olive drab
	ele_phantom = rgb(140, 90, 200), -- (iteration 9, team Classes) violet
	embertusk = rgb(255, 110, 40), -- (iteration 10, team Classes) ember orange (gear: team Mesh)
}

function ClassGear.colors(classId: string, skinId: string?): Colors
	if skinId and ClassSkins and type(ClassSkins.get) == "function" then
		local ok, skin = pcall(ClassSkins.get, skinId)
		if ok and type(skin) == "table" and type(skin.colors) == "table" then
			return {
				body = Build.rgb(skin.colors.body, rgb(150, 150, 165)),
				accent = Build.rgb(skin.colors.accent, rgb(255, 200, 60)),
				trim = Build.rgb(skin.colors.trim, rgb(255, 255, 255)),
			}
		end
	end
	local body = rgb(150, 150, 165)
	if Classes and type(Classes.get) == "function" then
		local ok, def = pcall(Classes.get, classId)
		if ok and type(def) == "table" then
			body = Build.rgb(def.color, body)
		end
	end
	return { body = body, accent = DEFAULT_ACCENT[classId] or rgb(255, 200, 60), trim = rgb(255, 205, 70) }
end

function ClassGear.accessoryOf(skinId: string?): (string?, string?)
	if skinId and ClassSkins and type(ClassSkins.get) == "function" then
		local ok, skin = pcall(ClassSkins.get, skinId)
		if ok and type(skin) == "table" and type(skin.accessory) == "string" then
			local acc = ClassSkins.ACCESSORIES and ClassSkins.ACCESSORIES[skin.accessory]
			return skin.accessory, if acc then acc.attach else nil
		end
	end
	return nil, nil
end

type Out = { BasePart }

local function add(out: Out, p: BasePart): BasePart
	table.insert(out, p)
	return p
end

-- Default class hats ---------------------------------------------------------------------

local HATS: { [string]: (Instance, CFrame, number, Colors, Out) -> () } = {}

HATS.elephante = function(m, t, s, c, out) -- banded brawler helm with a crest
	add(out, Build.egg(m, V3(1.05, 0.55, 1.05) * s, t * CF(0, 0.05 * s, 0), c.body, M.Metal))
	add(out, Build.block(m, V3(1.08, 0.12, 1.08) * s, t * CF(0, -0.12 * s, 0), c.accent, M.Fabric))
	add(out, Build.block(m, V3(0.12, 0.35, 0.8) * s, t * CF(0, 0.38 * s, 0), c.accent, M.Fabric))
end

HATS.ele_fonte = function(m, t, s, c, out) -- crown of water droplets
	add(out, Build.ucyl(m, 0.12 * s, 0.95 * s, t * CF(0, 0, 0), c.accent, M.Metal))
	for i = 0, 4 do
		local a = i / 5 * math.pi * 2
		add(
			out,
			Build.egg(
				m,
				V3(0.2, 0.36, 0.2) * s,
				t * CF(math.cos(a) * 0.42 * s, 0.2 * s, math.sin(a) * 0.42 * s),
				rgb(90, 190, 255),
				M.Glass,
				{
					transparency = 0.2,
				}
			)
		)
	end
end

HATS.ellie_fawn = function(m, t, s, c, out) -- ranger hat with a feather
	add(out, Build.ucyl(m, 0.06 * s, 1.5 * s, t * CF(0, 0, 0), c.body, M.Fabric))
	add(out, Build.ucyl(m, 0.4 * s, 0.85 * s, t * CF(0, 0.2 * s, 0), c.body, M.Fabric))
	add(out, Build.ucyl(m, 0.1 * s, 0.88 * s, t * CF(0, 0.06 * s, 0), c.accent, M.Fabric))
	add(
		out,
		Build.egg(
			m,
			V3(0.1, 0.7, 0.2) * s,
			t * CF(0.4 * s, 0.35 * s, 0.1 * s) * ANG(0, 0, rad(-30)),
			rgb(230, 80, 60),
			M.Fabric
		)
	)
end

HATS.le_fante = function(m, t, s, c, out) -- beret with a stalk
	add(
		out,
		Build.egg(
			m,
			V3(1.25, 0.3, 1.15) * s,
			t * CF(0.12 * s, 0.05 * s, 0) * ANG(0, 0, rad(-10)),
			c.body,
			M.Fabric
		)
	)
	add(out, Build.ucyl(m, 0.15 * s, 0.1 * s, t * CF(0.12 * s, 0.25 * s, 0), c.body, M.Fabric))
end

HATS.filet = function(m, t, s, c, out) -- chef toque
	add(out, Build.ucyl(m, 0.7 * s, 0.85 * s, t * CF(0, 0.35 * s, 0), c.accent, M.Fabric))
	for i = 0, 3 do
		local a = i / 4 * math.pi * 2 + 0.4
		add(
			out,
			Build.ball(
				m,
				0.55 * s,
				t * CF(math.cos(a) * 0.22 * s, 0.8 * s, math.sin(a) * 0.22 * s),
				c.accent,
				M.Fabric
			)
		)
	end
	add(out, Build.ucyl(m, 0.12 * s, 0.9 * s, t * CF(0, 0.04 * s, 0), c.body, M.Fabric))
end

HATS.jumbo = function(m, t, s, c, out) -- aviator cap with ear flaps
	add(out, Build.egg(m, V3(1.08, 0.6, 1.1) * s, t * CF(0, -0.02 * s, 0.03 * s), c.accent, M.Leather))
	for _, side in { -1, 1 } do
		add(
			out,
			Build.egg(m, V3(0.18, 0.55, 0.35) * s, t * CF(side * 0.5 * s, -0.4 * s, 0), c.accent, M.Leather)
		)
	end
	for _, side in { -1, 1 } do
		add(
			out,
			Build.cyl(
				m,
				0.12 * s,
				0.32 * s,
				t * CF(side * 0.2 * s, 0.12 * s, -0.48 * s) * ANG(0, rad(90), 0),
				rgb(140, 220, 255),
				M.Glass
			)
		)
	end
end

HATS.fizzante = function(m, t, s, c, out) -- bottle-cap crown with a bubble
	add(out, Build.ucyl(m, 0.18 * s, 0.9 * s, t * CF(0, 0.06 * s, 0), c.body, M.Metal))
	for i = 0, 7 do
		local a = i / 8 * math.pi * 2
		add(
			out,
			Build.block(
				m,
				V3(0.12, 0.2, 0.12) * s,
				t * CF(math.cos(a) * 0.45 * s, 0.06 * s, math.sin(a) * 0.45 * s),
				c.body,
				M.Metal,
				{
					shadow = false,
				}
			)
		)
	end
	add(out, Build.ball(m, 0.22 * s, t * CF(0.1 * s, 0.32 * s, 0), c.accent, M.Glass, { transparency = 0.2 }))
end

HATS.tinkerphant = function(m, t, s, c, out) -- (iteration 6) hard hat with a brim ridge
	add(out, Build.egg(m, V3(1.05, 0.6, 1.1) * s, t * CF(0, 0.08 * s, 0), c.body, M.SmoothPlastic))
	add(out, Build.ucyl(m, 0.08 * s, 1.35 * s, t * CF(0, -0.12 * s, 0), c.body, M.SmoothPlastic))
	add(out, Build.block(m, V3(0.16, 0.2, 0.95) * s, t * CF(0, 0.38 * s, 0), c.trim, M.SmoothPlastic))
end
-- (iteration 7, team Classes) ----------------------------------------------------------------
HATS.ele_vation = function(m, t, s, c, out) -- bush hat with a pinned-up brim
	add(out, Build.egg(m, V3(0.95, 0.5, 0.95) * s, t * CF(0, 0.08 * s, 0), c.accent, M.Fabric))
	add(out, Build.ucyl(m, 0.06 * s, 1.4 * s, t * CF(0, -0.1 * s, 0), c.accent, M.Fabric))
	add(out, Build.ball(m, 0.18 * s, t * CF(0.55 * s, 0.05 * s, 0), c.trim, M.Metal))
end
HATS.elephaid = function(m, t, s, c, out) -- nurse cap with a red cross
	add(out, Build.block(m, V3(0.9, 0.35, 0.6) * s, t * CF(0, 0.12 * s, 0), rgb(250, 250, 250), M.Fabric))
	add(
		out,
		Build.block(m, V3(0.32, 0.08, 0.04) * s, t * CF(0, 0.15 * s, -0.31 * s), c.accent, M.SmoothPlastic)
	)
	add(
		out,
		Build.block(m, V3(0.08, 0.32, 0.04) * s, t * CF(0, 0.15 * s, -0.31 * s), c.accent, M.SmoothPlastic)
	)
end
HATS.trunkillery = function(m, t, s, c, out) -- steel helmet with a rim
	add(out, Build.egg(m, V3(1.1, 0.6, 1.15) * s, t * CF(0, 0.08 * s, 0), c.accent, M.Metal))
	add(out, Build.ucyl(m, 0.07 * s, 1.3 * s, t * CF(0, -0.12 * s, 0), c.accent, M.Metal))
	add(out, Build.block(m, V3(0.5, 0.08, 0.05) * s, t * CF(0, 0.05 * s, -0.56 * s), c.trim, M.Metal))
end
-- (iteration 9, team Classes) Ele-Phantom
HATS.ele_phantom = function(m, t, s, c, out) -- a pointed shadow hood with glowing eyes
	add(out, Build.egg(m, V3(1.05, 0.7, 1.1) * s, t * CF(0, 0.12 * s, 0.05 * s), c.body, M.Fabric))
	add(out, Build.wedge(m, V3(0.5, 0.45, 0.5) * s, t * CF(0, 0.55 * s, 0.25 * s), c.body, M.Fabric))
	add(out, Build.ball(m, 0.12 * s, t * CF(-0.18 * s, -0.12 * s, -0.5 * s), c.accent, M.Neon))
	add(out, Build.ball(m, 0.12 * s, t * CF(0.18 * s, -0.12 * s, -0.5 * s), c.accent, M.Neon))
end

function ClassGear.hat(
	parent: Instance,
	top: CFrame,
	s: number,
	classId: string,
	colors: Colors
): { BasePart }
	local out = {}
	local fn = HATS[classId] or HATS.elephante
	fn(parent, top, s, colors, out)
	return out
end

-- Face gear (Fizzante goggles) --------------------------------------------------------------

function ClassGear.face(
	parent: Instance,
	face: CFrame,
	s: number,
	classId: string,
	colors: Colors
): { BasePart }
	local out = {}
	if classId == "fizzante" then
		add(
			out,
			Build.block(
				parent,
				V3(1.05, 0.14, 0.12) * s,
				face * CF(0, 0.15 * s, 0),
				rgb(60, 50, 45),
				M.Leather
			)
		)
		for _, side in { -1, 1 } do
			add(
				out,
				Build.cyl(
					parent,
					0.14 * s,
					0.34 * s,
					face * CF(side * 0.2 * s, 0.15 * s, -0.06 * s) * ANG(0, rad(90), 0),
					colors.accent,
					M.Glass,
					{
						transparency = 0.1,
					}
				)
			)
		end
	end
	return out
end

-- Back gear (class weapon / pack) ------------------------------------------------------------

local BACKS: { [string]: (Instance, CFrame, number, Colors, Out) -> () } = {}

BACKS.elephante = function(m, b, s, c, out) -- round shield with a boss
	add(out, Build.cyl(m, 0.15 * s, 1.5 * s, b * CF(0, 0, 0.1 * s) * ANG(0, rad(90), 0), c.body, M.Wood))
	add(out, Build.cyl(m, 0.17 * s, 1.0 * s, b * CF(0, 0, 0.12 * s) * ANG(0, rad(90), 0), c.accent, M.Metal))
	add(out, Build.ball(m, 0.35 * s, b * CF(0, 0, 0.22 * s), c.trim, M.Metal))
end

BACKS.ele_fonte = function(m, b, s, c, out) -- water tank with a hose
	add(
		out,
		Build.ucyl(
			m,
			1.1 * s,
			0.6 * s,
			b * CF(0, 0, 0.35 * s),
			rgb(90, 190, 255),
			M.Glass,
			{ transparency = 0.25 }
		)
	)
	add(out, Build.ucyl(m, 0.15 * s, 0.65 * s, b * CF(0, 0.6 * s, 0.35 * s), c.trim, M.Metal))
	add(
		out,
		Build.cyl(
			m,
			0.9 * s,
			0.12 * s,
			b * CF(0.35 * s, 0.4 * s, 0.1 * s) * ANG(0, 0, rad(-60)),
			c.body,
			M.Rubber
		)
	)
end

BACKS.ellie_fawn = function(m, b, s, c, out) -- quiver of peanuts
	local q = b * CF(0, 0.1 * s, 0.25 * s) * ANG(0, 0, rad(25))
	add(out, Build.ucyl(m, 1.2 * s, 0.42 * s, q, c.accent, M.Leather))
	for i = 0, 2 do
		add(
			out,
			Build.egg(
				m,
				V3(0.2, 0.36, 0.2) * s,
				q * CF((i - 1) * 0.11 * s, 0.7 * s, 0),
				rgb(215, 170, 110),
				M.SmoothPlastic
			)
		)
	end
end

BACKS.le_fante = function(m, b, s, c, out) -- rapier in a scabbard
	local r = b * CF(0, 0, 0.18 * s) * ANG(0, 0, rad(40))
	add(out, Build.block(m, V3(0.14, 1.6, 0.14) * s, r, c.body, M.Leather))
	add(out, Build.block(m, V3(0.5, 0.08, 0.1) * s, r * CF(0, 0.82 * s, 0), c.trim, M.Metal))
	add(out, Build.ball(m, 0.22 * s, r * CF(0, 1.0 * s, 0), c.trim, M.Metal))
end

BACKS.filet = function(m, b, s, c, out) -- crossed cleavers
	for _, side in { -1, 1 } do
		local r = b * CF(0, 0, 0.16 * s) * ANG(0, 0, rad(35 * side))
		add(out, Build.block(m, V3(0.45, 0.6, 0.06) * s, r * CF(0, 0.45 * s, 0), rgb(200, 205, 215), M.Metal))
		add(out, Build.block(m, V3(0.1, 0.5, 0.1) * s, r * CF(0, -0.1 * s, 0), c.body, M.Wood))
	end
end

BACKS.jumbo = function(m, b, s, c, out) -- little flight wings
	for _, side in { -1, 1 } do
		add(
			out,
			Build.wedge(
				m,
				V3(0.08, 0.5, 1.1) * s,
				b * CF(side * 0.6 * s, 0.1 * s, 0.2 * s) * ANG(0, rad(90 * side), rad(-15 * side)),
				c.trim,
				M.SmoothPlastic
			)
		)
	end
	add(out, Build.ball(m, 0.3 * s, b * CF(0, 0, 0.15 * s), c.accent, M.Leather))
end

BACKS.fizzante = function(m, b, s, c, out) -- soda bottle pack
	for _, side in { -1, 1 } do
		local bt = b * CF(side * 0.22 * s, 0, 0.3 * s)
		add(out, Build.ucyl(m, 0.9 * s, 0.38 * s, bt, c.body, M.Glass, { transparency = 0.15 }))
		add(
			out,
			Build.ucyl(m, 0.3 * s, 0.2 * s, bt * CF(0, 0.58 * s, 0), c.body, M.Glass, { transparency = 0.15 })
		)
		add(out, Build.ucyl(m, 0.08 * s, 0.24 * s, bt * CF(0, 0.76 * s, 0), c.trim, M.Metal))
	end
end

BACKS.tinkerphant = function(m, b, s, c, out) -- (iteration 6) toolbox pack with a wrench
	add(out, Build.block(m, V3(1.0, 0.7, 0.5) * s, b * CF(0, 0, 0.3 * s), rgb(200, 50, 40), M.Metal))
	add(out, Build.block(m, V3(0.7, 0.1, 0.1) * s, b * CF(0, 0.42 * s, 0.3 * s), c.trim, M.Metal))
	add(
		out,
		Build.block(
			m,
			V3(0.14, 1.1, 0.08) * s,
			b * CF(0.35 * s, 0.25 * s, 0.58 * s) * ANG(0, 0, rad(20)),
			rgb(170, 170, 180),
			M.Metal
		)
	)
end
-- (iteration 7, team Classes)
BACKS.ele_vation = function(m, b, s, c, out) -- ammo pouch and a rolled ghillie mat
	add(out, Build.block(m, V3(0.8, 0.5, 0.4) * s, b * CF(0, -0.1 * s, 0.25 * s), c.accent, M.Fabric))
	add(out, Build.cyl(m, 1.1 * s, 0.35 * s, b * CF(0, 0.3 * s, 0.3 * s), rgb(110, 130, 70), M.Fabric))
end
BACKS.elephaid = function(m, b, s, c, out) -- medic pack with a cross
	add(out, Build.block(m, V3(0.9, 0.75, 0.45) * s, b * CF(0, 0, 0.28 * s), rgb(245, 245, 245), M.Fabric))
	add(
		out,
		Build.block(m, V3(0.4, 0.12, 0.04) * s, b * CF(0, 0.05 * s, 0.52 * s), c.accent, M.SmoothPlastic)
	)
	add(
		out,
		Build.block(m, V3(0.12, 0.4, 0.04) * s, b * CF(0, 0.05 * s, 0.52 * s), c.accent, M.SmoothPlastic)
	)
end
BACKS.trunkillery = function(m, b, s, c, out) -- the coconut mortar on her back
	add(out, Build.block(m, V3(0.9, 0.25, 0.7) * s, b * CF(0, -0.1 * s, 0.3 * s), c.accent, M.Metal))
	add(
		out,
		Build.ucyl(
			m,
			1.0 * s,
			0.5 * s,
			b * CF(0, 0.45 * s, 0.35 * s) * ANG(rad(-25), 0, 0),
			rgb(60, 60, 65),
			M.Metal
		)
	)
	add(out, Build.ball(m, 0.4 * s, b * CF(0.45 * s, 0.05 * s, 0.4 * s), rgb(120, 80, 45), M.Wood))
end
-- (iteration 9, team Classes) Ele-Phantom
BACKS.ele_phantom = function(m, b, s, c, out) -- a short tattered cape
	-- (Visual QA) laid on the back (was 0.32 * s off it: a floating sheet)
	add(out, Build.block(m, V3(1.1, 1.1, 0.08) * s, b * CF(0, -0.35 * s, 0.1 * s), c.body, M.Fabric))
	add(out, Build.wedge(m, V3(1.1, 0.35, 0.08) * s, b * CF(0, -1.05 * s, 0.1 * s), c.body, M.Fabric))
	add(out, Build.block(m, V3(1.15, 0.12, 0.12) * s, b * CF(0, 0.22 * s, 0.1 * s), c.accent, M.Fabric))
end

function ClassGear.back(
	parent: Instance,
	back: CFrame,
	s: number,
	classId: string,
	colors: Colors
): { BasePart }
	local out = {}
	local fn = BACKS[classId] or BACKS.elephante
	fn(parent, back, s, colors, out)
	return out
end

-- Held weapons (v3) -----------------------------------------------------------------------------
-- Brawler cheese mallet, Water mage staff, Ranger peanut slingshot, Duelist
-- rapier, Chef cleaver, Flyer folding fan, Alchemist fizz launcher.

local WEAPONS: { [string]: (Instance, CFrame, number, Colors, Out) -> number } = {}

WEAPONS.elephante = function(m, g, s, c, out) -- cheese mallet
	add(out, Build.ucyl(m, 1.6 * s, 0.18 * s, g * CF(0, 0.8 * s, 0), rgb(120, 80, 45), M.Wood))
	add(out, Build.cyl(m, 0.9 * s, 0.75 * s, g * CF(0, 1.7 * s, 0) * ANG(0, rad(90), 0), rgb(255, 205, 70)))
	for _, side in { -1, 1 } do
		add(
			out,
			Build.cyl(
				m,
				0.08 * s,
				0.8 * s,
				g * CF(0, 1.7 * s, side * 0.46 * s) * ANG(0, rad(90), 0),
				c.accent,
				M.Metal
			)
		)
	end
	add(out, Build.ball(m, 0.22 * s, g * CF(0.25 * s, 1.85 * s, -0.2 * s), rgb(225, 165, 40)))
	return 2.1 * s
end

WEAPONS.ele_fonte = function(m, g, s, c, out) -- water staff
	add(out, Build.ucyl(m, 2.2 * s, 0.14 * s, g * CF(0, 0.7 * s, 0), rgb(90, 70, 60), M.Wood))
	add(out, Build.ucyl(m, 0.25 * s, 0.32 * s, g * CF(0, 1.85 * s, 0), c.trim, M.Metal))
	add(
		out,
		Build.ball(m, 0.6 * s, g * CF(0, 2.2 * s, 0), rgb(90, 190, 255), M.Glass, { transparency = 0.2 })
	)
	add(out, Build.ball(m, 0.32 * s, g * CF(0, 2.2 * s, 0), rgb(150, 225, 255), M.Neon))
	return 2.5 * s
end

WEAPONS.ellie_fawn = function(m, g, s, _c, out) -- peanut slingshot
	add(out, Build.ucyl(m, 0.8 * s, 0.16 * s, g * CF(0, 0.3 * s, 0), rgb(130, 86, 48), M.Wood))
	for _, side in { -1, 1 } do
		add(
			out,
			Build.ucyl(
				m,
				0.7 * s,
				0.13 * s,
				g * CF(side * 0.2 * s, 0.95 * s, 0) * ANG(0, 0, rad(-side * 22)),
				rgb(130, 86, 48),
				M.Wood
			)
		)
	end
	add(
		out,
		Build.block(m, V3(0.5, 0.06, 0.06) * s, g * CF(0, 1.2 * s, 0.05 * s), rgb(240, 120, 110), M.Fabric)
	)
	add(out, Build.egg(m, V3(0.3, 0.22, 0.2) * s, g * CF(0, 1.2 * s, 0.12 * s), rgb(215, 170, 110)))
	return 1.3 * s
end

WEAPONS.le_fante = function(m, g, s, c, out) -- rapier
	add(out, Build.ucyl(m, 0.45 * s, 0.16 * s, g * CF(0, 0.1 * s, 0), rgb(60, 40, 35), M.Leather))
	add(out, Build.ball(m, 0.45 * s, g * CF(0, 0.42 * s, 0), c.trim, M.Metal))
	add(out, Build.block(m, V3(0.08, 2.4, 0.05) * s, g * CF(0, 1.65 * s, 0), rgb(230, 236, 245), M.Metal))
	add(out, Build.ball(m, 0.14 * s, g * CF(0, -0.15 * s, 0), c.trim, M.Metal))
	return 2.85 * s
end

WEAPONS.filet = function(m, g, s, _c, out) -- cleaver
	add(out, Build.ucyl(m, 0.7 * s, 0.18 * s, g * CF(0, 0.2 * s, 0), rgb(90, 60, 40), M.Wood))
	add(
		out,
		Build.block(m, V3(0.06, 0.8, 0.7) * s, g * CF(0, 0.95 * s, -0.22 * s), rgb(215, 222, 230), M.Metal)
	)
	add(out, Build.ball(m, 0.14 * s, g * CF(0, 1.15 * s, -0.4 * s), rgb(60, 60, 70), M.Metal))
	return 1.35 * s
end

WEAPONS.jumbo = function(m, g, s, c, out) -- folding fan (gusts)
	add(out, Build.ucyl(m, 0.5 * s, 0.14 * s, g * CF(0, 0.2 * s, 0), rgb(90, 60, 40), M.Wood))
	for i = -2, 2 do
		local fold = g * CF(0, 0.45 * s, 0) * ANG(0, 0, rad(i * 18)) * CF(0, 0.55 * s, 0)
		add(
			out,
			Build.block(
				m,
				V3(0.3, 1.1, 0.04) * s,
				fold,
				if i % 2 == 0 then c.accent else rgb(250, 245, 230),
				M.Fabric
			)
		)
	end
	return 1.5 * s
end

WEAPONS.fizzante = function(m, g, s, c, out) -- fizz launcher (soda bottle)
	add(out, Build.ucyl(m, 0.5 * s, 0.16 * s, g * CF(0, 0.1 * s, 0), rgb(60, 60, 70), M.Metal))
	add(
		out,
		Build.ucyl(m, 1.1 * s, 0.5 * s, g * CF(0, 0.85 * s, 0), c.body, M.Glass, { transparency = 0.15 })
	)
	add(
		out,
		Build.ucyl(
			m,
			0.8 * s,
			0.38 * s,
			g * CF(0, 0.8 * s, 0),
			rgb(150, 255, 120),
			M.Neon,
			{ transparency = 0.2 }
		)
	)
	add(
		out,
		Build.ucyl(m, 0.35 * s, 0.24 * s, g * CF(0, 1.55 * s, 0), c.body, M.Glass, { transparency = 0.15 })
	)
	add(out, Build.ucyl(m, 0.12 * s, 0.3 * s, g * CF(0, 1.76 * s, 0), c.trim, M.Metal))
	return 1.8 * s
end

WEAPONS.tinkerphant = function(m, g, s, c, out) -- (iteration 6) rivet gun
	add(out, Build.ucyl(m, 0.5 * s, 0.16 * s, g * CF(0, 0.1 * s, 0), rgb(60, 60, 70), M.Metal))
	add(out, Build.block(m, V3(0.45, 0.9, 0.45) * s, g * CF(0, 0.75 * s, 0), c.body, M.Metal))
	add(out, Build.ucyl(m, 0.6 * s, 0.18 * s, g * CF(0, 1.45 * s, 0), rgb(170, 170, 180), M.Metal))
	add(out, Build.ucyl(m, 0.1 * s, 0.26 * s, g * CF(0, 1.78 * s, 0), c.trim, M.Metal))
	return 1.85 * s
end
-- (iteration 7, team Classes) team Mesh may replace these with meshes
WEAPONS.ele_vation = function(m, g, s, c, out) -- long peanut rifle with a scope
	add(out, Build.block(m, V3(0.25, 0.7, 0.3) * s, g * CF(0, 0.2 * s, 0), rgb(120, 80, 45), M.Wood))
	add(out, Build.ucyl(m, 2.2 * s, 0.14 * s, g * CF(0, 1.5 * s, 0), rgb(70, 70, 80), M.Metal))
	add(out, Build.ucyl(m, 0.6 * s, 0.16 * s, g * CF(0.18 * s, 0.9 * s, 0), c.trim, M.Metal))
	add(out, Build.ball(m, 0.14 * s, g * CF(0, 2.62 * s, 0), rgb(220, 180, 120), M.Wood))
	return 2.6 * s
end
WEAPONS.elephaid = function(m, g, s, c, out) -- herbal spritzer bottle
	add(out, Build.ucyl(m, 0.5 * s, 0.18 * s, g * CF(0, 0.1 * s, 0), c.trim, M.SmoothPlastic))
	add(
		out,
		Build.ucyl(
			m,
			0.8 * s,
			0.45 * s,
			g * CF(0, 0.75 * s, 0),
			rgb(150, 230, 160),
			M.Glass,
			{ transparency = 0.2 }
		)
	)
	add(
		out,
		Build.block(m, V3(0.12, 0.25, 0.3) * s, g * CF(0, 1.3 * s, -0.08 * s), c.accent, M.SmoothPlastic)
	)
	return 1.45 * s
end
WEAPONS.trunkillery = function(m, g, s, c, out) -- short mortar tube
	add(out, Build.ucyl(m, 0.3 * s, 0.6 * s, g * CF(0, 0.1 * s, 0), c.accent, M.Metal))
	add(out, Build.ucyl(m, 1.1 * s, 0.4 * s, g * CF(0, 0.8 * s, 0), rgb(60, 60, 65), M.Metal))
	add(out, Build.ball(m, 0.32 * s, g * CF(0, 1.4 * s, 0), rgb(120, 80, 45), M.Wood))
	return 1.45 * s
end
-- (iteration 9, team Classes) Ele-Phantom
WEAPONS.ele_phantom = function(m, g, s, c, out) -- a curved tusk blade
	add(out, Build.ucyl(m, 0.45 * s, 0.18 * s, g * CF(0, 0.1 * s, 0), c.body, M.Fabric))
	add(out, Build.block(m, V3(0.45, 0.08, 0.12) * s, g * CF(0, 0.36 * s, 0), c.trim, M.Metal))
	add(out, Build.wedge(m, V3(0.06, 1.2, 0.22) * s, g * CF(0, 1.0 * s, 0), rgb(235, 230, 245), M.Marble))
	add(out, Build.block(m, V3(0.04, 1.0, 0.04) * s, g * CF(0, 0.95 * s, -0.1 * s), c.accent, M.Neon))
	return 1.6 * s
end

function ClassGear.weapon(
	parent: Instance,
	grip: CFrame,
	s: number,
	classId: string,
	colors: Colors
): ({ BasePart }, number)
	local out = {}
	local fn = WEAPONS[classId] or WEAPONS.elephante
	local len = fn(parent, grip, s, colors, out)
	return out, len
end

-- Skin accessories (Config/ClassSkins.ACCESSORIES) ---------------------------------------------

export type Anchors = { top: CFrame, face: CFrame, back: CFrame, neck: CFrame }
local ACC: { [string]: (Instance, Anchors, number, Colors, Out) -> () } = {}

local function ring(
	m: Instance,
	at: CFrame,
	r: number,
	n: number,
	size: Vector3,
	color: Color3,
	mat: Enum.Material,
	out: Out
)
	for i = 0, n - 1 do
		local a = i / n * math.pi * 2
		add(out, Build.egg(m, size, at * CF(math.cos(a) * r, 0, math.sin(a) * r) * ANG(0, -a, 0), color, mat))
	end
end

ACC.war_paint = function(m, at, s, c, out)
	for _, side in { -1, 1 } do
		for k = 0, 1 do
			add(
				out,
				Build.block(
					m,
					V3(0.32, 0.06, 0.04) * s,
					at.face * CF(side * 0.3 * s, (-0.05 - k * 0.12) * s, 0),
					c.accent,
					M.SmoothPlastic,
					{
						shadow = false,
					}
				)
			)
		end
	end
end
ACC.iron_helm = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.1, 0.7, 1.1) * s, at.top * CF(0, 0, 0), c.accent, M.Metal))
	add(
		out,
		Build.block(m, V3(0.12, 0.45, 0.08) * s, at.face * CF(0, 0.05 * s, -0.04 * s), c.accent, M.Metal)
	)
end
ACC.gladiator_crest = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.1, 0.65, 1.1) * s, at.top, c.accent, M.Metal))
	for k = 0, 4 do
		add(
			out,
			Build.block(
				m,
				V3(0.12, 0.5, 0.18) * s,
				at.top * CF(0, 0.45 * s, (k - 2) * 0.17 * s),
				c.body,
				M.Fabric
			)
		)
	end
end
ACC.mammoth_crown = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.3 * s, 1.0 * s, at.top * CF(0, 0.05 * s, 0), c.accent, M.Fabric))
	ring(m, at.top * CF(0, 0.3 * s, 0), 0.38 * s, 5, V3(0.16, 0.3, 0.16) * s, c.trim, M.Metal, out)
	for _, side in { -1, 1 } do
		add(
			out,
			Build.cyl(
				m,
				0.6 * s,
				0.14 * s,
				at.top * CF(side * 0.55 * s, 0, -0.15 * s) * ANG(0, rad(30 * side), rad(30)),
				rgb(250, 245, 230),
				M.Marble
			)
		)
	end
end
ACC.rain_cloud = function(m, at, s, _c, out)
	for i = 0, 3 do
		add(
			out,
			Build.ball(
				m,
				(0.45 + (i % 2) * 0.15) * s,
				at.top * CF((i - 1.5) * 0.3 * s, 0.7 * s, 0),
				rgb(235, 240, 250),
				M.SmoothPlastic
			)
		)
	end
	for i = 0, 2 do
		add(
			out,
			Build.egg(
				m,
				V3(0.06, 0.18, 0.06) * s,
				at.top * CF((i - 1) * 0.3 * s, 0.35 * s, 0),
				rgb(90, 170, 255),
				M.Glass
			)
		)
	end
end
ACC.coral_crown = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.12 * s, 0.95 * s, at.top, c.accent, M.Pebble))
	for i = 0, 5 do
		local a = i / 6 * math.pi * 2
		add(
			out,
			Build.ucyl(
				m,
				0.45 * s,
				0.1 * s,
				at.top
					* CF(math.cos(a) * 0.42 * s, 0.22 * s, math.sin(a) * 0.42 * s)
					* ANG(math.sin(a) * 0.3, 0, -math.cos(a) * 0.3),
				c.body,
				M.Pebble
			)
		)
	end
end
ACC.wave_cape = function(m, at, s, c, out)
	add(out, Build.block(m, V3(1.2, 1.4, 0.08) * s, at.back * CF(0, -0.5 * s, 0.2 * s), c.body, M.Fabric))
	add(out, Build.egg(m, V3(1.3, 0.35, 0.3) * s, at.back * CF(0, -1.2 * s, 0.25 * s), c.accent, M.Fabric))
end
ACC.trident_halo = function(m, at, s, c, out)
	ring(m, at.top * CF(0, 0.5 * s, 0), 0.5 * s, 8, V3(0.16, 0.08, 0.22) * s, c.trim, M.Neon, out)
	for k = -1, 1 do
		add(
			out,
			Build.block(
				m,
				V3(0.06, 0.4, 0.06) * s,
				at.top * CF(k * 0.2 * s, 0.75 * s, -0.5 * s),
				c.accent,
				M.Metal
			)
		)
	end
end
ACC.leaf_cap = function(m, at, s, c, out)
	for i = 0, 5 do
		local a = i / 6 * math.pi * 2
		add(
			out,
			Build.egg(
				m,
				V3(0.5, 0.1, 0.7) * s,
				at.top * CF(math.cos(a) * 0.25 * s, 0.05 * s, math.sin(a) * 0.25 * s) * ANG(0, -a, rad(20)),
				c.body,
				M.Grass
			)
		)
	end
end
ACC.moon_hood = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.2, 0.9, 1.2) * s, at.top * CF(0, -0.15 * s, 0.1 * s), c.body, M.Fabric))
	add(out, Build.ball(m, 0.3 * s, at.top * CF(0, 0.1 * s, -0.58 * s), c.trim, M.Neon))
end
ACC.antler_circlet = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.08 * s, 1.0 * s, at.top, c.accent, M.Wood))
	for _, side in { -1, 1 } do
		local base = at.top * CF(side * 0.35 * s, 0.3 * s, 0) * ANG(0, 0, rad(-25 * side))
		add(out, Build.ucyl(m, 0.6 * s, 0.08 * s, base, c.trim, M.Wood))
		add(
			out,
			Build.ucyl(
				m,
				0.3 * s,
				0.07 * s,
				base * CF(0, 0.1 * s, 0) * ANG(0, 0, rad(45 * side)) * CF(0, 0.15 * s, 0),
				c.trim,
				M.Wood
			)
		)
	end
end
ACC.blossom_crown = function(m, at, s, c, out)
	ring(m, at.top * CF(0, 0.05 * s, 0), 0.45 * s, 5, V3(0.28, 0.14, 0.28) * s, c.body, M.SmoothPlastic, out)
	ring(m, at.top * CF(0, 0.12 * s, 0), 0.45 * s, 5, V3(0.1, 0.1, 0.1) * s, c.trim, M.SmoothPlastic, out)
end
ACC.feather_hat = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.06 * s, 1.7 * s, at.top, c.body, M.Fabric))
	add(out, Build.ucyl(m, 0.35 * s, 0.9 * s, at.top * CF(0, 0.2 * s, 0), c.body, M.Fabric))
	add(
		out,
		Build.egg(
			m,
			V3(0.12, 1.0, 0.25) * s,
			at.top * CF(0.45 * s, 0.5 * s, 0.2 * s) * ANG(rad(20), 0, rad(-35)),
			c.trim,
			M.Fabric
		)
	)
end
ACC.masquerade_mask = function(m, at, s, c, out)
	add(out, Build.block(m, V3(0.9, 0.22, 0.06) * s, at.face * CF(0, 0.12 * s, 0), c.body, M.SmoothPlastic))
	for _, side in { -1, 1 } do
		add(
			out,
			Build.wedge(
				m,
				V3(0.06, 0.25, 0.3) * s,
				at.face * CF(side * 0.55 * s, 0.22 * s, 0) * ANG(0, rad(90 * side), 0),
				c.trim,
				M.SmoothPlastic
			)
		)
	end
end
ACC.duelist_cape = function(m, at, s, c, out)
	add(out, Build.block(m, V3(1.3, 0.9, 0.08) * s, at.back * CF(0, -0.25 * s, 0.2 * s), c.body, M.Fabric))
	add(out, Build.block(m, V3(1.35, 0.1, 0.1) * s, at.back * CF(0, 0.2 * s, 0.2 * s), c.trim, M.Metal))
end
ACC.laurel_wreath = function(m, at, s, c, out)
	ring(m, at.top * CF(0, -0.1 * s, 0), 0.5 * s, 10, V3(0.12, 0.08, 0.25) * s, c.trim, M.Metal, out)
end
ACC.bandana = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.08, 0.4, 1.08) * s, at.top * CF(0, -0.05 * s, 0), c.body, M.Fabric))
	add(out, Build.egg(m, V3(0.15, 0.3, 0.4) * s, at.top * CF(0, -0.25 * s, 0.6 * s), c.body, M.Fabric))
end
ACC.tall_toque = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 1.3 * s, 0.85 * s, at.top * CF(0, 0.65 * s, 0), c.accent, M.Fabric))
	add(out, Build.ball(m, 0.95 * s, at.top * CF(0, 1.35 * s, 0), c.accent, M.Fabric))
end
ACC.iron_apron = function(m, at, s, c, out)
	-- (Visual QA) on the chest's front face (was -0.05 * s: inside the torso)
	add(
		out,
		Build.block(m, V3(0.9, 1.1, 0.08) * s, at.neck * CF(0, -0.6 * s, -0.46 * s), c.accent, M.DiamondPlate)
	)
end
ACC.star_toque = function(m, at, s, c, out)
	HATS.filet(m, at.top, s, c, out)
	add(out, Build.ball(m, 0.25 * s, at.top * CF(0, 0.4 * s, -0.44 * s), c.trim, M.Neon))
end
ACC.circus_hat = function(m, at, s, c, out)
	for k = 0, 3 do
		add(
			out,
			Build.ucyl(
				m,
				0.2 * s,
				(0.6 - k * 0.13) * s,
				at.top * CF(0, (0.1 + k * 0.2) * s, 0),
				if k % 2 == 0 then c.body else c.accent,
				M.Fabric
			)
		)
	end
	add(out, Build.ball(m, 0.25 * s, at.top * CF(0, 0.95 * s, 0), c.trim, M.Fabric))
end
ACC.aviator_goggles = function(m, at, s, c, out)
	add(
		out,
		Build.block(m, V3(1.05, 0.14, 0.1) * s, at.face * CF(0, 0.15 * s, 0), rgb(80, 55, 35), M.Leather)
	)
	for _, side in { -1, 1 } do
		add(
			out,
			Build.cyl(
				m,
				0.14 * s,
				0.34 * s,
				at.face * CF(side * 0.2 * s, 0.15 * s, -0.06 * s) * ANG(0, rad(90), 0),
				c.trim,
				M.Glass
			)
		)
	end
end
ACC.storm_wings = function(m, at, s, c, out)
	for _, side in { -1, 1 } do
		for k = 0, 1 do
			add(
				out,
				Build.wedge(
					m,
					V3(0.06, 0.6, 1.0) * s,
					at.back
						* CF(side * (0.6 + k * 0.3) * s, (0.2 - k * 0.3) * s, 0.25 * s)
						* ANG(0, rad(90 * side), rad(-20 * side)),
					if k == 0 then c.body else c.trim,
					M.Neon
				)
			)
		end
	end
end
ACC.cloud_crown = function(m, at, s, _c, out)
	ring(
		m,
		at.top * CF(0, 0.55 * s, 0),
		0.55 * s,
		6,
		V3(0.35, 0.25, 0.35) * s,
		rgb(240, 245, 255),
		M.SmoothPlastic,
		out
	)
end
ACC.soda_cap = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.25 * s, 1.1 * s, at.top * CF(0, 0.1 * s, 0), c.body, M.Metal))
	ring(m, at.top * CF(0, 0.1 * s, 0), 0.56 * s, 10, V3(0.12, 0.26, 0.12) * s, c.body, M.Metal, out)
	add(out, Build.ucyl(m, 0.03 * s, 0.6 * s, at.top * CF(0, 0.24 * s, 0), c.trim, M.SmoothPlastic))
end
ACC.lab_goggles = function(m, at, s, c, out)
	add(
		out,
		Build.block(
			m,
			V3(0.85, 0.3, 0.15) * s,
			at.face * CF(0, 0.15 * s, -0.04 * s),
			c.trim,
			M.Glass,
			{ transparency = 0.2 }
		)
	)
	add(out, Build.block(m, V3(1.05, 0.1, 0.1) * s, at.face * CF(0, 0.15 * s, 0.02 * s), c.body, M.Rubber))
end
ACC.gas_mask = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(0.55, 0.45, 0.35) * s, at.face * CF(0, -0.15 * s, -0.12 * s), c.body, M.Rubber))
	for _, side in { -1, 1 } do
		add(
			out,
			Build.cyl(
				m,
				0.2 * s,
				0.25 * s,
				at.face * CF(side * 0.3 * s, -0.25 * s, -0.15 * s) * ANG(0, rad(90 + 30 * side), 0),
				c.accent,
				M.Metal
			)
		)
	end
end
ACC.flask_halo = function(m, at, s, c, out)
	for i = 0, 2 do
		local a = i / 3 * math.pi * 2
		local p = at.top * CF(math.cos(a) * 0.6 * s, 0.4 * s, math.sin(a) * 0.6 * s)
		add(out, Build.ball(m, 0.25 * s, p, c.body, M.Glass, { transparency = 0.15 }))
		add(out, Build.ucyl(m, 0.15 * s, 0.1 * s, p * CF(0, 0.18 * s, 0), c.trim, M.Glass))
	end
end
ACC.gilded_regalia = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.15 * s, 1.1 * s, at.neck, rgb(255, 200, 60), M.Metal))
	add(out, Build.ball(m, 0.22 * s, at.neck * CF(0, -0.15 * s, -0.5 * s), c.trim, M.Glass))
end
ACC.neon_visor = function(m, at, s, c, out)
	add(out, Build.block(m, V3(1.0, 0.16, 0.08) * s, at.face * CF(0, 0.15 * s, -0.02 * s), c.trim, M.Neon))
end

-- (iteration 6, team Builder) Tinkerphant skins
ACC.work_cap = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.0, 0.45, 1.0) * s, at.top * CF(0, 0.05 * s, 0), c.body, M.Fabric))
	add(out, Build.block(m, V3(0.8, 0.06, 0.5) * s, at.top * CF(0, -0.1 * s, -0.55 * s), c.accent, M.Fabric))
	add(out, Build.cyl(m, 0.7 * s, 0.08 * s, at.top * CF(0.5 * s, 0, 0) * ANG(0, 0, rad(70)), c.trim, M.Wood))
end
ACC.welding_mask = function(m, at, s, c, out)
	add(out, Build.block(m, V3(0.95, 0.75, 0.12) * s, at.face * CF(0, 0.05 * s, -0.08 * s), c.body, M.Metal))
	add(
		out,
		Build.block(
			m,
			V3(0.6, 0.2, 0.06) * s,
			at.face * CF(0, 0.15 * s, -0.16 * s),
			c.trim,
			M.Glass,
			{ transparency = 0.25 }
		)
	)
end
ACC.gear_crown = function(m, at, s, c, out)
	for i = 0, 2 do
		local a = i / 3 * math.pi * 2
		local p = at.top * CF(math.cos(a) * 0.6 * s, 0.45 * s, math.sin(a) * 0.6 * s)
		add(out, Build.cyl(m, 0.08 * s, 0.4 * s, p * ANG(0, a, 0), c.accent, M.Metal))
		add(out, Build.cyl(m, 0.1 * s, 0.14 * s, p * ANG(0, a, 0), c.trim, M.Metal))
	end
end
ACC.golden_hardhat = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.05, 0.6, 1.1) * s, at.top * CF(0, 0.1 * s, 0), c.body, M.Metal))
	add(out, Build.ucyl(m, 0.08 * s, 1.35 * s, at.top * CF(0, -0.1 * s, 0), c.body, M.Metal))
	add(
		out,
		Build.cyl(
			m,
			0.15 * s,
			0.22 * s,
			at.top * CF(0, 0.15 * s, -0.55 * s) * ANG(0, rad(90), 0),
			c.trim,
			M.Neon
		)
	)
end

-- (iteration 7, team Classes) skins of the new classes (simple part builds; team Mesh may replace)
ACC.scout_beret = function(m, at, s, c, out)
	add(
		out,
		Build.egg(
			m,
			V3(0.95, 0.25, 0.95) * s,
			at.top * CF(0.1 * s, 0.05 * s, 0) * ANG(0, 0, rad(-10)),
			c.body,
			M.Fabric
		)
	)
	add(out, Build.ball(m, 0.15 * s, at.top * CF(-0.25 * s, 0.1 * s, -0.4 * s), c.trim, M.Metal))
end
ACC.ghillie_hood = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.15, 0.6, 1.15) * s, at.top * CF(0, 0.05 * s, 0), c.body, M.Grass))
	for i = 0, 4 do
		local a = i / 5 * math.pi * 2
		add(
			out,
			Build.block(
				m,
				V3(0.1, 0.5, 0.05) * s,
				at.top * CF(math.cos(a) * 0.5 * s, -0.2 * s, math.sin(a) * 0.5 * s),
				c.trim,
				M.Grass
			)
		)
	end
end
ACC.scope_monocle = function(m, at, s, c, out)
	add(
		out,
		Build.cyl(
			m,
			0.3 * s,
			0.25 * s,
			at.face * CF(0.22 * s, 0.15 * s, -0.12 * s) * ANG(0, rad(90), 0),
			c.accent,
			M.Metal
		)
	)
	add(out, Build.ball(m, 0.18 * s, at.face * CF(0.22 * s, 0.15 * s, -0.27 * s), c.trim, M.Neon))
end
ACC.eagle_crest = function(m, at, s, c, out)
	for side = -1, 1, 2 do
		add(
			out,
			Build.wedge(
				m,
				V3(0.08, 0.5, 0.9) * s,
				at.top * CF(side * 0.35 * s, 0.6 * s, 0) * ANG(0, 0, rad(side * -30)),
				c.accent,
				M.Metal
			)
		)
	end
end
ACC.nurse_cap = function(m, at, s, c, out)
	add(out, Build.block(m, V3(0.85, 0.3, 0.55) * s, at.top * CF(0, 0.1 * s, 0), c.body, M.Fabric))
	add(
		out,
		Build.block(
			m,
			V3(0.28, 0.07, 0.04) * s,
			at.top * CF(0, 0.12 * s, -0.29 * s),
			c.accent,
			M.SmoothPlastic
		)
	)
	add(
		out,
		Build.block(
			m,
			V3(0.07, 0.28, 0.04) * s,
			at.top * CF(0, 0.12 * s, -0.29 * s),
			c.accent,
			M.SmoothPlastic
		)
	)
end
ACC.herb_satchel = function(m, at, s, c, out)
	add(
		out,
		Build.block(m, V3(0.7, 0.55, 0.35) * s, at.back * CF(0, -0.15 * s, 0.25 * s), c.accent, M.Fabric)
	)
	for i = -1, 1 do
		add(
			out,
			Build.ball(m, 0.25 * s, at.back * CF(i * 0.2 * s, 0.2 * s, 0.25 * s), rgb(90, 170, 80), M.Grass)
		)
	end
end
ACC.stetho_scarf = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.18 * s, 1.05 * s, at.neck, c.body, M.Fabric))
	add(out, Build.ball(m, 0.18 * s, at.neck * CF(0, -0.2 * s, -0.5 * s), c.trim, M.Metal))
end
ACC.angel_halo = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.06 * s, 0.9 * s, at.top * CF(0, 0.55 * s, 0), c.accent, M.Neon))
end
ACC.field_cap = function(m, at, s, c, out)
	add(out, Build.block(m, V3(0.85, 0.35, 0.8) * s, at.top * CF(0, 0.12 * s, 0), c.body, M.Fabric))
	add(out, Build.block(m, V3(0.7, 0.05, 0.35) * s, at.top * CF(0, -0.02 * s, -0.5 * s), c.accent, M.Fabric))
end
ACC.shell_bandolier = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.12 * s, 1.1 * s, at.neck, c.accent, M.Fabric))
	for i = -2, 2 do
		add(out, Build.ball(m, 0.16 * s, at.neck * CF(i * 0.18 * s, -0.12 * s, -0.5 * s), c.trim, M.Wood))
	end
end
ACC.iron_visor = function(m, at, s, c, out)
	add(out, Build.block(m, V3(0.95, 0.45, 0.1) * s, at.face * CF(0, 0.12 * s, -0.06 * s), c.body, M.Metal))
	add(out, Build.block(m, V3(0.6, 0.06, 0.04) * s, at.face * CF(0, 0.15 * s, -0.12 * s), c.trim, M.Neon))
end
ACC.cannon_crown = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.2 * s, 1.0 * s, at.top * CF(0, 0.1 * s, 0), c.accent, M.Metal))
	for i = 0, 3 do
		local a = i / 4 * math.pi * 2
		add(
			out,
			Build.cyl(
				m,
				0.35 * s,
				0.12 * s,
				at.top * CF(math.cos(a) * 0.45 * s, 0.3 * s, math.sin(a) * 0.45 * s) * ANG(0, -a, 0),
				c.trim,
				M.Metal
			)
		)
	end
end
-- (iteration 9, team Classes) Ele-Phantom
ACC.shade_hood = function(m, at, s, c, out)
	add(out, Build.egg(m, V3(1.05, 0.7, 1.1) * s, at.top * CF(0, 0.1 * s, 0.05 * s), c.body, M.Fabric))
	add(out, Build.ball(m, 0.12 * s, at.face * CF(-0.18 * s, 0.1 * s, -0.08 * s), c.trim, M.Neon))
	add(out, Build.ball(m, 0.12 * s, at.face * CF(0.18 * s, 0.1 * s, -0.08 * s), c.trim, M.Neon))
end
ACC.moon_mask = function(m, at, s, c, out)
	add(
		out,
		Build.block(m, V3(0.9, 0.35, 0.08) * s, at.face * CF(0, 0.12 * s, -0.06 * s), c.accent, M.Marble)
	)
	add(out, Build.ball(m, 0.22 * s, at.top * CF(0, 0.45 * s, -0.2 * s), c.trim, M.Neon))
end
ACC.smoke_scarf = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.2 * s, 1.1 * s, at.neck, c.body, M.Fabric))
	add(
		out,
		Build.block(m, V3(0.25, 0.9, 0.06) * s, at.neck * CF(0.3 * s, -0.5 * s, 0.45 * s), c.accent, M.Fabric)
	)
	add(
		out,
		Build.ball(
			m,
			0.3 * s,
			at.neck * CF(0.3 * s, -1.0 * s, 0.5 * s),
			c.trim,
			M.Neon,
			{ transparency = 0.6 }
		)
	)
end
ACC.phantom_crown = function(m, at, s, c, out)
	for i = 0, 4 do
		local a = i / 5 * math.pi * 2
		add(
			out,
			Build.egg(
				m,
				V3(0.18, 0.4, 0.18) * s,
				at.top * CF(math.cos(a) * 0.45 * s, 0.55 * s, math.sin(a) * 0.45 * s),
				c.accent,
				M.Neon,
				{ transparency = 0.25 }
			)
		)
	end
end

-- (iteration 10, team Gameplay) Embertusk (Config/ClassSkins: Stoker, Cinderhide, Bellows
-- Brute, Magma Lord)
ACC.soot_goggles = function(m, at, s, c, out)
	add(
		out,
		Build.block(m, V3(1.05, 0.14, 0.1) * s, at.face * CF(0, 0.15 * s, 0), rgb(60, 50, 45), M.Leather)
	)
	for _, side in { -1, 1 } do
		add(
			out,
			Build.cyl(
				m,
				0.16 * s,
				0.36 * s,
				at.face * CF(side * 0.2 * s, 0.15 * s, -0.06 * s) * ANG(0, rad(90), 0),
				c.accent,
				M.Metal
			)
		)
		add(
			out,
			Build.cyl(
				m,
				0.04 * s,
				0.28 * s,
				at.face * CF(side * 0.2 * s, 0.15 * s, -0.15 * s) * ANG(0, rad(90), 0),
				rgb(40, 35, 35),
				M.Glass,
				{ transparency = 0.2 }
			)
		)
	end
end
ACC.ember_mantle = function(m, at, s, c, out)
	add(out, Build.ucyl(m, 0.3 * s, 1.25 * s, at.neck, c.body, M.Slate))
	for _, side in { -1, 1 } do
		add(
			out,
			Build.egg(
				m,
				V3(0.55, 0.3, 0.6) * s,
				at.neck * CF(side * 0.55 * s, -0.05 * s, 0.05 * s),
				c.body,
				M.Slate
			)
		)
		-- glowing cracks like cooling lava
		add(
			out,
			Build.block(
				m,
				V3(0.06, 0.04, 0.45) * s,
				at.neck * CF(side * 0.55 * s, 0.12 * s, 0.05 * s) * ANG(0, rad(25 * side), 0),
				c.accent,
				M.Neon,
				{ shadow = false }
			)
		)
	end
end
ACC.bellows_pack = function(m, at, s, c, out)
	add(out, Build.block(m, V3(0.7, 0.8, 0.3) * s, at.back * CF(0, 0.1 * s, 0.2 * s), c.body, M.Leather))
	for k = 0, 2 do
		add(
			out,
			Build.block(
				m,
				V3(0.74, 0.05, 0.34) * s,
				at.back * CF(0, (-0.15 + k * 0.25) * s, 0.2 * s),
				c.accent,
				M.Metal
			)
		)
	end
	add(
		out,
		Build.cyl(
			m,
			0.5 * s,
			0.12 * s,
			at.back * CF(0, 0.7 * s, 0.25 * s) * ANG(0, 0, rad(90)),
			c.accent,
			M.Metal
		)
	)
	add(
		out,
		Build.ball(m, 0.16 * s, at.back * CF(0, 1.0 * s, 0.25 * s), c.trim, M.Neon, { transparency = 0.3 })
	)
end
ACC.magma_crown = function(m, at, s, c, out)
	ring(m, at.top * CF(0, 0.55 * s, 0), 0.5 * s, 6, V3(0.3, 0.22, 0.3) * s, rgb(45, 30, 28), M.Basalt, out)
	for i = 0, 5 do
		local a = (i + 0.5) / 6 * math.pi * 2
		add(
			out,
			Build.ball(
				m,
				0.12 * s,
				at.top * CF(math.cos(a) * 0.5 * s, 0.42 * s, math.sin(a) * 0.5 * s),
				c.accent,
				M.Neon,
				{ transparency = 0.2 }
			)
		)
	end
end
-- (end iteration 10, team Gameplay)

function ClassGear.accessory(
	parent: Instance,
	at: Anchors,
	s: number,
	accessoryId: string,
	colors: Colors
): { BasePart }
	local out = {}
	local fn = ACC[accessoryId]
	if fn then
		fn(parent, at, s, colors, out)
	end
	return out
end

ClassGear.ACCESSORY_BUILDERS = ACC

return ClassGear
