-- Run: lua tests/gb_color_unit_test.lua
-- lib/gb_color.lua: which colour path a Gen 1 / Gen 2 draw takes, the OBJ palette each
-- palette mode colours our art with, the per-sheet shade bake (its greys must land between
-- the engine's thresholds), and the draw wrapper (shader, sheet swap, OG RED replay).
package.path = "./?.lua;./?/init.lua;" .. package.path

local failures = 0
local function check(cond, msg)
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  else
    print("ok  " .. tostring(msg))
  end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

-- a fake love.graphics: records shaders, uniforms and draws
local shaderSet, sent, drawn = {}, {}, {}
local curShader = "prev"
local color = { 1, 1, 1, 1 }
local unit = true
local fakeShader = { lum = true, send = function(_, name, v) sent[name] = { v[1], v[2], v[3] } end }
love = { graphics = {
  newShader = function() return fakeShader end,
  getShader = function() return curShader end,
  setShader = function(s) curShader = s; shaderSet[#shaderSet + 1] = s end,
  getColor = function() return color[1], color[2], color[3], color[4] end,
  transformPoint = function(x, y) if unit then return x, y end return x * 2, y * 2 end,
  draw = function(img, a, x, y, r, sx, sy, ox, oy) drawn[#drawn + 1] = { img = img, x = x, sx = sx, ox = ox } end,
  newImage = function(data) return { fromData = data, setFilter = function() end } end,
} }
local realDraw = love.graphics.draw

local GbColor = assert(loadfile("lib/gb_color.lua"))({})

-- the engine's thresholds (getObpImage / the zone pass): r > 0.83 key, > 0.5 colour 1,
-- > 0.17 colour 2, else 3
local function index(r)
  if r > 0.83 then return 0 elseif r > 0.5 then return 1 elseif r > 0.17 then return 2 end
  return 3
end
eq(index(GbColor.SHADES.light), 1, "the light grey is colour 1 (never the white key)")
eq(index(GbColor.SHADES.mid), 2, "the mid grey is colour 2")
eq(index(GbColor.SHADES.dark), 3, "the dark grey is colour 3")
eq(index(GbColor.shadeOf(1, 1, 1)), 1, "fixed cuts: white art is colour 1")
eq(index(GbColor.shadeOf(0.4, 0.3, 0.2)), 2, "fixed cuts: a brown is colour 2")
eq(index(GbColor.shadeOf(0.05, 0.05, 0.1)), 3, "fixed cuts: an outline is colour 3")

-- per-sheet cuts
local function rgba(list)
  local t = {}
  for _, p in ipairs(list) do t[#t + 1] = string.char(p[1], p[2], p[3], p[4] or 255) end
  return table.concat(t)
end
-- GSC-style art: three colours ranked, whatever their brightness
local three = rgba({ { 0, 0, 0 }, { 0, 0, 0 }, { 120, 60, 40 }, { 200, 120, 60 }, { 255, 0, 0, 0 } })
local d, l = GbColor.cutsOf(three)
eq(GbColor.indexAt(0, 0, 0, d, l), 3, "three colours: the darkest is colour 3")
eq(GbColor.indexAt(120 / 255, 60 / 255, 40 / 255, d, l), 2, "three colours: the middle one is colour 2")
eq(GbColor.indexAt(200 / 255, 120 / 255, 60 / 255, d, l), 1, "three colours: the brightest is colour 1")
local dd, ll = GbColor.cutsOf(rgba({ { 0, 0, 0 }, { 90, 90, 90 } }))
check(GbColor.indexAt(0, 0, 0, dd, ll) == 3 and GbColor.indexAt(90 / 255, 90 / 255, 90 / 255, dd, ll) == 2,
  "two colours: outline dark, body mid (no light)")
-- a dark sheet (all its colours under the fixed light cut) still gets all three colours
local px = {}
for i = 1, 100 do local v = 10 + i; px[#px + 1] = { v, v, v } end
local d2, l2 = GbColor.cutsOf(rgba(px))
local counts = { 0, 0, 0 }
for _, p in ipairs(px) do
  local k = GbColor.indexAt(p[1] / 255, p[2] / 255, p[3] / 255, d2, l2)
  counts[k] = counts[k] + 1
end
check(counts[3] >= 30 and counts[3] <= 40 and counts[1] >= 15 and counts[1] <= 25,
  ("many colours: ~35 %% dark, ~20 %% light (got %d / %d / %d)"):format(counts[1], counts[2], counts[3]))
local de, le = GbColor.cutsOf(rgba({ { 255, 255, 255, 0 } }))
check(de == GbColor.CUTS.mid and le == GbColor.CUTS.light, "fully transparent art: the fixed cuts")

-- bakeIndex: greys by its own cuts, transparency kept
local pixels = { { 0, 0, 0, 1 }, { 0.5, 0.3, 0.2, 1 }, { 0.9, 0.6, 0.3, 1 }, { 1, 1, 1, 0 } }
local fakeData = {
  getString = function() return rgba({ { 0, 0, 0 }, { 128, 77, 51 }, { 230, 153, 77 }, { 255, 255, 255, 0 } }) end,
  mapPixel = function(self, fn)
    for i, p in ipairs(pixels) do pixels[i] = { fn(i - 1, 0, p[1], p[2], p[3], p[4]) } end
  end,
}
GbColor.bakeIndex(fakeData)
check(pixels[1][1] == GbColor.SHADES.dark and pixels[2][1] == GbColor.SHADES.mid
  and pixels[3][1] == GbColor.SHADES.light, "bakeIndex: dark / mid / light greys")
check(pixels[4][4] == 0, "bakeIndex: a transparent pixel stays transparent")

-- modes
local honors, spriteObp = false, false
local OBP0 = { { 255, 255, 255 }, { 255, 255, 255 }, { 170, 170, 170 }, { 0, 0, 0 } }
local OGRED = { { 248, 248, 248 }, { 131, 198, 86 }, { 16, 96, 16 }, { 0, 0, 0 } }
local PaletteFX = {
  honorsTrueColor = function() return honors end,
  usesSpriteObp = function() return spriteObp end,
  dmgObj = function() return OBP0, "obp0" end,
  ogObjWorld = function() return OGRED, "ogred" end,
}
PaletteFX.markTrueColor = function(...) PaletteFX.marked = { ... } end
PaletteFX.markSpriteRedraw = function(...) PaletteFX.redraw = { ... } end
eq(GbColor.mode(1, PaletteFX), "luma", "Gen 1 in a palette mode: luminance")
honors = true
eq(GbColor.mode(1, PaletteFX), "mark", "Gen 1 ADVANCED: drawn as is, its rect marked")
honors = false
eq(GbColor.mode(1, nil), "raw", "no PaletteFX: drawn as is")
local DMG = { { 255, 255, 255 }, { 170, 170, 170 }, { 85, 85, 85 }, { 0, 0, 0 } }
local Gbc = { mode = "gbc", resolve = function() return DMG end }
eq(GbColor.mode(2, nil, Gbc), "raw", "Gen 2 colours: drawn as is")
eq(GbColor.mode(2, nil, nil), "raw", "Gen 2 without GbcPalette: drawn as is")
Gbc.mode = "dmg"
eq(GbColor.mode(2, nil, Gbc), "luma", "Gen 2 DMG: luminance")
Gbc.mode = "classic"
eq(GbColor.mode(2, nil, Gbc), "luma", "Gen 2 CLASSIC: luminance")
Gbc.mode, Gbc.customRamp = "gbc", { {}, {}, {}, {} }
eq(GbColor.mode(2, nil, Gbc), "luma", "Gen 2 custom ramp: luminance")
Gbc.customRamp = nil

-- contexts: the OBJ palette per mode
local ctx = GbColor.context(1, PaletteFX, nil, {})
check(ctx.mode == "luma" and ctx.obj == OBP0 and not ctx.redraw, "Gen 1 SGB / OG / CLASSIC: the OBP0 shades, no replay")
spriteObp = true
GbColor.context(1, PaletteFX, nil, ctx)
check(ctx.obj == OGRED and ctx.group == "ogred" and ctx.redraw, "Gen 1 OG RED / BLUE: the object palette, replayed")
spriteObp = false
honors = true
GbColor.context(1, PaletteFX, nil, ctx)
check(ctx.mode == "mark" and ctx.obj == nil, "Gen 1 ADVANCED: no palette")
honors = false
Gbc.mode = "dmg"
GbColor.context(2, nil, Gbc, ctx)
check(ctx.mode == "luma" and ctx.obj == DMG and not ctx.redraw, "Gen 2 DMG: GbcPalette's shades")
Gbc.bgp, Gbc.remap = 0xf9, function(c) return { c[2], c[3], c[4], c[4] } end
GbColor.context(2, nil, Gbc, ctx)
check(ctx.obj[2] == DMG[3], "Gen 2: the screen's rBGP byte folded in")
Gbc.bgp = nil
local noObj = { honorsTrueColor = function() return false end }
GbColor.context(1, noObj, nil, ctx)
check(ctx.obj == GbColor.IDENTITY, "an engine without OBJ lookups: the identity")

-- draw: mark
local ran = 0
honors = true
GbColor.context(1, PaletteFX, nil, ctx)
GbColor.draw(ctx, function() ran = ran + 1 end, 1, 2, 3, 4)
check(ran == 1 and PaletteFX.marked and PaletteFX.marked[1] == 1 and PaletteFX.marked[4] == 4, "mark: drawn, rect reported")
honors = false

-- draw: luma -- the shader with colours 1-3 = entries 2-4, put back after
GbColor.context(1, PaletteFX, nil, ctx)
GbColor.draw(ctx, function() ran = ran + 1 end)
check(ran == 2 and shaderSet[1] == fakeShader and curShader == "prev", "luma: drawn through the shader, the previous one put back")
check(sent.c1[1] == 1 and math.abs(sent.c2[1] - 170 / 255) < 1e-6 and sent.c3[1] == 0, "luma: OBP0 entries 2-4 sent")
local ok = pcall(GbColor.draw, ctx, function() error("boom") end)
check(not ok and curShader == "prev" and love.graphics.draw == realDraw, "an error inside puts the shader and draw back")

-- the sheet swap: our art drawn from its baked greys, anything else as is
local art, baked, other = { name = "art" }, { name = "baked" }, { name = "emote" }
local rec = { image = baked }
GbColor.indexSource = function(img) return img == art and rec or nil end
local quad = { typeOf = function(_, t) return t == "Quad" end }
drawn = {}
GbColor.draw(ctx, function()
  love.graphics.draw(art, quad, 5, 6)
  love.graphics.draw(other, quad, 7, 8)
end)
check(drawn[1].img == baked and drawn[2].img == other, "luma: our sheet swapped for its baked greys, others kept")
check(love.graphics.draw == realDraw, "love.graphics.draw put back")

-- OG RED: a plain draw is replayed over the zone pass in the object palette
spriteObp = true
GbColor.context(1, PaletteFX, nil, ctx)
rec.data = {
  clone = function() return { mapPixel = function() end } end,
}
PaletteFX.redraw = nil
GbColor.draw(ctx, function() love.graphics.draw(art, quad, 10, 20, 0, -1, 1, 4, 16) end)
local rd = PaletteFX.redraw
check(rd and rd[2] == quad and rd[3] == 14 and rd[4] == 4 and rd[5] == -1,
  "OG RED: replayed at the drawn spot, mirrored like the draw")
check(rd and rd[1] and rd[1].fromData, "OG RED: replayed from a sheet in the object palette")
check(rd and rec.coloured and rec.coloured.ogred == rd[1], "OG RED: that sheet kept per palette")
PaletteFX.redraw = nil
color = { 1, 1, 1, 0.5 }
GbColor.draw(ctx, function() love.graphics.draw(art, quad, 10, 20) end)
check(PaletteFX.redraw == nil, "OG RED: a faded draw is not replayed")
color = { 1, 1, 1, 1 }
GbColor.draw(ctx, function() love.graphics.draw(art, quad, 10, 20, 0, 1.5, 1.5) end)
check(PaletteFX.redraw == nil, "OG RED: a scaled draw is not replayed")
unit = false
GbColor.draw(ctx, function() love.graphics.draw(art, quad, 10, 20) end)
check(PaletteFX.redraw == nil, "OG RED: a draw under a scaled transform is not replayed")
unit = true
spriteObp = false
GbColor.context(1, PaletteFX, nil, ctx)
GbColor.draw(ctx, function() love.graphics.draw(art, quad, 10, 20) end)
check(PaletteFX.redraw == nil, "SGB modes: never replayed")

-- the arguments after the rect reach `fn` (a shared draw function, no closure per frame)
for _, mode in ipairs({ "mark", "luma", "raw" }) do
  local got = {}
  GbColor.draw({ mode = mode, paletteFx = PaletteFX, obj = OBP0 },
    function(a, b, c) got[1], got[2], got[3] = a, b, c end, 0, 0, 1, 1, "x", 7, nil)
  check(got[1] == "x" and got[2] == 7 and got[3] == nil, mode .. ": the extra arguments reach fn")
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("gb_color_unit_test: all passed")
