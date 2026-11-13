-- What can go in the inventory, and how.
--
-- Everything works the same way: when an object is picked up, a HANDLER (the first one that says it knows the object) turns it into an
-- item: a name, a model, a category, a weight and the data that is needed to give the object back exactly as it was. Two items with the
-- same data stack. An addon adds a handler for what it brings (food with a hunger value, a weapon with attachments...) and adds what is
-- special to it: data to keep, actions the player can do, a limit, a way to give the object back.
--
--   OGP.Inventory.RegisterHandler("my_addon.food", {
--       priority = 10,                                   -- the highest asked first (the default handlers are at 0 and below)
--       category = "consumables",                        -- or a function(entity) returning one
--       match = function(ent) return ent:GetClass() == "my_food" end,
--       Store = function(ent, ply)                       -- the data to keep (a table of numbers, text, vectors, tables...) and the item's details
--           return { hunger = ent:GetHunger() }, { name = ent.PrintName, model = ent:GetModel(), weight = 0.2 }
--       end,
--       Restore = function(item, ply, pos, ang)          -- gives the object back: returns the entity
--           local ent = ents.Create("my_food") ... return ent
--       end,
--       maxStack = 16,                                   -- how many fit in a slot (the lowest limit counts, see limits/)
--       actions = {
--           eat = { label = "Eat", CanRun = function(ply, item) return true end,
--                   Run = function(ply, item, count) ... return true end },   -- true: one used; a number: that many
--       },
--   })
--
-- The inventory also does by itself: "place" (give the object back in the world) and, for items made of nothing material (ammunition),
-- what their handler says.

local Inventory = OGP.Inventory

-- Categories ------------------------------------------------------------------------------------------------------------------------------

local categories = {}
local categoryOrder = {}

-- A category groups items in the display and has a limit of slots of its own (`limit_<id>` in the file of the server, 0: none).
function Inventory.RegisterCategory(id, def)
    if type(id) ~= "string" or not string.match(id, "^[a-z][a-z0-9_]*$") then
        error("OGP.Inventory.RegisterCategory: invalid id '" .. tostring(id) .. "' (lowercase letters, digits, underscores)", 2)
    end
    def = def or {}
    local known = categories[id] ~= nil
    categories[id] = { id = id, name = type(def.name) == "string" and def.name or id, order = tonumber(def.order) or 100 }
    if not known then
        categoryOrder[#categoryOrder + 1] = id
        local limit = tonumber(def.limit) or 0
        Inventory.Config.Add("limit_" .. id, limit, "How many slots of the category '" .. categories[id].name .. "' an inventory can use. 0: no limit",
            { category = "limits/categories", min = 0, max = 1000, integer = true })
    end
    table.sort(categoryOrder, function(a, b)
        if categories[a].order ~= categories[b].order then return categories[a].order < categories[b].order end
        return a < b
    end)
end

function Inventory.GetCategory(id) return categories[id] end

-- The ids of the categories, in the order of the display.
function Inventory.Categories()
    local list = {}
    for i, id in ipairs(categoryOrder) do list[i] = id end
    return list
end

Inventory.RegisterCategory("props", { name = "Props", order = 10 })
Inventory.RegisterCategory("entities", { name = "Entities", order = 20 })
Inventory.RegisterCategory("weapons", { name = "Weapons", order = 30 })
Inventory.RegisterCategory("ammo", { name = "Ammunition", order = 40 })
Inventory.RegisterCategory("consumables", { name = "Consumables", order = 50 })
Inventory.RegisterCategory("other", { name = "Other", order = 90 })

-- Handlers ----------------------------------------------------------------------------------------------------------------------------------

local handlers = {}    -- id -> definition
local ordered = {}     -- by priority, the highest first

local function sortHandlers()
    table.sort(ordered, function(a, b)
        if a.priority ~= b.priority then return a.priority > b.priority end
        return a.id < b.id
    end)
end

function Inventory.RegisterHandler(id, def)
    if type(id) ~= "string" or id == "" then error("OGP.Inventory.RegisterHandler: give an id", 2) end
    if type(def) ~= "table" then error("OGP.Inventory.RegisterHandler('" .. id .. "'): give a definition", 2) end
    for _, name in ipairs({ "match", "Store", "Restore" }) do
        if def[name] ~= nil and type(def[name]) ~= "function" then
            error("OGP.Inventory.RegisterHandler('" .. id .. "'): '" .. name .. "' must be a function", 2)
        end
    end
    if def.actions ~= nil then
        if type(def.actions) ~= "table" then error("OGP.Inventory.RegisterHandler('" .. id .. "'): 'actions' must be a table", 2) end
        for actionId, action in pairs(def.actions) do
            if type(actionId) ~= "string" or type(action) ~= "table" or type(action.label) ~= "string" or type(action.Run) ~= "function" then
                error("OGP.Inventory.RegisterHandler('" .. id .. "'): the action '" .. tostring(actionId) .. "' needs a label and a Run function", 2)
            end
        end
    end

    local stored = {}
    for k, v in pairs(def) do stored[k] = v end
    stored.id, stored.priority = id, tonumber(def.priority) or 0
    if handlers[id] then
        for i, h in ipairs(ordered) do if h.id == id then table.remove(ordered, i) break end end
    end
    handlers[id] = stored
    ordered[#ordered + 1] = stored
    sortHandlers()
    return stored
end

function Inventory.GetHandler(id) return handlers[id] end

-- What can never be picked up: the world, players, NPCs, vehicles, and the classes in this list (Lua patterns).
local denied = { "^func_", "^prop_door", "^env_", "^info_", "^trigger_", "^npc_", "^prop_ragdoll$", "^prop_vehicle", "^predicted_" }

function Inventory.Deny(pattern)
    if type(pattern) ~= "string" then error("OGP.Inventory.Deny: give a Lua pattern", 2) end
    denied[#denied + 1] = pattern
end

function Inventory.IsDenied(ent)
    if not IsValid(ent) then return true end
    if ent:IsPlayer() or ent:IsWorld() or (ent.IsNPC and ent:IsNPC()) or (ent.IsVehicle and ent:IsVehicle()) then return true end
    local class = ent:GetClass()
    for _, pattern in ipairs(denied) do
        if string.find(class, pattern) then return true end
    end
    return false
end

-- The handler for an object in the world: the first, by priority, that matches. nil if none does.
function Inventory.FindHandler(ent)
    for _, handler in ipairs(ordered) do
        if handler.match and handler.match(ent) then return handler end
    end
    return nil
end

-- Items ------------------------------------------------------------------------------------------------------------------------------------

-- A text for a value that is always the same for the same content, whatever the order the table is walked in (to compare data).
local function canonical(value, depth)
    depth = depth or 0
    local kind = type(value)
    if kind == "table" then
        if depth > 12 then return "..." end
        local keys = {}
        for k in pairs(value) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b)
            local ta, tb = type(a), type(b)
            if ta ~= tb then return ta < tb end
            if ta == "number" or ta == "string" then return a < b end
            return tostring(a) < tostring(b)
        end)
        local parts = {}
        for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. canonical(value[k], depth + 1) end
        return "{" .. table.concat(parts, ",") .. "}"
    elseif kind == "string" then
        return string.format("%q", value)
    elseif kind == "number" then
        return string.format("%.6g", value)
    elseif kind == "boolean" then
        return tostring(value)
    end
    return tostring(value) -- vectors, angles, colors print their content
end
Inventory.Canonical = canonical

-- A short text that stands for a signature: the client is told this instead of the signature (which holds the data), and it is enough for it
-- to know which items stack. The server compares the signatures themselves.
function Inventory.Hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + string.byte(text, i)) % 4294967296 end
    return string.format("%08x%x", h, #text)
end

-- The text that decides whether two items stack: same handler, same class, same model, same data.
function Inventory.Signature(handlerId, class, model, data)
    return handlerId .. "|" .. tostring(class) .. "|" .. tostring(model) .. "|" .. canonical(data)
end

local function niceName(class, model)
    local stored = scripted_ents and scripted_ents.Get and scripted_ents.Get(class)
    if stored and type(stored.PrintName) == "string" and stored.PrintName ~= "" then return stored.PrintName end
    local file = type(model) == "string" and string.match(model, "([^/]+)%.mdl$")
    if file and file ~= "" then return file end
    return class
end
Inventory.NiceName = niceName

-- A new item (not in an inventory yet) from what a handler gave. `info`: name, model, weight, class, category, count.
function Inventory.NewItem(handler, class, data, info)
    info = info or {}
    local category = info.category or handler.category or "other"
    if type(category) == "function" then category = category(info) end
    if not categories[category] then category = "other" end
    local model = info.model or ""
    local item = {
        handler = handler.id, class = class, data = data or {}, count = math.max(1, math.floor(tonumber(info.count) or 1)),
        name = info.name or niceName(class, model), model = model, category = category, weight = math.max(0, tonumber(info.weight) or 0),
    }
    if info.container then item.container = true end -- a container (with what it holds): it does not go in another one
    if handler.Signature then item.sig = handler.Signature(item) else item.sig = Inventory.Signature(handler.id, class, model, item.data) end
    item.stack = Inventory.Hash(item.sig)
    return item
end
