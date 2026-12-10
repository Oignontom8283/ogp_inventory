-- Chests: props that have an inventory of their own. A player opens one with the use key, sees it beside their own inventory, and moves things
-- from one to the other with the mouse. The server decides everything (distance, who may open it, what may go in); the client asks, as it does
-- for its own inventory (see inventory/sv_net.lua).
--
--   OGP.Inventory.Containers.Register("my_addon.crate", {
--       match = function(ent) return ent:GetClass() == "my_crate" end,   -- which entities are such a chest
--       cells = 24,                                                      -- a number, or a function(ent)
--       name = "Crate",                                                  -- a text, or a function(ent)
--       categories = { "props", "consumables" },                         -- only these can be put in (nothing: everything)
--       CanOpen = function(ply, ent) return ent:GetOwner() == ply, "that is not yours" end,   -- optional
--   })
--       description = "Wooden crate.",                                -- optional: a text, or a function(ent), shown on its card
--       sounds = { open = "doors/door_metal_thin_open1.wav", close = "..." },   -- optional: played when the first player opens it, the last closes it
--       sequences = { open = "Open", close = "Close" },              -- optional: the animations of the model (when it has them)
--       lid = { bone = "lid", angle = -90 },                         -- optional: a bone that swings open (smoothly) and shut
--       noInput = true,                                              -- optional: things can be taken from it, not put in
--       consumable = true,                                           -- optional: it goes when it is empty
--       fill = function(ent, store) ... end, refill = true,          -- optional: what it holds when it appears (and again at each opening)
--       onClose = function(ent, store) ... end, denySound = "...",   -- optional
--       catch = true,                                                -- optional: what falls on it or in it (a prop of the right size, a weapon dropped) goes in
--       show = "table" | "heap",                                     -- optional: what is in it is seen on it (arranged on top) or in it (in a heap)
--   OGP.Inventory.Containers.Make(ent, { cells = 10, name = "Safe", key = "bank_safe_1" })   -- or make one entity a chest by hand
--   OGP.Inventory.Containers.Open(ply, ent)  .Close(ply)  .Get(ent)  .Items(ent)  .Find(ent)  .SetLocked(ent, true, owner)
--
-- A chest with a `key` (given by Make, or by an addon that keeps its props from one map load to the next: ent.OGPContainerKey) keeps its
-- items in garrysmod/data/ogp_inventory/containers.json. One without is forgotten with the entity: the hook "OGPInventory.ContainerRemoved"
-- (ent, items) lets an addon do something with what was in it. "OGPInventory.CanOpenContainer"(ply, ent) returns false (and a reason) to
-- refuse. The default chest is the entity ogp_chest (spawn menu, admins).

local Inventory = OGP.Inventory
local Config, Limits = Inventory.Config, Inventory.Limits
Inventory.Containers = Inventory.Containers or {}
local Containers = Inventory.Containers

Containers.MAX_SHOWN = 12 -- how many things are drawn on a container that shows what it holds

local FORMAT = 1
local FILE = "ogp_inventory/containers.json"
local SAVE_DELAY = 2

local defs, order = {}, {}   -- id -> definition, and the ids in the order they were registered
local stores = setmetatable({}, { __mode = "k" }) -- entity -> its store
local opened = {}            -- player -> the entity they have open
local viewers = setmetatable({}, { __mode = "k" }) -- entity -> { player = true }
local kept, loaded, scheduled = {}, false, false -- what is stored by key

-- Registering -------------------------------------------------------------------------------------------------------------------------------

function Containers.Register(id, def)
    if type(id) ~= "string" or id == "" then error("OGP.Inventory.Containers.Register: give an id", 2) end
    if type(def) ~= "table" or type(def.match) ~= "function" then error("OGP.Inventory.Containers.Register('" .. id .. "'): give a 'match' function", 2) end
    if not defs[id] then order[#order + 1] = id end
    defs[id] = def
end

function Containers.Unregister(id)
    if not defs[id] then return false end
    defs[id] = nil
    for i, known in ipairs(order) do
        if known == id then table.remove(order, i) break end
    end
    return true
end

-- The definition of a chest: that of an entity made a chest by hand, else the first registered one that matches.
function Containers.Find(ent)
    if not IsValid(ent) then return nil end
    if ent.OGPContainer then return ent.OGPContainer end
    for _, id in ipairs(order) do
        local ok, matches = pcall(defs[id].match, ent)
        if ok and matches then return defs[id], id end
    end
    return nil
end

function Containers.Make(ent, opts)
    if not IsValid(ent) then error("OGP.Inventory.Containers.Make: not an entity", 2) end
    opts = opts or {}
    ent.OGPContainer = { match = function() return true end, cells = opts.cells, name = opts.name, description = opts.description, categories = opts.categories, CanOpen = opts.CanOpen }
    if opts.key then ent.OGPContainerKey = tostring(opts.key) end
    stores[ent] = nil
    Containers.Get(ent) -- its card shows at once
    return ent
end

-- What is kept ---------------------------------------------------------------------------------------------------------------------------------

local function loadKept()
    if loaded then return end
    loaded = true
    local stored = OGP.Files.ReadJSON(FILE, FORMAT)
    if stored and type(stored.chests) == "table" then kept = stored.chests end
end

local function saveKept()
    scheduled = false
    local chests = {}
    for key, chest in pairs(kept) do chests[key] = chest end
    for ent, store in pairs(stores) do
        if store.key and IsValid(ent) then chests[store.key] = { nextId = store.inv.nextId, items = store.inv.items } end
    end
    kept = chests
    OGP.Files.WriteJSON(FILE, { format = FORMAT, chests = chests })
end

local function scheduleSave()
    if scheduled then return end
    scheduled = true
    timer.Simple(SAVE_DELAY, function() if scheduled then saveKept() end end)
end

function Containers.SaveAll() saveKept() end

-- The store of a chest ---------------------------------------------------------------------------------------------------------------------

local function valueOf(v, ent, default)
    if type(v) == "function" then
        local ok, result = pcall(v, ent)
        if ok then return result end
        return default
    end
    if v == nil then return default end
    return v
end

local function cleanItems(list)
    local items = {}
    for _, item in ipairs(type(list) == "table" and list or {}) do
        if type(item) == "table" and type(item.id) == "string" and type(item.handler) == "string" and (tonumber(item.count) or 0) >= 1 then
            item.count = math.floor(item.count)
            item.data = type(item.data) == "table" and item.data or {}
            item.weight = tonumber(item.weight) or 0
            item.category = Inventory.GetCategory(item.category) and item.category or "other"
            item.sig = item.sig or Inventory.Signature(item.handler, item.class, item.model, item.data)
            item.stack = Inventory.Hash(item.sig)
            items[#items + 1] = item
        end
    end
    -- every item in a cell of its own
    local taken, orphans = {}, {}
    for _, item in ipairs(items) do
        local slot = tonumber(item.slot)
        if slot and slot >= 1 and slot % 1 == 0 and not taken[slot] then item.slot, taken[slot] = slot, true else orphans[#orphans + 1] = item end
    end
    for _, item in ipairs(orphans) do item.slot = Inventory.Grid.FirstFree(items, #items + #orphans) or 1 end
    return items
end

-- Who a container belongs to, in words: the world, a job, a rank, or the player who owns the prop (see sv_owner.lua).
function Containers.OwnerLabel(ent)
    local kind, value = ent.OGPOwnerKind, ent.OGPOwnerValue
    if kind == "world" then return "World" end
    if kind == "job" then return "Job: " .. ((team and team.GetName and team.GetName(tonumber(value) or 0)) or tostring(value)) end
    if kind == "rank" then
        local rank = OGP.Ranks and OGP.Ranks.Get and OGP.Ranks.Get(tostring(value))
        return "Rank: " .. (rank and rank.name or tostring(value))
    end
    local owner = ent.CPPIGetOwner and ent:CPPIGetOwner()
    if IsValid(owner) and owner.Nick then return tostring(owner:Nick()) end
    return ""
end

-- Does a player own this prop (and nobody else, world, job or rank, has been given it)?
function Containers.OwnedByPlayer(ent)
    if ent.OGPOwnerKind then return false end
    local owner = ent.CPPIGetOwner and ent:CPPIGetOwner()
    return IsValid(owner) and (not owner.IsPlayer or owner:IsPlayer())
end

-- What anyone looking at a chest sees on its card (containers/cl_card.lua), set on the entity: its name, what it is, whose it is, how full,
-- whether it is locked, from how far it can be opened.
local function publish(ent)
    local store = stores[ent]
    if not store or not IsValid(ent) or not ent.SetNW2Bool then return end
    ent:SetNW2Bool("OGPInv.Chest", true)
    ent:SetNW2String("OGPInv.Name", store.name)
    ent:SetNW2String("OGPInv.Desc", tostring(valueOf(store.def.description, ent, "") or ""))
    ent:SetNW2String("OGPInv.Owner", Containers.OwnerLabel(ent))
    ent:SetNW2Bool("OGPInv.PlayerOwned", Containers.OwnedByPlayer(ent))
    ent:SetNW2Int("OGPInv.Used", #store.inv.items)
    ent:SetNW2Int("OGPInv.Cells", math.floor(store.holder.cells()))
    ent:SetNW2Bool("OGPInv.Locked", ent.OGPContainerLocked ~= nil)
    ent:SetNW2Int("OGPInv.Reach", math.floor(Config.container_distance))
    -- who may open it, for the card to say "Locked" or "Not yours" rather than the key (the server decides, sv_owner.lua and WhyNot)
    local lock = ent.OGPContainerLocked
    if ent.SetNW2Entity then ent:SetNW2Entity("OGPInv.LockOwner", lock and IsValid(lock.owner) and lock.owner or NULL) end
    local owner = ent.CPPIGetOwner and ent:CPPIGetOwner()
    if ent.SetNW2Entity then ent:SetNW2Entity("OGPInv.OwnerEnt", IsValid(owner) and owner or NULL) end
    ent:SetNW2Bool("OGPInv.OwnerOnly", store.def.ownerOnly == true)
    ent:SetNW2String("OGPInv.OwnerKind", tostring(ent.OGPOwnerKind or ""))
    ent:SetNW2String("OGPInv.OwnerValue", tostring(ent.OGPOwnerValue or ""))
    ent:SetNW2Bool("OGPInv.Carry", Containers.WhyNotLiftable and Containers.WhyNotLiftable(ent) == nil or false)
    ent:SetNW2Int("OGPInv.ShowDistance", math.floor(Config.show_distance or 0))
    ent:SetNW2Bool("OGPInv.NoInput", store.def.noInput == true)
    ent:SetNW2Bool("OGPInv.Consumable", store.def.consumable == true)
    ent:SetNW2Bool("OGPInv.Permanent", ent.OGPPermanent == true)
    if store.def.show then
        -- the models of what is in it, in the order of its cells, for the clients to draw (client side: containers/cl_show.lua)
        local items = {}
        for _, item in ipairs(store.inv.items) do items[#items + 1] = item end
        table.sort(items, function(a, b) return (a.slot or 0) < (b.slot or 0) end)
        local models = {}
        for _, item in ipairs(items) do
            if #models >= Containers.MAX_SHOWN then break end
            if type(item.model) == "string" and item.model ~= "" and not string.find(item.model, "|", 1, true) then models[#models + 1] = item.model end
        end
        ent:SetNW2String("OGPInv.Shown", table.concat(models, "|"))
    end
    if ent.SetNW2Entity then
        local user
        for viewer in pairs(viewers[ent] or {}) do
            if IsValid(viewer) then user = viewer break end
        end
        ent:SetNW2Entity("OGPInv.User", user or NULL)
    end
end
Containers.Publish = publish

Containers.CleanItems = cleanItems

-- A copy of a container (the duplicator copies the fields of the entity onto the new one): it is a new container, not the same one. It does
-- not share the key of the contents (both would be one storage), it is not the permanent one, and it belongs to the player who made it. Its
-- contents come with the duplicator modifier (sv_permanent.lua), as a copy.
function Containers.ForgetCopy(ent)
    ent.OGPContainerKey, ent.OGPPermanentId, ent.OGPPermanent = nil, nil, nil
    ent.OGPOwnerKind, ent.OGPOwnerValue, ent.OGPLidAngle = nil, nil, nil
    local store = stores[ent]
    if store then store.key = nil end
    publish(ent)
end

-- Keeps a container under a key (its contents then survive a restart, and the removal of the entity), or lets that go (nil).
function Containers.SetKey(ent, key)
    local store = Containers.Get(ent)
    if not store then return false end
    if store.key and not key then kept[store.key] = nil end
    ent.OGPContainerKey = key and tostring(key) or nil
    store.key = ent.OGPContainerKey
    if store.key then scheduleSave() end
    return true
end

local function changed(ent)
    local store = stores[ent]
    publish(ent)
    if store and store.def.consumable then
        if #store.inv.items > 0 then
            store.hadItems = true
        elseif store.hadItems and not store.going then
            store.going = true
            timer.Simple(0.6, function() -- a moment, so that the last thing taken is seen going
                if IsValid(ent) then ent:Remove() end
            end)
        end
    end
    if store and store.key then scheduleSave() end
    hook.Run("OGPInventory.ContainerChanged", ent)
    Containers.Broadcast(ent)
end

-- The store of a chest (made when it is first needed): its items, its cells, its name, and the holder the inventory functions work with.
function Containers.Get(ent)
    local store = stores[ent]
    if store then return store end
    local def = Containers.Find(ent)
    if not def then return nil end
    loadKept()
    local key = ent.OGPContainerKey and tostring(ent.OGPContainerKey) or nil
    local stored = key and kept[key]
    store = {
        ent = ent, def = def, key = key,
        inv = { items = stored and cleanItems(stored.items) or {}, nextId = stored and math.max(1, math.floor(tonumber(stored.nextId) or 1)) or 1 },
    }
    store.cellCount = math.max(1, math.floor(tonumber(valueOf(def.cells, ent, Config.container_cells)) or Config.container_cells))
    store.name = tostring(valueOf(def.name, ent, "Chest"))
    local allowed
    if type(def.categories) == "table" and #def.categories > 0 then
        allowed = {}
        for _, id in ipairs(def.categories) do allowed[id] = true end
    end
    store.allowed = allowed
    store.holder = {
        inv = store.inv,
        cells = function() return Inventory.Grid.Cells(store.inv.items, store.cellCount) end,
        slotLimit = function() return store.cellCount end,
        categoryLimit = function(category) return (not allowed or allowed[category]) and math.huge or 0 end,
        weightLimit = function() return math.huge end,
        itemWeightLimit = function() return Limits.Effective("item_weight") end,
        changed = function() changed(ent) end,
    }
    stores[ent] = store
    publish(ent)
    if not stored then Containers.Fill(ent) end
    return store
end

-- Fills a chest with what its definition says (def.fill), after emptying it.
function Containers.Fill(ent)
    local store = stores[ent]
    if not store or type(store.def.fill) ~= "function" then return end
    store.inv.items = {}
    store.hadItems = nil
    local ok, err = pcall(store.def.fill, ent, store)
    if not ok then ErrorNoHalt("[OGP Inventory] the contents of a chest failed: " .. tostring(err) .. "\n") end
    changed(ent)
end

-- Puts ammunition in a chest. Returns true, or false and why.
function Containers.AddAmmo(ent, name, count, slot)
    local store = Containers.Get(ent)
    if not store then return false, "that is not a chest" end
    return Inventory.AddTo(store.holder, Inventory.Ammo.NewItem(name, count), slot)
end

-- Puts a weapon (a new one of that class) in a chest. Returns true, or false and why.
function Containers.AddWeapon(ent, class, slot)
    local store = Containers.Get(ent)
    if not store then return false, "that is not a chest" end
    local handler = Inventory.GetHandler("ogp_inventory.weapon")
    local weapon = ents.Create(class)
    if not IsValid(weapon) then return false, "there is no such weapon" end
    weapon:Spawn()
    local ok, data, info = pcall(handler.Store, weapon)
    weapon:Remove()
    if not ok then return false, "the weapon could not be stored" end
    return Inventory.AddTo(store.holder, Inventory.NewItem(handler, class, data, info), slot)
end

function Containers.Items(ent)
    local store = Containers.Get(ent)
    return store and store.inv.items or nil
end

-- Sounds and movement ---------------------------------------------------------------------------------------------------------------------------

local lids = setmetatable({}, { __mode = "k" }) -- entity -> { bone, angle, target }: lids still swinging

-- What a chest does when it is opened (the first player) or closed (the last one leaves): its sound, its animation, its lid.
local function play(ent, which)
    local def = Containers.Find(ent)
    if not def or not IsValid(ent) then return end
    local sound = def.sounds and def.sounds[which]
    if type(sound) == "string" and sound ~= "" and ent.EmitSound then
        local other = def.sounds[which == "open" and "close" or "open"]
        if type(other) == "string" and other ~= "" and ent.StopSound then ent:StopSound(other) end
        ent:EmitSound(sound)
    end
    local sequence = def.sequences and def.sequences[which]
    if type(sequence) == "string" and ent.LookupSequence then
        local index = ent:LookupSequence(sequence)
        if index and index >= 0 then
            ent:ResetSequence(index)
            ent:SetCycle(0)
            ent:SetPlaybackRate(1)
        end
    end
    if def.lid and ent.LookupBone then
        local bone = ent:LookupBone(def.lid.bone or "lid")
        if bone and bone >= 0 then
            local state = lids[ent] or { bone = bone, angle = ent.OGPLidAngle or 0 }
            state.target = which == "open" and (def.lid.angle or -90) or 0
            lids[ent] = state
        end
    end
end

hook.Add("Think", "OGPInventory.ContainerLids", function()
    if next(lids) == nil then return end
    local dt = FrameTime and FrameTime() or 0.015
    for ent, state in pairs(lids) do
        if not IsValid(ent) then
            lids[ent] = nil
        else
            state.angle = state.angle + (state.target - state.angle) * math.min(1, dt * 8)
            if math.abs(state.target - state.angle) < 0.5 then state.angle = state.target end
            ent:ManipulateBoneAngles(state.bone, Angle(0, 0, state.angle))
            if state.angle == state.target then
                ent.OGPLidAngle = state.angle
                lids[ent] = nil
            end
        end
    end
end)

-- What falls in ------------------------------------------------------------------------------------------------------------------------------

-- Is the middle of `thing` over the opening of the container: within its footprint and above its base?
local function overOpening(ent, thing)
    local at = ent:WorldToLocal(thing:WorldSpaceCenter())
    local mins, maxs = ent:OBBMins(), ent:OBBMaxs()
    return at.x >= mins.x - 2 and at.x <= maxs.x + 2 and at.y >= mins.y - 2 and at.y <= maxs.y + 2 and at.z >= mins.z
end

-- Why a container does not take `thing` (a prop, a weapon on the floor...) that has fallen on it or in it, or nil, and the handler that
-- stores it. The rules of a player picking it up (its size, not frozen, not held, not part of a contraption...) and the rules of the
-- container (what it takes, whether it is locked). Anyone's prop goes in: it keeps who owns it, and gets that owner back when it is put down.
-- `placed`: it was seen over the opening already (at the moment it hit the container: a moment later it may have bounced off).
function Containers.WhyNotCatch(ent, thing, placed)
    local def = Containers.Find(ent)
    if not def or not def.catch then return "that does not catch things" end
    if def.noInput then return "nothing can be put in there" end
    if ent.OGPContainerLocked then return "that is locked" end
    if not IsValid(thing) or thing == ent then return "nothing there" end
    if Containers.Find(thing) then return "a container does not go in a container" end
    if thing.IsPlayerHolding and thing:IsPlayerHolding() then return "someone is holding that" end
    local why = Inventory.WhyNotStorable(thing)
    if why then return why end
    if not placed and not overOpening(ent, thing) then return "it is not over the opening" end
    local handler = Inventory.FindHandler(thing)
    if not handler then return "that cannot be picked up" end
    local store = Containers.Get(ent)
    if store and store.allowed and not store.allowed[handler.category] then return "that cannot go in there" end
    local allowed, reason = hook.Run("OGPInventory.CanCatch", ent, thing)
    if allowed == false then return reason or "that cannot go in there" end
    return nil, handler
end

-- A container takes `thing` in (it is removed from the world). Returns the item, or false and why.
function Containers.Catch(ent, thing, placed)
    local why, handler = Containers.WhyNotCatch(ent, thing, placed)
    if why then return false, why end
    local store = Containers.Get(ent)
    if not store then return false, "that is not a chest" end
    local data, info = handler.Store(thing)
    if not data then return false, type(info) == "string" and info or "that cannot be picked up" end
    info = info or {}
    local item = Inventory.NewItem(handler, info.class or thing:GetClass(), data, info)
    local ok, reason = Inventory.AddTo(store.holder, item)
    if not ok then return false, reason end
    thing:Remove()
    local sounds = store.def.sounds
    if type(sounds) == "table" and sounds.close and ent.EmitSound then ent:EmitSound(sounds.close) end
    hook.Run("OGPInventory.Caught", ent, item)
    return true, item
end

local falling = setmetatable({}, { __mode = "k" })

-- Called when something hits a container that catches (its entity's PhysicsCollide): if it lies over the opening it is taken in, a moment
-- later (nothing is removed while the physics is working).
function Containers.Falls(ent, thing)
    if not IsValid(ent) or not IsValid(thing) or falling[thing] then return end
    local def = Containers.Find(ent)
    if not def or not def.catch or not thing.WorldSpaceCenter or not overOpening(ent, thing) then return end
    falling[thing] = true
    timer.Simple(0, function()
        falling[thing] = nil
        if IsValid(ent) and IsValid(thing) then Containers.Catch(ent, thing, true) end
    end)
end

-- Opening and closing -----------------------------------------------------------------------------------------------------------------------

function Containers.SetLocked(ent, locked, owner)
    ent.OGPContainerLocked = locked and { owner = owner } or nil
    publish(ent)
end

-- Why a player cannot open a chest, or nil if they can.
function Containers.WhyNot(ply, ent)
    if not IsValid(ply) then return "nobody asks" end
    if not IsValid(ent) then return "there is nothing there" end
    local def = Containers.Find(ent)
    if not def then return "that is not a chest" end
    if Containers.DistanceTo(ply, ent) > Config.container_distance then return "that is too far" end
    if ent.IsPlayerHolding and ent:IsPlayerHolding() then return "someone is carrying that" end
    local lock = ent.OGPContainerLocked
    if lock and lock.owner ~= ply then return "that is locked" end
    local whyOwner = Containers.WhyOwner and Containers.WhyOwner(ply, ent)
    if whyOwner then return whyOwner end
    if def.CanOpen then
        local ok, allowed, reason = pcall(def.CanOpen, ply, ent)
        if ok and allowed == false then return reason or "you cannot open that" end
    end
    local allowed, reason = hook.Run("OGPInventory.CanOpenContainer", ply, ent)
    if allowed == false then return reason or "you cannot open that" end
    return nil
end

-- What the client is told about a chest.
function Containers.Snapshot(ply, ent)
    local store = Containers.Get(ent)
    if not store then return { closed = true } end
    local items = {}
    for _, item in ipairs(store.inv.items) do items[#items + 1] = Inventory.Summary(item) end
    -- what the block over the chest says: its name, a line (what it is, whose it is), its model, whether it is locked
    local subtitle = valueOf(store.def.description, ent, "")
    local ownerLabel = Containers.OwnerLabel(ent)
    if ownerLabel ~= "" then subtitle = "Owner: " .. ownerLabel .. (subtitle ~= "" and (" · " .. subtitle) or "") end
    return {
        id = ent:EntIndex(), name = store.name, cells = store.holder.cells(), items = items, ack = Inventory.Ack(ply),
        subtitle = tostring(subtitle), model = ent:GetModel(), locked = ent.OGPContainerLocked ~= nil, noInput = store.def.noInput == true,
        categories = store.allowed and table.GetKeys and table.GetKeys(store.allowed) or (store.allowed and store.def.categories) or nil,
    }
end

local function sendTo(ply, data)
    if not IsValid(ply) then return end
    net.Start("ogp_inv_container")
    Inventory.WriteBlob(util.TableToJSON(data))
    net.Send(ply)
end

-- Tells a player about the chest they have open (nothing if none).
function Containers.SendTo(ply)
    local ent = opened[ply]
    if ent then sendTo(ply, Containers.Snapshot(ply, ent)) end
end

local pending = setmetatable({}, { __mode = "k" })

-- Tells everyone who has the chest open that it changed (once for any number of changes in the same moment).
function Containers.Broadcast(ent)
    if pending[ent] then return end
    pending[ent] = true
    timer.Simple(0, function()
        pending[ent] = nil
        for ply in pairs(viewers[ent] or {}) do
            if IsValid(ply) and opened[ply] == ent then sendTo(ply, Containers.Snapshot(ply, ent)) end
        end
    end)
end

function Containers.Close(ply)
    local ent = opened[ply]
    if not ent then return false end
    opened[ply] = nil
    if viewers[ent] then viewers[ent][ply] = nil end
    sendTo(ply, { closed = true })
    if IsValid(ent) and (viewers[ent] == nil or next(viewers[ent]) == nil) then
        play(ent, "close")
        local store = stores[ent]
        if store and type(store.def.onClose) == "function" then
            local ok, err = pcall(store.def.onClose, ent, store)
            if not ok then ErrorNoHalt("[OGP Inventory] onClose of a chest failed: " .. tostring(err) .. "\n") end
        end
        publish(ent)
    end
    hook.Run("OGPInventory.ContainerClosed", ply, ent)
    return true
end

function Containers.Open(ply, ent)
    local why = Containers.WhyNot(ply, ent)
    if why then return false, why end
    if opened[ply] == ent then
        sendTo(ply, Containers.Snapshot(ply, ent))
        return true
    end
    if opened[ply] then Containers.Close(ply) end
    local store = Containers.Get(ent)
    if not store then return false, "that is not a chest" end
    opened[ply] = ent
    viewers[ent] = viewers[ent] or {}
    local first = next(viewers[ent]) == nil
    if first and store.def.refill then Containers.Fill(ent) end
    viewers[ent][ply] = true
    if first then play(ent, "open") end
    publish(ent)
    sendTo(ply, Containers.Snapshot(ply, ent))
    hook.Run("OGPInventory.ContainerOpened", ply, ent)
    return true
end

function Containers.Opened(ply) return opened[ply] end

-- Moving things --------------------------------------------------------------------------------------------------------------------------------

-- Moves (some of) what is in a cell: inside one inventory (the rules of the grid), or from one inventory to the other (it goes where the
-- player aimed if that cell is free, else wherever there is room, and every limit of the one that receives it is checked). `fromChest` /
-- `toChest` say which inventory each side is. Returns true, or false and why.
function Containers.Move(ply, fromChest, from, toChest, to, count)
    local ent = opened[ply]
    if not ent then return false, "you have no chest open" end
    local why = Containers.WhyNot(ply, ent)
    if why then
        Containers.Close(ply)
        return false, why
    end
    local store = Containers.Get(ent)
    local mine = Inventory.PlayerHolder(ply)
    local function holderOf(isChest) return isChest and store.holder or mine end

    if fromChest == toChest then
        local holder = holderOf(fromChest)
        local inv = holder.inv
        local ok, reason = Inventory.Grid.Move(Inventory.Prepare(inv.items), from, to or from, count, {
            cells = holder.cells(),
            copy = Inventory.DeepCopy,
            newId = function()
                inv.nextId = inv.nextId + 1
                return tostring(inv.nextId - 1)
            end,
        })
        if ok and from ~= (to or from) then holder.changed() end
        return ok, reason
    end

    if toChest and store.def.noInput then return false, "nothing can be put in there" end
    local source, target = holderOf(fromChest), holderOf(toChest)
    local item = Inventory.Grid.At(source.inv.items, from)
    if not item then return false, "there is nothing in that cell" end
    if toChest and store.allowed and not store.allowed[item.category] then return false, "that cannot go in there" end
    if toChest and item.container then return false, "a container does not go in a container" end
    count = math.max(1, math.min(item.count, math.floor(tonumber(count) or item.count)))
    local entry = Inventory.DeepCopy(item)
    entry.count = count
    local ok, reason = Inventory.AddTo(target, entry, to)
    if not ok then return false, reason end
    Inventory.RemoveFrom(source, item.id, count)
    return true
end

-- The use key opens a chest -------------------------------------------------------------------------------------------------------------

local lastUse = setmetatable({}, { __mode = "k" })

-- A chest that appears (spawned, made by the map, by an addon) has its card at once; its owner is known a moment after it is spawned.
hook.Add("OnEntityCreated", "OGPInventory.Containers", function(ent)
    timer.Simple(0, function()
        if not IsValid(ent) or not Containers.Find(ent) then return end
        Containers.Get(ent)
        timer.Simple(1, function() if IsValid(ent) then publish(ent) end end)
    end)
end)

-- The use key pressed and let go at once opens a chest (or closes the one it opened), if the player still aims at it; held down, it takes the
-- chest in hand as the game does a prop. A chest that cannot be carried (too heavy, frozen, permanent, open by someone) says why, and opens
-- when the key is let go. The press that lets a carried chest go does nothing more. The game runs PlayerUse again and again while the key is
-- held: the press is known by its first call, and what it does is decided when the key is let go, or when it has been held long enough.
Containers.HOLD = 0.4
Containers.CARRY_MASS = 35 -- the heaviest the hands of a player lift (the game's limit)
local pressing = setmetatable({}, { __mode = "k" }) -- player -> { ent, since, done, refused }
local carrying = setmetatable({}, { __mode = "k" }) -- player -> the chest they took in hand

local function toggle(ply, ent)
    if opened[ply] == ent then
        Containers.Close(ply) -- the key that opened it closes it
        return
    end
    local ok, why = Containers.Open(ply, ent)
    if not ok then
        Inventory.Reply(ply, false, why)
        local def = Containers.Find(ent)
        if def and type(def.denySound) == "string" then ent:EmitSound(def.denySound) end
    end
end

-- Is someone other than `ply` looking in the chest?
local function usedByOther(ent, ply)
    for viewer in pairs(viewers[ent] or {}) do
        if viewer ~= ply and IsValid(viewer) and opened[viewer] == ent then return true end
    end
    return false
end

-- Why a chest cannot be taken in hand, whoever takes it (its weight, frozen, permanent...), or nil.
function Containers.WhyNotLiftable(ent)
    if ent.OGPPermanent or ent.OGPOwnerKind then return "that stays where it is" end
    local phys = ent.GetPhysicsObject and ent:GetPhysicsObject()
    if not phys or not IsValid(phys) then return "that cannot be carried" end
    if phys.IsMotionEnabled and not phys:IsMotionEnabled() then return "that is frozen" end
    if phys.GetMass and phys:GetMass() > Containers.CARRY_MASS then return "that is too heavy to carry" end
    return nil
end

-- Why `ply` cannot take the chest in hand, or nil.
function Containers.WhyNotCarry(ply, ent)
    local why = Containers.WhyNotLiftable(ent)
    if why then return why end
    if usedByOther(ent, ply) then return "someone is using it" end
    if not ply.PickupObject then return "that cannot be carried" end
    if hook.Run("AllowPlayerPickup", ply, ent) == false then return "you cannot carry that" end
    return nil
end

-- Takes the chest in hand, as the use key does a prop. Returns true, or false and why.
function Containers.Carry(ply, ent)
    local why = Containers.WhyNotCarry(ply, ent)
    if why then return false, why end
    if opened[ply] == ent then Containers.Close(ply) end
    ply:PickupObject(ent)
    carrying[ply] = ent
    Containers.Watch()
    return true
end

-- Does the player aim at this chest?
local function aimsAt(ply, ent)
    if not ply.EyePos or not ply.GetAimVector then return true end
    local eye = ply:EyePos()
    local tr = util.TraceLine({ start = eye, endpos = eye + ply:GetAimVector() * 4096, filter = ply })
    return tr ~= nil and tr.Entity == ent
end

-- The use key let go: a short press opens or closes; a long one that could not carry the chest opens it.
function Containers.UseReleased(ply)
    local press = pressing[ply]
    pressing[ply] = nil
    if not press or not IsValid(press.ent) then return end
    if press.done and not press.refused then return end
    if not aimsAt(ply, press.ent) then return end
    local now = SysTime()
    if lastUse[ply] and now - lastUse[ply] < 0.2 then return end
    lastUse[ply] = now
    toggle(ply, press.ent)
end

-- The use key pressed while a chest is in hand: it lets it go (the game does that), and nothing else.
hook.Add("KeyPress", "OGPInventory.Containers", function(ply, key)
    if key ~= IN_USE then return end
    local ent = carrying[ply]
    if not ent then return end
    carrying[ply] = nil
    if IsValid(ent) then pressing[ply] = { ent = ent, since = SysTime(), done = true } end
end)

hook.Add("PlayerUse", "OGPInventory.Containers", function(ply, ent)
    if not Containers.Find(ent) then return end
    if ent.IsPlayerHolding and ent:IsPlayerHolding() then return end -- in hand: the key lets it go, as for a prop
    local press = pressing[ply]
    if not press or press.ent ~= ent then
        if carrying[ply] == ent then -- it was let go by this very press
            carrying[ply] = nil
            pressing[ply] = { ent = ent, since = SysTime(), done = true }
            return false
        end
        pressing[ply] = { ent = ent, since = SysTime() }
    elseif not press.done and SysTime() - press.since >= Containers.HOLD then
        press.done = true
        local ok, why = Containers.Carry(ply, ent)
        if not ok then
            press.refused = true
            Inventory.Reply(ply, false, why)
        end
    end
    return false -- what the key does is decided above, not by the game
end)

hook.Add("KeyRelease", "OGPInventory.Containers", function(ply, key)
    if key == IN_USE then Containers.UseReleased(ply) end
end)

-- The key let go without the game saying so (the release lost, the player gone): the press is forgotten, nothing done.
hook.Add("Think", "OGPInventory.ContainerUse", function()
    if next(pressing) == nil then return end
    for ply, press in pairs(pressing) do
        if not IsValid(ply) or not IsValid(press.ent) then
            pressing[ply] = nil
        elseif ply.KeyDown and not ply:KeyDown(IN_USE) and SysTime() - press.since > 1 then
            pressing[ply] = nil
        end
    end
end)

-- In hand, and can be carried: told to the clients (the card says "Hold E: carry" only when it can be; nothing of a chest in hand is shown),
-- looked at a few times a second (a chest is taken by the hands, the physics gun, the gravity gun; frozen, unfrozen... in many ways).
local nextWatch = 0
function Containers.Watch()
    nextWatch = 0
end

local function watch()
    for ent in pairs(stores) do
        if IsValid(ent) and ent.SetNW2Bool then
            local held = ent.IsPlayerHolding and ent:IsPlayerHolding() or false
            if ent.OGPHeld ~= held then
                ent.OGPHeld = held
                ent:SetNW2Bool("OGPInv.Held", held)
            end
            local liftable = Containers.WhyNotLiftable(ent) == nil
            if ent.OGPLiftable ~= liftable then
                ent.OGPLiftable = liftable
                ent:SetNW2Bool("OGPInv.Carry", liftable)
            end
        end
    end
    for ply, ent in pairs(carrying) do
        if not IsValid(ply) or not IsValid(ent) or not ent.OGPHeld then carrying[ply] = nil end
    end
end
Containers.WatchNow = watch

hook.Add("Think", "OGPInventory.ContainerHeld", function()
    local now = SysTime()
    if now < nextWatch then return end
    nextWatch = now + 0.25
    watch()
end)

-- A chest that is too far, or gone, or a player who died, is closed.
function Containers.Check()
    for ply, ent in pairs(opened) do
        if not IsValid(ply) then
            opened[ply] = nil
        elseif not IsValid(ent) or Containers.WhyNot(ply, ent) or (ply.Alive and not ply:Alive()) then
            Containers.Close(ply)
        end
    end
end

local nextCheck = 0
hook.Add("Think", "OGPInventory.ContainerWatch", function()
    local now = SysTime()
    if now < nextCheck or next(opened) == nil then return end
    nextCheck = now + 0.5
    Containers.Check()
end)

hook.Add("EntityRemoved", "OGPInventory.Containers", function(ent)
    local store = stores[ent]
    if not store then return end
    for ply in pairs(viewers[ent] or {}) do
        if IsValid(ply) and opened[ply] == ent then
            opened[ply] = nil
            sendTo(ply, { closed = true })
        end
    end
    viewers[ent] = nil
    if store.key then
        kept[store.key] = { nextId = store.inv.nextId, items = store.inv.items }
        scheduleSave()
    elseif #store.inv.items > 0 then
        hook.Run("OGPInventory.ContainerRemoved", ent, store.inv.items)
    end
    stores[ent] = nil
end)

hook.Add("PlayerDisconnected", "OGPInventory.Containers", function(ply)
    Containers.Close(ply)
    lastUse[ply] = nil
end)

hook.Add("ShutDown", "OGPInventory.Containers", function() if next(kept) or next(stores) then saveKept() end end)

-- The chest that comes with the addon ---------------------------------------------------------------------------------------------------------------

Containers.Register("ogp_inventory.chest", {
    match = function(ent) return ent:GetClass() == "ogp_chest" end,
    cells = function() return Config.container_cells end,
    name = "Chest",
    sounds = { open = "doors/door_metal_thin_open1.wav", close = "doors/door_metal_thin_close2.wav" },
})
