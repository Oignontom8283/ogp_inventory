return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    local CLASSES = {
        "ogp_ct_basic", "ogp_ct_double", "ogp_ct_box", "ogp_ct_bigbox", "ogp_ct_plastic", "ogp_ct_wardrobe", "ogp_ct_dresser", "ogp_ct_cabinet",
        "ogp_ct_lockers", "ogp_ct_fridge", "ogp_ct_weapons", "ogp_ct_ammo", "ogp_ct_supply", "ogp_ct_armory", "ogp_ct_mega", "ogp_ct_dumpster",
        "ogp_ct_trashbin", "ogp_ct_loot", "ogp_ct_suitcase", "ogp_ct_display", "ogp_ct_lidtest",
        "weapon_crowbar", "weapon_357", "weapon_ar2", "weapon_shotgun", "weapon_stunstick",
    }

    -- a player and a container of that type near them
    local function with(id, opts)
        local world, server, client, ply, Inv = setup({ ui = true })
        for _, class in ipairs(CLASSES) do world.validClasses[class] = true end
        local ent = server.env.ents.Create("ogp_ct_" .. id)
        ent:SetModel("models/x.mdl")
        ent:SetPos(server.env.Vector(60, 0, 0))
        ent:Spawn()
        if opts and opts.sequences then ent.sequences = opts.sequences end
        if opts and opts.bones then ent.bones = opts.bones end
        return world, server, client, ply, Inv, ent
    end

    local function copy(list)
        local out = {}
        for i, v in ipairs(list) do out[i] = v end
        return out
    end

    local function names(items)
        local list = {}
        for _, it in ipairs(items) do list[#list + 1] = (it.class or it.name) .. "x" .. it.count end
        table.sort(list)
        return table.concat(list, ",")
    end

    T.test("every container of the addon is known to the registry with its size, name and description, and is a spawnable entity of the game", function()
        local _, _, _, _, Inv, ent = with("basic")
        local Types = Inv.Containers.Types
        T.truthy(#Types.order >= 10, "plenty of types")
        T.eq(Types.Class("basic"), "ogp_ct_basic")
        for _, id in ipairs(Types.order) do
            local def = Types.Get(id)
            T.truthy(def.name and def.model and def.cells > 0 and def.description, id .. " is described")
        end
        local found = Inv.Containers.Find(ent)
        T.truthy(found, "the entity is a container")
        T.eq(Inv.Containers.Get(ent).cellCount, 12)
        T.eq(Inv.Containers.Get(ent).name, "Crate")
        T.eq(ent:GetNW2String("OGPInv.Desc"), "A wooden crate for anything.")
        T.truthy(#Types.order >= 20, "the list asked for: crates, boxes, furniture, crates of weapons and ammunition, a display")
        for _, id in ipairs(Types.order) do
            T.falsy(string.find(Types.Get(id).model, "mcmodelpack", 1, true), id .. ": a model of the game itself")
            for _, sound in pairs(Types.Get(id).sounds or {}) do T.falsy(string.find(sound, "mcbrew", 1, true), id .. ": a sound of the game itself") end
        end
    end)

    T.test("opening makes the sound of the container, closing the other, and only when the first one opens and the last one leaves", function()
        local world, server, _, ply, Inv, ent = with("basic")
        Inv.Containers.Open(ply, ent)
        T.eq(table.concat(ent.sounds, "|"), "physics/wood/wood_box_impact_soft1.wav")
        Inv.Containers.Open(ply, ent) -- the same player again: nothing more
        T.eq(#ent.sounds, 1)
        T.eq(ent:GetNW2Entity("OGPInv.User"), ply, "who has it open is told")
        Inv.Containers.Close(ply)
        T.eq(ent.sounds[2], "physics/wood/wood_box_impact_soft3.wav")
        T.eq(#ent.sounds, 2)
    end)

    T.test("a container with an animation plays it when it opens and when it closes", function()
        local _, _, _, ply, Inv, ent = with("ammo", { sequences = { Open = 4, Close = 5 } })
        Inv.Containers.Open(ply, ent)
        T.eq(ent.sequence, 4)
        Inv.Containers.Close(ply)
        T.eq(ent.sequence, 5)
    end)

    T.test("a lid swings open and shut, a little at each frame", function()
        -- a type of another addon, with a lid
        local world, server, _, ply, Inv, ent
        do
            world, server, _, ply, Inv = setup({ ui = true })
            Inv.Containers.Types.Add("lidtest", { name = "Lid", model = "models/x.mdl", cells = 4, description = "x", lid = { bone = "lid", angle = -90 } })
            world.validClasses.ogp_ct_lidtest = true
            ent = server.env.ents.Create("ogp_ct_lidtest")
            ent:SetModel("models/x.mdl")
            ent:SetPos(server.env.Vector(60, 0, 0))
            ent:Spawn()
            ent.bones = { lid = 7 }
        end
        Inv.Containers.Open(ply, ent)
        server.env.hook.Run("Think")
        local first = ent.boneAngles[7].r
        T.truthy(first < 0 and first > -90, "on its way")
        for _ = 1, 200 do server.env.hook.Run("Think") end
        T.eq(ent.boneAngles[7].r, -90, "open")
        Inv.Containers.Close(ply)
        for _ = 1, 200 do server.env.hook.Run("Think") end
        T.eq(ent.boneAngles[7].r, 0, "shut")
    end)

    T.test("the use key closes the container it opened", function()
        local world, server, _, ply, Inv, ent = with("basic")
        server.env.hook.Run("PlayerUse", ply, ent)
        T.eq(Inv.Containers.Opened(ply), ent)
        world.time = world.time + 1
        T.eq(server.env.hook.Run("PlayerUse", ply, ent), false)
        T.eq(Inv.Containers.Opened(ply), nil, "closed by the same key")
    end)

    T.test("an ammunition crate takes ammunition and nothing else", function()
        local world, server, _, ply, Inv, ent = with("ammo")
        local store = Inv.Containers.Get(ent)
        local ok = Inv.AddTo(store.holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "crate", {}, { model = "models/crate.mdl", count = 1, weight = 1 }))
        T.falsy(ok, "a crate is refused")
        local ammo = Inv.AddTo(store.holder, Inv.Ammo.NewItem("Pistol", 30))
        T.truthy(ammo, "ammunition goes in")
    end)

    T.test("the armory is full when it opens, nothing can be put in it, and it is full again at the next opening", function()
        local world, server, client, ply, Inv, ent = with("armory")
        Inv.Containers.Open(ply, ent)
        world:Flush()
        local items = Inv.Containers.Items(ent)
        T.truthy(#items >= 10, "weapons and ammunition: " .. names(items))
        local classes = {}
        for _, it in ipairs(items) do classes[it.class] = true end
        T.truthy(classes.weapon_pistol and classes.SMG1, "a pistol and ammunition for it")

        Inv.Add(ply, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 1, weight = 1 }))
        local brick = Inv.Items(ply)[1]
        local ok, why = Inv.Containers.Move(ply, false, brick.slot, true, nil, 1)
        T.falsy(ok)
        T.contains(why, "nothing can be put")
        T.eq(#Inv.Items(ply), 1, "it stays")

        -- everything taken
        for _, it in ipairs(copy(items)) do Inv.Containers.Move(ply, true, it.slot, false, nil, it.count) end
        T.eq(#Inv.Containers.Items(ent), 0, "nothing left")
        Inv.Containers.Close(ply)
        Inv.Containers.Open(ply, ent)
        T.truthy(#Inv.Containers.Items(ent) >= 10, "full again")
    end)

    T.test("a dumpster destroys what is in it when it is closed", function()
        local world, server, _, ply, Inv, ent = with("dumpster")
        Inv.Containers.Open(ply, ent)
        Inv.AddTo(Inv.Containers.Get(ent).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 3, weight = 1 }))
        T.eq(#Inv.Containers.Items(ent), 1)
        Inv.Containers.Close(ply)
        T.eq(#Inv.Containers.Items(ent), 0, "gone")
        T.eq(ent.sounds[#ent.sounds], "MetalVehicle.ImpactSoft")
    end)

    T.test("a loot cache comes with random ammunition and is gone when it is emptied", function()
        local world, server, _, ply, Inv, ent = with("loot")
        local items = Inv.Containers.Items(ent)
        T.truthy(#items >= 1, "something in it")
        Inv.Containers.Open(ply, ent)
        for _, it in ipairs(copy(items)) do Inv.Containers.Move(ply, true, it.slot, false, nil, it.count) end
        world.time = world.time + 1
        world:Flush()
        T.falsy(ent:IsValid(), "gone")
    end)

    T.test("personal lockers are opened by their owner, not by another player; the refusal makes a sound", function()
        local world, server, _, ply, Inv, ent = with("lockers")
        local other = { IsValid = function() return true end, IsAdmin = function() return false end }
        ent.CPPIGetOwner = function() return other end
        local ok, why = Inv.Containers.Open(ply, ent)
        T.falsy(ok)
        T.eq(why, "that is not yours")
        server.env.hook.Run("PlayerUse", ply, ent)
        T.eq(ent.sounds[#ent.sounds], "doors/default_locked.wav")
        ent.CPPIGetOwner = function() return ply end
        world.time = world.time + 1
        T.truthy(Inv.Containers.Open(ply, ent), "the owner opens it")
    end)

    T.test("a small container picked up keeps what it holds, weighs with it, and gives it back when it is put down", function()
        local world, server, client, ply, Inv, ent = with("suitcase")
        world.dupAllowed.ogp_ct_suitcase = true
        ent:SetPos(server.env.Vector(40, 0, 0))
        local store = Inv.Containers.Get(ent)
        Inv.AddTo(store.holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 3, weight = 2 }), 4)
        local item = Inv.Take(ply, ent)
        T.truthy(item, "picked up")
        T.truthy(item.weight >= 6, "it weighs what it holds: " .. tostring(item.weight))
        T.falsy(ent:IsValid())
        local ok = Inv.Use(ply, item.id, "place", 1)
        local mine
        for _, it in ipairs(Inv.Items(ply)) do if it.class == "ogp_ct_suitcase" then mine = it end end
        local ok = Inv.Use(ply, mine.id, "place", 1)
        local back
        for _, e in ipairs(server.env.ents.FindByClass("ogp_ct_suitcase")) do if e:IsValid() then back = e end end
        T.truthy(back, "it is in the world again")
        local items = Inv.Containers.Items(back)
        T.eq(#items, 1, "with what it held")
        T.eq(items[1].count, 3)
        T.eq(items[1].slot, 4)
    end)

    T.test("something bigger than the size limit, a permanent container or one of the world cannot be picked up", function()
        local world, server, client, ply, Inv, ent = with("basic")
        world.dupAllowed.ogp_ct_basic = true
        ent:SetPos(server.env.Vector(40, 0, 0))
        ent.mins, ent.maxs = server.env.Vector(-20, -20, 0), server.env.Vector(20, 20, 40)
        local ok, why = Inv.Take(ply, ent)
        T.falsy(ok)
        T.eq(why, "that is too big to carry")
        Inv.Config.max_item_size = 0
        ent.OGPOwnerKind = "world"
        ok, why = Inv.Take(ply, ent)
        T.falsy(ok)
        T.eq(why, "that stays where it is")
        ent.OGPOwnerKind = nil
        T.truthy(Inv.Take(ply, ent), "no limit, nobody's: it goes in")
    end)

    T.test("a display table holds one thing and tells everyone what it shows", function()
        local world, server, client, ply, Inv, ent = with("display")
        local store = Inv.Containers.Get(ent)
        T.eq(store.cellCount, 1)
        T.eq(ent:GetNW2String("OGPInv.Show"), "", "nothing on it")
        Inv.AddTo(store.holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "vase", {}, { model = "models/vase.mdl", count = 1, weight = 1 }))
        T.eq(ent:GetNW2String("OGPInv.Show"), "models/vase.mdl")
        T.eq(ent:GetNW2String("OGPInv.ShowName"), "vase")
        local spec = client.env.OGP.Inventory.ContainerCard.CardSpec(ent)
        local said = false
        for _, stat in ipairs(spec.stats) do if stat[1] == "On display" and stat[2] == "vase" then said = true end end
        T.truthy(said, "its card says what is on it")
    end)
end
