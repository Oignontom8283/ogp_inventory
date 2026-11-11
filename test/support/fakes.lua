-- What the inventory asks of the game and the fake Garry's Mod of ogp_core does not have yet: the duplicator, the physics of an object, the
-- weapons of a player and the ammunition they carry, a trace, constraints. Each fake follows the game's own function (lua/includes/modules/
-- duplicator.lua, the Player and Entity metatables); the tests set the facts (a mass, a frozen object, an owner) on the objects.

local Fakes = {}

local function deepCopy(v)
    if type(v) ~= "table" then return v end
    local c = {}
    for k, x in pairs(v) do c[k] = deepCopy(x) end
    return c
end

-- The server's game. `classes` are the entity classes that exist (ents.Create gives NULL for the others).
function Fakes.server(world, env)
    local classes = {
        "prop_physics", "prop_physics_multiplayer", "prop_ragdoll", "func_door", "npc_citizen", "sent_ball", "weapon_pistol", "weapon_smg1",
        "my_food", "gmod_button", "prop_vehicle_jeep",
    }
    for _, class in ipairs(classes) do world.validClasses[class] = true end
    world.dupAllowed = { prop_physics = true, prop_physics_multiplayer = true, sent_ball = true, gmod_button = true }

    -- an entity as the game's has it: a mass, a model, an owner, a way to know where it comes from
    local create = env.ents.Create
    function env.ents.Create(class)
        local e = create(class)
        if not e.IsValid(e) then return e end
        e.mass, e.mapCreated, e.holder = 10, false, nil
        e.mins = env.Vector(-8, -8, -4)
        e.maxs = env.Vector(8, 8, 12)
        local phys = e:GetPhysicsObject()
        function phys.GetMass() return e.mass end
        function e:GetOwner() return self.holder or env.NULL end
        function e:CreatedByMap() return self.mapCreated end
        function e:IsWeapon() return string.sub(self.class, 1, 7) == "weapon_" end
        function e:IsVehicle() return string.sub(self.class, 1, 11) == "prop_vehicle" end
        function e:OBBMins() return self.mins end
        function e:SetColor(c) self.color = c end
        function e:SetSkin(s) self.skin = s end
        function e:GetPrintName() return self.printName or self.class end
        function e:GetSlot() return self.slot or 1 end
        function e:GetSlotPos() return self.slotPos or 0 end
        function e:Clip1() return self.clip1 or 0 end
        function e:Clip2() return self.clip2 or -1 end
        function e:SetClip1(n) self.clip1 = n end
        function e:SetClip2(n) self.clip2 = n end
        return e
    end

    local modifiers = {}
    env.duplicator = {
        IsAllowed = function(class) return world.dupAllowed[class] end,
        -- the modifiers of entities, as the game keeps them (EntityMods) and gives them back on a paste
        RegisterEntityModifier = function(name, fn) modifiers[name] = fn end,
        StoreEntityModifier = function(ent, name, data)
            ent.mods = ent.mods or {}
            ent.mods[name] = deepCopy(data)
        end,
        ApplyEntityModifiers = function(ply, ent)
            for name, data in pairs(ent.mods or {}) do
                if modifiers[name] then modifiers[name](ply, ent, data) end
            end
        end,
        CopyEntTable = function(ent)
            return {
                Class = ent:GetClass(), Model = ent:GetModel(), Pos = ent:GetPos(), Angle = ent:GetAngles(), Skin = ent.skin or 0,
                Color = ent.color, m_tOutputs = { x = 1 }, EntityMods = deepCopy(ent.mods),
                PhysicsObjects = { [0] = { Pos = env.Vector(0, 0, 0), Angle = env.Angle(), Frozen = false, Sleep = true } },
            }
        end,
        CreateEntityFromTable = function(ply, data)
            if not world.dupAllowed[data.Class] then return nil end
            local ent = env.ents.Create(data.Class)
            if not ent:IsValid() then return ent end
            ent:SetModel(data.Model)
            ent:SetPos(data.Pos)
            ent:SetAngles(data.Angle)
            ent.skin, ent.color, ent.mods = data.Skin, data.Color, deepCopy(data.EntityMods)
            ent:Spawn()
            return ent
        end,
    }

    env.constraint = { HasConstraints = function(ent) return ent.constrained == true end }
    env.weapons = { Get = function(class) return world.scriptedWeapons and world.scriptedWeapons[class] end }
    env.scripted_ents = { Get = function(class) return world.scriptedEnts and world.scriptedEnts[class] end }

    -- the game's ammunition, by number from 1
    world.ammoTypes = { "Pistol", "SMG1", "AR2", "357", "Buckshot", "XBowBolt", "RPG_Round", "SMG1_Grenade", "Grenade", "AR2AltFire" }
    env.game = env.game or {}
    function env.game.GetAmmoName(id) return world.ammoTypes[id] end

    -- a trace: where the player looks (a test sets ply.traceHit = { pos = ..., entity = ... })
    function env.util.TraceLine(t)
        local filter = t.filter
        local hit = filter and filter.traceHit
        if hit then return { HitPos = hit.pos or t.endpos, Entity = hit.entity or env.NULL, Hit = true } end
        return { HitPos = t.endpos, Entity = env.NULL, Hit = false }
    end
    function env.Entity(index)
        for _, e in ipairs(env.ents.GetAll()) do
            if e.index == index then return e end
        end
        return env.NULL
    end
    return env
end

-- FPP / DarkRP: the entity knows who owns it (CPPI). A test turns it on for an entity.
function Fakes.cppi(ent, owner)
    ent.cppiOwner = owner
    function ent:CPPIGetOwner() return self.cppiOwner end
    function ent:CPPISetOwner(p) self.cppiOwner = p end
end

-- Both realms: compressed text for the network
function Fakes.compress(env)
    env.util.Compress = function(text) return text end
    env.util.Decompress = function(text) return text end
    env.net.WriteData = env.net.WriteData or function(data) env.net.WriteString(data) end
    env.net.ReadData = env.net.ReadData or function() return env.net.ReadString() end
end

-- A player on the server: the weapons they carry, their ammunition, where they look.
function Fakes.player(ply, env, world)
    ply.ammo = {}
    ply.weapons = {}
    ply.pos = env.Vector(0, 0, 0)
    ply.eyeAngles = env.Angle(0, 90, 0)
    function ply:EyeAngles() return self.eyeAngles end
    function ply:GetAmmoCount(name) return self.ammo[name] or 0 end
    function ply:GiveAmmo(count, name) self.ammo[name] = (self.ammo[name] or 0) + count return count end
    function ply:RemoveAmmo(count, name) self.ammo[name] = math.max(0, (self.ammo[name] or 0) - count) end
    function ply:HasWeapon(class) return self:GetWeapon(class) ~= env.NULL end
    function ply:GetWeapon(class)
        for _, w in ipairs(self.weapons) do
            if w.class == class then return w end
        end
        return env.NULL
    end
    function ply:GetWeapons() return self.weapons end
    -- the weapon in the hand (a test sets ply.activeWeapon)
    function ply:GetActiveWeapon() return self.activeWeapon or env.NULL end
    function ply:Give(class)
        local weapon = env.ents.Create(class)
        if not weapon:IsValid() then return env.NULL end
        weapon:Spawn()
        weapon.holder = self
        self.weapons[#self.weapons + 1] = weapon
        self.gaveDuring = (self.OGPGiving or 0) > 0
        return weapon
    end
    function ply:StripWeapon(class)
        for i, w in ipairs(self.weapons) do
            if w.class == class then
                table.remove(self.weapons, i)
                w:Remove()
                return
            end
        end
    end
end

return Fakes
