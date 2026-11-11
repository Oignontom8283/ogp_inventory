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
    if def.display and CLIENT then
        -- what is on display stands on top, turning slowly, never bigger than about a crate
        function ENT:Draw()
            self:DrawModel()
            local model = self:GetNW2String("OGPInv.Show", "")
            local shown = self.OGPShown
            if model == "" then
                if IsValid(shown) then shown:Remove() end
                return
            end
            if not IsValid(shown) or shown.OGPModel ~= model then
                if IsValid(shown) then shown:Remove() end
                shown = ClientsideModel(model, RENDERGROUP_OPAQUE)
                if not IsValid(shown) then return end
                shown:SetNoDraw(true)
                shown.OGPModel = model
                local size = shown:OBBMaxs() - shown:OBBMins()
                local biggest = math.max(size.x, size.y, size.z, 1)
                shown.OGPScale = biggest > 24 and 24 / biggest or 1
                shown:SetModelScale(shown.OGPScale, 0)
                self.OGPShown = shown
            end
            local center, top = self:OBBCenter(), self:OBBMaxs().z
            local ang = self:GetAngles()
            ang:RotateAroundAxis(ang:Up(), (CurTime() * 30) % 360)
            local lift = -shown:OBBMins().z * shown.OGPScale + 0.5
            shown:SetPos(self:LocalToWorld(Vector(center.x, center.y, top)) + self:GetUp() * lift)
            shown:SetAngles(ang)
            shown:SetupBones()
            shown:DrawModel()
        end
        function ENT:OnRemove()
            if IsValid(self.OGPShown) then self.OGPShown:Remove() end
        end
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
            fill = def.fill, refill = def.refill, onClose = def.onClose, CanOpen = def.CanOpen, denySound = def.denySound, display = def.display,
        })
    end
end

-- The types ---------------------------------------------------------------------------------------------------------------------------------------

-- Only the owner (and an admin) opens it; a container nobody owns is anyone's.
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

-- What is put in it is destroyed when it is closed.
local function destroyOnClose(ent, store)
    if #store.inv.items == 0 then return end
    store.inv.items = {}
    store.holder.changed()
    ent:EmitSound("MetalVehicle.ImpactSoft")
    sparks(ent)
end

-- Every model and sound here is of the game itself (Half-Life 2 and Garry's Mod): nothing of another addon.
local WOOD = { open = "physics/wood/wood_box_impact_soft1.wav", close = "physics/wood/wood_box_impact_soft3.wav" }
local CARDBOARD = { open = "physics/cardboard/cardboard_box_impact_soft1.wav", close = "physics/cardboard/cardboard_box_impact_soft2.wav" }
local PLASTIC = { open = "physics/plastic/plastic_box_impact_soft1.wav", close = "physics/plastic/plastic_box_impact_soft2.wav" }
local METAL_DOOR = { open = "doors/door_metal_thin_open1.wav", close = "doors/door_metal_thin_close2.wav" }
local HEAVY_DOOR = { open = "doors/door_metal_medium_open1.wav", close = "doors/door_metal_medium_close1.wav" }
local LOCKER = { open = "doors/door_metal_thin_open1.wav", close = "doors/door_metal_thin_close2.wav" }
local DRAWER = { open = "physics/wood/wood_furniture_impact_soft1.wav", close = "physics/wood/wood_furniture_impact_soft2.wav" }
local AMMO_CRATE = { open = "items/ammocrate_open.wav", close = "items/ammocrate_close.wav" }
local CRATE_ANIM = { open = "Open", close = "Close" }

Types.Add("basic", { file = true,
    name = "Crate", model = "models/props_junk/wood_crate001a.mdl", cells = 12,
    description = "A wooden crate for anything.", sounds = WOOD,
})

Types.Add("double", { file = true,
    name = "Double Crate", model = "models/props_junk/wood_crate002a.mdl", cells = 24,
    description = "A long wooden crate, twice the room.", sounds = WOOD,
})

Types.Add("box", { file = true,
    name = "Cardboard Box", model = "models/props_junk/cardboard_box004a.mdl", cells = 4,
    description = "A small box. Small enough to be carried, with what is in it.", sounds = CARDBOARD,
})

Types.Add("bigbox", { file = true,
    name = "Large Cardboard Box", model = "models/props_junk/cardboard_box001a.mdl", cells = 8,
    description = "A large cardboard box.", sounds = CARDBOARD,
})

Types.Add("plastic", { file = true,
    name = "Plastic Crate", model = "models/props_junk/plasticcrate01a.mdl", cells = 6,
    description = "An open plastic crate.", sounds = PLASTIC,
})

Types.Add("wardrobe", { file = true,
    name = "Wardrobe", model = "models/props_wasteland/controlroom_storagecloset001a.mdl", cells = 30,
    description = "A tall metal wardrobe.", sounds = LOCKER,
})

Types.Add("dresser", { file = true,
    name = "Dresser", model = "models/props_c17/furnituredresser001a.mdl", cells = 16,
    description = "A chest of drawers.", sounds = DRAWER,
})

Types.Add("cabinet", { file = true,
    name = "Filing Cabinet", model = "models/props_wasteland/controlroom_filecabinet002a.mdl", cells = 12,
    description = "A metal filing cabinet.", sounds = METAL_DOOR,
})

Types.Add("lockers", { file = true,
    name = "Personal Lockers", model = "models/props_c17/lockers001a.mdl", cells = 24,
    description = "Only the owner can open these.", sounds = LOCKER,
    CanOpen = ownerOnly, denySound = "doors/default_locked.wav",
})

Types.Add("fridge", { file = true,
    name = "Fridge", model = "models/props_c17/furniturefridge001a.mdl", cells = 12, categories = { "consumables" },
    description = "Food and drinks only.", sounds = HEAVY_DOOR,
})

Types.Add("weapons", { file = true,
    name = "Weapon Crate", model = "models/items/ammocrate_rockets.mdl", cells = 12, categories = { "weapons" },
    description = "Weapons only.", sounds = AMMO_CRATE, sequences = CRATE_ANIM,
})

Types.Add("ammo", { file = true,
    name = "Ammo Crate", model = "models/items/ammocrate_smg1.mdl", cells = 12, categories = { "ammo" },
    description = "Ammunition only.", sounds = AMMO_CRATE, sequences = CRATE_ANIM,
})

Types.Add("supply", { file = true,
    name = "Supply Crate", model = "models/items/ammocrate_grenade.mdl", cells = 18,
    description = "A military crate for anything.", sounds = AMMO_CRATE, sequences = CRATE_ANIM,
})

local ARMORY_WEAPONS = { "weapon_crowbar", "weapon_pistol", "weapon_357", "weapon_smg1", "weapon_ar2", "weapon_shotgun", "weapon_stunstick" }
local ARMORY_AMMO = { { "Pistol", 64 }, { "357", 32 }, { "SMG1", 64 }, { "AR2", 64 }, { "Buckshot", 32 } }

Types.Add("armory", { file = true,
    name = "Armory", model = "models/items/ammocrate_ar2.mdl", cells = 12, admin = true,
    description = "Gear yourself up. Things can be taken, not put back.",
    noInput = true, refill = true, sounds = AMMO_CRATE, sequences = CRATE_ANIM,
    fill = function(ent)
        for _, class in ipairs(ARMORY_WEAPONS) do Containers.AddWeapon(ent, class) end
        for _, ammo in ipairs(ARMORY_AMMO) do Containers.AddAmmo(ent, ammo[1], ammo[2]) end
    end,
})

Types.Add("mega", { file = true,
    name = "Mega Container", model = "models/props_lab/partsbin01.mdl", cells = 60, admin = true,
    description = "Can store a lot of things.", sounds = HEAVY_DOOR,
})

Types.Add("dumpster", { file = true,
    name = "Dumpster", model = "models/props_junk/trashdumpster01a.mdl", cells = 12,
    description = "Destroys what is put in it when it is closed.", sounds = HEAVY_DOOR, onClose = destroyOnClose,
})

Types.Add("trashbin", { file = true,
    name = "Trash Bin", model = "models/props_junk/trashbin01a.mdl", cells = 4,
    description = "Destroys what is put in it when it is closed.", sounds = PLASTIC, onClose = destroyOnClose,
})

local LOOT = { { "Pistol", 18 }, { "SMG1", 45 }, { "AR2", 30 }, { "357", 6 }, { "Buckshot", 6 }, { "XBowBolt", 3 }, { "Grenade", 1 } }

Types.Add("loot", { file = true,
    name = "Random Loot", model = "models/items/item_item_crate.mdl", cells = 6,
    description = "A cache of random loot. It is gone when it is empty.", consumable = true, sounds = WOOD,
    fill = function(ent)
        for _ = 1, math.random(2, 5) do
            local pick = LOOT[math.random(#LOOT)]
            Containers.AddAmmo(ent, pick[1], pick[2] * math.random(1, 3))
        end
    end,
})

Types.Add("suitcase", { file = true,
    name = "Suitcase", model = "models/weapons/w_suitcase_passenger.mdl", cells = 8,
    description = "Carried with what is in it.", sounds = { open = "items/ammo_pickup.wav", close = "items/ammo_pickup.wav" },
    collision = COLLISION_GROUP_WEAPON,
})

-- Not quite a container: one cell, and what is in it stands on top, turning slowly.
Types.Add("display", { file = true,
    name = "Display Table", model = "models/props_c17/furnituretable002a.mdl", cells = 1,
    description = "Shows what is put on it.", sounds = WOOD, display = true,
})
