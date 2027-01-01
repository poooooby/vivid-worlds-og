# Vivid Worlds: OG: developer guide

Everything here is for working on the mod. Players only need the [README](README.md).

## Setup

```sh
# Copy Wilds of Kanto Revival's overworld art (needs a sibling ../overworld-spawn-mod checkout).
# Not committed (.gitignore): a fresh clone needs this before anything draws a sprite.
python3 tools/copy_wilds_assets.py

# Fill the GSC gaps (Urshifu, regional forms, Ferroseed ...) from Pokémon Wilds and Pokémon
# Ambrosia, each pinned to one commit and cached in assets/enhanced_overworld/gsc_extras/.
python3 tools/import_gsc_extras.py

# Bake the HGSS / PokeMMO 18-frame sheets from those raw grids (forms: tools/form_art_map.py).
python3 tools/generate_true_size_18frame.py --report   # inspect detected column roles first
python3 tools/generate_true_size_18frame.py
```

HGSS shiny sheets are baked with their normal sheet's walk columns (the same art recoloured)
and lose the source's blue sparkle (`desparkle`: cleared outside the Pokémon, refilled from the
normal-to-shiny colour map over it).

The swimming and levitates bakes also cut the GSC sheets for water (`bake_gsc_swim` writes
`assets/wilds_generated/gsc/swimming/` and `gsc/levitates/`). It uses the same domed foam cut the
Emerald forms get (`domed_cut`), at each species' HGSS waterline (swimming or hovering), and only
for species HGSS draws swimming or hovering. So run it after `copy_wilds_assets.py` and
`import_gsc_extras.py`.

`scripts/bootstrap.sh` links this repo into `../../gen1recomp/mods/vivid_worlds_og`. That makes it
show up (enabled) in that install's Mod Manager, so only run it against a test checkout of the
engine, not one you play on.

## Tests

```sh
# Standalone unit tests (plain Lua, no engine needed); run under luajit too
for f in tests/*_unit_test.lua; do lua "$f" || echo "FAIL: $f"; done

# The real mod Loader on Red, Yellow, Gold and Crystal (from inside a gen1recomp checkout
# that has this repo linked at mods/vivid_worlds_og)
luajit mods/vivid_worlds_og/tests/modkit_boot_test.lua
```

In-game checks run the engine's own frame drivers (`POKEPORT_DRIVER`, `POKEPORT_VERSION`) on a
throwaway portable export of the engine: `git archive HEAD` without `mods/`, plus the game data
folders (`red/`, `gold/`, `crystal/` ...), a `portable.txt`, and this repo junctioned into
`mods/vivid_worlds_og`. That keeps your real saves and mod settings untouched.

Every driver first calls `tests/drivers/novsync.lua`, which turns vsync off. The engine already
runs a driver without a frame cap, so vsync was the only thing pacing it to the display, and over
Remote Desktop that halved the speed. A new driver should start the same way.

The map's own Pokémon (`lib/static_mons.lua`): `tests/drivers/p7_static.lua` (`red` / `crystal`;
pre-create `<shots>/<version>-static`) warps next to Mewtwo, Zapdos, Snorlax ... / Lugia, the red
Gyarados, the big Snorlax, the beasts ..., checks each wears our art for its species, and takes a
screenshot. `tests/static_mons_unit_test.lua` also classifies every object of the six games' map
data when `../../gen1recomp` is present.

A partner in its ball is still the engine's follower walking behind the player, drawn as
nothing: `tests/drivers/p8_follower_off.lua` (`gold` / `crystal`) walks Route 29's grass with the
Follower option on and off and checks no grass rustle is drawn for it while it is in its ball.

The partner's Poké Ball (`lib/ball_drop.lua`, a pure timeline under `Config.BALL`):
`tests/drivers/p9_ball.lua` (`red` / `crystal`; pre-create `<shots>/<version>-ball`) turns the
Follower option off and on, rides the bike and switches the lead, checking the ball, the Ball
Poof count and the cry on the pop, with screenshots of the fall, the pop and the shrink.

The OPTION menu's VIVID WORLDS page (`lib/options_page.lua`, added through `ui.options.rows`;
`EnginePatch.openOptionsPage` pushes it, `EnginePatch.setModOption` stores a change):
`tests/drivers/p10_options.lua` (`red` / `crystal`; pre-create `<shots>/<version>-options`)
opens OPTION, presses A on the entry, steps the Follower row and backs out.

Talking to the partner turns it to the player (`EnginePatch.followerFacePlayer`, from
`FollowerInteraction` at the start and every tick while it lasts): `tests/drivers/p11_face.lua`
(`red` / `yellow` / `crystal`; pre-create `<shots>/<version>-face`).

Wild Pokémon never share a tile: each entity carries the spawn manager's `occupied`, which
`Behavior`'s step check asks (the engine's own check sees the player, NPCs and the partner,
never our spawns). `tests/drivers/p12_overlap.lua` (`red` / `crystal`) watches a crowd wander
for a minute and counts frames with a shared cell.

The Over Grass option (`EnginePatch.wildsOverGrass`, set from `main.lua`): in 2D a wild Pokémon's
draw proxy loses what the engine covers feet by (Gen 1: its `cellX`/`cellY`, Gen 2: `inGrass`); in
3D it keeps its cell (Battle Art reads the ground height there) and its `pose()` answers a `py`
`EnginePatch.overGrassLift` higher (8 px on grass, blended across a step), the hop lift a pipeline
already applies. `tests/drivers/p16_over_grass.lua` (`red` / `crystal`; pre-create
`<shots>/<version>-overgrass`) counts the engine's grass-over-feet draws with the option off and
on, then, with a Battle Art installed, the lifted cards in its 3D world.

The Battle Art adapters (`lib/compat/battle_art_*`): `tests/drivers/p13_battle_art.lua`, with
ONE Battle Art copied into the throwaway engine's `mods/` (Battle Art 1.x on `red` / `yellow`,
Battle Art Gen 2 on `crystal`; pre-create `<shots>/<version>-battleart`), turns its 3D world on and
measures every card it builds for our sheets: size, Species Sizes width, centred on the tile, feet
on the ground, and on Gen 2 `halfWidth` 8.
`tests/drivers/p14_static_3d.lua` (same setup, `<shots>/<version>-static3d`) does the same for the
map's own Pokémon (the big Snorlax, Lugia, the red Gyarados ...) and lists any other sprite over
16 x 16 that Battle Art draws on its own.

Per-frame cost: `tests/drivers/p5_perf.lua` (`red` / `crystal`) walks a route with the partner out
and the garbage collector stopped, and prints KB allocated and ms spent a frame per hook
(`VWOG_PERF_DEEP=1`: per EnginePatch function and class method). At 1.0.0 the mod's hooks made
about 0.8-0.9 KB and 0.05 ms a frame, most of it spawn / partner effects and the reachable
area's one-off build on a map change.

## Layout

- `lib/engine_patch.lua`: the only module that touches the engine's world internals. One API in
  front of `lib/gb/gen1.lua` (Red / Blue / Yellow, `OverworldController`) and `lib/gb/gen2.lua`
  (Gold / Silver / Crystal, `World`). Each adapter declares the engine targets it wraps (probed
  first; a failed probe installs nothing) and the optional systems it carries (`FEATURES`).
  A Gen 2 adapter must only require Gen 2 or shared engine modules: on a Gold boot the Gen 1
  module names are answered by compatibility facades, and a Gen 1 boot refuses `src.*.gen2.*`.
- Drawing: our Pokémon and effects are actors (`collectActors`) that the engine layer turns into
  pooled proxies in the engine's own draw list for the length of its draw call, so they
  depth-sort with the player and NPCs and get the engine's grass over their feet.
- `lib/spawn_manager.lua`, `lib/behavior.lua`, `lib/wild_reactions.lua`, `lib/battle_trigger.lua`:
  the wild Pokémon. `lib/follower_adapter.lua`, `lib/companion.lua`, `lib/party_roles.lua`:
  the partner. `lib/overworld_battle.lua` + `lib/ow_combat.lua` + `lib/finisher_fx.lua`: the
  Battler. `lib/forager.lua` + `lib/forage_*.lua`: the Forager.
- Sprites: HGSS only (`lib/sprite_source.lua`, `lib/actor_renderer.lua`), served from the atlas
  in a release (`lib/sprite_atlas.lua`). `lib/HGSS_scale.lua` sizes the 3D cards
  (`lib/voxel_sheets.lua`, `lib/compat/`) and the sheets WoobleView (`gen3-hd-sprites`) draws at
  window resolution on the flat field (`lib/hd_field.lua`: the species' factor x
  `Config.gbSizeRatio`, a GSC sheet at 1). Gen 1's palette modes colour the world canvas after it
  is drawn, which a window-resolution sprite never reaches, so the sheets are untagged there
  (`HdField.setPlain`, set each frame in `buildProxies`); only ADVANCED keeps them sharp.
- `lib/partner_emote.lua`: the partner's mood while you talk to it (no portraits).

## Release

```sh
python3 tools/check_modkitignore.py --write   # after adding a file under tests/, tools/, scripts/, docs/
python3 tools/validate_option_labels.py       # option labels <= 14 chars, ASCII
python3 tools/validate_release_version.py     # manifest.json and main.lua agree
python3 tools/line_budget.py                  # the shipped Lua stays within 25,000 lines
python3 scripts/build-mod.py                  # -> dist/vivid-worlds-og-v<ver>.zip (<= 4 MB)
```

Pre-1.0 versions ship as GitHub prereleases only (never an auto-update).
