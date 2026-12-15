# Test Map Addon

Independent Retail WoW map addon extracted from General Gold Tracker on 2026-12-06.
The planetary overview is part of the addon, with native texture-mesh projection,
rotation, tilt, and a zoom transition into the existing flat atlas and close terrain.
It is not a browser page or an external dependency.

## Install and open

Copy the **TestMapAddon** folder from this project into WoW's
`_retail_/Interface/AddOns/` directory. The installed layout must be
`AddOns/TestMapAddon/TestMapAddon.toc`.
The Desktop project itself is not automatically loaded by WoW.

Use `/testmap` or `/tmap` to open the movable, resizable window.
Use the Azeroth, Outland, Draenor and Shadowlands tabs to select a world.
Drag to rotate and tilt the planetary overview; scroll to unfold it into the atlas,
then continue into zone paintings and minimap terrain. Zooming out reverses this.
**Planet: On/Off** selects the planetary or flat overview. Planetary rendering is
on by default. **World** returns to the selected world's overview; **Reset view**
fits the selected world or zone. The map menu selects continents, zones and cities.
Unplaceable floors and pocket maps open as their own flat paintings.
`/testmap MAP_ID` opens a specific native UI map; `/testmap reset` fits the view.

Character locations, profession labels, window placement and viewports are stored
in `TestMapAddonDB`. Locations are captured on world/zone events and when opening
the map, without continuous polling. The character menu and marker captions fit a
recorded character's zone. Unknown positions are never invented.

To copy GGT's existing character locations, enable both addons for one session and
run `/testmap import`. This copies missing characters and their map snapshots into
this addon's own SavedVariables without changing GGT. GGT can then be disabled.
Neither addon requires the other or OpenMap.

## Rendering and provenance

`UI/Maps/` contains the geographic source, scene planner, native planetary renderer,
flat renderer, interaction code, placement indexes and generated media. The globe
wraps Blizzard's illustrated atlas schematically; it does not assert canonical
planetary latitude/longitude. Underground paintings stay separate from outdoor terrain.
Azeroth covers 324 degrees of longitude. The remaining 36 degrees join the
eastern and western edges across open water. The inverse Mercator projection
preserves local proportions in Northrend and Pandaria and leaves ocean at
both poles. The globe fades the decorated borders into a seamless backdrop
with fine hatching sampled from the water west of Northrend in art 970.
The flat atlas keeps its native art.
The fully revealed overlay and active terrain FileDataIDs are in
`Data/MapData/TerrainIndex.lua`, pinned to client build `12.1.5.70529`.
Terrain and ordinary map textures remain in Blizzard's client. Authored masks and
local repairs are shipped in `UI/Maps/Media/`. Map artwork is copyright Blizzard
Entertainment. The renderer is original addon code; OpenMap is historical research
context, not a dependency or a source of copied code/assets.

The original planetary browser files were absent from the source checkout.
`docs/research/map-globe-prototype-2026-10-26.json` records that experiment and its
hashes. The native Lua implementation in `UI/Maps/Globe.lua` was written during
this extraction using native texture vertex offsets. API references:

- https://raw.githubusercontent.com/Gethe/wow-ui-source/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleTextureBaseAPIDocumentation.lua
- https://warcraft.wiki.gg/wiki/API:TextureBase_SetVertexOffset

## Migration record and retained research

`docs/migration-inventory.json` records the source paths, SHA-256 hashes, verified
copies, removals and any transformed destination hashes. All 291 runtime media
files were transferred unchanged. `docs/research/` and the historical refinement
prompt preserve rendering decisions and receipts. `docs/original-hosts/` contains
the original GGT host sources for reference, outside the installed addon.
`tools/` preserves the pre-existing generation/research tooling, not migration
helpers. Historical paths and harness requirements in those tools and research
notes describe the old GGT layout; they are not current development instructions.
No test harness is included. The old preview tool depends on the omitted harness.

GGT now owns a small native-painting viewport and revealed-overlay metadata.
Its Alts, Global Map, destinations, farm maps and saved character records remain
independent. GGT no longer loads the stitched scene, terrain catalog or map media.
The old experimental preference is retired during database initialization.

## Current validation boundary and development constraints

At the user's request, **no tests were added or run**. Transfer hashes, source
references and manifest paths were inspected; this is not runtime verification.
The new planetary rendering and both addons' interactions need a native WoW
`/reload` visual check. The native globe is a new implementation, not a recovered,
previously verified browser artifact. The build-pinned metadata has not been
refreshed against a newer client during this migration.

Do not create helper scripts or test files, do not run tests, and do not write
working files into `.local`. Make production and documentation edits directly.
