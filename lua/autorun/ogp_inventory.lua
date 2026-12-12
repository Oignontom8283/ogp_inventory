-- OGP Inventory loader.
--
-- An inventory apart from the one of the game: the action bar is what the player holds and equips (the weapons of the game), the inventory is
-- where everything else goes: props, entities, weapons, ammunition, food... with all their data. Install it on the server only: clients
-- download what they need.

if SERVER then AddCSLuaFile() end

if not OGP or not OGP.Addon then
    ErrorNoHalt("[OGP Inventory] OGP Core is not installed (or loaded after this addon): ogp_inventory is disabled.\n")
    return
end

OGP.Addon.Declare({
    id = "ogp_inventory",
    name = "OGP Inventory",
    description = "An inventory apart from the game's: props, entities, weapons, ammunition and food, with all their data.",
    version = "0.2.0",
    requires = { ogp_core = ">=0.21" }, -- its permissions and ranks, its database
    optional = { ogp_ui = ">=0.1" }, -- the view that comes with it; another addon can bring its own
})

OGP.Inventory = OGP.Inventory or {}

local FOLDER = "ogp_inventory/"
-- Load order: a module can use the ones above it.
local MODULES = { "limits", "items", "inventory", "containers", "display" }

local function loadFile(path)
    local prefix = string.sub(string.match(path, "[^/]+$"), 1, 3)

    if prefix == "sv_" then
        if SERVER then include(path) end
    elseif prefix == "cl_" then
        if SERVER then AddCSLuaFile(path) end
        if CLIENT then include(path) end
    else
        if SERVER then AddCSLuaFile(path) end
        include(path)
    end
end

for _, module in ipairs(MODULES) do
    local folder = FOLDER .. module .. "/"
    if SERVER then AddCSLuaFile(folder .. "module.lua") end

    for _, name in ipairs(include(folder .. "module.lua")) do
        loadFile(folder .. name)
    end
end
