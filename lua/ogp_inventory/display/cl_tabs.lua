-- The tabs of the window of the inventory. The bar at the top of the window is a menu of tabs: "Inventory" is the addon's own, and any other
-- addon can plug in one of its own (a skill tree, statistics, settings...). What a tab holds is up to whoever brings it: the whole window
-- under the bar is its own, and it puts in it whatever it wants, with the components of OGP UI or not.
--
--   OGP.Inventory.Tabs.Add("my_addon.skills", {
--       name = "Skills", order = 20,                          -- the words on the tab; tabs go from the lowest order to the highest
--       Build = function(content, window) ... end,            -- creates what is in it, the first time the tab is shown (content: a panel
--                                                              -- that fills the window under the bar)
--       OnShow = function(content) ... end,                   -- optional: the tab is shown / left
--       OnHide = function(content) ... end,
--   })
--   OGP.Inventory.Tabs.Remove("my_addon.skills")   .Select("my_addon.skills")   .Active()   .List()
--
-- The hook "OGPInventory.TabsChanged" runs when one is added or removed, "OGPInventory.TabSelected"(id) when another is shown.

local Inventory = OGP.Inventory
Inventory.Tabs = Inventory.Tabs or {}
local Tabs = Inventory.Tabs

Tabs.INVENTORY = "ogp_inventory.inventory"

local tabs, serial = {}, 0
local active = Tabs.INVENTORY

function Tabs.Add(id, def)
    if type(id) ~= "string" or id == "" then error("OGP.Inventory.Tabs.Add: give an id", 2) end
    if type(def) ~= "table" or type(def.name) ~= "string" or def.name == "" then error("OGP.Inventory.Tabs.Add('" .. id .. "'): give a name", 2) end
    if type(def.Build) ~= "function" then error("OGP.Inventory.Tabs.Add('" .. id .. "'): give a Build function", 2) end
    serial = serial + 1
    tabs[id] = { id = id, name = def.name, order = tonumber(def.order) or 100, Build = def.Build, OnShow = def.OnShow, OnHide = def.OnHide, serial = tabs[id] and tabs[id].serial or serial }
    hook.Run("OGPInventory.TabsChanged")
end

function Tabs.Remove(id)
    if id == Tabs.INVENTORY or not tabs[id] then return false end
    tabs[id] = nil
    if active == id then Tabs.Select(Tabs.INVENTORY) end
    hook.Run("OGPInventory.TabsChanged")
    return true
end

-- The tabs, in the order they are shown: { { id, name }, ... }.
function Tabs.List()
    local list = {}
    for _, tab in pairs(tabs) do list[#list + 1] = tab end
    table.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.serial < b.serial
    end)
    return list
end

function Tabs.Get(id) return tabs[id] end
function Tabs.Active() return active end

-- Shows another tab. Returns false if there is no such tab.
function Tabs.Select(id)
    if not tabs[id] then return false end
    if active == id then return true end
    active = id
    hook.Run("OGPInventory.TabSelected", id)
    return true
end
