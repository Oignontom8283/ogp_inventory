-- What the player sees of the inventory is a DISPLAY, and any addon can bring its own. Everything behind it stays the same (the server, the
-- limits, the data, the requests): a display only reads OGP.Inventory.Client.GetState() and makes requests (see inventory/cl_inventory.lua).
--
--   OGP.Inventory.Display.Register("my_addon.fancy", {
--       name = "Fancy inventory",
--       Open = function() ... end, Close = function() ... end, IsOpen = function() return ... end,
--   })
--   OGP.Inventory.Display.SetActive("my_addon.fancy")     -- the key that opens the inventory now opens this one
--
-- The parts that come with the addon can be turned off for the ones an addon replaces, and the addon says so:
--   OGP.Inventory.Display.Hide("inventory", "my_addon")   -- the default window of the inventory is not shown any more
--   OGP.Inventory.Display.Hide("hotbar", "my_addon")      -- (later) the default action bar
--   OGP.Inventory.Display.Hide("weaponselect", "my_addon") -- (later) the game's own weapon selection
--   OGP.Inventory.Display.Show("inventory", "my_addon")   -- takes it back
-- A part is hidden as long as at least one addon hides it.

local Inventory = OGP.Inventory
Inventory.Display = Inventory.Display or {}
local Display = Inventory.Display

local DEFAULT = "ogp_inventory.default"
local FEATURES = { inventory = true, hotbar = true, weaponselect = true }

local views = {}
local active = DEFAULT
local hiding = {} -- feature -> { owner -> true }

function Display.Register(id, def)
    if type(id) ~= "string" or id == "" then error("OGP.Inventory.Display.Register: give an id", 2) end
    if type(def) ~= "table" then error("OGP.Inventory.Display.Register('" .. id .. "'): give a definition", 2) end
    for _, name in ipairs({ "Open", "Close", "IsOpen" }) do
        if type(def[name]) ~= "function" then error("OGP.Inventory.Display.Register('" .. id .. "'): '" .. name .. "' must be a function", 2) end
    end
    views[id] = { id = id, name = type(def.name) == "string" and def.name or id, Open = def.Open, Close = def.Close, IsOpen = def.IsOpen }
end

function Display.Get(id) return views[id] end

function Display.List()
    local list = {}
    for id, view in pairs(views) do list[#list + 1] = { id = id, name = view.name } end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

function Display.GetActive() return active end

-- The display the key opens. The one that was open is closed. Returns false and why for a display that is not registered.
function Display.SetActive(id)
    if not views[id] then return false, "no display called " .. tostring(id) end
    if id == active then return true end
    local previous = views[active]
    if previous and previous.IsOpen() then previous.Close() end
    active = id
    hook.Run("OGPInventory.DisplayChanged", id)
    return true
end

-- The inventory is asked from the server each time it opens: the ammunition and weapons carried change without it knowing.
function Display.Open()
    local view = views[active]
    if not view then return end
    Inventory.Client.Ask()
    view.Open()
end

function Display.Close()
    local view = views[active]
    if view and view.IsOpen() then view.Close() end
end

function Display.IsOpen()
    local view = views[active]
    return view ~= nil and view.IsOpen()
end

function Display.Toggle()
    if Display.IsOpen() then Display.Close() else Display.Open() end
end

-- Parts that come with the addon -------------------------------------------------------------------------------------------------------------

function Display.Hide(feature, owner)
    if not FEATURES[feature] then error("OGP.Inventory.Display.Hide: '" .. tostring(feature) .. "' is not a part (inventory, hotbar, weaponselect)", 2) end
    if type(owner) ~= "string" or owner == "" then error("OGP.Inventory.Display.Hide: say which addon hides it", 2) end
    hiding[feature] = hiding[feature] or {}
    hiding[feature][owner] = true
    hook.Run("OGPInventory.FeatureChanged", feature)
end

function Display.Show(feature, owner)
    if hiding[feature] then hiding[feature][owner] = nil end
    hook.Run("OGPInventory.FeatureChanged", feature)
end

-- Is a part hidden? The parts of the addon ask before they show.
function Display.IsHidden(feature)
    return hiding[feature] ~= nil and next(hiding[feature]) ~= nil
end

Display.DEFAULT = DEFAULT
