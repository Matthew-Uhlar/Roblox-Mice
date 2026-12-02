--!strict
-- Config/HeroLooks (iteration 10, team Mesh): the mesh-side look of a hero
-- class, keyed by the class id (Config/Classes, Team Classes). Pure data.
--
--   weapon   the class weapon mesh (server Visuals/MeshSuit.weapon: wpn_<classId>)
--   suit     a suit layer worn over hero_elephant (MeshSuit.body adds its pieces
--            on the body / head bones; Classic keeps the part body)
--   emblem   the class emblem / icon texture (UI Theme.classEmblem: ui_class_<id>)
--   accent   the class's VFX accent colour {r, g, b} (ability meshes, the suit's glow)
--   status   the status visual its hits leave ("burn" | "chill"), if any
-- Every name here is in assets/models/manifest.json (tests/specs/MeshIter10.spec.luau).

export type Look = {
	weapon: string,
	suit: string?,
	emblem: string,
	accent: { number },
	status: string?,
}

local HeroLooks: { [string]: Look } = {
	-- Embertusk: a fire-forged tusk glaive, a charred mantle with molten vents and a
	-- horned brow plate with an ember gem; its hits leave burn embers
	embertusk = {
		weapon = "wpn_embertusk",
		suit = "suit_embertusk",
		emblem = "ui_class_embertusk",
		accent = { 255, 120, 40 },
		status = "burn",
	},
}

return HeroLooks
