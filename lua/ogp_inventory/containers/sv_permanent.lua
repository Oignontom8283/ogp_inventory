-- Permanent containers, and containers whose contents travel with the entity.
--
-- 1. What a container holds is also stored on the entity as a duplicator modifier ("OGPInventoryContainer"), so that anything that copies
--    entities with the duplicator (the Duplicator tool, Advanced Duplicator, PermaProps when it goes through the duplicator) carries the
--    contents along and puts them back when the copy appears.
-- 2. A container can be made permanent (right click on it, in the context menu: "Make permanent"; or Containers.Permanent.Set(ent, true)). It is
--    then recorded for the map in garrysmod/data/ogp_inventory/permanent/<map>.json (class, place, angles, whether it is frozen, skin, color) and
--    its contents are kept by key across restarts. It appears again when the map starts and after a cleanup. Where it appears:
--      permanent_moves = false: always at the place it was made permanent at (or "Save position here");
--      permanent_moves = true: where it was last frozen (physgun freeze), so a container the players moved stays where they left it.
--
--   OGP.Inventory.Containers.Permanent.Set(ent, true|false)   .Is(ent)   .Update(ent)   .Respawn()   .List()
--   Only an admin does it (hook "OGPInventory.CanMakePermanent"(ply, ent): return false to refuse), and not for a container that belongs to a
--   player: it belongs to the world, a job or a rank first (containers/sv_owner.lua), which is what the record keeps.

local Inventory = OGP.Inventory
local Config = Inventory.Config
local Containers = Inventory.Containers
Containers.Permanent = Containers.Permanent or {}
local Permanent = Containers.Permanent

local MOD = "OGPInventoryContainer"
local FORMAT = 1

-- The contents on the entity ------------------------------------------------------------------------------------------------------------------

function Containers.Stash(ent)
    if not (duplicator and duplicator.StoreEntityModifier) then return end
    local store = Containers.Get(ent)
    if not store then return end
    duplicator.StoreEntityModifier(ent, MOD, { nextId = store.inv.nextId, items = Inventory.DeepCopy(store.inv.items) })
end

-- The contents of a container, from a copy of it (a duplicator modifier): they replace what it holds.
function Containers.Restore(ent, data)
    local store = Containers.Get(ent)
    if not store or type(data) ~= "table" then return false end
    store.inv.items = Containers.CleanItems(data.items)
    store.inv.nextId = math.max(1, math.floor(tonumber(data.nextId) or 1))
    store.hadItems = #store.inv.items > 0 or nil
    store.holder.changed()
    return true
end

if duplicator and duplicator.RegisterEntityModifier then
    duplicator.RegisterEntityModifier(MOD, function(_, ent, data)
        if IsValid(ent) and Containers.Find(ent) then Containers.Restore(ent, data) end
    end)
end

hook.Add("OGPInventory.ContainerChanged", "OGPInventory.Stash", function(ent) Containers.Stash(ent) end)

-- The record of the permanent containers of a map ------------------------------------------------------------------------------------------------

local function file() return "ogp_inventory/permanent/" .. string.gsub(game.GetMap(), "[^%w_%-]", "_") .. ".json" end

local records, loaded, nextId = {}, false, 1 -- id -> record

local function load()
    if loaded then return end
    loaded = true
    local stored = OGP.Files.ReadJSON(file(), FORMAT)
    if stored and type(stored.list) == "table" then
        for _, record in ipairs(stored.list) do
            if type(record) == "table" and type(record.id) == "string" and type(record.class) == "string" and type(record.pos) == "table" then
                records[record.id] = record
                nextId = math.max(nextId, (tonumber(string.match(record.id, "(%d+)$")) or 0) + 1)
            end
        end
    end
end

local function write()
    local list = {}
    for _, record in pairs(records) do list[#list + 1] = record end
    table.sort(list, function(a, b) return a.id < b.id end)
    OGP.Files.WriteJSON(file(), { format = FORMAT, list = list })
end

function Permanent.List()
    load()
    local list = {}
    for _, record in pairs(records) do list[#list + 1] = record end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

function Permanent.Is(ent) return IsValid(ent) and ent.OGPPermanentId ~= nil and records[ent.OGPPermanentId] ~= nil end

local function describe(ent, record)
    local pos, ang = ent:GetPos(), ent:GetAngles()
    record.class = ent:GetClass()
    record.pos = { x = pos.x, y = pos.y, z = pos.z }
    record.ang = { p = ang.p, y = ang.y, r = ang.r }
    local phys = ent:GetPhysicsObject()
    record.frozen = IsValid(phys) and not phys:IsMotionEnabled() or false
    record.skin = ent.GetSkin and ent:GetSkin() or 0
    local color = ent.GetColor and ent:GetColor()
    record.color = color and { r = color.r, g = color.g, b = color.b, a = color.a } or nil
    record.ownerKind, record.ownerValue = ent.OGPOwnerKind, ent.OGPOwnerValue
    record.material = ent.GetMaterial and ent:GetMaterial() or nil
    if record.material == "" then record.material = nil end
    return record
end

-- Makes a container permanent (true) or not (false). Returns true, or false and why.
function Permanent.Set(ent, on)
    load()
    if not IsValid(ent) or not Containers.Find(ent) then return false, "that is not a container" end
    if on then
        if Permanent.Is(ent) then return true end
        if Containers.OwnedByPlayer(ent) then return false, "it belongs to a player: give it to the world, a job or a rank first" end
        local id = "p" .. nextId
        nextId = nextId + 1
        ent.OGPPermanentId = id
        records[id] = describe(ent, { id = id })
        Containers.SetKey(ent, "perm_" .. string.gsub(game.GetMap(), "[^%w_%-]", "_") .. "_" .. id)
        ent.OGPPermanent = true
    else
        if not Permanent.Is(ent) then return true end
        records[ent.OGPPermanentId] = nil
        ent.OGPPermanentId, ent.OGPPermanent = nil, nil
        Containers.SetKey(ent, nil)
    end
    write()
    Containers.Publish(ent)
    return true
end

-- The place of a permanent container is where it is now (and whether it is frozen).
function Permanent.Update(ent)
    if not Permanent.Is(ent) then return false end
    describe(ent, records[ent.OGPPermanentId])
    write()
    return true
end

-- Makes the permanent containers that are missing appear (the map started, or was cleaned up).
function Permanent.Respawn()
    load()
    local present = {}
    for _, ent in ipairs(ents.GetAll()) do
        if IsValid(ent) and ent.OGPPermanentId and not ent.OGPPermanentGone then present[ent.OGPPermanentId] = true end
    end
    local made = 0
    for id, record in pairs(records) do
        if not present[id] then
            local ent = ents.Create(record.class)
            if IsValid(ent) then
                ent.OGPPermanentId, ent.OGPPermanent = id, true
                ent.OGPOwnerKind, ent.OGPOwnerValue = record.ownerKind, record.ownerValue
                ent.OGPContainerKey = "perm_" .. string.gsub(game.GetMap(), "[^%w_%-]", "_") .. "_" .. id -- before it appears: its contents are found
                ent:SetPos(Vector(record.pos.x, record.pos.y, record.pos.z))
                if record.ang then ent:SetAngles(Angle(record.ang.p or 0, record.ang.y or 0, record.ang.r or 0)) end
                ent:Spawn()
                ent:Activate()
                if record.ownerKind and ent.CPPISetOwnerless then ent:CPPISetOwnerless(true) end
                if record.skin and record.skin ~= 0 and ent.SetSkin then ent:SetSkin(record.skin) end
                if record.color and ent.SetColor then ent:SetColor(Color(record.color.r, record.color.g, record.color.b, record.color.a)) end
                if record.material and ent.SetMaterial then ent:SetMaterial(record.material) end
                local phys = ent:GetPhysicsObject()
                if IsValid(phys) then phys:EnableMotion(not record.frozen) end
                Containers.Get(ent)
                Containers.Publish(ent)
                made = made + 1
            end
        end
    end
    return made
end

hook.Add("InitPostEntity", "OGPInventory.Permanent", function() Permanent.Respawn() end)
hook.Add("PostCleanupMap", "OGPInventory.Permanent", function() timer.Simple(0, Permanent.Respawn) end)

-- A permanent container frozen with the physgun is where it stays (when the setting says so).
hook.Add("OnPhysgunFreeze", "OGPInventory.Permanent", function(_, _, ent)
    if Config.permanent_moves and Permanent.Is(ent) then
        timer.Simple(0, function() if IsValid(ent) then Permanent.Update(ent) end end)
    end
end)

-- The context menu ---------------------------------------------------------------------------------------------------------------------------------

function Permanent.CanManage(ply, ent)
    if not IsValid(ply) or not IsValid(ent) or not Containers.Find(ent) then return false end
    if not Inventory.May(ply, Inventory.MANAGE) then return false end
    return hook.Run("OGPInventory.CanMakePermanent", ply, ent) ~= false
end
