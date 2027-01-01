-- The Gen 1 / Gen 2 engine layer: what lib/engine_patch.lua is for Gen 3, for Red / Blue /
-- Yellow (src/world/OverworldController.lua) and Gold / Silver / Crystal
-- (src/world/gen2/World.lua). lib/engine_patch.lua hands this module out in its place on a
-- Gen 1 / Gen 2 boot, so the rest of the mod (SpawnManager, BattleTrigger, FollowerAdapter,
-- the renderers) runs unchanged on every generation.
--
-- It answers the same API. The core is implemented: the player, the view, terrain and
-- encounters, the field's busy state, holding the player, wild battles, the follower.
-- What a Gen 1 / Gen 2 boot does not have yet is either a stub that answers "nothing"
-- (STUBS below) or left out on purpose: names the mod tests for with
-- `EnginePatch.x and EnginePatch.x()` (screenBusy, canStartInteraction, reachStart,
-- roamerNow ...) take their "no engine support" path when absent. EngineGb.supports()
-- says which optional systems main.lua builds here.
--
-- Engine seams (each probed first, reversible, pcall-guarded -- the engine_patch rules):
--   draw  -- OverworldState.drawWorld / World.drawPeople: for the duration of that call
--            one proxy per actor this mod collects is appended to the list the engine
--            y-sorts and draws (ow.entities / world.npcs) and removed again afterwards,
--            so our Pokemon depth-sort with the player and the NPCs (and get the
--            engine's own grass over their feet) while collision, NPC movement, trainer
--            sight and talking never see them.
--   tick  -- OverworldState.update / World.step: hooks.followerTick after the frame.
--   input -- OverworldState.handleInput / World.pollInput: no step starts while a
--            contact holds the player (EngineGb.lockField).
--   collision -- the public `movement.collision` hook, wired in main.lua through
--            EngineGb.collisionVerdict.
local V = ...
local GbColor = V.require("gb_color")
local HdField = V.require("hd_field")

local EngineGb = { isGb = true }

local moduleCache = {}
local function loadModule(path)
  local cached = moduleCache[path]
  if cached then return cached end
  local ok, mod = pcall(require, path)
  if not ok then return nil, mod end
  moduleCache[path] = mod or nil
  return mod
end
EngineGb._loadModule = loadModule

function EngineGb.cacheModules(enabled)
  if not enabled then moduleCache = {} end
end

--- 1 or 2 on a Gen 1 / Gen 2 boot, else nil.
function EngineGb.generation()
  local GV = loadModule("src.core.GameVersion")
  if not (GV and type(GV.generation) == "function") then return nil end
  local ok, g = pcall(GV.generation)
  if ok and (g == 1 or g == 2) then return g end
  return nil
end

--- The running game's version id ("red", "crystal" ...), else nil: what mod.datasets:open takes.
function EngineGb.versionId()
  local GV = loadModule("src.core.GameVersion")
  if not (GV and type(GV.get) == "function") then return nil end
  local ok, id = pcall(GV.get)
  return ok and type(id) == "string" and id or nil
end

--- main.lua's mod.content: the registries the mod reads the game's data through (never a
--- data/generated path: modkit lint MK301).
EngineGb.content = nil

--- One record of the running game's content registry `name` (a detached copy), or nil.
function EngineGb.contentGet(name, id)
  local c = EngineGb.content
  local reg = type(c) == "table" and c[name] or nil
  if not (reg and reg.get) then return nil end
  local ok, value = pcall(reg.get, reg, id)
  return ok and value or nil
end

local adapters = {}
--- The running generation's adapter (lib/gb/gen1.lua | lib/gb/gen2.lua), or nil.
function EngineGb.adapter()
  local g = EngineGb.generation()
  if not g then return nil end
  local a = adapters[g]
  if not a then
    a = V.require(g == 1 and "gb/gen1" or "gb/gen2")
    a.init(loadModule, function() return EngineGb._world end)
    adapters[g] = a
  end
  return a
end
local A = EngineGb.adapter

-- the live world: the OverworldState / World the last wrapped frame ran on
EngineGb._world = nil
function EngineGb.world()
  return EngineGb._world
end

--- map.entered (main.lua): the world that just loaded `map`, adopted before anything reads
--- the map -- the wrapped frame that would remember it has not run yet (a boot, a save
--- loaded, a fresh overworld state). `game` is the live game (mod.world.game).
function EngineGb.noteMap(game, map)
  local a = A()
  if not (a and a.liveWorld) then return end
  local ok, w = pcall(a.liveWorld, game, map)
  if ok and w then EngineGb._world = w end
end

-- ------------------------------------------------------------------ boot

--- "gen1" | "gen2" | nil.
function EngineGb.layoutName()
  local a = A()
  return a and a.layout or nil
end

function EngineGb.isRse() return false end

function EngineGb.isSupported()
  return EngineGb.layoutName() ~= nil
end

--- The optional systems main.lua may build on this generation (the core -- spawns,
--- battles, the follower -- always runs): the adapter's FEATURES set (lib/gb/gen1.lua;
--- Gen 2 has none yet).
function EngineGb.supports(feature)
  local a = A()
  local f = a and a.FEATURES
  return f ~= nil and f[feature] == true
end

function EngineGb.probe()
  local a = A()
  if not a then return false, { "not a Gen 1 / Gen 2 boot" } end
  local missing = {}
  local function check(list)
    for name, spec in pairs(list) do
      local mod, err = loadModule(spec.mod)
      if not mod then
        missing[#missing + 1] = name .. " (" .. spec.mod .. " did not load: " .. tostring(err) .. ")"
      elseif type(mod[spec.field]) ~= "function" then
        missing[#missing + 1] = name .. " (" .. spec.mod .. "." .. spec.field .. " is "
          .. type(mod[spec.field]) .. ", expected function)"
      end
    end
  end
  check(a.TARGETS)
  check(a.READONLY)
  return #missing == 0, missing
end

-- ------------------------------------------------------------------ drawing

local CELL = 16

-- the canvas rect a true-colour mark covers around an actor drawn at world (x, y)
local MARK_W, MARK_UP, MARK_H = 64, 52, 68

-- draws one collected actor the way Gen 3's field_view does (field_view.lua:574)
local function drawActor(a, camX, camY)
  if a.draw then
    a:draw(camX, camY)
  elseif a.renderer then
    a.renderer:draw(a.x, a.y, camX, camY, a.facing, a.walkPhase or 0, false)
  end
end

-- a pooled proxy's draw: Gen 1 calls e:draw(camX, camY) inside the world canvas
local function drawGen1(p, camX, camY)
  local a = p.actor
  if not a then return end
  local x, y = (a.x or 0) - camX, (a.y or 0) - camY
  GbColor.draw(p.colorCtx, drawActor,
    math.floor(x + CELL / 2 - MARK_W / 2), math.floor(y - MARK_UP), MARK_W, MARK_H,
    a, camX, camY + GbColor.FOOT_LIFT)
end

-- Gen 2 calls entity:draw(ox, oy, s, oamRow) (World:drawPersonEntry), ox/oy already the
-- screen offset of the map (camera included). Crystal draws a sprite standing in grass
-- in two halves around the grass ("bottom", grass over the feet, "top"): ours is drawn
-- whole on the "bottom" call so the grass goes over its feet, nothing on "top".
--- Species Sizes inside a render pipeline that draws people through the engine's own
--- drawPeople (Papermon's Crystal 3D: it stands each drawn person up as a billboard). There
--- WoobleView does not size our sheets, so the art is drawn at its Species Sizes size
--- (HdField.sizeOfPath, what WoobleView draws it at on the flat field) about its feet.
--- 1 outside such a draw (EngineGb._inPipeline: only for the length of World:drawPipeline,
--- so the battle transition's own drawPeople call is never scaled twice).
function EngineGb.pipelineScale(r)
  if not (EngineGb._inPipeline and type(r) == "table" and r.imagePath) then return 1 end
  local ok, path = pcall(r.imagePath, r)
  local k = ok and path and HdField.sizeOfPath(path) or 1
  return (type(k) == "number" and k > 0) and k or 1
end

-- scales the current transform by `k` about (fx, fy)
local function scaleAbout(G, k, fx, fy)
  G.translate(fx, fy)
  G.scale(k, k)
  G.translate(-fx, -fy)
end

local function drawGen2(p, ox, oy, s, oamRow)
  local a = p.actor
  if not a or oamRow == "top" then return end
  local G = love.graphics
  G.push()
  G.translate(ox or 0, oy or 0)
  G.scale(s or 1, s or 1)
  local k = a.renderer and EngineGb.pipelineScale(a.renderer) or 1
  if k ~= 1 then scaleAbout(G, k, (a.x or 0) + CELL / 2, (a.y or 0) + CELL - GbColor.FOOT_LIFT) end
  local ok, err = pcall(GbColor.draw, p.colorCtx, drawActor, 0, 0, 0, 0, a, 0, GbColor.FOOT_LIFT)
  G.pop()
  if not ok then error(err, 0) end
end

local pool = {}
local scratch = {}
-- how this frame's proxies are coloured (GbColor.context, refilled each frame)
local colorCtx = {}
local followerCtx = {}

-- the colour context for a generation right now, refilled into `out`
local function colorContext(gen, out)
  local paletteFx = gen == 1 and loadModule("src.render.PaletteFX") or nil
  local gbcPalette = gen == 2 and loadModule("src.render.GbcPalette") or nil
  return GbColor.context(gen, paletteFx, gbcPalette, out)
end
EngineGb.colorContext = colorContext
-- while a render pipeline draws the world: this frame's code-drawn effects (emotes, sparkles,
-- bars, hit FX ...), which get no proxy; drawn by the frame's ctx.drawFx instead (below)
local fxActors, fxCamX, fxCamY = {}, 0, 0
EngineGb._lastFrame = { actors = 0, fx = 0, proxies = 0, pipeline = false }
-- the Over Grass option (main.lua sets it): wild Pokemon drawn whole on top of tall grass.
-- In 3D the grass is standing tufts drawn after the figures (Battle Art: rows of an 8 x 8 tile,
-- at most 8 px tall), so a card there stands OVER_GRASS_LIFT px up, on the tuft tops: its pose()
-- answers a py that much higher, the hop offset a pipeline already lifts a figure by.
EngineGb.wildsOverGrass = false
EngineGb.OVER_GRASS_LIFT = 8

--- How far a card at world pixel (x, y) stands up over tall grass: OVER_GRASS_LIFT on a grass
--- cell, nothing off it, blended across a step between the two (no pop at the grass edge).
function EngineGb.overGrassLift(map, x, y)
  if not (map and map.isGrassCell) then return 0 end
  local fx, fy = (x or 0) / CELL, (y or 0) / CELL
  local x0, y0 = math.floor(fx), math.floor(fy)
  local tx, ty = fx - x0, fy - y0
  local function g(cx, cy) return map:isGrassCell(cx, cy) == true and 1 or 0 end
  local here = g(x0, y0)
  local blend = here
  if tx > 0 then blend = here * (1 - tx) + g(x0 + 1, y0) * tx
  elseif ty > 0 then blend = here * (1 - ty) + g(x0, y0 + 1) * ty end
  return EngineGb.OVER_GRASS_LIFT * blend
end

-- a proxy's pose() for a render pipeline mod (e:pose() -> sprite, px, py, facing, phase,
-- flip, the engine NPC's contract): the voxel sheet of its renderer (lib/voxel_sheets.lua)
local WALKING
local function walkPhase(pose)
  if not WALKING then
    local AR = V.require("actor_renderer")
    WALKING = { [AR.POSE_WALK_A] = 1, [AR.POSE_WALK_B] = 2, [AR.POSE_RUN_A] = 1, [AR.POSE_RUN_B] = 2 }
  end
  local w = WALKING[pose]
  return w and 1 or 0, w == 2
end

local function poseOf(p)
  local a = p.actor
  local phase, flip = walkPhase(a and a.walkPhase)
  return p.sprite, p.px, p.py - p.lift, p.facing, phase, flip
end

-- the voxel sprite for a renderer (nil without the sheets, or a renderer with no art key)
local function voxelSprite(renderer, mode)
  local sheets = EngineGb.voxelSheets
  if not (sheets and renderer) then return nil end
  -- in its ball (the 2D draw shows nothing below this, lib/follower_adapter.lua isRecalled)
  local fn = (renderer.recall or 1) < 0.5 and sheets.blank or sheets.spriteFor
  local ok, sprite = pcall(fn, sheets, renderer, mode == "luma")
  return ok and sprite or nil
end

--- How tall `head` (a renderer's headLift: its art's height on the flat field) stands in the
--- frame being drawn. In a 3D world the card shows the art at its Species Sizes size
--- (lib/voxel_sheets.lua factorFor) without WoobleView's field scale, so what floats over
--- it (a label, sparkles) sits just over the card, not the flat sprite. Flat: `head` itself.
function EngineGb.headInWorld(r, head)
  local sheets = EngineGb.voxelSheets
  if not (EngineGb._pipeline and sheets and type(r) == "table" and r.imagePath and head) then return head end
  local factorFor = getmetatable(sheets) and getmetatable(sheets).factorFor
  local path = r:imagePath()
  if not (factorFor and path) then return head end
  local k = HdField.scaleOfPath(r.mod, path) or 1
  if k <= 0 then k = 1 end
  return head / k * factorFor(r, path)
end

-- the proxies for this frame's actors (pooled: no garbage per frame). While a render
-- pipeline draws the world (`pipeline`), only the actors drawn by a renderer get one, with
-- the pose() it reads: the rest (emotes, grass tufts, bars) are 2D-only drawings.
local function buildProxies(world, hooks, pipeline)
  local a = A()
  local actors = scratch
  for i = #actors, 1, -1 do actors[i] = nil end
  for i = #fxActors, 1, -1 do fxActors[i] = nil end
  if not (hooks and hooks.collectActors) then return 0 end
  local camX, camY = a.camera(world)
  fxCamX, fxCamY = camX or 0, camY or 0
  hooks.collectActors(actors, camX or 0, camY or 0)
  local gen = a.generation
  local ctx = colorContext(gen, colorCtx)
  local mode = ctx.mode
  -- art drawn in the palette's own colours stays on the field canvas: WoobleView leaves it be
  HdField.setPlain(mode == "luma")
  -- a 3D pipeline colours an indexed sheet itself on Gen 1; Gen 2's are shown in colour
  local voxelMode = gen == 1 and mode or "raw"
  local map = world and world.map
  local n = 0
  for i = 1, #actors do
    local act = actors[i]
    local sprite = pipeline and not act.draw and voxelSprite(act.renderer, voxelMode) or nil
    if pipeline and not sprite then
      if act.draw then fxActors[#fxActors + 1] = act end
      goto continue
    end
    n = n + 1
    local p = pool[n]
    if not p then
      p = { _wilds = true, passable = true, def = {}, pose = poseOf, lift = 0 }
      pool[n] = p
    end
    p.sprite = sprite
    -- on water: a pipeline cuts it at the waterline (TERRARIUM: `surfing` = in the water)
    local r = act.renderer
    p.surfing = r ~= nil and (r.swimming == true or (r.presentation ~= nil and r.presentation ~= "land"))
    p.actor = act
    p.draw = gen == 1 and drawGen1 or drawGen2
    p.colorCtx = ctx
    p.px = act.x or 0
    -- the engines sort by py: the actor's own sort point
    p.py = act.sortY or act.y or 0
    p.facing = act.facing or "down"
    p.moving = false
    -- the main sprite of a wild Pokemon stands on a cell: the engine covers its feet when
    -- that cell is grass (Gen 1 queueGrass reads cellX/cellY; Gen 2 reads inGrass)
    -- Over Grass (EngineGb.wildsOverGrass): no grass over its feet -- Gen 1 queues a grass
    -- strip for any entity with a grass cell, so in 2D it gets none; a pipeline still needs the
    -- cell (Battle Art reads cellX / cellY for the ground height), and there the card stands
    -- up on the grass tufts instead (overGrassLift). Gen 2 covers only inGrass.
    p.grassShake, p.progress, p.stepFrames = nil, nil, nil
    p.lift = 0
    if act.kind == "wild_mon" then
      local cx, cy = math.floor(((act.x or 0) + CELL / 2) / CELL), math.floor(((act.y or 0) + CELL / 2) / CELL)
      local over = EngineGb.wildsOverGrass == true
      if over and gen == 1 and not pipeline then cx, cy = nil, nil end
      if over and pipeline then p.lift = EngineGb.overGrassLift(map, act.x, act.y) end
      p.cellX, p.cellY = cx, cy
      p.inGrass = not over and map ~= nil and map.isGrassCell ~= nil and map:isGrassCell(cx, cy) == true
      -- Gen 2: a wild Pokemon stepping into tall grass rustles it, drawn by the engine itself
      -- (World:drawGrassShake reads grassShake / moving / progress / stepFrames, the way an
      -- NPC's NormalStep sets them); Gen 1 has no grass rustle
      if gen == 2 and act.moving and act.targetX and map and map.isGrassCell
          and map:isGrassCell(act.targetX, act.targetY) == true then
        p.grassShake, p.moving = true, true
        p.progress, p.stepFrames = act.progress or 0, act.stepFrames
      end
    else
      p.cellX, p.cellY, p.inGrass = nil, nil, false
    end
    if pipeline then p.py = act.y or p.py end -- its tile, not its sort point
    ::continue::
  end
  -- (what the last frame put in: drivers / tests read it; one table, no garbage)
  local lf = EngineGb._lastFrame
  lf.actors, lf.fx, lf.proxies, lf.pipeline = #actors, #fxActors, n, pipeline and true or false
  return n
end

-- removes every proxy from an engine list (its order may have been sorted meanwhile)
local function stripProxies(list)
  if not list then return end
  local j = 0
  for i = 1, #list do
    local e = list[i]
    if not (type(e) == "table" and e._wilds) then
      j = j + 1
      list[j] = e
    end
  end
  for i = #list, j + 1, -1 do list[i] = nil end
end
EngineGb._stripProxies = stripProxies

local function listOf(world)
  local a = A()
  if not world then return nil end
  return a.generation == 1 and world.entities or world.npcs
end

-- ------------------------------------------------------------------ effects in 3D
-- A render pipeline (TERRARIUM, Battle Art ...) draws terrain and figures as geometry and then
-- calls the frame's ctx.drawFx(project, scale) for the 2D field effects: each is drawn flat and
-- slid onto where its ground point projects, unscaled by depth (OverworldController.lua /
-- World.lua drawFx, the engine's own emote bubble). Ours join that same pass: every effect
-- actor kept above, anchored at its `groundX/groundY` (else its x / sortY: the feet of the
-- Pokemon a bubble sits over).

--- The ground point an effect actor is placed by in 3D.
function EngineGb.fxAnchor(act)
  return act.groundX or act.x or 0, act.groundY or act.sortY or act.y or 0
end

--- Draws this frame's effect actors through a pipeline's `project(wx, wy) -> sx, sy`
--- (nil behind the camera) at `scale` canvas pixels per world pixel. Returns how many drew.
function EngineGb.drawFxActors(project, scale, actors, camX, camY)
  actors, camX, camY = actors or fxActors, camX or fxCamX, camY or fxCamY
  scale = tonumber(scale) or 1
  if #actors == 0 or type(project) ~= "function" or scale <= 0 then return 0 end
  local g = love and love.graphics
  if not (g and g.push) then return 0 end
  local n = 0
  for i = 1, #actors do
    local act = actors[i]
    local wx, wy = EngineGb.fxAnchor(act)
    local okP, sx, sy = pcall(project, wx, wy)
    if okP and sx and sy then
      g.push()
      g.scale(scale, scale)
      g.translate(sx / scale - (wx - camX), sy / scale - (wy - camY))
      local ok = pcall(act.draw, act, camX, camY)
      g.pop()
      if ok then n = n + 1 end
    end
  end
  return n
end

-- the frame's own drawFx, then ours (one function, no closure per frame)
local fxOriginal, fxScale = nil, 1
local function drawFxWithOurs(project, scale, ...)
  local orig = fxOriginal
  if orig then
    local ok, err = pcall(orig, project, scale, ...)
    if not ok and EngineGb._log then EngineGb._log:warn("[vivid_worlds_og] drawFx: %s", tostring(err)) end
  end
  EngineGb.drawFxActors(project, scale or fxScale)
end

--- Pipelines.drawWorld wrapped: a frame with effects of ours gets a drawFx that draws them too.
local function wrapPipelines(originals)
  local Pipelines = loadModule("src.render.Pipelines")
  if not (Pipelines and type(Pipelines.drawWorld) == "function") or originals.pipelinesDrawWorld then return end
  local orig = Pipelines.drawWorld
  originals.pipelinesDrawWorld = orig
  Pipelines.drawWorld = function(id, ctx, ...)
    if type(ctx) == "table" and type(ctx.drawFx) == "function" and ctx.drawFx ~= drawFxWithOurs
        and #fxActors > 0 then
      fxOriginal, fxScale = ctx.drawFx, tonumber(ctx.scale) or 1
      ctx.drawFx = drawFxWithOurs
    end
    return orig(id, ctx, ...)
  end
end
EngineGb._wrapPipelines = wrapPipelines

--- Is a render pipeline mod drawing the world (src/render/Pipelines.lua)?
function EngineGb.pipelineActive()
  local Pipelines = loadModule("src.render.Pipelines")
  if not (Pipelines and Pipelines.worldPipeline) then return false end
  local ok, id = pcall(Pipelines.worldPipeline)
  return ok and id ~= nil
end

-- ------------------------------------------------------------------ install

local function safeCall(log, label, fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if not ok then
    if log then log:warn("[vivid_worlds_og] %s wrapper error (falling back to engine behaviour): %s", label, tostring(a)) end
    return nil
  end
  return a, b, c
end

local holds = {}
local function held() return next(holds) ~= nil end

--- Installs the draw / tick / input wraps. `hooks`: collectActors(actors, camX, camY),
--- followerTick(game), followerMarksHidden(). The collision rule is a mod hook (main.lua, collisionVerdict).
function EngineGb.install(hooks, log)
  if EngineGb._installed then return true end
  local ok, missing = EngineGb.probe()
  if not ok then return false, missing end
  local a = A()
  local originals = {}

  -- The partner in its ball (Follower off, a bike, a cutscene ...) is still the engine's
  -- follower walking behind the player, only drawn as nothing: for the length of a draw its
  -- marks go too -- Gen 2's grass rustle (grassShake) and ledge-hop shadow (jumping), Gen 1's
  -- hop shadow (hopShadowY) -- or the grass shakes behind the player as if it walked there.
  -- The same while the partner is drawn away from that follower (a Forager off to an item).
  -- Put back after the draw: the engine's own step logic still reads them.
  local marksNpc, marksShake, marksJump, marksHop
  -- true when this call hid them (a draw wrapped inside another leaves them to the outer one)
  local function hideFollowerMarks()
    if marksNpc or not hooks.followerMarksHidden then return false end
    local okH, hide = pcall(hooks.followerMarksHidden)
    if not (okH and hide == true) then return false end
    local okF, npc = pcall(EngineGb.followerCurrent)
    if not (okF and type(npc) == "table") then return false end
    marksNpc, marksShake, marksJump, marksHop = npc, npc.grassShake, npc.jumping, npc.hopShadowY
    npc.grassShake, npc.jumping, npc.hopShadowY = nil, nil, nil
    return true
  end
  local function restoreFollowerMarks()
    local npc = marksNpc
    if not npc then return end
    npc.grassShake, npc.jumping, npc.hopShadowY = marksShake, marksJump, marksHop
    marksNpc, marksShake, marksJump, marksHop = nil, nil, nil, nil
  end
  EngineGb._hideFollowerMarks, EngineGb._restoreFollowerMarks = hideFollowerMarks, restoreFollowerMarks

  -- A follower action scene (lib/follower_actions.lua: Play's chase after the ball, a hop ...)
  -- moves the partner by a pixel offset and a facing our renderer draws (`r.act`). A pipeline
  -- places its card from the engine follower's own px / py / facing (pose()), so for the
  -- length of a 3D draw the follower stands where the scene has it. Put back after the draw:
  -- the engine's own step logic reads them.
  local actNpc, actPx, actPy, actFacing
  local function shiftFollowerAct()
    if actNpc then return false end
    local okF, npc = pcall(EngineGb.followerCurrent)
    if not (okF and type(npc) == "table") then return false end
    local s = npc.sprite
    local r = type(s) == "table" and rawget(s, "_wilds") and rawget(s, "renderer") or nil
    local act = r and r.act
    if type(act) ~= "table" then return false end
    local dx, dy = tonumber(act.dx) or 0, tonumber(act.dy) or 0
    if dx == 0 and dy == 0 and not act.facing then return false end
    actNpc, actPx, actPy, actFacing = npc, npc.px, npc.py, npc.facing
    npc.px, npc.py = (npc.px or 0) + dx, (npc.py or 0) + dy
    if act.facing then npc.facing = act.facing end
    return true
  end
  local function restoreFollowerAct()
    local npc = actNpc
    if not npc then return end
    npc.px, npc.py, npc.facing = actPx, actPy, actFacing
    actNpc, actPx, actPy, actFacing = nil, nil, nil, nil
  end
  EngineGb._shiftFollowerAct, EngineGb._restoreFollowerAct = shiftFollowerAct, restoreFollowerAct

  -- runs `original(world, ...)` with this frame's proxies in `lists` (the engine lists it
  -- reads), taking them out again whatever happens
  local function withProxies(lists, pipeline, original, world, ...)
    local hid = hideFollowerMarks()
    local n = 0
    if lists[1] then
      local okP, count = pcall(buildProxies, world, hooks, pipeline)
      if okP then
        n = count
        for _, list in ipairs(lists) do
          local base = #list
          for i = 1, n do list[base + i] = pool[i] end
        end
      elseif log then
        log:warn("[vivid_worlds_og] collectActors error: %s", tostring(count))
      end
    end
    local shifted = pipeline and shiftFollowerAct()
    local okD, r1, r2, r3 = pcall(original, world, ...)
    if shifted then restoreFollowerAct() end
    if hid then restoreFollowerMarks() end
    if n > 0 then
      for _, list in ipairs(lists) do stripProxies(list) end
      for i = 1, n do pool[i].actor, pool[i].sprite = nil, nil end
    end
    for i = #scratch, 1, -1 do scratch[i] = nil end
    for i = #fxActors, 1, -1 do fxActors[i] = nil end
    if not okD then error(r1, 0) end
    return r1, r2, r3
  end

  -- the engine lists each wrap hands withProxies: one table per wrap, refilled every frame
  local drawLists, pipeLists = {}, {}

  local DrawMod = loadModule(a.TARGETS.draw.mod)
  local drawField = a.TARGETS.draw.field
  originals.draw = DrawMod[drawField]
  DrawMod[drawField] = function(world, ...)
    EngineGb._world = world
    -- a render pipeline mod (3D) draws the world from the entities' own engine sprites
    -- (pose()): our Pokemon then go in as voxel sheets (lib/voxel_sheets.lua). Gen 1 runs
    -- the pipeline inside drawWorld; Gen 2 from World:drawPipeline (below).
    local pipeline = a.generation == 1 and EngineGb.pipelineActive()
    EngineGb._pipeline = pipeline
    drawLists[1] = listOf(world)
    return withProxies(drawLists, pipeline, originals.draw, world, ...)
  end

  -- Gen 2: a pipeline (Stadium2) draws the world in World:drawPipeline, from the same lists
  -- Gold keeps its people in (world.npcs, world.entities). Optional: absent, Gen 2 keeps
  -- the flat path only.
  local pipe = a.PIPELINE
  local PipeMod = pipe and loadModule(pipe.mod)
  local function endPipeline(ok, ...)
    EngineGb._inPipeline = false
    if not ok then error((...), 0) end
    return ...
  end
  if PipeMod and type(PipeMod[pipe.field]) == "function" then
    originals.pipeline = PipeMod[pipe.field]
    PipeMod[pipe.field] = function(world, ...)
      EngineGb._world, EngineGb._pipeline = world, true
      local lists = pipeLists
      lists[1], lists[2] = nil, nil
      if type(world.npcs) == "table" then lists[#lists + 1] = world.npcs end
      if type(world.entities) == "table" and world.entities ~= world.npcs then lists[#lists + 1] = world.entities end
      EngineGb._inPipeline = true
      return endPipeline(pcall(withProxies, lists, true, originals.pipeline, world, ...))
    end
  end

  local TickMod = loadModule(a.TARGETS.tick.mod)
  local tickField = a.TARGETS.tick.field
  originals.tick = TickMod[tickField]
  TickMod[tickField] = a.tickWrapper(originals.tick, function(world, game)
    EngineGb._world = world
    if hooks.followerTick then safeCall(log, "followerTick", hooks.followerTick, game) end
  end)

  local InputMod = loadModule(a.TARGETS.input.mod)
  local inputField = a.TARGETS.input.field
  originals.input = InputMod[inputField]
  InputMod[inputField] = a.inputWrapper(originals.input, held)

  -- the A press: the mod's follower menu goes first (hooks.interact true = consumed).
  -- Yellow's own Pikachu talk (a.nativeTalk) passes through untouched.
  if a.TARGETS.interact and hooks.interact then
    local Mod = loadModule(a.TARGETS.interact.mod)
    local field = a.TARGETS.interact.field
    originals.interact = Mod[field]
    Mod[field] = function(world, ...)
      EngineGb._world = world
      local native = a.nativeTalk and select(2, pcall(a.nativeTalk, world)) == true
      if not native then
        local consumed = safeCall(log, "interact", hooks.interact, a.game and a.game(EngineGb._world) or nil)
        if consumed then return end
        -- a press on the partner the menu passed on: never the engine's own follower talk
        if a.partnerPressBlocked and select(2, pcall(a.partnerPressBlocked, world)) == true then return end
      end
      return originals.interact(world, ...)
    end
  end

  -- a dialogue box pauses the overworld state under it (Gen 1 routes update to the top
  -- state only): the mod's tick rides the box's update too, so the interaction's state
  -- machine, the spawns and the ambient life keep moving mid-conversation -- exactly what
  -- Gen 3 does under a Message
  if a.TARGETS.messageTick and hooks.followerTick then
    local Mod = loadModule(a.TARGETS.messageTick.mod)
    local field = a.TARGETS.messageTick.field
    originals.messageTick = Mod[field]
    Mod[field] = function(box, ...)
      local r1, r2 = originals.messageTick(box, ...)
      -- (a battle's text box too: nothing of the field runs under a battle)
      if not EngineGb._battle then
        safeCall(log, "followerTick", hooks.followerTick, a.game and a.game(EngineGb._world) or nil)
      end
      return r1, r2
    end
  end

  -- the portrait over the dialogue box: after every box draw (TextBox:draw(self))
  if a.TARGETS.messageDraw and hooks.messageDraw then
    local Mod = loadModule(a.TARGETS.messageDraw.mod)
    local field = a.TARGETS.messageDraw.field
    originals.messageDraw = Mod[field]
    Mod[field] = function(box, ...)
      local r1, r2 = originals.messageDraw(box, ...)
      safeCall(log, "messageDraw", hooks.messageDraw)
      return r1, r2
    end
  end

  -- our effects in a 3D world (ctx.drawFx, above)
  EngineGb._log = log
  wrapPipelines(originals)

  EngineGb._originals = originals
  EngineGb._installed = true
  return true
end

function EngineGb.uninstall()
  if not EngineGb._installed then return end
  local a = A()
  local o = EngineGb._originals or {}
  local Pipes = loadModule("src.render.Pipelines")
  if Pipes and o.pipelinesDrawWorld then Pipes.drawWorld = o.pipelinesDrawWorld end
  if a then
    for key, spec in pairs(a.TARGETS) do
      local M = loadModule(spec.mod)
      if M and o[key] then M[spec.field] = o[key] end
    end
    local pipe = a.PIPELINE
    local P = pipe and loadModule(pipe.mod)
    if P and o.pipeline then P[pipe.field] = o.pipeline end
  end
  EngineGb._originals = {}
  EngineGb._installed = false
  holds = {}
end

--- The `movement.collision` rule (main.lua wraps the hook with it): a wild Pokemon on
--- the cell being entered blocks every mover but the player -- who steps onto it, the
--- contact that starts its battle (lib/battle_trigger.lua) -- and the party follower,
--- which only ever walks where the player walked. While the field is busy a scripted
--- character walks through (a wild Pokemon must never stall a cutscene).
function EngineGb.collisionVerdict(allowed, ctx, entityAt)
  if not allowed or type(ctx) ~= "table" or not entityAt then return allowed end
  local tx, ty = ctx.toX, ctx.toY
  if not (tx and ty) or not entityAt(tx, ty) then return allowed end
  local mover = ctx.mover
  local world = EngineGb.world()
  if mover ~= nil and world ~= nil and mover == world.player then return allowed end
  if type(mover) == "table" and (mover.pikachuFollower or mover.follower) then return allowed end
  if EngineGb.fieldBusy() then return allowed end
  ctx.reason = "entity"
  return false
end

-- ------------------------------------------------------------------ the field

function EngineGb.fieldBusy()
  local a, w = A(), EngineGb._world
  if not (a and w) then return true end
  local ok, busy = pcall(a.busy, w)
  return not ok or busy == true
end

function EngineGb.stepEventsBusy() return false end

function EngineGb.battleActive()
  return EngineGb._battle == true
end

--- main.lua's battle.started / battle.ended events.
function EngineGb.noteBattle(active)
  EngineGb._battle = active and true or false
end

function EngineGb.gameFree()
  return not EngineGb.fieldBusy() and not EngineGb.battleActive()
end

--- Tagged hold on the player's input (EngineGb.install's input wrap).
function EngineGb.lockField(tag)
  holds[tag or "?"] = true
  return true
end

function EngineGb.unlockField(tag)
  holds[tag or "?"] = nil
  return true
end

function EngineGb.isHeld() return held() end

--- The nurse's heal machine (Gen 1 ow.healAnim, Gen 2 world.healAnim): the follower goes
--- into its ball meanwhile.
function EngineGb.healingActive()
  local w = EngineGb._world
  return w ~= nil and w.healAnim ~= nil
end

--- A character walking with the player by script: Gen 2's `follow` (World:startFollow:
--- world.followState = { leader, follower }) with the player one of the pair. Gen 1 has no
--- such command.
--- A character walking with the player, or a cutscene moving someone: the companion keeps
--- out of the way in its ball (lib/follower_adapter.lua inCutscene reads this). Gen 2 =
--- the engine's follow; Gen 1 = scripted moves / the script runner (plain dialogue is
--- neither, so talking to someone leaves the companion out).
function EngineGb.leadingNpc()
  local w = EngineGb._world
  if not w then return false end
  local st = w.followState
  if st and w.player and (st.leader == w.player or st.follower == w.player) then return true end
  local a = A()
  if a and a.generation == 1 then
    if w.scriptMoves and #w.scriptMoves > 0 then return true end
    local runner = w.runner
    if runner and runner.isRunning then
      local ok, running = pcall(runner.isRunning, runner)
      if ok and running then return true end
    end
  end
  return false
end

-- ------------------------------------------------------------------ the player

local function player()
  local w = EngineGb._world
  return w and w.player
end

-- one table, refilled on every call (called several times a tick: no garbage). Read it, do
-- not keep it or write to it.
local cell = {}
function EngineGb.playerCell()
  local p = player()
  if not p or type(p.cellX) ~= "number" or type(p.cellY) ~= "number" then return nil end
  cell.x, cell.y, cell.moving = p.cellX, p.cellY, p.moving == true
  cell.targetX, cell.targetY = p.targetX, p.targetY
  cell.facing = type(p.facing) == "string" and p.facing or nil
  return cell
end

function EngineGb.playerFacing()
  local p = player()
  local f = p and p.facing
  if f == "up" or f == "down" or f == "left" or f == "right" then return f end
  return nil
end

function EngineGb.playerPixel()
  local p = player()
  if not p or type(p.px) ~= "number" or type(p.py) ~= "number" then return nil end
  return p.px, p.py
end

--- Running. Gen 1 / Gen 2 have none, but a running-shoes mod (the engine's movement.speed
--- hook) shortens the player's steps: a step on foot, on land, of RUN_STEP_FRAMES or fewer
--- (a walk is 16, the bike 8) counts as running -- Wild Reacts treats it as a run and the
--- HGSS partner takes its run frames. The last step's length (Gen 1 `stepFramesCur`, Gen 2
--- `stepFrames`), so the tick between two steps still reads as running. Never on the bike
--- (playerBiking), surfing, or hopping a ledge.
EngineGb.RUN_STEP_FRAMES = 12
function EngineGb.playerIsRunning()
  local p = player()
  if not p or p.jumping or p.ledgeHop then return false end
  local frames = tonumber(p.stepFramesCur or p.stepFrames)
  if not frames or frames > EngineGb.RUN_STEP_FRAMES then return false end
  local a = A()
  if not a or a.isBiking(EngineGb._world) == true or a.isSurfing(EngineGb._world) == true then return false end
  return true
end

function EngineGb.playerBiking()
  local a = A()
  return a ~= nil and a.isBiking(EngineGb._world) == true
end

--- Where the reachable area (lib/reachability.lua) starts: the player's cell, and whether they
--- surf (a surfer can cross water). nil when there is no player.
function EngineGb.reachStart()
  local p = EngineGb.playerCell()
  if not p then return nil end
  return { x = p.x, y = p.y, state = { surfing = EngineGb.playerSurfState().surfing == true } }
end

--- The running generation's step function for lib/reachability.lua (lib/gb/gen1.lua /
--- gen2.lua reachMover), or nil (no map yet, or an engine without the rules).
function EngineGb.reachMover(_game)
  local a = A()
  if not (a and a.reachMover) then return nil end
  local ok, move = pcall(a.reachMover, EngineGb._world)
  if ok and type(move) == "function" then return move end
  return nil
end

local surfState = { surfing = false, dismounting = false } -- (as playerCell: read, never kept)
function EngineGb.playerSurfState()
  local a = A()
  surfState.surfing = a ~= nil and a.isSurfing(EngineGb._world) == true
  return surfState
end

function EngineGb.playerElevation() return 3 end

function EngineGb.viewSize()
  local a = A()
  if not a then return 160, 144 end
  return a.viewSize(EngineGb._world)
end

-- ------------------------------------------------------------------ the map

function EngineGb.mapBounds()
  local w = EngineGb._world
  local map = w and w.map
  return tonumber(map and map.widthCells) or 0, tonumber(map and map.heightCells) or 0
end

function EngineGb.terrainAt(x, y)
  local a = A()
  if not a then return nil end
  local ok, t = pcall(a.terrainAt, EngineGb._world, x, y)
  return ok and t or nil
end

function EngineGb.isWater(x, y)
  local w = EngineGb._world
  local map = w and w.map
  if not (map and map.isWaterCell and map.inBounds and map:inBounds(x, y)) then return false end
  return map:isWaterCell(x, y) == true
end

function EngineGb.isGrass(x, y)
  local w = EngineGb._world
  local map = w and w.map
  if not (map and map.isGrassCell) then return false end
  return map:isGrassCell(x, y) == true
end

-- the stand-in World:drawGrassShake reads (one table, reused every draw)
local rustleEntity = { grassShake = true, moving = true }

--- Gen 2's grass rustle (World:drawGrassShake: the engine's own two tufts, alternating every
--- four frames by `progress`) for a figure at (x, y) in the current drawing space, one world
--- pixel per unit -- for the partner out on a job, which is not the engine's follower (that one
--- stays behind the player). False on Gen 1 (no rustle) or without the World's method.
function EngineGb.drawGrassRustle(x, y, progress, stepFrames)
  local a = A()
  local w = EngineGb._world
  if not (a and a.generation == 2 and w and type(w.drawGrassShake) == "function") then return false end
  local e = rustleEntity
  e.px, e.py, e.progress, e.stepFrames = x, y, progress or 0, stepFrames or 16
  return pcall(w.drawGrassShake, w, e, 0, 0, 1) == true
end

function EngineGb.isWarpCell(x, y)
  local w = EngineGb._world
  local map = w and w.map
  if not (map and map.warpAtCell) then return false end
  local ok, warp = pcall(map.warpAtCell, map, x, y)
  return ok and warp ~= nil
end

--- Gen 3's map types, as far as this mod reads them: 3 (a route: outdoors) or 4
--- (indoors, a cave). Never 5 (under the sea).
function EngineGb.mapType()
  local a = A()
  if not a then return nil end
  if a.mapTypeOf then
    local ok, mt = pcall(a.mapTypeOf, EngineGb._world)
    if ok and mt then return mt end
  end
  return a.isOutdoor(EngineGb._world) and 3 or 4
end

--- Open sky over this map (the birds): outdoors.
function EngineGb.skyAllowed(_mapId)
  local a = A()
  if not (a and a.isOutdoor) then return false end
  local ok, out = pcall(a.isOutdoor, EngineGb._world)
  return ok and out == true
end

--- The ids of the maps joined to this one (the sky pulls their species into a town's pool).
function EngineGb.neighbourMapIds()
  local a = A()
  if not (a and a.neighbourIds) then return {} end
  local ok, ids = pcall(a.neighbourIds, EngineGb._world)
  return ok and type(ids) == "table" and ids or {}
end

--- Is an engine character (an NPC, the follower, a boulder) on cell (x, y)?
function EngineGb.objectOn(x, y)
  local a = A()
  if not (a and a.objectOn) then return false end
  local ok, on = pcall(a.objectOn, EngineGb._world, x, y)
  return ok and on == true
end

--- The map's signposts, { {x, y}, ... } (the birds perch on them).
function EngineGb.signCells()
  local a = A()
  if not (a and a.signCells) then return {} end
  local ok, cells = pcall(a.signCells, EngineGb._world)
  return ok and type(cells) == "table" and cells or {}
end

-- something standing on (x, y) that a wild Pokemon may not walk into: the player, an
-- NPC (or the follower), on its cell or the one it is stepping into
local function occupied(x, y)
  local w = EngineGb._world
  if not w then return true end
  local p = w.player
  if p and ((p.cellX == x and p.cellY == y) or (p.moving and p.targetX == x and p.targetY == y)) then return true end
  for _, e in ipairs(w.npcs or {}) do
    if not e._wilds and ((e.cellX == x and e.cellY == y) or (e.moving and e.targetX == x and e.targetY == y)) then
      return true
    end
  end
  return false
end

--- May a wild Pokemon step onto (x, y)? On the map, terrain it may stand on (the caller
--- checks it is its own), nobody there.
function EngineGb.canEnter(_game, x, y, opts)
  local w = EngineGb._world
  local map = w and w.map
  if not (map and map.inBounds and map:inBounds(x, y)) then return false end
  local surfing = opts and opts.surfing
  if surfing then
    if not map:isWaterCell(x, y) then return false end
  elseif not map:isWalkableCell(x, y) then
    return false
  end
  return not occupied(x, y)
end

function EngineGb.canEnterWhy(game, x, y, opts)
  if EngineGb.canEnter(game, x, y, opts) then return true end
  return false, "blocked"
end

function EngineGb.isProbingCanEnter() return false end

function EngineGb.cellFree(x, y)
  local w = EngineGb._world
  local map = w and w.map
  if not (map and map.inBounds and map:inBounds(x, y)) then return false end
  return map:isWalkableCell(x, y) and not map:isWaterCell(x, y) and not occupied(x, y)
end

function EngineGb.waterFree(x, y)
  local w = EngineGb._world
  local map = w and w.map
  if not (map and map.inBounds and map:inBounds(x, y)) then return false end
  return map:isWaterCell(x, y) and not occupied(x, y)
end

-- ------------------------------------------------------------------ encounters

function EngineGb.ensureEncountersLoaded() return true end

--- The map's encounter areas: presence markers at least ({ land = ..., water = ... });
--- Gen 1 carries slot lists too ({ slots = {{species = dex, level}} }, plus `fishing`),
--- which the ambient systems (the sky, the water) read for their species pools.
function EngineGb.tableFor(mapId)
  local a = A()
  if not a then return nil end
  local ok, t = pcall(a.tables, EngineGb._world, mapId)
  if not (ok and type(t) == "table") then return nil end
  local land, water = t.land, t.water
  return {
    land = type(land) == "table" and land or (land and true or nil),
    water = type(water) == "table" and water or (water and true or nil),
    fishing = type(t.fishing) == "table" and t.fishing or nil,
  }
end

function EngineGb.rollSweetScent(mapId, terrain)
  local a = A()
  if not a then return nil end
  local ok, enc = pcall(a.roll, EngineGb._world, mapId, terrain)
  if ok then return enc end
  return nil
end

function EngineGb.randomPersonality()
  return math.random(0, 65535) * 65536 + math.random(0, 65535)
end

function EngineGb.repelAllows(level)
  local a = A()
  if not a then return true end
  local ok, yes = pcall(a.repelAllows, EngineGb._world, level)
  return not ok or yes ~= false
end

function EngineGb.isSweetScentFacility() return false end
--- In a Gen 1 Safari Zone visit (lib/gb/gen1.lua): the Battler leaves its Pokemon be.
function EngineGb.safariActive()
  local a = A()
  if not (a and a.safariActive) then return false end
  local ok, yes = pcall(a.safariActive, EngineGb._world)
  return ok and yes == true
end

--- How likely (%) a Safari Pokemon is to run from the player (lib/gb/gen1.lua: the battle's own
--- flee check); 0 outside Red / Blue / Yellow.
function EngineGb.safariFleeChance(species, level, dvs)
  local a = A()
  if not (a and a.safariFleeChance) then return 0 end
  local ok, pct = pcall(a.safariFleeChance, species, level, dvs)
  return ok and tonumber(pct) or 0
end

--- Every wild Pokemon here is an unidentifiable ghost (Gen 1's Pokemon Tower without the
--- Silph Scope): shown as one on the field, never fought by the Battler.
function EngineGb.wildMasked()
  local a = A()
  if not (a and a.wildMasked) then return false end
  local ok, yes = pcall(a.wildMasked, EngineGb._world)
  return ok and yes == true
end

--- Which Unown letter (1 = A .. 26 = Z) these DVs make, or nil (not Unown, or Gen 1).
function EngineGb.unownLetter(species, dvs)
  local a = A()
  if not (a and a.unownLetter) then return nil end
  local ok, letter = pcall(a.unownLetter, species, dvs)
  return ok and tonumber(letter) or nil
end

-- ------------------------------------------------------------------ roaming beasts (Gen 2)

--- Roaming beast `index` as it is now, when it is still on this map ({ species, level, dvs,
--- hp, roamer }), else nil (caught, beaten, moved on; always nil on Gen 1).
function EngineGb.roamerNow(index)
  local a = A()
  if not (a and a.roamerNow) then return nil end
  local ok, now = pcall(a.roamerNow, EngineGb._world, index)
  return ok and type(now) == "table" and now or nil
end

--- Is `species` a roaming beast still out there?
function EngineGb.isRoamingSpecies(species)
  local a = A()
  if not (a and a.isRoamingSpecies) then return false end
  local ok, yes = pcall(a.isRoamingSpecies, EngineGb._world, species)
  return ok and yes == true
end

--- `shouldBlock()` true -> no beast is rolled on a step (Classic Enc off). Returns an undo
--- function, or nil plus a reason.
function EngineGb.installRoamerGate(shouldBlock)
  local a = A()
  if not (a and a.installRoamerGate) then return nil, "no roamers in this game" end
  local ok, undo, err = pcall(a.installRoamerGate, shouldBlock)
  if not ok then return nil, tostring(undo) end
  return undo, err
end

--- Modern Spawns' tables in place of the game's for the visible spawns'
--- picks (lib/modern_spawns_bridge.lua): Gen 1 `view(mapId, def)`, Gen 2 `view(tables, cart)`.
function EngineGb.setTableView(view)
  local a = A()
  if a and a.setTableView then a.setTableView(view) return true end
  return false
end

--- A type's plain name ("WATER", "PSYCHIC") for lib/finisher_fx.lua and the type effects. The
--- Game Boy data spells two types with a suffix (PSYCHIC_TYPE, CURSE_TYPE: pokered / pokecrystal
--- constants); a non-string (no type) is nil, which reads as NORMAL.
function EngineGb.typeName(t)
  if type(t) ~= "string" then return nil end
  return (t:upper():gsub("_TYPE$", ""))
end

--- No visible spawns right now (Gen 2's Bug-Catching Contest, lib/gb/gen2.lua).
function EngineGb.spawnsPaused()
  local a = A()
  if not (a and a.spawnsPaused) then return false end
  local ok, yes = pcall(a.spawnsPaused, EngineGb._world)
  return ok and yes == true
end

--- The wild battle against `enc` (the spawn's own species / level / DVs).
function EngineGb.startWild(_game, enc, opts)
  local a = A()
  if not (a and enc) then return nil, "no engine" end
  local w = EngineGb._world
  if not w then return nil, "no world" end
  local done = opts and opts.done
  local ok, started, err = pcall(a.startWild, w, enc, done)
  if not ok then return nil, tostring(started) end
  if started then EngineGb._battle = true end
  return started, err
end

-- ------------------------------------------------------------------ species

-- species are the data's string keys ("PIKACHU"); the art is keyed by national dex
local nationalCache, speciesCache = {}, nil

local function data()
  local a, w = A(), EngineGb._world
  if not a then return nil end
  if a.generation == 1 then return a.data() end
  return a.data(w)
end

function EngineGb.nationalFor(species)
  if species == nil then return nil end
  local n = tonumber(species)
  if n then return n > 0 and math.floor(n) or nil end
  local hit = nationalCache[species]
  if hit then return hit end
  local d = data()
  local def = d and type(d.pokemon) == "table" and d.pokemon[species]
  local dex = def and tonumber(def.dex)
  if dex and dex > 0 then
    nationalCache[species] = dex
    return dex
  end
  return nil
end

function EngineGb.speciesForNational(nat)
  nat = tonumber(nat)
  if not nat then return nil end
  if not speciesCache then
    local d = data()
    if not (d and type(d.pokemon) == "table") then return nil end
    speciesCache = {}
    for key, def in pairs(d.pokemon) do
      local dex = type(def) == "table" and tonumber(def.dex)
      if dex and type(key) == "string" and speciesCache[dex] == nil then speciesCache[dex] = key end
    end
  end
  return speciesCache[nat]
end

function EngineGb.isCaught(species)
  local a = A()
  if not a then return false end
  local ok, yes = pcall(a.isCaught, species, EngineGb._world)
  return ok and yes == true
end

--- The shiny DV pattern (Gen 2's CheckShininess; Gen 1's Stats.isShiny).
function EngineGb.shinyDvs(dvs)
  local a = A()
  return a ~= nil and a.shinyDvs ~= nil and a.shinyDvs(dvs) == true
end

--- Is this party Pokemon shiny (its DVs)?
function EngineGb.monShiny(mon)
  local a = A()
  return a ~= nil and a.isShiny(mon) == true
end

--- Could a wild `species` have these DVs here (Gen 2: an Unown's letter must be one the Ruins
--- of Alph unlocked)? true when the game sets no limit.
function EngineGb.dvsAllowed(species, dvs)
  local a = A()
  if not (a and a.dvsAllowed) then return true end
  local ok, yes = pcall(a.dvsAllowed, EngineGb._world, species, dvs)
  return not ok or yes ~= false
end

--- Every wild Pokemon the engine builds gets its DVs from `decide(dvs, allowed, rng) -> dvs,
--- shiny` (lib/shiny.lua's Shiny Rate); a visible spawn's battle keeps the DVs it rolled.
function EngineGb.installShiny(decide)
  local a = A()
  if not (a and a.installShiny) then return false, "no shiny seam" end
  local ok, done, err = pcall(a.installShiny, decide, function() return EngineGb._world end)
  if not ok then return false, tostring(done) end
  return done, err
end

-- ------------------------------------------------------------------ the party / follower

function EngineGb.partyMons()
  local a = A()
  if not a then return {} end
  local party = a.party(EngineGb._world)
  if type(party) ~= "table" then return {} end
  -- the roles' combat and health bars read `maxHp`, which a GB mon does not carry
  -- (its maximum lives in stats.hp): mirrored here, the way friendship mirrors
  -- onto `happiness` (lib/gb_friendship.lua)
  for _, mon in ipairs(party) do
    if type(mon) == "table" and type(mon.stats) == "table" and tonumber(mon.stats.hp) then
      mon.maxHp = mon.stats.hp
    end
  end
  return party
end

function EngineGb.leadPartyMon()
  for _, mon in ipairs(EngineGb.partyMons()) do
    if type(mon) == "table" and not mon.isEgg and not mon.egg then return mon end
  end
  return nil
end

function EngineGb.leadPartySpecies()
  local mon = EngineGb.leadPartyMon()
  return mon and mon.species
end

function EngineGb.followerCurrent()
  local a = A()
  if not a then return nil end
  return a.follower(EngineGb._world)
end

--- Take followers of an earlier moment (`seen`, a set of npc records) off the field's draw
--- list, all but `current`. Returns how many went.
function EngineGb.dropOldFollowers(seen, current)
  local w = EngineGb._world
  local list = type(w) == "table" and w.entities
  local dropped = 0
  if type(list) ~= "table" then return dropped end
  for i = #list, 1, -1 do
    local e = list[i]
    if e ~= current and seen[e] then
      table.remove(list, i)
      dropped = dropped + 1
    end
  end
  return dropped
end

--- The map's people (Gen 1 OverworldController.npcs, Gen 2 World.npcs), for
--- lib/static_mons.lua. nil before the field's first frame.
function EngineGb.mapNpcs()
  local w = EngineGb._world
  return type(w) == "table" and w.npcs or nil
end

--- What a map object's own data says about it, written into `out` (the facts
--- lib/static_mons.lua classifies). false for anything that is no map object.
function EngineGb.npcFacts(npc, out)
  local a = A()
  if not (a and a.npcFacts and type(out) == "table") then return false end
  local ok, yes = pcall(a.npcFacts, EngineGb._world, npc, out)
  return ok and yes == true
end

-- the engine sprite a follower npc carries, for one of our renderers: draws it 4 px up
-- (GbColor.FOOT_LIFT) in the generation's colour mode, with the fields Gen 1's grass
-- strip and hop shadow read (a 16x16 walker's geometry). Anything else (`def`, `image`
-- ... what a render pipeline mod reads to texture its own geometry) comes from the npc's
-- own engine sprite, kept as `base`: a 3D pipeline then shows the vanilla follower.
local followerSprites = setmetatable({}, { __mode = "k" })
-- `image` too: a pipeline that colours a sprite's indexed `image` (SuperVoxel69) must get our
-- sheet's (nil for a true-colour one: it then calls resolveImage), never the engine sprite's
local VOXEL_KEYS = { def = true, resolveImage = true, image = true }
local SPRITE_META = { __index = function(s, k)
  if VOXEL_KEYS[k] and EngineGb._pipeline then
    local a = A()
    local mode = a and a.generation == 1 and GbColor.mode(1, loadModule("src.render.PaletteFX")) or "raw"
    local vs = voxelSprite(rawget(s, "renderer"), mode)
    if vs then return vs[k] end
  end
  local base = rawget(s, "base")
  return base and base[k] or nil
end }

local function spriteDraw(s, px, py, camX, camY, facing, phase, _flip, _a, _b, _c, oamRow)
  local r = s.renderer
  if not r then return end
  -- re-created on the player's own cell at every map change (PikachuFollower /
  -- gen2/Follower.lua): it stays inside them until it trails out, never drawn over them
  local pl = EngineGb._world and EngineGb._world.player
  if pl and pl.px == px and pl.py == py then return end
  local a = A()
  local gen = a and a.generation or 2
  local ctx = colorContext(gen, followerCtx)
  if gen == 2 then
    -- Gen 2's NPC:draw has already translated / scaled; Crystal's grass split as for a proxy
    if oamRow == "top" then return end
    local k = EngineGb.pipelineScale(r)
    if k == 1 then
      return GbColor.draw(ctx, r.draw, 0, 0, 0, 0, r, px, py, camX or 0, (camY or 0) + GbColor.FOOT_LIFT,
        facing, phase or 0, false)
    end
    local G = love.graphics
    G.push()
    scaleAbout(G, k, (px or 0) - (camX or 0) + CELL / 2, (py or 0) - (camY or 0) - GbColor.FOOT_LIFT + CELL)
    local ok, err = pcall(GbColor.draw, ctx, r.draw, 0, 0, 0, 0, r, px, py, camX or 0,
      (camY or 0) + GbColor.FOOT_LIFT, facing, phase or 0, false)
    G.pop()
    if not ok then error(err, 0) end
    return
  end
  local x, y = (px or 0) - (camX or 0), (py or 0) - (camY or 0)
  GbColor.draw(ctx, r.draw, math.floor(x + CELL / 2 - MARK_W / 2), math.floor(y - MARK_UP),
    MARK_W, MARK_H, r, px, py, camX, (camY or 0) + GbColor.FOOT_LIFT, facing, phase or 0, false)
end

local function spriteOrigin(_s, px, py, camX, camY)
  return math.floor((px or 0) - (camX or 0)), math.floor((py or 0) - (camY or 0)) - GbColor.FOOT_LIFT
end

--- With no renderer (nothing of ours to show): the npc's own engine sprite back -- the
--- engines draw every npc's sprite unguarded, so it is never left nil.
function EngineGb.followerSprite(renderer, npc)
  local current = npc and npc.sprite
  if type(current) == "table" and not rawget(current, "_wilds") then npc._wildsBase = current end
  if not renderer then return npc and npc._wildsBase or nil end
  local s = followerSprites[renderer]
  if not s then
    s = setmetatable({
      _wilds = true, renderer = renderer, frameWidth = 16, frameHeight = 16, anchorX = 8, anchorY = 16,
      draw = spriteDraw, getScreenOrigin = spriteOrigin,
    }, SPRITE_META)
    followerSprites[renderer] = s
  end
  s.base = npc and npc._wildsBase or s.base
  return s
end

-- ------------------------------------------------------------------ talk / UI

local function adapterCall(name, ...)
  local a = A()
  local fn = a and a[name]
  if not fn then return nil end
  local ok, r1, r2, r3, r4 = pcall(fn, ...)
  if not ok then return nil end
  return r1, r2, r3, r4
end

--- Yellow's partner (lib/gb/gen1.lua isYellowPartner): false on every other game.
function EngineGb.isYellowPartner(save, mon)
  return adapterCall("isYellowPartner", save, mon) == true
end

-- the message / menu calls hand the adapter the live world first (Gen 2 finds its game there)
function EngineGb.isMessageOpen() return adapterCall("isMessageOpen", EngineGb._world) == true end
function EngineGb.showMessage(text, opts) return adapterCall("showMessage", EngineGb._world, text, opts) == true end
function EngineGb.messageOnLastPage() return adapterCall("messageOnLastPage", EngineGb._world) == true end
function EngineGb.closeStayMessage() return adapterCall("closeStayMessage", EngineGb._world) == true end
function EngineGb.showChoice(options, defaultIdx, cb, _layout)
  return adapterCall("showChoice", EngineGb._world, options, defaultIdx, cb) == true
end
function EngineGb.choiceActive() return adapterCall("choiceActive", EngineGb._world) == true end

--- The dialogue box's place in 8 px tiles.
function EngineGb.dialogueWindow()
  local win = adapterCall("dialogueWindow", EngineGb._world)
  return type(win) == "table" and win or nil
end

function EngineGb.screenBusy()
  local a = A()
  if not (a and a.screenBusy) then return true end
  local ok, busy = pcall(a.screenBusy, EngineGb._world)
  return not ok or busy == true
end

function EngineGb.canStartInteraction()
  local a = A()
  if not (a and a.canStartInteraction) then return false end
  local ok, yes = pcall(a.canStartInteraction, EngineGb._world)
  return ok and yes == true
end

local FACING_DELTA = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
local OPPOSITE_FACING = { up = "down", down = "up", left = "right", right = "left" }

--- The follower npc standing still on the cell the player faces, else nil.
function EngineGb.followerInFacingCell()
  local npc = EngineGb.followerCurrent()
  local p = EngineGb.playerCell()
  local d = p and FACING_DELTA[p.facing]
  if not (npc and d) then return nil end
  if npc.moving or npc.hidden then return nil end
  if npc.cellX == p.x + d[1] and npc.cellY == p.y + d[2] then return npc end
  return nil
end

--- Turns the standing partner to face the player, as the games turn a person you talk to
--- (Yellow's own talk: PikachuFollower `OPPOSITE[player.facing]` after idleReset). Gen 1's
--- idle record (bounce, look-around, spin) is dropped so it cannot turn it away or leave it
--- off its cell. Returns the facing, or nil when there is no standing partner.
function EngineGb.followerFacePlayer()
  local npc = EngineGb.followerCurrent()
  local p = EngineGb.playerCell()
  if not (type(npc) == "table" and p) or npc.moving then return nil end
  local dir
  if npc.cellY ~= p.y then dir = npc.cellY < p.y and "down" or "up"
  elseif npc.cellX ~= p.x then dir = npc.cellX < p.x and "right" or "left"
  else dir = OPPOSITE_FACING[p.facing] end
  if not dir then return nil end
  if npc.idle ~= nil then
    npc.idle = nil
    if type(npc.cellX) == "number" and type(npc.cellY) == "number" then
      npc.px, npc.py = npc.cellX * CELL, npc.cellY * CELL
    end
  end
  npc.facing = dir
  return dir
end

--- Dry walkable empty cells in a row from (cx, cy) heading `dir` (a thrown ball).
function EngineGb.freeCellsAhead(cx, cy, dir, max)
  local d = FACING_DELTA[dir]
  if not d then return 0 end
  local n = 0
  for i = 1, max or 3 do
    local tx, ty = cx + d[1] * i, cy + d[2] * i
    if not EngineGb.cellFree(tx, ty) then break end
    n = n + 1
  end
  return n
end

function EngineGb.displayName(mon)
  local name = adapterCall("displayName", mon)
  return type(name) == "string" and name or "POKeMON"
end

--- Cures the status the way the engine's medicine does. Gen 1 keeps no separate sleep
--- counter outside `status`.
function EngineGb.clearStatus(mon)
  if type(mon) ~= "table" then return false end
  local had = mon.status ~= nil and mon.status ~= "" and mon.status ~= 0
  mon.status = nil
  if mon.sleep ~= nil then mon.sleep = 0 end
  return had
end

-- the mod-kept friendship (lib/gb_friendship.lua), handed over by main.lua on a GB boot
function EngineGb.setFriendshipStore(store) EngineGb._friendship = store end

--- Does this generation keep a real friendship byte (Gold's happiness) instead of the store?
function EngineGb.realFriendship()
  local a = A()
  return a ~= nil and a.friendshipOf ~= nil
end

function EngineGb.friendshipOf(mon)
  local a = A()
  if a and a.friendshipOf then
    local ok, v = pcall(a.friendshipOf, mon)
    if ok and tonumber(v) then return tonumber(v) end
  end
  local store = EngineGb._friendship
  if store then
    local ok, v = pcall(store.valueOf, store, mon)
    if ok and tonumber(v) then return tonumber(v) end
  end
  return tonumber(type(mon) == "table" and (mon.friendship or mon.happiness)) or 0
end

function EngineGb.setFriendship(mon, value)
  local a = A()
  if a and a.setFriendship then
    local ok, v = pcall(a.setFriendship, mon, value)
    if ok and tonumber(v) then return tonumber(v) end
  end
  local store = EngineGb._friendship
  if store then
    local ok, v = pcall(store.set, store, mon, value)
    if ok and tonumber(v) then return tonumber(v) end
  end
  return EngineGb.friendshipOf(mon)
end

--- A stable number standing in for Gen 3's personality (none exists here): the original
--- trainer's id and the DVs -- never the species, so a partner that evolves keeps its role,
--- its friendship and its waiting move / evolution. lib/companion.lua, lib/level_ready.lua and
--- lib/gb_friendship.lua key mons by it.
function EngineGb.monIdentity(mon)
  if type(mon) ~= "table" then return nil end
  local ot = math.floor(tonumber(mon.otId) or 0) % 65536
  local d, dv = mon.dvs, 0
  if type(d) == "table" then
    dv = (tonumber(d.attack) or 0) * 4096 + (tonumber(d.defense) or 0) * 256
      + (tonumber(d.speed) or 0) * 16 + (tonumber(d.special) or 0)
  elseif tonumber(d) then
    dv = tonumber(d) % 65536
  end
  return ot * 65536 + dv
end

--- Species facts for the ambient systems (string key or national dex number in).
function EngineGb.isWaterType(species)
  local a = A()
  if not (a and a.hasType) then return false end
  local ok, yes = pcall(a.hasType, species, "WATER", EngineGb._world)
  return ok and yes == true
end

function EngineGb.heightDm(species)
  local a = A()
  if not (a and a.heightDm) then return nil end
  local ok, dm = pcall(a.heightDm, species, EngineGb._world)
  return ok and dm or nil
end

--- The species' two types as the game data names them ("FIRE", "PSYCHIC_TYPE" ...), the second
--- nil for a single type (Gen 1 data lists a single type twice). nil when unknown. Type Aura and
--- the Pet / Play / Talk puff read the partner's kind from this (lib/partner_fx.lua kindFor).
function EngineGb.speciesTypes(species)
  local a = A()
  if not (a and a.speciesDef) then return nil end
  local ok, def = pcall(a.speciesDef, species, EngineGb._world)
  local types = ok and type(def) == "table" and def.types
  if type(types) ~= "table" or types[1] == nil then return nil end
  local second = types[2]
  if second == types[1] then second = nil end
  return types[1], second
end

function EngineGb.baseStatTotal(species)
  local a = A()
  if not (a and a.baseStatTotal) then return nil end
  local ok, sum = pcall(a.baseStatTotal, species, EngineGb._world)
  return ok and sum or nil
end

function EngineGb.playCry(species)
  local a = A()
  if a and a.playCry then pcall(a.playCry, species) end
  return nil
end

--- The engine sheets the mod's little drawings use. Gen 1 has the emote bubbles ("!" and
--- "?", lib/wild_emote.lua) and the dust puff (lib/hit_effect.lua); every other name
--- answers nil (a code-drawn fallback).
function EngineGb.fieldEffectSheet(name)
  local a = A()
  if not a then return nil end
  local fn
  if name == "exclamation_question_mark" then fn = a.emoteSheet
  elseif name == "ground_impact_dust" then fn = a.dustSheet end
  if not fn then return nil end
  -- (Gen 2's bubbles are the field registry's "emotes" paths; Gen 1 reads its own sheet)
  local ok, sheet = pcall(fn, EngineGb._world, EngineGb.contentGet("field", "emotes"))
  return ok and sheet or nil
end

--- One of this game's own emote bubbles by name ("exclaim", "question", "happy", "sad",
--- "heart", "bolt", "sleep", "skull", "fish"): image, quad -- or nil when the game has none
--- (Red / Blue: "!", "?" and the smile only; Yellow and Gold: eight each).
function EngineGb.emoteBubble(name)
  local sheet = EngineGb.fieldEffectSheet("exclamation_question_mark")
  local q = sheet and sheet.named and sheet.named[name]
  if not q then return nil end
  return sheet.image, q
end

-- ------------------------------------------------------------------ roles
-- The Battler, the Forager and the level-up follow-through (lib/overworld_battle.lua,
-- lib/forage_source.lua, lib/level_ready.lua): each engine fact is the adapter's
-- (lib/gb/gen1.lua; Gen 2 has none yet, so everything answers "nothing" there).

function EngineGb.moveNumber(m)
  return (adapterCall("moveNumber", m))
end

function EngineGb.moveRow(id)
  local row = adapterCall("moveRow", id)
  return type(row) == "table" and row or nil
end

function EngineGb.battlerOf(mon)
  return (adapterCall("battlerOf", mon))
end

function EngineGb.moveDamage(attacker, defender, moveId, rng, noCrit)
  local dmg, info = adapterCall("moveDamage", attacker, defender, moveId, rng, noCrit)
  if dmg == nil then return nil end
  return tonumber(dmg), info
end

--- `dvs`: the spawn's own, so the skirmish and the real battle are the same Pokemon.
function EngineGb.buildWildFighter(species, level, _personality, _ivs, dvs)
  return (adapterCall("buildWildFighter", species, level, dvs))
end

function EngineGb.expGain(species, level)
  return tonumber(adapterCall("expGain", species, level)) or 0
end

function EngineGb.expApply(mon, amount)
  local result = adapterCall("expApply", mon, amount)
  return type(result) == "table" and result or nil
end

function EngineGb.movesLearnedAt(mon, level)
  local list = adapterCall("movesLearnedAt", mon, level)
  return type(list) == "table" and list or {}
end

function EngineGb.knowsMove(mon, moveId)
  return adapterCall("knowsMove", mon, moveId) == true
end

function EngineGb.evolutionTarget(mon)
  return (adapterCall("evolutionTarget", mon))
end

function EngineGb.startEvolution(mon, target, onDone)
  return adapterCall("startEvolution", mon, target, onDone) == true
end

function EngineGb.startMoveLearn(mon, moveIds, onDone)
  return adapterCall("startMoveLearn", mon, moveIds, onDone) == true
end

function EngineGb.itemCatalog(_mod)
  local catalog = adapterCall("itemCatalog")
  return type(catalog) == "table" and catalog or {}
end

function EngineGb.bagAdd(id, qty)
  return adapterCall("bagAdd", id, qty) == true
end

function EngineGb.bagCanAdd(id, qty)
  return adapterCall("bagCanAdd", id, qty) == true
end

--- May the Forager set out here: an allowed map type (routes and caves), the
--- player neither surfing nor standing in water. The same rule Gen 3 applies
--- (there is no Safari Zone session on a GB boot).
function EngineGb.forageAllowed(allowedTypes)
  local mt = EngineGb.mapType()
  if not (mt and allowedTypes and allowedTypes[mt]) then return false end
  local surf = EngineGb.playerSurfState()
  if surf.surfing or surf.dismounting then return false end
  local cell = EngineGb.playerCell()
  if cell and EngineGb.isWater(cell.x, cell.y) then return false end
  return true
end

function EngineGb.playSuccess()
  return adapterCall("playSuccess") == true
end

function EngineGb.playSelect()
  return adapterCall("playSelect") == true
end

--- An overworld battle sound by Gen 3 name (lib/finisher_fx.lua): the hit sounds
--- (SE_EFFECTIVE / SE_SUPER_EFFECTIVE / SE_NOT_EFFECTIVE) as the game's own battle plays
--- them, a knockout's move sound (SE_M_*) as the faint. Each adapter's SFX names them.
function EngineGb.playSeNamed(name)
  local a = A()
  local map = a and a.SFX
  local sfx = map and type(name) == "string" and (map[name] or (name:match("^SE_M_") and map.KO))
  local Sound = sfx and loadModule("src.core.Sound")
  local data = Sound and a.data(EngineGb._world)
  if not (data and Sound.play) then return false end
  return (pcall(Sound.play, data, sfx))
end

--- Does `mon` take a share of a win it did not fight (Gen 1: an EXP.ALL in the bag shares to
--- the whole party; Gen 2: it holds an EXP.SHARE)?
function EngineGb.holdsExpShare(mon)
  return adapterCall("holdsExpShare", mon) == true
end

--- What a knocked-out wild `species` drops: the game's own held-item roll (Gen 2 only: Gen 1
--- wild Pokemon hold nothing).
function EngineGb.wildHeldItem(species)
  return (adapterCall("wildHeldItem", species))
end

function EngineGb.itemName(id)
  local a = A()
  local data = a and a.data(EngineGb._world)
  local row = data and type(data.items) == "table" and data.items[id]
  return type(row) == "table" and row.name or tostring(id)
end

--- The engine font, for the little overworld labels (lib/popup_text.lua). The
--- layout name "gb" tells the shared drawing code the glyphs sit at the pen
--- position (no Gen 3 cell drop, no pen codes).
function EngineGb.measureText(text, _opts)
  return tonumber(adapterCall("measureText", text)) or 0
end

function EngineGb.drawText(text, x, y, _opts)
  return tonumber(adapterCall("drawText", text, x, y)) or 0
end

function EngineGb.fontLayout()
  local a = A()
  return (a and a.measureText) and "gb" or nil
end

-- ------------------------------------------------------------------ stubs
-- Called without an existence check somewhere in the mod, not there on Gen 1 / Gen 2
-- (yet): each answers "nothing" (nil). The systems that need them are not built here
-- (EngineGb.supports), so these only keep a stray call harmless.
local STUBS = {
  "hmUsable", "sweetScentFail", "setFoeStage", "encounters", "collision", "pokemon",
  "trainerIds", "isShiny", "genderOf", "grassSheet", "reflectionKind", "reflectiveAt",
  "reflectionWobble", "coverReflections", "startRipple", "moveDisplayName",
  "eggGroups", "partyMenu", "playerPose", "grassRustle",
}
for _, name in ipairs(STUBS) do
  if EngineGb[name] == nil then EngineGb[name] = function() return nil end end
end
--- Flying-type (the sky's birds); string key or national dex number in.
function EngineGb.isFlying(species)
  local a = A()
  if not (a and a.hasType) then return false end
  local ok, yes = pcall(a.hasType, species, "FLYING", EngineGb._world)
  return ok and yes == true
end
function EngineGb.cryFinished() return true end

--- Stores a mod option through the Mod Manager's own setter (ManagerState:setOption):
--- saved, persisted and announced as `mod.options_changed`. Returns true on success.
function EngineGb.setModOption(game, modId, key, value)
  local ManagerState = loadModule("src.mods.ManagerState")
  if not (type(game) == "table" and ManagerState and type(ManagerState.setOption) == "function") then
    return false
  end
  local state = setmetatable({ game = game, notify = function() end }, { __index = ManagerState })
  local ok, result = pcall(ManagerState.setOption, state, modId, key, value)
  return ok and result ~= false
end

--- Pushes a page of `rows` ({ id, label, value(game), step(game, dir) }) over the OPTION
--- screen, the way the game opens its own groups (BATTLE OPTIONS, AUDIO ...). Gen 1:
--- OptionsMenu.new(game, { rows }) (src/ui/OptionsMenu.lua). Gen 2: a copy of the open
--- screen driving these rows with its own BACK (src/ui/gen2/OptionsMenu.lua pushGroup),
--- editing the same options table. Returns true when a page opened.
function EngineGb.openOptionsPage(game, rows)
  if not (type(game) == "table" and game.stack and type(rows) == "table") then return false end
  local ok, opened = pcall(function()
    if EngineGb.generation() == 2 then
      local parent = game.stack:top()
      local Menu = loadModule("src.ui.gen2.OptionsMenu")
      local meta = type(parent) == "table" and getmetatable(parent) or Menu
      if not (type(meta) == "table" and meta.update) then return false end
      local Strings = loadModule("src.core.Strings")
      local back = Strings and Strings.source and Strings.source("BACK") or "BACK"
      local view = {}
      for i, row in ipairs(rows) do view[i] = row end
      view[#view + 1] = { label = back, cancel = true, id = "cancel" }
      game.stack:push(setmetatable({
        game = game, rows = rows, view = view, index = 1, scroll = 0, sub = true,
        options = type(parent) == "table" and parent.options or game.options,
      }, meta))
      return true
    end
    local Menu = loadModule("src.ui.OptionsMenu")
    if not (Menu and Menu.new) then return false end
    game.stack:push(Menu.new(game, { rows = rows }))
    return true
  end)
  return ok and opened == true
end

return EngineGb
