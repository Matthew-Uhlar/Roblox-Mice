--!strict
-- Config/BiomeLighting (iteration 10, team Mesh): the per-biome Lighting /
-- Atmosphere / ColorCorrection presets the CLIENT applies for the current map
-- (client Visuals/BiomeLighting, keyed by the server's Lighting "Mood"
-- attribute = map id or "lobby"). Pure data + one pure helper (src/shared
-- rules: colours are {r, g, b}).
--
-- The server's LightingService still sets the full mood (sky, bloom, sun rays,
-- depth of field, terrain); this layer re-grades it per player so the graphics
-- settings are honoured:
--   Effects "reduced"  softer grade (contrast / saturation x0.6), half glare
--   Effects "off"      a neutral grade (no tint, contrast / saturation 0), no glare
--   Decor "low" or a low-spec device: thinner atmosphere (density x0.6, haze x0.5),
--                      no global shadows, applied instantly (no tween)

export type Rgb = { number }
export type Preset = {
	lighting: {
		brightness: number,
		exposure: number,
		ambient: Rgb,
		outdoor: Rgb,
		shiftTop: Rgb,
	},
	atmosphere: { density: number, offset: number, haze: number, glare: number, color: Rgb, decay: Rgb },
	grade: { brightness: number, contrast: number, saturation: number, tint: Rgb },
}

local BiomeLighting = {}

BiomeLighting.TWEEN = 1.2 -- s to blend into a new biome (instant on low settings)
BiomeLighting.DEFAULT = "plains"

BiomeLighting.PRESETS = {
	lobby = {
		lighting = {
			brightness = 3,
			exposure = 0.1,
			ambient = { 122, 102, 92 },
			outdoor = { 152, 132, 116 },
			shiftTop = { 255, 214, 160 },
		},
		atmosphere = {
			density = 0.3,
			offset = 0.2,
			haze = 1.2,
			glare = 0.4,
			color = { 255, 214, 170 },
			decay = { 140, 110, 160 },
		},
		grade = { brightness = 0.02, contrast = 0.17, saturation = 0.19, tint = { 255, 242, 225 } },
	},
	plains = {
		lighting = {
			brightness = 3.2,
			exposure = 0,
			ambient = { 112, 117, 122 },
			outdoor = { 142, 147, 152 },
			shiftTop = { 255, 245, 220 },
		},
		atmosphere = {
			density = 0.28,
			offset = 0.15,
			haze = 1,
			glare = 0.2,
			color = { 205, 230, 255 },
			decay = { 120, 160, 210 },
		},
		grade = { brightness = 0.02, contrast = 0.15, saturation = 0.22, tint = { 255, 252, 240 } },
	},
	forest = {
		lighting = {
			brightness = 2.7,
			exposure = 0.03,
			ambient = { 86, 100, 84 },
			outdoor = { 116, 136, 110 },
			shiftTop = { 255, 226, 172 },
		},
		atmosphere = {
			density = 0.34,
			offset = 0.1,
			haze = 1.5,
			glare = 0.55,
			color = { 190, 215, 175 },
			decay = { 90, 120, 90 },
		},
		grade = { brightness = 0.01, contrast = 0.19, saturation = 0.17, tint = { 250, 255, 236 } },
	},
	jungle = {
		lighting = {
			brightness = 2.8,
			exposure = 0.05,
			ambient = { 92, 108, 82 },
			outdoor = { 122, 142, 102 },
			shiftTop = { 255, 230, 180 },
		},
		atmosphere = {
			density = 0.38,
			offset = 0.05,
			haze = 2,
			glare = 0.3,
			color = { 200, 230, 190 },
			decay = { 90, 140, 100 },
		},
		grade = { brightness = 0.01, contrast = 0.21, saturation = 0.3, tint = { 245, 255, 235 } },
	},
	beach = {
		lighting = {
			brightness = 3.6,
			exposure = 0,
			ambient = { 126, 121, 116 },
			outdoor = { 160, 160, 166 },
			shiftTop = { 255, 250, 235 },
		},
		atmosphere = {
			density = 0.25,
			offset = 0.2,
			haze = 0.8,
			glare = 0.3,
			color = { 200, 235, 255 },
			decay = { 110, 180, 230 },
		},
		grade = { brightness = 0.03, contrast = 0.13, saturation = 0.26, tint = { 255, 252, 245 } },
	},
	tundra = {
		lighting = {
			brightness = 2.5,
			exposure = -0.05,
			ambient = { 122, 138, 162 },
			outdoor = { 152, 168, 192 },
			shiftTop = { 220, 235, 255 },
		},
		atmosphere = {
			density = 0.4,
			offset = 0.12,
			haze = 1.9,
			glare = 0.5,
			color = { 215, 230, 250 },
			decay = { 140, 160, 210 },
		},
		grade = { brightness = 0.01, contrast = 0.17, saturation = 0, tint = { 235, 245, 255 } },
	},
	volcano = {
		lighting = {
			brightness = 2.2,
			exposure = 0.18,
			ambient = { 136, 82, 64 },
			outdoor = { 176, 106, 78 },
			shiftTop = { 255, 140, 80 },
		},
		atmosphere = {
			density = 0.42,
			offset = 0.05,
			haze = 2.3,
			glare = 0.8,
			color = { 160, 90, 70 },
			decay = { 90, 40, 40 },
		},
		grade = { brightness = 0.01, contrast = 0.24, saturation = 0.19, tint = { 255, 226, 206 } },
	},
	swamp = {
		lighting = {
			brightness = 2.4,
			exposure = 0.12,
			ambient = { 84, 99, 79 },
			outdoor = { 99, 119, 89 },
			shiftTop = { 200, 230, 160 },
		},
		atmosphere = {
			density = 0.3,
			offset = 0,
			haze = 2.2,
			glare = 0.2,
			color = { 160, 185, 130 },
			decay = { 80, 100, 76 },
		},
		grade = { brightness = 0.01, contrast = 0.19, saturation = 0.1, tint = { 235, 255, 225 } },
	},
	moon = {
		lighting = {
			brightness = 2.2,
			exposure = 0.2,
			ambient = { 118, 118, 134 },
			outdoor = { 138, 138, 154 },
			shiftTop = { 225, 228, 245 },
		},
		atmosphere = {
			density = 0.12,
			offset = 0.3,
			haze = 0.2,
			glare = 0,
			color = { 120, 130, 170 },
			decay = { 40, 40, 80 },
		},
		grade = { brightness = 0.04, contrast = 0.26, saturation = -0.05, tint = { 235, 240, 255 } },
	},
	ocean = {
		lighting = {
			brightness = 2.1,
			exposure = 0.06,
			ambient = { 72, 122, 152 },
			outdoor = { 82, 142, 172 },
			shiftTop = { 150, 220, 255 },
		},
		atmosphere = {
			density = 0.36,
			offset = 0,
			haze = 2,
			glare = 0,
			color = { 80, 150, 180 },
			decay = { 25, 75, 120 },
		},
		grade = { brightness = 0.01, contrast = 0.19, saturation = 0.1, tint = { 222, 240, 255 } },
	},
} :: { [string]: Preset }

-- The preset for a mood / map id (unknown ids: plains).
function BiomeLighting.get(id: string?): Preset
	return BiomeLighting.PRESETS[id or ""] or BiomeLighting.PRESETS[BiomeLighting.DEFAULT]
end

export type Resolved = {
	brightness: number,
	exposure: number,
	ambient: Rgb,
	outdoor: Rgb,
	shiftTop: Rgb,
	shadows: boolean,
	density: number,
	offset: number,
	haze: number,
	glare: number,
	atmosphereColor: Rgb,
	decay: Rgb,
	ccBrightness: number,
	contrast: number,
	saturation: number,
	tint: Rgb,
	tween: number,
}

-- The values to apply for a preset under the player's graphics settings
-- (fx = "full" | "reduced" | "off"; low = Decor "low" or a low-spec device).
function BiomeLighting.resolve(p: Preset, fx: string, low: boolean): Resolved
	local g, a, l = p.grade, p.atmosphere, p.lighting
	local gradeK = if fx == "off" then 0 elseif fx == "reduced" then 0.6 else 1
	local glareK = if fx == "off" then 0 elseif fx == "reduced" then 0.5 else 1
	return {
		brightness = l.brightness,
		exposure = l.exposure,
		ambient = l.ambient,
		outdoor = l.outdoor,
		shiftTop = l.shiftTop,
		shadows = not low,
		density = a.density * (if low then 0.6 else 1),
		offset = a.offset,
		haze = a.haze * (if low then 0.5 else 1),
		glare = a.glare * glareK,
		atmosphereColor = a.color,
		decay = a.decay,
		ccBrightness = g.brightness * (if fx == "off" then 0 else 1),
		contrast = g.contrast * gradeK,
		saturation = g.saturation * gradeK,
		tint = if fx == "off" then { 255, 255, 255 } else g.tint,
		tween = if low or fx == "off" then 0 else BiomeLighting.TWEEN,
	}
end

return BiomeLighting
