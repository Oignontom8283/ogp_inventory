return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup = setupFor(Mock, root, coreRoot)

    local function findItem(Inv, ply, category)
        for _, it in ipairs(Inv.Items(ply)) do
            if it.category == category then return it end
        end
    end

    T.test("the ammunition carried goes in the inventory as a stack, and comes back to the reserve", function()
        local _, _, _, ply, Inv = setup()
        ply.ammo = { Pistol = 120, SMG1 = 50 }
        T.truthy(Inv.UnequipAmmo(ply, "Pistol", 100))
        T.eq(ply:GetAmmoCount("Pistol"), 56, "one stack at a time: 64 of the 100 asked, the rest stays carried")
        local stack = findItem(Inv, ply, "ammo")
        T.eq(stack.count, 64, "a slot holds 64 by default")
        T.eq(stack.model, "models/items/boxsrounds.mdl")
        T.eq(stack.name, "Pistol ammunition")
        T.eq(Inv.Usage(ply).slots, 1)
        T.truthy(Inv.UnequipAmmo(ply, "Pistol")) -- all that is left
        T.eq(ply:GetAmmoCount("Pistol"), 0)
        T.eq(Inv.Items(ply)[1].count, 64)
        T.eq(Inv.Items(ply)[2].count, 56, "the 56 left: a second slot")

        T.truthy(Inv.Use(ply, Inv.Items(ply)[1].id, "equip", 64))
        T.eq(ply:GetAmmoCount("Pistol"), 64)
        T.eq(#Inv.Items(ply), 1)
        T.truthy(Inv.Use(ply, Inv.Items(ply)[1].id, "equip", 10))
        T.eq(ply:GetAmmoCount("Pistol"), 74)
        T.eq(Inv.Items(ply)[1].count, 46, "some of a stack")
    end)

    T.test("ammunition that does not fit stays in the reserve", function()
        local _, _, _, ply, Inv = setup()
        ply.ammo = { Pistol = 50 }
        Inv.Config.slots = 1
        Inv.Config.max_weight = 0
        Inv.Add(ply, Inv.Ammo.NewItem("SMG1", 64))
        local ok, why = Inv.UnequipAmmo(ply, "Pistol", 50)
        T.eq(ok, false)
        T.contains(why, "full")
        T.eq(ply:GetAmmoCount("Pistol"), 50, "nothing was lost")
        T.eq((Inv.UnequipAmmo(ply, "AR2", 5)), false, "none of that carried")
    end)

    T.test("the weight of ammunition is the one of the file, and the weight limit counts it", function()
        local _, _, _, ply, Inv = setup()
        ply.ammo = { Pistol = 100 }
        Inv.Config.ammo_weight = 0.5
        Inv.Config.max_weight = 10
        T.eq((Inv.UnequipAmmo(ply, "Pistol", 100)), false)
        T.truthy(Inv.UnequipAmmo(ply, "Pistol", 20))
        T.eq(Inv.Usage(ply).weight, 10)
    end)

    T.test("every kind of ammunition of the game is known, the ones of addons too, with a model of their own if they set one", function()
        local world, _, _, ply, Inv = setup()
        T.truthy(#Inv.Ammo.Types() >= 10)
        world.ammoTypes[#world.ammoTypes + 1] = "MyLaser"
        ply.ammo.MyLaser = 12
        local reserve = Inv.Ammo.Reserve(ply)
        T.eq(#reserve, 1)
        T.eq(reserve[1].name, "MyLaser")
        T.eq(reserve[1].count, 12)
        T.eq(reserve[1].model, "models/items/boxmrounds.mdl", "a box for what has no model")
        Inv.Ammo.SetModel("MyLaser", "models/items/battery.mdl")
        T.eq(Inv.Ammo.Reserve(ply)[1].model, "models/items/battery.mdl")
        T.truthy(Inv.UnequipAmmo(ply, "MyLaser", 12))
        T.eq(findItem(Inv, ply, "ammo").model, "models/items/battery.mdl")
        T.raises(function() Inv.Ammo.SetModel("x") end, "give the name")
    end)

    T.test("a weapon on the floor is picked up with its clips, and equipped from the inventory", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        env.weapons.Get = function(class) return class == "weapon_pistol" and { PrintName = "Pistol" } or nil end
        local weapon = env.ents.Create("weapon_pistol")
        weapon:SetPos(env.Vector(30, 0, 0))
        weapon:Spawn()
        weapon.clip1, weapon.clip2 = 7, -1
        local item = Inv.Take(ply, weapon)
        T.truthy(item)
        T.eq(item.name, "Pistol")
        T.eq(item.category, "weapons")
        T.eq(item.weight, 3, "weapons have no mass: the weight of the file")
        T.eq(Inv.Items(ply)[1].data.clip1, 7)
        T.falsy(weapon:IsValid())

        T.truthy(Inv.Use(ply, Inv.Items(ply)[1].id, "equip", 1))
        T.truthy(ply:HasWeapon("weapon_pistol"))
        T.eq(ply:GetWeapon("weapon_pistol").clip1, 7, "with what was in the clip")
        T.eq(#Inv.Items(ply), 0)
    end)

    T.test("two weapons never share a slot, since each has its own clips", function()
        local _, server, _, ply, Inv = setup()
        for _ = 1, 3 do
            local w = server.env.ents.Create("weapon_pistol")
            w:Spawn()
            Inv.Take(ply, w)
        end
        T.eq(#Inv.Items(ply), 3)
    end)

    T.test("a weapon already carried cannot be equipped again; one held can be put in the inventory", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        ply:Give("weapon_smg1")
        ply:GetWeapon("weapon_smg1").clip1 = 25
        T.truthy(Inv.StoreWeapon(ply, "weapon_smg1"))
        T.falsy(ply:HasWeapon("weapon_smg1"))
        T.eq(Inv.Items(ply)[1].data.clip1, 25)
        T.eq((Inv.StoreWeapon(ply, "weapon_smg1")), false)

        ply:Give("weapon_smg1")
        local ok, why = Inv.Use(ply, Inv.Items(ply)[1].id, "equip", 1)
        T.eq(ok, false)
        T.contains(why, "already carry")
        T.eq(#Inv.Items(ply), 1, "it stays in the inventory")
    end)

    T.test("a weapon does not go in a full inventory, and stays in the hands", function()
        local _, _, _, ply, Inv = setup()
        Inv.Config.slots = 1
        Inv.Add(ply, Inv.Ammo.NewItem("SMG1", 5))
        ply:Give("weapon_smg1")
        local ok, why = Inv.StoreWeapon(ply, "weapon_smg1")
        T.eq(ok, false)
        T.contains(why, "full")
        T.truthy(ply:HasWeapon("weapon_smg1"))
    end)
end
