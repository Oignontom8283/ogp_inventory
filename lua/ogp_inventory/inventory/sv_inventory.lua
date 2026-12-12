-- The inventory of a player, on the server. It is the only place that decides: the client asks (sv_net.lua), the server checks and does.
--
--   OGP.Inventory.Take(ply, ent)                 pick up an object of the world
--   OGP.Inventory.Place(ply, id, count)          give an item back in the world, where the player looks
--   OGP.Inventory.Use(ply, id, action, count)    do an action of the item ("equip", "eat"...; "place" is one of them)
--   OGP.Inventory.Add(ply, item)                 put an item in (from OGP.Inventory.NewItem): stacks with the same, checks every limit
--   OGP.Inventory.Remove(ply, id, count)         take some out
--   OGP.Inventory.Items(ply)  .Find(ply, id)  .Usage(ply)
--   OGP.Inventory.UnequipAmmo(ply, name, count)  the ammunition carried in the game goes in the inventory
--   OGP.Inventory.StoreWeapon(ply, weapon)       the weapon that is held goes in the inventory
--
-- Hooks: "OGPInventory.CanTake"(ply, ent) returns false (and a reason) to refuse an object; "OGPInventory.Taken"(ply, item) after one is
-- picked up; "OGPInventory.Changed"(ply) after anything changed.
--
-- How long it lasts is a setting (keep_inventory): "never" (by default: it lives in memory and is lost when the player leaves), "session" (in
-- memory until the server stops: the player finds it when they come back), "database" (in the table ogp_inventory_player of OGP's database: the
-- game's sv.db, or the MySQL server that several servers share).
-- With inventory_per_job each job has its own (the key is <steamid64>_<team>); clear_on_job_change empties it when the job changes.

local Inventory = OGP.Inventory
local Limits, Config = Inventory.Limits, Inventory.Config
local DB = OGP.DB

local FORMAT = 1
local TABLE = "ogp_inventory_player"
local SAVE_DELAY = 2

DB.Migrate("ogp_inventory", {
    function(T)
        return "CREATE TABLE IF NOT EXISTS " .. TABLE .. " (inventory " .. T.key(96) .. " PRIMARY KEY, data " .. T.text .. " NOT NULL, updated " .. T.int .. " NOT NULL)"
    end,
}, { [TABLE] = "keyed" })

local inventories = {} -- player -> { items = {...}, nextId = 1 }
local teams = {}       -- player -> the team their inventory belongs to (with inventory_per_job)
local session = {}     -- key -> an inventory kept in memory until the server stops (keep_inventory = session)
local scheduled = {}

local function keep() return Config.keep_inventory end
local function inDatabase() return keep() == "database" end

-- What an inventory is kept under: the player, and their job when each job has its own.
local function keyOf(ply, team)
    local id = ply.SteamID64 and ply:SteamID64()
    if not id or id == "" then return nil end -- a bot has nothing to keep
    if Config.inventory_per_job then return id .. "_" .. tostring(team or (ply.Team and ply:Team()) or 0) end
    return id
end

-- What the database keeps for this player (nil: nothing is kept, or a bot).
local function stored(ply, team)
    if not inDatabase() then return nil end
    return keyOf(ply, team)
end

local function encode(inv) return util.TableToJSON({ format = FORMAT, nextId = inv.nextId, items = inv.items }) end

-- wait: the server is stopping and waits for the database (MySQL too).
local function save(ply, wait)
    scheduled[ply] = nil
    local inv, key = inventories[ply], stored(ply, teams[ply])
    if not inv or not key then return end
    local statement = { "REPLACE INTO " .. TABLE .. " (inventory, data, updated) VALUES (?, ?, ?)", { key, encode(inv), os.time() } }
    if wait then DB.Transaction({ statement }, nil, true) else DB.Query(statement[1], statement[2]) end
end

local function changed(ply)
    hook.Run("OGPInventory.Changed", ply)
    if scheduled[ply] or not stored(ply, teams[ply]) then return end
    scheduled[ply] = true
    timer.Simple(SAVE_DELAY, function()
        if scheduled[ply] then save(ply) end
    end)
end

-- Puts away the inventory of a player who leaves or changes job: written to the database, kept in memory (session), or let go (never).
local function putAway(ply)
    local inv = inventories[ply]
    if scheduled[ply] then save(ply) end
    if inv and keep() == "session" then
        local key = keyOf(ply, teams[ply])
        if key then session[key] = inv end
    end
    inventories[ply], scheduled[ply], teams[ply] = nil, nil, nil
end

local function load(ply)
    local inv = { items = {}, nextId = 1 }
    local key = keyOf(ply)
    if keep() == "session" and key and session[key] then
        inv, session[key] = session[key], nil -- taken out: it is the player's again
        return inv
    end
    local doc
    if inDatabase() and key then
        local rows = DB.QueryNow("SELECT data FROM " .. TABLE .. " WHERE inventory = ?", { key })
        doc = rows and rows[1] and util.JSONToTable(rows[1].data)
    end
    if doc and type(doc.items) == "table" then
        for _, item in ipairs(doc.items) do
            if type(item) == "table" and type(item.id) == "string" and type(item.handler) == "string" and (tonumber(item.count) or 0) >= 1 then
                item.count = math.floor(item.count)
                item.data = type(item.data) == "table" and item.data or {}
                item.weight = tonumber(item.weight) or 0
                item.category = Inventory.GetCategory(item.category) and item.category or "other"
                item.sig = item.sig or Inventory.Signature(item.handler, item.class, item.model, item.data)
                item.stack = Inventory.Hash(item.sig)
                inv.items[#inv.items + 1] = item
            end
        end
        inv.nextId = math.max(1, math.floor(tonumber(doc.nextId) or 1))
    end
    -- every item in a cell of its own: the ones that have none (an older file) or share one are put in the first cell that is free
    local taken, orphans = {}, {}
    for _, item in ipairs(inv.items) do
        local slot = tonumber(item.slot)
        if slot and slot >= 1 and slot % 1 == 0 and not taken[slot] then
            item.slot = slot
            taken[slot] = true
        else
            orphans[#orphans + 1] = item
        end
    end
    local limit = Limits.Effective("slots")
    for _, item in ipairs(orphans) do
        item.slot = Inventory.Grid.FirstFree(inv.items, math.max(limit == math.huge and #inv.items or limit, #inv.items) + #orphans) or 1
    end
    return inv
end

function Inventory.Get(ply)
    local inv = inventories[ply]
    if not inv then
        inv = load(ply)
        inventories[ply] = inv
        teams[ply] = ply.Team and ply:Team() or 0
    end
    return inv
end

-- A player who changes job: with inventory_per_job their inventory is put away and the one of the new job taken out; with clear_on_job_change it
-- is emptied. (DarkRP and the base game mode both run this hook after the change.)
hook.Add("OnPlayerChangedTeam", "OGPInventory", function(ply, before, after)
    if not IsValid(ply) or not inventories[ply] then return end
    if Config.inventory_per_job then
        if before ~= nil then teams[ply] = before end -- put away under the job it belonged to
        putAway(ply)
        Inventory.Get(ply)
        hook.Run("OGPInventory.Changed", ply)
    elseif Config.clear_on_job_change then
        inventories[ply].items = {}
        changed(ply)
    end
end)

-- The items, in the order they came in. Do not change them: use Add and Remove.
function Inventory.Items(ply) return Inventory.Get(ply).items end

function Inventory.Find(ply, id)
    for index, item in ipairs(Inventory.Get(ply).items) do
        if item.id == id then return item, index end
    end
    return nil
end

-- How many cells the grid has: those of the limit, and more if an item is further.
function Inventory.Cells(ply)
    local limit = Limits.Effective("slots")
    return Inventory.Grid.Cells(Inventory.Get(ply).items, limit == math.huge and #Inventory.Get(ply).items or limit)
end

-- The items with what the grid needs to know about them: how many fit in their slot.
local function prepared(ply) return Inventory.Prepare(Inventory.Get(ply).items) end

-- What an inventory (the table with `items`) uses: { slots, weight, categories = { id = slots } }.
function Inventory.UsageOf(inv)
    local usage = { slots = 0, weight = 0, categories = {} }
    for _, item in ipairs(inv.items) do
        usage.slots = usage.slots + 1
        usage.weight = usage.weight + item.weight * item.count
        usage.categories[item.category] = (usage.categories[item.category] or 0) + 1
    end
    return usage
end

function Inventory.Usage(ply) return Inventory.UsageOf(Inventory.Get(ply)) end

-- The items with what the grid needs to know about them (how many fit in their slot), for any list of items.
function Inventory.Prepare(items)
    for _, item in ipairs(items) do
        item.max = Limits.StackFor(Inventory.GetHandler(item.handler), item.class)
        if item.max == math.huge then item.max = 1e9 end
    end
    return items
end

-- A holder is where items go: the inventory of a player, or of a chest (sv_containers.lua). It says its table `inv` ({ items, nextId }) and
-- answers for its limits, so adding and removing are the same for both.
function Inventory.PlayerHolder(ply)
    return {
        inv = Inventory.Get(ply),
        cells = function() return Inventory.Cells(ply) end,
        slotLimit = function() return Limits.Effective("slots") end,
        categoryLimit = function(category) return Limits.Effective("category." .. category) end,
        weightLimit = function() return Limits.Effective("weight") end,
        itemWeightLimit = function() return Limits.Effective("item_weight") end,
        changed = function() changed(ply) end,
    }
end

-- Adding and removing -----------------------------------------------------------------------------------------------------------------------

-- Puts an item in. It stacks with the same item (same signature) up to the limit of a slot, and takes new slots for the rest. All or nothing:
-- if a limit (slots, category, weight, weight of the item) does not allow it, nothing changes. Returns true, or false and why.
function Inventory.Add(ply, entry, preferredSlot) return Inventory.AddTo(Inventory.PlayerHolder(ply), entry, preferredSlot) end

function Inventory.AddTo(holder, entry, preferredSlot)
    local inv = holder.inv
    if type(entry) ~= "table" or (entry.count or 0) < 1 then return false, "nothing to add" end

    local handler = Inventory.GetHandler(entry.handler)
    local stackMax = Limits.StackFor(handler, entry.class)
    if entry.weight > holder.itemWeightLimit() then return false, "that is too heavy for the inventory" end

    -- what goes in existing stacks, and what needs new ones
    local remaining, fill = entry.count, {}
    for _, item in ipairs(inv.items) do
        if remaining <= 0 then break end
        if item.sig == entry.sig and item.count < stackMax then
            local put = math.min(stackMax - item.count, remaining)
            fill[#fill + 1] = { item = item, put = put }
            remaining = remaining - put
        end
    end
    local perSlot = stackMax == math.huge and remaining or stackMax
    local newStacks = remaining > 0 and math.ceil(remaining / perSlot) or 0

    local usage = Inventory.UsageOf(inv)
    if usage.slots + newStacks > holder.slotLimit() then return false, "the inventory is full" end
    local category = Inventory.GetCategory(entry.category)
    if (usage.categories[entry.category] or 0) + newStacks > holder.categoryLimit(entry.category) then
        return false, "there is no more room for " .. string.lower(category and category.name or entry.category)
    end
    if usage.weight + entry.weight * entry.count > holder.weightLimit() + 1e-9 then return false, "that is too heavy to carry" end

    for _, f in ipairs(fill) do f.item.count = f.item.count + f.put end
    while remaining > 0 do
        local count = math.min(perSlot, remaining)
        local item = Inventory.DeepCopy(entry)
        item.count, item.id = count, tostring(inv.nextId)
        inv.nextId = inv.nextId + 1
        -- in the cell the player aimed at if it is free, else the first free one
        local cells = holder.cells()
        if preferredSlot and preferredSlot >= 1 and preferredSlot <= cells and not Inventory.Grid.At(inv.items, preferredSlot) then
            item.slot = preferredSlot
        else
            item.slot = Inventory.Grid.FirstFree(inv.items, cells + 1)
        end
        inv.items[#inv.items + 1] = item
        remaining = remaining - count
    end
    holder.changed()
    return true
end

-- Moves items from a cell to another, or splits a stack (see Grid.Move for the rules). Returns true, or false and why.
function Inventory.Move(ply, from, to, count)
    local inv = Inventory.Get(ply)
    local ok, why = Inventory.Grid.Move(prepared(ply), from, to, count, {
        cells = Inventory.Cells(ply),
        copy = Inventory.DeepCopy,
        newId = function()
            inv.nextId = inv.nextId + 1
            return tostring(inv.nextId - 1)
        end,
    })
    if ok and from ~= to then changed(ply) end
    return ok, why
end

-- Puts everything in order, category after category, in the first cells.
function Inventory.Sort(ply)
    Inventory.Grid.Sort(prepared(ply), Inventory.Categories())
    changed(ply)
    return true
end

-- The item in a cell.
function Inventory.At(ply, slot) return (Inventory.Grid.At(Inventory.Get(ply).items, slot)) end

-- Takes `count` (all by default) of an item out. Returns the item taken (a copy with the count taken), or false and why.
function Inventory.Remove(ply, id, count) return Inventory.RemoveFrom(Inventory.PlayerHolder(ply), id, count) end

function Inventory.RemoveFrom(holder, id, count)
    local item, index
    for i, candidate in ipairs(holder.inv.items) do
        if candidate.id == id then item, index = candidate, i break end
    end
    if not item then return false, "no such item" end
    count = math.max(1, math.min(item.count, math.floor(tonumber(count) or item.count)))
    local taken = Inventory.DeepCopy(item)
    taken.count = count
    if count >= item.count then table.remove(holder.inv.items, index) else item.count = item.count - count end
    holder.changed()
    return taken
end

-- Picking up --------------------------------------------------------------------------------------------------------------------------------

-- Why an object cannot go in an inventory at all, whoever puts it there (a player, or a container that catches what falls in it), or nil if it can.
function Inventory.WhyNotStorable(ent)
    if not IsValid(ent) then return "there is nothing there" end
    if Inventory.IsDenied(ent) then return "that cannot be picked up" end
    if ent.CreatedByMap and ent:CreatedByMap() then return "that belongs to the map" end
    if IsValid(ent:GetOwner()) then return "someone is holding that" end

    local phys = ent.GetPhysicsObject and ent:GetPhysicsObject()
    if phys and IsValid(phys) and phys.IsMotionEnabled and not phys:IsMotionEnabled() then return "that is frozen" end

    -- too big to carry (weapons are not measured: their box is the length of the gun)
    local size = Config.max_item_size or 0
    if size > 0 and ent.OBBMaxs and not (ent.IsWeapon and ent:IsWeapon()) then
        local box = ent:OBBMaxs() - ent:OBBMins()
        if math.max(box.x, box.y, box.z) > size then return "that is too big to carry" end
    end
    -- a container that belongs to the world, a job or a rank, or that is permanent, stays where it is
    if ent.OGPPermanent or ent.OGPOwnerKind then return "that stays where it is" end
    if not Config.allow_constrained and constraint and constraint.HasConstraints and constraint.HasConstraints(ent) then
        return "that is linked to something"
    end
    return nil
end

-- Why an object cannot be picked up by a player, or nil if it can.
function Inventory.WhyNot(ply, ent)
    if not IsValid(ply) then return "nobody asks" end
    if not IsValid(ent) then return "there is nothing there" end
    if ply:GetPos():Distance(ent:GetPos()) > Config.pickup_distance then return "that is too far" end
    local why = Inventory.WhyNotStorable(ent)
    if why then return why end

    if Config.require_owner and ent.CPPIGetOwner and not Inventory.May(ply, Inventory.TAKE_ANY) then
        local owner = ent:CPPIGetOwner()
        if IsValid(owner) and owner ~= ply then return "that is not yours" end
    end
    local allowed, reason = hook.Run("OGPInventory.CanTake", ply, ent)
    if allowed == false then return reason or "you cannot pick that up" end
    return nil
end

-- Picks an object up: it goes in the inventory (in the first free cell) with all its data, and is removed from the world. Returns the item, or false and why.
function Inventory.Take(ply, ent)
    local why = Inventory.WhyNot(ply, ent)
    if why then return false, why end
    local handler = Inventory.FindHandler(ent)
    if not handler then return false, "that cannot be picked up" end

    local data, info = handler.Store(ent, ply)
    if not data then return false, type(info) == "string" and info or "that cannot be picked up" end
    info = info or {}
    local item = Inventory.NewItem(handler, info.class or ent:GetClass(), data, info)
    local ok, reason = Inventory.Add(ply, item)
    if not ok then return false, reason end
    ent:Remove()
    hook.Run("OGPInventory.Taken", ply, item)
    return item
end

-- Giving back ---------------------------------------------------------------------------------------------------------------------------------

local MAX_PLACED = 10

-- Gives `count` of an item back in the world, where the player looks (within reach), each one a little above the last. Returns the
-- entities, or false and why.
function Inventory.Place(ply, id, count)
    local item = Inventory.Find(ply, id)
    if not item then return false, "no such item" end
    local handler = Inventory.GetHandler(item.handler)
    if not handler or not handler.Restore then return false, "that cannot be put in the world" end
    count = math.max(1, math.min(item.count, MAX_PLACED, math.floor(tonumber(count) or 1)))

    local from = ply:EyePos()
    local trace = util.TraceLine({ start = from, endpos = from + ply:GetAimVector() * Config.pickup_distance, filter = ply })
    local target = trace.HitPos
    local angle = Angle(0, ply:EyeAngles().y, 0)

    local placed = {}
    for i = 1, count do
        local ent = handler.Restore(item, ply, target + Vector(0, 0, (i - 1) * 24), angle)
        if not IsValid(ent) then break end
        if ent.OBBMins then ent:SetPos(target + Vector(0, 0, (i - 1) * 24 - ent:OBBMins().z)) end
        if ent.CPPISetOwner then ent:CPPISetOwner(Inventory.OwnerToRestore and Inventory.OwnerToRestore(item, ply) or ply) end
        local phys = ent.GetPhysicsObject and ent:GetPhysicsObject()
        if phys and IsValid(phys) then phys:Wake() end
        placed[#placed + 1] = ent
    end
    if #placed == 0 then return false, "that could not be put in the world" end
    Inventory.Remove(ply, id, #placed)
    return placed
end

-- Does an action of an item ("place", or one its handler declares). Returns true, or false and why.
function Inventory.Use(ply, id, actionId, count)
    local item = Inventory.Find(ply, id)
    if not item then return false, "no such item" end
    if actionId == "place" then
        local placed, why = Inventory.Place(ply, id, count)
        return placed ~= false, why
    end
    local handler = Inventory.GetHandler(item.handler)
    local action = handler and handler.actions and handler.actions[actionId]
    if not action then return false, "that cannot be done" end

    local copy = Inventory.DeepCopy(item)
    if action.CanRun then
        local ok, why = action.CanRun(ply, copy)
        if not ok then return false, why or "that cannot be done now" end
    end
    count = math.max(1, math.min(item.count, math.floor(tonumber(count) or 1)))
    local used, why = action.Run(ply, copy, count)
    if not used then return false, why or "that did not work" end
    used = used == true and 1 or math.max(0, math.floor(used))
    if used > 0 then Inventory.Remove(ply, id, math.min(used, item.count)) end
    return true
end

-- What the player carries in the game ---------------------------------------------------------------------------------------------------------

-- The ammunition of the game (the reserve) goes in the inventory. Returns true, or false and why.
function Inventory.UnequipAmmo(ply, name, count, slot)
    local have = ply:GetAmmoCount(name)
    if have <= 0 then return false, "you carry none of that" end
    count = math.max(1, math.min(have, math.floor(tonumber(count) or have)))
    -- one stack at most: what is carried beyond it stays in the game's reserve
    local max = Inventory.Limits.StackFor(Inventory.GetHandler("ogp_inventory.ammo"), name)
    if max and max ~= math.huge then count = math.min(count, max) end
    local ok, why = Inventory.Add(ply, Inventory.Ammo.NewItem(name, count), slot)
    if not ok then return false, why end
    ply:RemoveAmmo(count, name)
    return true
end

-- The weapon held (by class) goes in the inventory with what is in its clips. Returns true, or false and why.
function Inventory.StoreWeapon(ply, class, slot)
    local weapon = ply:GetWeapon(class)
    if not IsValid(weapon) then return false, "you do not carry that" end
    local handler = Inventory.GetHandler("ogp_inventory.weapon")
    local data, info = handler.Store(weapon, ply)
    local ok, why = Inventory.Add(ply, Inventory.NewItem(handler, class, data, info), slot)
    if not ok then return false, why end
    ply:StripWeapon(class)
    return true
end

-- The game's way in: no more picking weapons up by walking over them --------------------------------------------------------------------

-- A weapon on the floor is not picked up by touching it any more: the pickup key puts it in the inventory. Weapons given by code (the spawn
-- menu, a job's loadout, the inventory itself) still arrive: the game's Player:Give is marked while it works.
local meta = FindMetaTable and FindMetaTable("Player")
if meta and meta.Give and not meta.OGPInventoryGive then
    local give = meta.Give
    meta.OGPInventoryGive = give
    function meta:Give(...)
        self.OGPGiving = (self.OGPGiving or 0) + 1
        local results = { pcall(give, self, ...) }
        self.OGPGiving = self.OGPGiving - 1
        if not results[1] then error(results[2], 0) end
        return unpack(results, 2)
    end
end

hook.Add("PlayerCanPickupWeapon", "OGPInventory.NoAutoPickup", function(ply, weapon)
    if (ply.OGPGiving or 0) > 0 then return end
    return false
end)

-- Keeping it ----------------------------------------------------------------------------------------------------------------------------------------

hook.Add("PlayerDisconnected", "OGPInventory", function(ply)
    putAway(ply)
end)

-- Writes every inventory now (the server is stopping, or a test).
function Inventory.SaveAll(wait)
    for ply in pairs(inventories) do save(ply, wait) end
end

hook.Add("ShutDown", "OGPInventory", function() Inventory.SaveAll(true) end)
hook.Add("OGP.DBBeforeSwitch", "OGPInventory", function() Inventory.SaveAll(true) end)
