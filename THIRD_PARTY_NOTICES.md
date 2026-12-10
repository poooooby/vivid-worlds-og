# Third-party notices

This mod's own code is MIT-licensed (see `LICENSE`). The art below is not.

## Where the code comes from

Vivid Worlds: OG starts from **Wilds of Hoenn** (`poooooby/wilds-of-hoenn`, MIT, the same
author): its spawning, partner, Battler, Forager, effects and Game Boy engine layer
(`docs/PROVENANCE.md` records the exact commits).

## Code adapted from Wilds of Kanto Revival

`lib/json_decode.lua`, `lib/HGSS_scale.lua` (the per-species overworld size table), the 3D world
adapters under `lib/compat/`, the Shiny Rate (`lib/shiny.lua`) and the battle sparkle
(`lib/battle_sparkle.lua`), the roaming beasts (`lib/gb/roamers.lua`), the Modern Spawns bridge
(`lib/modern_spawns_bridge.lua`), the Pokemon Tower ghost and Safari Zone rules,
`tools/generate_sprite_atlases.py` and `tools/validate_sprite_atlases.py` are copied or adapted
from **Wilds of Kanto Revival** (`poooooby/wilds-of-kanto-gen-3`), which is
released under the MIT License:

> Copyright (c) 2026 YoDrehDenSwagAuf
>
> Modifications Copyright (c) 2026 poooooby
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions: The above copyright
> notice and this permission notice shall be included in all copies or
> substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS",
> WITHOUT WARRANTY OF ANY KIND (the full MIT terms are in `LICENSE`).

## Shiny Pokemon (masterwebx)

The Shiny Rate (`lib/shiny.lua`) and the battle sparkle (`lib/battle_sparkle.lua`) are based on the
design of **Shiny Pokemon** by [masterwebx](https://github.com/masterwebx/gen1recomp-shiny-pokemon)
(MIT License, Copyright (c) 2026 masterwebx): real shiny DVs on wild Pokemon at a configurable rate
(the same rate steps and the Gen 2 shiny DV rule), a visible Pokemon's roll handed to its battle, and
a one-time battle sparkle with the "Dex Page Added" chime that waits for the intro to finish. The code
was written for Wilds of Kanto Revival and adapted here, not copied file-for-file; the approach and
constants follow the original. Shiny Pokemon is a declared manifest conflict and is neither bundled
nor required. Its MIT permission notice: permission is granted, free of charge, to use, copy, modify,
merge, publish, distribute, sublicense and/or sell copies of the software, subject to including the
copyright and permission notice in copies or substantial portions.

## Inspiration

- **TTiN** and **Untamed Tohjo**: the idea of weighting a Forager's finds by its friendship (a fonder
  Pokemon finds better and rarer items) comes from their foraging. No code or assets were copied; the
  Forager here (`lib/forager.lua`, `lib/forage_items.lua`) is this mod's own implementation.
- **TTiN** and **Untamed Tohjo**: the shiny chain -- beat or catch one species in a row and it turns up
  more and is more likely to be shiny -- comes from their work, used with permission.
  No code or assets were copied; the chain here is our own implementation (Modern Spawns'
  `src/chain.lua`, and `lib/shiny.lua` here).

## Overworld sprites

The HGSS / PokeMMO art under `assets/enhanced_overworld/` and
`assets/wilds_generated/` is a read-only copy of **Wilds of Kanto Revival**'s
HGSS / PokeMMO Sprite Style sources (`tools/copy_wilds_assets.py`, run against
a sibling `poooooby/wilds-of-kanto-gen-3` checkout). Originally sourced from
https://www.pokecommunity.com/threads/generation-9-resource-pack-v21-1.527398/
This mod does not modify that art and does not share a runtime dependency with 
Wilds of Kanto Revival -- the two repos may diverge over time. 

- **HGSS / PokeMMO** (raw sources in `assets/enhanced_overworld/followsprites/`
  and `water_sprites/`, baked here into `assets/wilds_generated/true_size18/`):
  a large multi-author gap-filling set credited to numerous
  individual artists in Wilds of Kanto Revival's own
  `THIRD_PARTY_NOTICES.md` (MissingLukey, Kymoyonian, Getsuei-H, and many
  others listed there), plus the Pokemon Tower ghost sprite by
  Nuclear-Blizzard. Full credits list [here](https://docs.google.com/spreadsheets/d/1T-KC-4XDOeFKq0Z6tfN6Sz4JIlpaK7B8A0lbmBg9fNY/edit?usp=sharing).

See Wilds of Kanto Revival's `THIRD_PARTY_NOTICES.md` and `README.md` for
the complete, authoritative credit list for this art.

- **Zygarde 100% (Complete Forme)** -- its HGSS / PokeMMO land and swimming sheets
  (`718-complete-*`) are baked from the overworld follower sprite and its normal / shiny
  palettes in [pokeemerald-expansion](https://github.com/rh-hideout/pokeemerald-expansion)
  (`graphics/pokemon/zygarde/complete/`): the follower sprites added by **Liamjd14**
  ([#5336](https://github.com/rh-hideout/pokeemerald-expansion/pull/5336)) and redrawn
  asymmetrical by **kittenchilly**
  ([#9792](https://github.com/rh-hideout/pokeemerald-expansion/pull/9792)), with thanks to the
  rh-hideout contributors. `tools/generate_true_size_18frame.py` here lays it out as an 18-frame
  sheet, enlarges it (nearest neighbour) to Zygarde 50%'s size and draws the swimming sheet's foam
  line.

- **WoobleDex's Generation X starters (#1026-1034)** -- drawn by `tools/gen10_art.py` from a
  reference folder (not in this repo), as in Vivid Worlds:
  - Browt, Pombon and Gecqua's overworld sheets by **TOBALCR**
    (<https://www.deviantart.com/tobalcr>), halved to this mod's cell size.
  - Brumpeak, Bushawk, Bonshin, Baronguard, Tailash and Shengong: direction stills generated
    with Sprite Fusion (<https://www.spritefusion.com>) from the battle sprites
    [WoobleSpritePack](https://github.com/poooooby/g9-battle-sprites-gen3) uses, shrunk and
    outlined here. Designs from fan art by **sbg1990** (<https://www.deviantart.com/sbg1990>;
    the Browt and Gecqua lines) and **Nooklaus** (<https://www.deviantart.com/nooklaus>; the
    Pombon line); Browt's and Pombon's battle sprites by **BluebirdDxD**
    (<https://www.deviantart.com/bluebirddxd>).
  - Shinies recoloured as WoobleSpritePack's are, after Torchic's, Charmander's and Quaxly's.
  They have no GSC sheet: the GSC style draws them in HGSS.

## Poke Followers / GSC sprites

The Sprite Style option's **GSC** sheets under `assets/wilds_generated/gsc/` are a read-only
copy (`tools/copy_wilds_assets.py`) of Wilds of Kanto Revival's built-in GSC walker art, with
the gaps filled by `tools/import_gsc_extras.py`. They remain under the licence of their original
authors and are not covered by this mod's MIT License; this mod claims no authorship of them.

- Dex 1-251 (`poke_followers`): third-party follower / overworld walker art in the Followers EX
  / PokéPC / ShockSlayer (Pokémon Crystal Clear) lineage, with GSC sprites by **MegaMan-Omega**
  and **FrenchOrange** and recolours by **Wooble**.
- Dex 252 and up (`Pokewilds`): the overworld walker sprites of
  [Pokémon Wilds](https://github.com/SheerSt/pokewilds) (SheerSt), converted by Wilds of Kanto
  Revival (frame order only, colours untouched). See that project for its per-species credits.
- Shinies for 69 sheets that had none, made by `tools/import_gsc_extras.py`: the sheet's main
  colour moved the way the same part of the species' HGSS sprite (above) moves in its shiny,
  or, where that hardly shows, one colour swapped toward the species' shiny palette (Pokémon
  Wilds' or the artists' Crystal `shiny.pal`).
- Urshifu and the regional / alternate forms (Alolan Muk, Hisuian Growlithe, Rotom's forms ...):
  more of Pokémon Wilds' overworld sprites, added by `tools/import_gsc_extras.py` (frame order
  only, colours untouched).
- Ferroseed, Ferrothorn, Genesect, Xerneas, Yveltal, Zygarde, Melmetal, Polteageist, Arctozolt,
  Dracovish, Sneasler, Kingambit, Frigibax, Arctibax, Baxcalibur, Alolan Ninetales and Bloodmoon
  Ursaluna: follower sprites in the same Pokémon Wilds style, coloured here from each species'
  Crystal palettes (`tools/import_gsc_extras.py`), by these sprite artists:
  Eeveeee1999, Rosehudson, Rangi, Solo, GoldZ, lakeofdance, Pokekoks, boonzeet, Proyecto,
  Axel-Comics, BlueEmerald, Pokets3, Fokkos92, Egg3ggEgg.

The Pokémon Wilds overworld sprites are credited to these contributors:

  A.J. Nitro, Aaamdacuaga, Adrian der Cube, Alifib, ash, Ayinai, Badsy the Edgecat,
  betsybugaboo, BloodlessNS, Blumiau, boomtox the boombox, bugcut, Charade, CuervoTerras,
  CynderQuill, DerpKip, E.splash, EeVeeEe, Elusiveplayer, EnzoDaiki, Epharam, Et3rniti, Exet,
  Filth-sama, ForeverBurning, Galenorla, Gargoyle, GenDraconis, GlitchxCity, Gmerc, GML, Goose,
  Gyu, hades da god, HERO, Hibiwiki, ICantBelieveItsNotBowser, impl, IncuTyph, Indie,
  Internet_Goblin, Invader, Iustinus Tempus, JappaWakka, Jiggy, Kalvinz, Kazdraws0w0, Kedöshim,
  Kishibird, Kommie, kyro909, Lavios, Liminalia, Lockerz102, LunaMaddalena, Lux, LuxBeacon,
  Manik-Needlemouse, MapleSyrup, Megaman-Omega, Menu, Meowmie/Tabby, Miserable Pile Of Secrets,
  MKNZ, Molk, Morningdew, Mr Dustman, nik11dy6, Nuuk (nuukiie), OtDxRaichunite, peach-n-key,
  Poisonous Gas, Potato Q, PotatoCheep, Queen Kami, Quilchess, Roffles, Rolyer, Sadfish, Sage,
  Sakaya, SaltExplosion, Sayaka, Scarlax, SCHLIEMONI, Scoobleblablebly, Seiiccubus,
  ShadowOne333, Shaqtothefuture, SharkGuy, SheerSt, Sir Fear-ali, Sir Feralipogchamp,
  SkwovetSquire, Skymaury, Snak, Solo993, Sorrel, sun_dew, TerraTerraCotta, the Prism team,
  Toastknight, Turner, Twilier / Reshidove, uchuu, Vandom, Ventilatore, Village, Zame,
  𝔼z̶𝓊𝓹Δɔʞ / ITWinVis, Mmmmmm, ShockSlayer.

## Engine

Built against [Gen1Recomp](https://github.com/bryanthaboi/gen1recomp),
which this mod does not redistribute.
