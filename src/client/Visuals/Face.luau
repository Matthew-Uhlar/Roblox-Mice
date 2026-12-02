--!strict
-- Face (iteration 9, team Mesh, client): facial expressions on the hero
-- elephant and boss meshes (scripts/make-meshes.py face_kit). A face is a few
-- separate mesh pieces with a `cond` (Shared/Config/MeshData):
--   blink   lids (+ lash line) over the eyes
--   calm    the hero's neutral brows / mouth (hidden while angry or happy)
--   angry   brows slanted down to the middle (+ the hero's frown)
--   happy   raised brow arches (+ the hero's open smile)
-- The neutral face stays in the base pieces, so a template without these
-- pieces still looks right. Pure (no Instances): HordeRenderer (bosses) and
-- BotAnimator (heroes, bots) park / hide the pieces Face.shows says no to.
--
--   Face.isFace(cond) -> boolean
--   Face.shows(cond, blink, mood) -> boolean      mood "calm" | "angry" | "happy"
--   Face.default(cond) -> boolean                 shown on a face nobody drives
--   Face.blink(t, phase) -> boolean               idle blink (now and then a double blink)
--   Face.key(blink, mood) -> string               change detection

local Face = {}

Face.CONDS = { blink = true, calm = true, angry = true, happy = true } :: { [string]: boolean }
Face.PERIOD = 3.6 -- seconds between blinks (varied per instance by `phase`)
Face.CLOSED = 0.13 -- seconds the lids stay shut

function Face.isFace(cond: any): boolean
	return type(cond) == "string" and Face.CONDS[cond] == true
end

function Face.shows(cond: string, blink: boolean, mood: string): boolean
	if cond == "blink" then
		return blink
	elseif cond == "calm" then
		return mood ~= "angry" and mood ~= "happy"
	elseif cond == "angry" then
		return mood == "angry"
	elseif cond == "happy" then
		return mood == "happy"
	end
	return true
end

function Face.default(cond: string): boolean
	return Face.shows(cond, false, "calm")
end

function Face.blink(t: number, phase: number): boolean
	local period = Face.PERIOD + (phase % 1.7)
	local x = (t + phase * 2.3) % period
	if x < Face.CLOSED then
		return true
	end
	-- every third blink is a double blink
	local n = math.floor((t + phase * 2.3) / period)
	return n % 3 == 0 and x > Face.CLOSED * 2 and x < Face.CLOSED * 3
end

function Face.key(blink: boolean, mood: string): string
	return (if blink then "b" else "o") .. mood
end

return Face
