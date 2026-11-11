-- The containers that come with the addon: crates, a mega container, an ammunition crate, an armory, a footlocker, a dumpster, a loot cache,
-- chests with a lid. Each is an entity of the spawn menu (category "OGP Inventory", class ogp_ct_<id>) made from one description. The ones of the
-- addon have a file of their own in lua/entities/ (the way the game finds entities for sure); one added by another addon is registered here.
--
--   OGP.Inventory.Containers.Types.Add("my_crate", {
--       name = "My Crate", model = "models/props_junk/wood_crate001a.mdl", fallback = "models/props_junk/wood_crate002a.mdl",   -- (used when the model is missing)
--       cells = 12, description = "What it is.", admin = false,
--       sounds = { open = "...", close = "..." }, sequences = { open = "Open", close = "Close" }, lid = { bone = "lid", angle = -90 },
--       categories = { "ammo" }, noInput = false, consumable = false, fill = function(ent, store) end, refill = false,
--       onClose = function(ent, store) end, CanOpen = function(ply, ent) end, denySound = "...",
--       wall = false,    -- spawned against a wall, frozen
--       box = { mins, maxs },   -- a physics box for a model that has none
--   })
--
-- The fields about what a chest does are the ones of Containers.Register (sv_containers.lua); an addon adds its own types the same way.

local Inventory = OGP.Inventory
Inventory.Containers = Inventory.Containers or {}
local Containers = Inventory.Containers
Containers.Types = Containers.Types or { list = {}, order = {} }
local Types = Containers.Types

local CATEGORY = "OGP Inventory"
local FALLBACK = "models/props_junk/wood_crate001a.mdl"

function Types.Class(id) return "ogp_ct_" .. id end

-- How far a player is from a container: from their eyes to the nearest point of it (a dumpster is opened from its side, not from its middle).
-- The server (to open, to keep open) and the client (its card, its halo) measure the same way.
function Containers.DistanceTo(ply, ent)
    local eye = ply.EyePos and ply:EyePos() or ply:GetPos()
    local point = ent.NearestPoint and ent:NearestPoint(eye) or ent:GetPos()
    return eye:Distance(point)
end
function Types.Get(id) return Types.list[id] end

-- The entity of a type: what it needs to appear, be held by the physics and be found by the registry.
local function spawnFunction(def)
    return function(_, ply, tr, class)
        if not tr or not tr.Hit then return end
        local ent = ents.Create(class)
        if not IsValid(ent) then return end
        ent:SetPos(tr.HitPos + tr.HitNormal * (def.lift or 1))
        if def.wall then
            ent:SetAngles(tr.HitNormal:Angle())
        else
            ent:SetAngles(Angle(0, math.Round(ply:EyeAngles().y) + 180, 0))
        end
        ent:Spawn()
        ent:Activate()
        if def.wall and IsValid(ent:GetPhysicsObject()) then ent:GetPhysicsObject():EnableMotion(false) end
        return ent
    end
end

-- What a container entity does when it appears (server).
function Containers.SetupEntity(ent, def)
    local model = def.model
    if not util.IsValidModel(model) then model = def.fallback or FALLBACK end
    if not util.IsValidModel(model) then model = FALLBACK end
    ent:SetModel(model)
    if def.box then
        ent:PhysicsInitBox(def.box[1], def.box[2])
        ent:SetCollisionBounds(def.box[1], def.box[2])
    else
        ent:PhysicsInit(SOLID_VPHYSICS)
    end
    ent:SetMoveType(MOVETYPE_VPHYSICS)
    ent:SetSolid(SOLID_VPHYSICS)
    ent:SetUseType(SIMPLE_USE)
    local phys = ent:GetPhysicsObject()
    if IsValid(phys) then phys:Wake() end
    if def.collision then ent:SetCollisionGroup(def.collision) end
    if Containers.Get then Containers.Get(ent) end
end

-- Fills the table of the entity of a type (ENT of its file in lua/entities/, or a new one) and returns it.
function Types.Entity(ENT, id)
    local def = Types.list[id]
    ENT.Type, ENT.Base = "anim", "base_anim"
    if not def then
        ENT.Spawnable = false
        return ENT
    end
    ENT.PrintName, ENT.Category, ENT.Spawnable, ENT.AdminOnly = def.name, CATEGORY, true, def.admin == true
    ENT.AutomaticFrameAdvance, ENT.OGPContainerType = true, id
    ENT.Information = def.description
    function ENT:Initialize()
        if SERVER then Containers.SetupEntity(self, def) end
    end
    -- at every tick while an animation plays (an anim entity's sequence only moves on when it thinks)
    function ENT:Think()
        if def.sequences then
            self:NextThink(CurTime())
            return true
        end
    end
    function ENT:OnDuplicated()
        if SERVER and Containers.ForgetCopy then Containers.ForgetCopy(self) end
    end
    ENT.SpawnFunction = spawnFunction(def)
    return ENT
end

function Types.Add(id, def)
    if type(id) ~= "string" or id == "" then error("OGP.Inventory.Containers.Types.Add: give an id", 2) end
    if type(def) ~= "table" or type(def.model) ~= "string" then error("OGP.Inventory.Containers.Types.Add('" .. id .. "'): give a model", 2) end
    def.id, def.class = id, Types.Class(id)
    if not Types.list[id] then Types.order[#Types.order + 1] = id end
    Types.list[id] = def

    if not def.file and scripted_ents and scripted_ents.Register then
        scripted_ents.Register(Types.Entity({}, id), def.class) -- the game also puts it in the spawn menu
    end

    if SERVER and Containers.Register then
        Containers.Register("ogp_inventory.type." .. id, {
            match = function(ent) return ent:GetClass() == def.class end,
            cells = def.cells, name = def.name, description = def.description, categories = def.categories,
            sounds = def.sounds, sequences = def.sequences, lid = def.lid, noInput = def.noInput, consumable = def.consumable,
            fill = def.fill, refill = def.refill, onClose = def.onClose, CanOpen = def.CanOpen, denySound = def.denySound,
        })
    end
end

-- The types ---------------------------------------------------------------------------------------------------------------------------------------

-- Only the owner (and an admin) opens it; a chest nobody owns is anyone's.
local function ownerOnly(ply, ent)
    local owner = ent.CPPIGetOwner and ent:CPPIGetOwner()
    if IsValid(owner) and owner ~= ply and not (ply.IsAdmin and ply:IsAdmin()) then return false, "that is not yours" end
    return true
end

local function sparks(ent)
    if not (EffectData and util and util.Effect) then return end
    local data = EffectData()
    data:SetOrigin(ent:WorldSpaceCenter())
    data:SetNormal(Vector(0, 0, 1))
    data:SetAngles(Angle(0, 0, 0))
    util.Effect("ManhackSparks", data)
end

Types.Add("basic", {
    file = true,
    name = "Basic Container", model = "models/props_junk/wood_crate001a.mdl", cells = 12,
    description = "A common supply container, nothing else.",
    sounds = { open = "doors/door_metal_thin_open1.wav", close = "doors/door_metal_thin_close2.wav" },
})

Types.Add("mega", {
    file = true,
    name = "Mega Container", model = "models/props_lab/partsbin01.mdl", cells = 60, admin = true,
    description = "Can store a lot of things.",
    sounds = { open = "doors/door_metal_medium_open1.wav", close = "doors/door_metal_medium_close1.wav" },
})

Types.Add("ammo", {
    file = true,
    name = "Ammo Crate", model = "models/Items/ammocrate_smg1.mdl", cells = 12, categories = { "ammo" },
    description = "Only ammunition goes in.",
    sounds = { open = "items/ammocrate_open.wav", close = "items/ammocrate_close.wav" },
    sequences = { open = "Open", close = "Close" },
})

local ARMORY_WEAPONS = { "weapon_crowbar", "weapon_pistol", "weapon_357", "weapon_smg1", "weapon_ar2", "weapon_shotgun", "weapon_stunstick" }
local ARMORY_AMMO = { { "Pistol", 64 }, { "357", 32 }, { "SMG1", 64 }, { "AR2", 64 }, { "Buckshot", 32 } }

Types.Add("armory", {
    file = true,
    name = "Armory", model = "models/Items/ammocrate_ar2.mdl", fallback = "models/Items/ammocrate_smg1.mdl", cells = 12, admin = true,
    description = "Gear yourself up. Things can be taken, not put back.",
    noInput = true, refill = true,
    sounds = { open = "items/ammocrate_open.wav", close = "items/ammocrate_close.wav" },
    sequences = { open = "Open", close = "Close" },
    fill = function(ent)
        for _, class in ipairs(ARMORY_WEAPONS) do Containers.AddWeapon(ent, class) end
        for _, ammo in ipairs(ARMORY_AMMO) do Containers.AddAmmo(ent, ammo[1], ammo[2]) end
    end,
})

Types.Add("footlocker", {
    file = true,
    name = "Footlocker", model = "models/props/cs_militia/footlocker01_closed.mdl", fallback = "models/props_junk/wood_crate002a.mdl", cells = 24,
    description = "Only the owner can open this.",
    sounds = { open = "Doors.FullOpen3", close = "Doors.FullClose3" },
    CanOpen = ownerOnly, denySound = "Door.Locked2",
})

Types.Add("dumpster", {
    file = true,
    name = "Dumpster", model = "models/props_junk/trashdumpster01a.mdl", cells = 12,
    description = "Trashes what you put in it when it is closed.",
    sounds = { open = "doors/door_metal_medium_open1.wav", close = "doors/door_metal_medium_close1.wav" },
    onClose = function(ent, store)
        if #store.inv.items == 0 then return end
        store.inv.items = {}
        store.holder.changed()
        ent:EmitSound("MetalVehicle.ImpactSoft")
        sparks(ent)
    end,
})

local LOOT = { { "Pistol", 18 }, { "SMG1", 45 }, { "AR2", 30 }, { "357", 6 }, { "Buckshot", 6 }, { "XBowBolt", 3 }, { "Grenade", 1 } }

Types.Add("loot", {
    file = true,
    name = "Random Loot", model = "models/items/item_item_crate.mdl", fallback = "models/props_junk/wood_crate002a.mdl", cells = 6,
    description = "A cache of random loot. It is gone when it is empty.",
    consumable = true,
    sounds = { open = "doors/door_metal_thin_open1.wav", close = "doors/door_metal_thin_close2.wav" },
    fill = function(ent)
        for _ = 1, math.random(2, 5) do
            local pick = LOOT[math.random(#LOOT)]
            Containers.AddAmmo(ent, pick[1], pick[2] * math.random(1, 3))
        end
    end,
})

Types.Add("chest", {
    file = true,
    name = "Chest", model = "models/mcmodelpack/entities/chest-new.mdl", fallback = "models/props_junk/wood_crate001a.mdl", cells = 18,
    description = "A chest with a lid.",
    sounds = { open = "mcbrew/chestopen.wav", close = "mcbrew/chestclose.wav" },
    lid = { bone = "lid", angle = -90 },
    box = { Vector(-15, -15, 0), Vector(15, 15, 32) },
})

Types.Add("bigchest", {
    file = true,
    name = "Big Chest", model = "models/mcmodelpack/entities/bigchest-new.mdl", fallback = "models/props_junk/wood_crate002a.mdl", cells = 36,
    description = "A big chest with a lid.",
    sounds = { open = "mcbrew/chestopen.wav", close = "mcbrew/chestclose.wav" },
    lid = { bone = "lid", angle = -90 },
    box = { Vector(-15, -33.5, 0), Vector(15, 33.5, 32) },
})

Types.Add("suitcase", {
    file = true,
    name = "Portable Container", model = "models/weapons/w_suitcase_passenger.mdl", fallback = "models/props_junk/wood_crate001a.mdl", cells = 12,
    description = "A suitcase for your extra things.",
    sounds = { open = "Player.WeaponSelectionClose", close = "Player.WeaponSelected" },
    collision = COLLISION_GROUP_WEAPON,
})
