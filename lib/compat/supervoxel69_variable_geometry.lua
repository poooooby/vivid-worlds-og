-- In-memory compatibility adapter: SuperVoxel69 (manifest id supervoxel69, inspected 0.1.7),
-- built from Potato Voxel. It exposes exports.lib = V with V.require like Potato, and its
-- SpriteBillboards.mesh sizes a card from frameWidth / frameHeight only: without this wrap our
-- cards ignore their display size (Species Sizes) and anchor. It has no shadowQuad or
-- halfWidth; the shared wrap leaves those alone. Nothing is copied or patched on disk.
local V = ...
local Factory = V.require("compat/voxel_sprite_billboards_adapter")

return Factory.create({
  providerId = "supervoxel69",
  displayName = "SuperVoxel69",
  failLog = "SuperVoxel69 variable geometry unavailable; using its own cards",
  okInstalled = "SuperVoxel69 variable geometry: adapter installed",
})
