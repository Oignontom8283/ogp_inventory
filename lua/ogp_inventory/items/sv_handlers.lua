-- The handlers that come with the inventory: props, other entities, weapons and ammunition. Food and the rest are for the addons that bring
-- them (see sv_items.lua for how to add a handler).

local Inventory = OGP.Inventory
local Config = Inventory.Config

local function deepCopy(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local copy = {}
    seen[value] = copy
    for k, v in pairs(value) do copy[deepCopy(k, seen)] = deepCopy(v, seen) end
    return copy
end
Inventory.DeepCopy = deepCopy

-- Props and other entities: everything the game's duplicator keeps (model, skin, color, material, bodygroups, the settings of the entity...)
-- is kept, and gives the object back as it was. A picked up object comes back free, where the player puts it.

local function weightOf(ent)
    local phys = ent.GetPhysicsObject and ent:GetPhysicsObject()
    if phys and IsValid(phys) and phys.GetMass then return phys:GetMass() end
    return 1
end

local function copyOf(ent)
    if not duplicator or not duplicator.CopyEntTable then return nil end
    local data = duplicator.CopyEntTable(ent)
    if type(data) ~= "table" then return nil end
    data = deepCopy(data)
    data.Pos, data.Angle, data.m_tOutputs = nil, nil, nil
    for _, physics in pairs(data.PhysicsObjects or {}) do
        if type(physics) == "table" then physics.Frozen, physics.Sleep = nil, nil end
    end
    return data
end

-- Who owns a prop, kept with it while it is in an inventory (a player's or a container's): the SteamID64 of the player the prop protection
-- names (nil: nobody). The key is taken off the copy before the duplicator sees it.
local OWNER_KEY = "OGPInvOwner"

local function ownerOf(ent)
    local owner = ent.CPPIGetOwner and ent:CPPIGetOwner()
    if IsValid(owner) and owner.SteamID64 then return owner:SteamID64() end
    return nil
end

-- The player a placed prop belongs to: its owner when they are on the server, else the player who puts it down.
function Inventory.OwnerToRestore(item, ply)
    local id = type(item.data) == "table" and item.data[OWNER_KEY] or nil
    if id and player and player.GetBySteamID64 then
        local owner = player.GetBySteamID64(id)
        if IsValid(owner) then return owner end
    end
    return ply
end

local function storeEntity(ent)
    -- a container: what it holds goes with it (the duplicator modifier of containers/sv_permanent.lua), and weighs with it
    local Containers = Inventory.Containers
    local store = Containers and Containers.Find and Containers.Find(ent) and Containers.Get(ent)
    if store and Containers.Stash then Containers.Stash(ent) end
    local data = copyOf(ent)
    if not data then return nil, "this entity cannot be copied" end
    data[OWNER_KEY] = ownerOf(ent)
    local model = ent:GetModel() or ""
    local weight = weightOf(ent)
    if store then
        for _, item in ipairs(store.inv.items) do weight = weight + (item.weight or 0) * (item.count or 1) end
    end
    return data, { name = Inventory.NiceName(ent:GetClass(), model), model = model, weight = weight, class = ent:GetClass(), container = store ~= nil }
end

local function restoreEntity(item, ply, pos, ang)
    if not duplicator or not duplicator.CreateEntityFromTable then return nil end
    local data = deepCopy(item.data)
    data[OWNER_KEY] = nil
    data.Pos, data.Angle = pos, ang
    local ent = duplicator.CreateEntityFromTable(ply, data)
    if not IsValid(ent) then return nil end
    -- what the duplicator keeps apart from the entity (color, material, the contents of a container...), as a paste does
    if duplicator.ApplyEntityModifiers then pcall(duplicator.ApplyEntityModifiers, ply, ent) end
    if duplicator.ApplyBoneModifiers then pcall(duplicator.ApplyBoneModifiers, ply, ent) end
    return ent
end

Inventory.RegisterHandler("ogp_inventory.prop", {
    priority = 0, category = "props",
    match = function(ent)
        local class = ent:GetClass()
        return class == "prop_physics" or class == "prop_physics_multiplayer" or class == "prop_physics_respawnable"
    end,
    Store = storeEntity, Restore = restoreEntity,
})

Inventory.RegisterHandler("ogp_inventory.entity", {
    priority = -10, category = "entities",
    match = function(ent)
        return not ent:IsWeapon() and duplicator ~= nil and duplicator.IsAllowed ~= nil and duplicator.IsAllowed(ent:GetClass()) == true
    end,
    Store = storeEntity, Restore = restoreEntity,
})

-- Weapons: the weapon and what is in its clips. One to a slot, since each has its own clips.

local function weaponName(class)
    local stored = weapons and weapons.Get and weapons.Get(class)
    if stored and type(stored.PrintName) == "string" and stored.PrintName ~= "" then return stored.PrintName end
    return class
end

Inventory.RegisterHandler("ogp_inventory.weapon", {
    priority = 5, category = "weapons", maxStack = 1,
    match = function(ent) return ent:IsWeapon() end,
    Store = function(ent)
        local model = ent:GetModel() or ""
        -- the column of the action bar a weapon belongs to is its own (Weapon:GetSlot, from 0), and its place in the column
        return { clip1 = ent:Clip1(), clip2 = ent:Clip2(), slot = ent:GetSlot(), slotPos = ent:GetSlotPos() },
            { name = weaponName(ent:GetClass()), model = model, weight = Config.weapon_weight, class = ent:GetClass() }
    end,
    Restore = function(item, ply, pos, ang)
        local ent = ents.Create(item.class)
        if not IsValid(ent) then return nil end
        ent:SetPos(pos)
        ent:SetAngles(ang)
        ent:Spawn()
        ent:Activate()
        if item.data.clip1 and item.data.clip1 >= 0 then ent:SetClip1(item.data.clip1) end
        if item.data.clip2 and item.data.clip2 >= 0 then ent:SetClip2(item.data.clip2) end
        return ent
    end,
    actions = {
        equip = {
            label = "Equip",
            CanRun = function(ply, item)
                if ply:HasWeapon(item.class) then return false, "you already carry one" end
                return true
            end,
            Run = function(ply, item)
                local weapon = ply:Give(item.class, true)
                if not IsValid(weapon) then return false, "the weapon could not be given" end
                if item.data.clip1 and item.data.clip1 >= 0 then weapon:SetClip1(item.data.clip1) end
                if item.data.clip2 and item.data.clip2 >= 0 then weapon:SetClip2(item.data.clip2) end
                return true
            end,
        },
    },
})

-- Ammunition: not an object of the world. The ammunition a player carries in the game (the reserve, shown in the action bar) can be put
-- in the inventory as a stack, and a stack can be equipped again. Every kind of ammunition the game knows is handled, including those of the
-- addons; they only need a model to be shown with.

Inventory.Ammo = Inventory.Ammo or {}
local Ammo = Inventory.Ammo

local models = {
    Pistol = "models/items/boxsrounds.mdl", SMG1 = "models/items/boxmrounds.mdl", AR2 = "models/items/combine_rifle_cartridge01.mdl",
    ["357"] = "models/items/357ammo.mdl", Buckshot = "models/items/boxbuckshot.mdl", XBowBolt = "models/items/crossbowrounds.mdl",
    RPG_Round = "models/weapons/w_missile_closed.mdl", SMG1_Grenade = "models/items/ar2_grenade.mdl", Grenade = "models/weapons/w_grenade.mdl",
    AR2AltFire = "models/items/combine_rifle_ammo01.mdl",
}
local DEFAULT_MODEL = "models/items/boxmrounds.mdl"

-- The model a kind of ammunition is shown with (an addon sets the one of its own).
function Ammo.SetModel(name, model)
    if type(name) ~= "string" or type(model) ~= "string" then error("OGP.Inventory.Ammo.SetModel: give the name of the ammunition and a model", 2) end
    models[name] = model
end

function Ammo.GetModel(name) return models[name] or DEFAULT_MODEL end

-- The kinds of ammunition the game knows now, by name.
function Ammo.Types()
    local list = {}
    if not game or not game.GetAmmoName then return list end
    for id = 1, 255 do
        local name = game.GetAmmoName(id)
        if not name then break end
        list[#list + 1] = name
    end
    return list
end

-- What the player carries in the game: { { name, count, model }, ... }, only the kinds they have some of.
function Ammo.Reserve(ply)
    local list = {}
    for _, name in ipairs(Ammo.Types()) do
        local count = ply:GetAmmoCount(name)
        if count > 0 then list[#list + 1] = { name = name, count = count, model = Ammo.GetModel(name) } end
    end
    return list
end

-- The item for some ammunition.
function Ammo.NewItem(name, count)
    local handler = Inventory.GetHandler("ogp_inventory.ammo")
    return Inventory.NewItem(handler, name, { ammo = name }, { name = name .. " ammunition", model = Ammo.GetModel(name), weight = Config.ammo_weight, count = count })
end

Inventory.RegisterHandler("ogp_inventory.ammo", {
    priority = 0, category = "ammo", -- nothing in the world matches it: it is made from the reserve of a player
    Restore = nil,
    actions = {
        equip = {
            label = "Equip",
            Run = function(ply, item, count)
                ply:GiveAmmo(count, item.data.ammo, true)
                return count
            end,
        },
    },
})
