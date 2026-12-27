-- How this mod's true-colour art is drawn into a Gen 1 / Gen 2 field (lib/engine_patch.lua).
--
-- The engines colour their own overworld sprites in two steps (src/render/SpriteRenderer.lua
-- getObpImage): a sheet is drawn in four DMG shades (colour 0 = the white key, transparent;
-- colours 1-3 light / mid / dark), and each colour i is swapped for entry i + 1 of the
-- active mode's OBJ palette:
--   Gen 1 SGB / OG / OG INV / SGB INV / CLASSIC / OG YELLOW: PaletteFX.dmgObj() -- rOBP0 =
--     $D0, so colour 1 -> DMG shade 0, 2 -> shade 1, 3 -> shade 3 -- left in DMG shades for
--     the palette-zone pass (which colours the whole world canvas after everything is
--     drawn) to colour with the map's own palette;
--   Gen 1 OG RED / OG BLUE: PaletteFX.ogObjWorld() -- the boot ROM's one object palette
--     (green on Red, pink on Blue), true colour, drawn again over the zone pass
--     (PaletteFX.markSpriteRedraw) so the red / blue background palette never reaches it;
--   Gen 2 DMG / CLASSIC / a custom GBC ramp: GbcPalette.resolve() -- the DMG shades (CLASSIC
--     greens them in its final pass) or the ramp.
-- ADVANCED (Gen 1 "redpp") and Gen 2's own colours honour true colour: the art is drawn as
-- it is (Gen 1 reporting its rect with PaletteFX.markTrueColor, as SpriteRenderer does).
--
-- Our art has no DMG shades, so each sheet is baked ONCE into them (GbColor.bakeIndex, its
-- own cut points: its darkest ~35 % of pixels dark, its brightest ~20 % light, the rest mid
-- -- how a Game Boy sprite spends its three colours: an outline, a body, highlights; a sheet
-- of three colours or fewer, like the GSC style, keeps its own colours' order). The bake
-- writes the engine's sheet greys (SHADES), so the same sheet also serves a 3D pipeline
-- (lib/voxel_sheets.lua), which runs the engine's own OBJ step on it. On the flat field
-- the luminance shader below then turns those greys into the mode's OBJ colours; anything
-- drawn that has no baked sheet (an emote, a code-drawn mark) is split by fixed cuts.
--
-- Both engines draw a 16x16 walker 4 px above its tile (SpriteRenderer.getScreenOrigin:
-- WORLD_ANCHOR_Y 12 - anchorY 16), while this mod's renderers put the feet on the tile's
-- bottom edge (the Gen 3 way): FOOT_LIFT moves them up to match.
local GbColor = {}

GbColor.FOOT_LIFT = 4

-- the engine's sheet greys for colours 1-3 (between the zone pass's / getObpImage's
-- thresholds r > 0.83 key, > 0.5 colour 1, > 0.17 colour 2, else 3)
GbColor.SHADES = { light = 0.72, mid = 0.35, dark = 0.05 }
GbColor.CUTS = { light = 0.55, mid = 0.25 }
-- a baked sheet's own cut points: the share of its art that is dark / not light
GbColor.SHARE = { dark = 0.35, light = 0.80 }

local SHADER_SRC = ([[
  extern vec3 c1; extern vec3 c2; extern vec3 c3;
  vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec4 p = Texel(tex, tc) * color;
    float l = dot(p.rgb, vec3(0.299, 0.587, 0.114));
    vec3 o = l > %.3f ? c1 : (l > %.3f ? c2 : c3);
    return vec4(o, p.a);
  }
]]):format(GbColor.CUTS.light, GbColor.CUTS.mid)

local lumShader -- false = unavailable (headless, no shader support)

local function shader()
  if lumShader == nil then
    local ok, sh = pcall(function() return love.graphics.newShader(SHADER_SRC) end)
    lumShader = ok and sh or false
  end
  return lumShader or nil
end

--- The colour index (1 light, 2 mid, 3 dark) a colour (r, g, b in 0..1) is drawn as with no
--- baked sheet (fixed cuts). Pure; the shader computes the same thing per pixel.
function GbColor.indexOf(r, g, b)
  local l = 0.299 * r + 0.587 * g + 0.114 * b
  if l > GbColor.CUTS.light then return 1 end
  if l > GbColor.CUTS.mid then return 2 end
  return 3
end

local SHADE_OF = { GbColor.SHADES.light, GbColor.SHADES.mid, GbColor.SHADES.dark }

--- The sheet grey of a colour by the fixed cuts. Pure.
function GbColor.shadeOf(r, g, b)
  return SHADE_OF[GbColor.indexOf(r, g, b)]
end

local function lum255(r, g, b)
  return math.floor(0.299 * r + 0.587 * g + 0.114 * b + 0.5)
end

--- A sheet's own cut points from its RGBA bytes (`bytes`: rgba8, 4 per pixel): dark below
--- `darkCut`, light from `lightCut` (luminance 0..1). Pure. Art of at most three different
--- luminances ranks them (two: dark + mid; one: mid); else the SHARE percentiles.
function GbColor.cutsOf(bytes)
  local hist, n, distinct, seen = {}, 0, 0, {}
  for i = 0, 255 do hist[i] = 0 end
  local byte = string.byte
  for i = 1, #bytes - 3, 4 do
    local r, g, b, a = byte(bytes, i, i + 3)
    if a > 0 then
      local l = lum255(r, g, b)
      hist[l] = hist[l] + 1
      n = n + 1
      if not seen[l] then
        seen[l] = true
        distinct = distinct + 1
      end
    end
  end
  if n == 0 then return GbColor.CUTS.mid, GbColor.CUTS.light end
  if distinct <= 3 then
    local ls = {}
    for l = 0, 255 do if seen[l] then ls[#ls + 1] = l end end
    if #ls == 1 then return 0, 2 end
    if #ls == 2 then return (ls[1] + ls[2]) / 2 / 255, 2 end
    return (ls[1] + ls[2]) / 2 / 255, (ls[2] + ls[3]) / 2 / 255
  end
  -- the luminance at which the running count passes a share of the art: everything at or
  -- below it is on that side of the cut
  local function at(share)
    local want, cum = n * share, 0
    for l = 0, 255 do
      cum = cum + hist[l]
      if cum > want then return l end
    end
    return 255
  end
  return (at(GbColor.SHARE.dark) + 0.5) / 255, (at(GbColor.SHARE.light) + 0.5) / 255
end

--- The index (1 light, 2 mid, 3 dark) of a colour (r, g, b 0..1) against a sheet's cuts. Pure.
function GbColor.indexAt(r, g, b, darkCut, lightCut)
  local l = 0.299 * r + 0.587 * g + 0.114 * b
  if l < darkCut then return 3 end
  if l >= lightCut then return 1 end
  return 2
end

--- Bakes an ImageData of art into the engine's sheet greys, in place, by its own cuts
--- (transparent pixels stay fully transparent). Returns it.
function GbColor.bakeIndex(data)
  local darkCut, lightCut = GbColor.cutsOf(data:getString())
  data:mapPixel(function(_, _, r, g, b, a)
    if a <= 0 then return 0, 0, 0, 0 end
    local s = SHADE_OF[GbColor.indexAt(r, g, b, darkCut, lightCut)]
    return s, s, s, a
  end)
  return data
end

--- "raw" (draw as is), "mark" (draw as is + report the rect as true colour) or "luma"
--- (through the luminance shader, in the mode's OBJ colours), for `generation`, the
--- PaletteFX module (Gen 1) and the GbcPalette module (Gen 2; without it Gen 2 is "raw").
function GbColor.mode(generation, PaletteFX, GbcPalette)
  if generation == 2 then
    if type(GbcPalette) ~= "table" then return "raw" end
    if GbcPalette.customRamp or (GbcPalette.mode ~= nil and GbcPalette.mode ~= "gbc") then
      return "luma"
    end
    return "raw"
  end
  if generation ~= 1 or type(PaletteFX) ~= "table" then return "raw" end
  local honors = PaletteFX.honorsTrueColor
  if type(honors) == "function" then
    local ok, yes = pcall(honors)
    if ok and yes then return "mark" end
  end
  return "luma"
end

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b = pcall(fn, ...)
  if ok then return a, b end
  return nil
end

--- How a draw is coloured right now, refilled into `out` (kept by the caller: no garbage):
--- out.mode, out.paletteFx, out.obj (the mode's 4-entry OBJ palette, 0..255; colours 1-3
--- take entries 2-4), out.group (its cache name), out.redraw (Gen 1 OG RED / BLUE: drawn
--- again over the zone pass).
function GbColor.context(generation, PaletteFX, GbcPalette, out)
  out = out or {}
  out.mode = GbColor.mode(generation, PaletteFX, GbcPalette)
  out.paletteFx = PaletteFX
  out.obj, out.group, out.redraw = nil, nil, false
  if out.mode ~= "luma" then return out end
  if generation == 2 then
    -- (with the screen's rBGP byte folded in, as GbcPalette.use does: fades, dark caves)
    out.obj = call(GbcPalette.resolve, nil)
    if out.obj and GbcPalette.bgp and type(GbcPalette.remap) == "function" then
      out.obj = call(GbcPalette.remap, out.obj, GbcPalette.bgp) or out.obj
    end
    out.group = "gen2|" .. tostring(GbcPalette.mode) .. (GbcPalette.customRamp and "|ramp" or "")
  elseif call(PaletteFX.usesSpriteObp) then
    out.obj, out.group = call(PaletteFX.ogObjWorld)
    out.redraw = out.obj ~= nil
  else
    out.obj, out.group = call(PaletteFX.dmgObj)
  end
  if type(out.obj) ~= "table" or not out.obj[4] then
    -- what an engine without these lookups did: the identity (colour i = shade i)
    out.obj, out.group, out.redraw = GbColor.IDENTITY, "identity", false
  end
  return out
end

GbColor.IDENTITY = { { 255, 255, 255 }, { 170, 170, 170 }, { 85, 85, 85 }, { 0, 0, 0 } }

-- the uniforms, refilled (send copies them)
local sendBuf = { {}, {}, {} }
local lastSent = {}

local function sendObj(sh, obj)
  for i = 1, 3 do
    local c = obj[i + 1]
    local v = sendBuf[i]
    v[1], v[2], v[3] = (c[1] or 0) / 255, (c[2] or 0) / 255, (c[3] or 0) / 255
  end
  local same = lastSent.sh == sh
  for i = 1, 3 do
    local v, k = sendBuf[i], i * 3
    if lastSent[k - 2] ~= v[1] or lastSent[k - 1] ~= v[2] or lastSent[k] ~= v[3] then same = false end
  end
  if same then return end
  sh:send("c1", sendBuf[1])
  sh:send("c2", sendBuf[2])
  sh:send("c3", sendBuf[3])
  lastSent.sh = sh
  for i = 1, 3 do
    local v, k = sendBuf[i], i * 3
    lastSent[k - 2], lastSent[k - 1], lastSent[k] = v[1], v[2], v[3]
  end
end

--- `GbColor.indexSource(image)` -> the baked sheet record for an image of our art
--- ({ image = the greys, data = their ImageData }) or nil; set by lib/actor_renderer.lua.
GbColor.indexSource = nil

-- per baked record: its sheet in a Gen 1 OG RED object palette, by group (the replay over
-- the zone pass draws it as it is, as the engine's own baked sprites are)
local function colourImage(rec, obj, group)
  local byGroup = rec.coloured
  if not byGroup then
    byGroup = {}
    rec.coloured = byGroup
  end
  local key = group or "?"
  local hit = byGroup[key]
  if hit ~= nil then return hit or nil end
  byGroup[key] = false
  local G = love.graphics
  if not (rec.data and G and G.newImage) then return nil end
  local okC, data = pcall(rec.data.clone, rec.data)
  if not (okC and data) then return nil end
  local c1, c2, c3 = obj[2], obj[3], obj[4]
  data:mapPixel(function(_, _, r, g, b, a)
    if a <= 0 then return 0, 0, 0, 0 end
    local c = r > 0.5 and c1 or (r > 0.17 and c2 or c3)
    return c[1] / 255, c[2] / 255, c[3] / 255, a
  end)
  local okI, img = pcall(G.newImage, data)
  if not (okI and img) then return nil end
  pcall(img.setFilter, img, "nearest", "nearest")
  byGroup[key] = img
  return img
end

local cur      -- the context of the draw under way
local baseDraw -- love.graphics.draw as it was when that draw began

local function isQuad(q)
  local t = type(q)
  if t ~= "userdata" and t ~= "table" then return false end
  local ok, yes = pcall(q.typeOf, q, "Quad")
  return ok and yes == true
end

-- OG RED: the sprite once more over the zone pass, in the object palette -- only a plain
-- draw (no turn, no squash, unscaled, opaque, untinted, our shader on), which is how the
-- engine's replay draws it; anything else keeps the zone's colours for that frame
local function replay(rec, quad, x, y, rot, sx, sy, ox, oy, kx, ky)
  local ctx, PFX = cur, cur.paletteFx
  if not (PFX and PFX.markSpriteRedraw) then return end
  if (rot or 0) ~= 0 or (sy or 1) ~= 1 or (kx or 0) ~= 0 or (ky or 0) ~= 0 then return end
  local s = sx or 1
  if s ~= 1 and s ~= -1 then return end
  local G = love.graphics
  local r, g, b, a = G.getColor()
  if r ~= 1 or g ~= 1 or b ~= 1 or a ~= 1 then return end
  if G.getShader() ~= lumShader then return end
  local x0, y0 = G.transformPoint(0, 0)
  local x1, y1 = G.transformPoint(1, 1)
  if x1 - x0 ~= 1 or y1 - y0 ~= 1 then return end
  local img = colourImage(rec, ctx.obj, ctx.group)
  if not img then return end
  local tx, ty = G.transformPoint((x or 0) - s * (ox or 0), (y or 0) - (oy or 0))
  pcall(PFX.markSpriteRedraw, img, quad, tx, ty, s)
end

-- love.graphics.draw while a "luma" draw runs: our art's sheet swapped for its baked greys
local function lumaDraw(img, a, ...)
  local src = GbColor.indexSource
  local rec = src and cur and src(img)
  if not rec then return baseDraw(img, a, ...) end
  if cur.redraw and isQuad(a) then replay(rec, a, ...) end
  return baseDraw(rec.image, a, ...)
end

local prevShader -- the shader set before that draw

local function finish(ok, ...)
  local G = love.graphics
  G.draw = baseDraw
  G.setShader(prevShader)
  cur, baseDraw, prevShader = nil, nil, nil
  if not ok then error((...), 0) end
  return ...
end

--- Runs `fn(...)` (which draws one actor) the way `ctx` (GbColor.context) says; (x, y, w, h)
--- is a canvas rect that covers what it draws (only used for "mark"). The arguments after it
--- go to `fn`, so a caller drawing every frame can pass one shared function, no closure.
function GbColor.draw(ctx, fn, x, y, w, h, ...)
  local mode = ctx and ctx.mode or "raw"
  if mode == "mark" then
    local PaletteFX = ctx.paletteFx
    if PaletteFX and PaletteFX.markTrueColor then pcall(PaletteFX.markTrueColor, x, y, w, h) end
    return fn(...)
  end
  local sh = mode == "luma" and shader() or nil
  if not sh or cur then return fn(...) end -- (a draw inside one already under way: as it is)
  local G = love.graphics
  local okS = pcall(sendObj, sh, ctx.obj or GbColor.IDENTITY)
  if not okS then return fn(...) end
  prevShader = G.getShader()
  G.setShader(sh)
  cur, baseDraw = ctx, G.draw
  G.draw = lumaDraw
  return finish(pcall(fn, ...))
end

return GbColor
