return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    local CLASSES = {
        "ogp_ct_basic", "ogp_ct_double", "ogp_ct_box", "ogp_ct_bigbox", "ogp_ct_plastic", "ogp_ct_wardrobe", "ogp_ct_dresser", "ogp_ct_cabinet",
        "ogp_ct_lockers", "ogp_ct_fridge", "ogp_ct_weapons", "ogp_ct_ammo", "ogp_ct_supply", "ogp_ct_armory", "ogp_ct_dumpster",
        "ogp_ct_trashbin", "ogp_ct_citybin", "ogp_ct_suitcase", "ogp_ct_display", "ogp_ct_lidtest", "ogp_ct_stock", "ogp_ct_cache",
        "weapon_crowbar", "weapon_357", "weapon_ar2", "weapon_shotgun", "weapon_stunstick",
    }

    local envOf = setmetatable({}, { __mode = "k" })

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
        envOf[ent] = Inv
        return world, server, client, ply, Inv, ent
    end

    -- something hits a container: what its entity does (the entity file is not loaded in the fake: its table is made the way the game makes it)
    local function fall(ent, thing)
        local Inv = envOf[ent]
        local ENT = Inv.Containers.Types.Entity({}, (string.gsub(ent:GetClass(), "^ogp_ct_", "")))
        if ENT.PhysicsCollide then ENT.PhysicsCollide(ent, { HitEntity = thing }) end
        return ENT.PhysicsCollide ~= nil
    end

    -- a type of another addon (the addon fills none of its own), and a container of it
    local function custom(id, def)
        local world, server, client, ply, Inv = setup({ ui = true })
        for _, class in ipairs(CLASSES) do world.validClasses[class] = true end
        world.validClasses["ogp_ct_" .. id] = true
        def.name, def.model, def.description = def.name or id, "models/x.mdl", "x"
        Inv.Containers.Types.Add(id, def)
        local ent = server.env.ents.Create("ogp_ct_" .. id)
        ent:SetModel("models/x.mdl")
        ent:SetPos(server.env.Vector(60, 0, 0))
        ent:Spawn()
        envOf[ent] = Inv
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
        T.eq(Types.Get("mega"), nil, "no mega container")
        T.eq(Types.Get("loot"), nil, "no loot cache")
        for _, id in ipairs(Types.order) do
            T.eq(Types.Get(id).fill, nil, id .. " comes with nothing in it")
        end
        T.eq(Types.Get("citybin").model, "models/props_trainstation/trashcan_indoor001b.mdl")
        local found = Inv.Containers.Find(ent)
        T.truthy(found, "the entity is a container")
        T.eq(Inv.Containers.Get(ent).cellCount, 12)
        T.eq(Inv.Containers.Get(ent).name, "Crate")
        T.eq(ent:GetNW2String("OGPInv.Desc"), "A wooden crate for anything.")
        T.truthy(#Types.order >= 19, "the list asked for: crates, boxes, furniture, crates of weapons and ammunition, a display")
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
        ply.traceHit = { entity = ent }
        local function tap()
            server.env.hook.Run("PlayerUse", ply, ent)
            server.env.hook.Run("KeyRelease", ply, server.env.IN_USE)
        end
        tap()
        T.eq(Inv.Containers.Opened(ply), ent)
        world.time = world.time + 1
        tap()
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

    T.test("a stock of another addon is full when it opens, nothing can be put in it, and it is full again at the next opening", function()
        local Containers
        local world, server, client, ply, Inv, ent = custom("stock", {
            cells = 12, noInput = true, refill = true,
            fill = function(e)
                for _, class in ipairs({ "weapon_crowbar", "weapon_pistol", "weapon_357", "weapon_smg1", "weapon_ar2", "weapon_shotgun", "weapon_stunstick" }) do
                    Containers.AddWeapon(e, class)
                end
                for _, ammo in ipairs({ { "Pistol", 64 }, { "357", 32 }, { "SMG1", 64 } }) do Containers.AddAmmo(e, ammo[1], ammo[2]) end
            end,
        })
        Containers = Inv.Containers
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

    T.test("the dumpster and the trash bin are plain containers: what is in them stays", function()
        for _, id in ipairs({ "dumpster", "trashbin" }) do
            local world, server, _, ply, Inv, ent = with(id)
            Inv.Containers.Open(ply, ent)
            Inv.AddTo(Inv.Containers.Get(ent).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 3, weight = 1 }))
            Inv.Containers.Close(ply)
            T.eq(#Inv.Containers.Items(ent), 1, id .. " keeps it")
            T.eq(Inv.Containers.Types.Get(id).onClose, nil)
        end
    end)

    T.test("a cache of another addon comes with ammunition and is gone when it is emptied", function()
        local Containers
        local world, server, _, ply, Inv, ent = custom("cache", {
            cells = 6, consumable = true,
            fill = function(e) Containers.AddAmmo(e, "Pistol", 18) Containers.AddAmmo(e, "SMG1", 45) end,
        })
        Containers = Inv.Containers
        Containers.Fill(ent)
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
        ply.traceHit = { entity = ent }
        server.env.hook.Run("PlayerUse", ply, ent)
        server.env.hook.Run("KeyRelease", ply, server.env.IN_USE)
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

    T.test("a display table holds several things, and tells everyone which models to draw on it, in the order of its cells", function()
        local world, server, client, ply, Inv, ent = with("display")
        local store = Inv.Containers.Get(ent)
        T.eq(store.cellCount, 8)
        T.eq(ent:GetNW2String("OGPInv.Shown"), "", "nothing on it")
        local handler = Inv.GetHandler("ogp_inventory.prop")
        Inv.AddTo(store.holder, Inv.NewItem(handler, "vase", {}, { model = "models/vase.mdl", count = 1, weight = 1 }), 3)
        Inv.AddTo(store.holder, Inv.NewItem(handler, "lamp", {}, { model = "models/lamp.mdl", count = 1, weight = 1 }), 1)
        Inv.AddTo(store.holder, Inv.NewItem(handler, "cup", {}, { model = "models/cup.mdl", count = 4, weight = 1 }), 2)
        T.eq(ent:GetNW2String("OGPInv.Shown"), "models/lamp.mdl|models/cup.mdl|models/vase.mdl", "by cell")
        local spec = client.env.OGP.Inventory.ContainerCard.CardSpec(ent)
        T.eq(spec.stats[1][2], "3/8")
    end)

    T.test("an open crate shows what is in it too, a closed one and a bin of the town show nothing, and no more than twelve things are sent", function()
        local _, _, _, _, Inv0, closed = with("basic")
        Inv0.AddTo(Inv0.Containers.Get(closed).holder, Inv0.NewItem(Inv0.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 1, weight = 1 }))
        T.eq(closed:GetNW2String("OGPInv.Shown", ""), "", "a closed crate shows nothing")
        for _, id in ipairs({ "basic", "double", "box", "bigbox" }) do T.eq(Inv0.Containers.Types.Get(id).show, nil, id) end
        T.eq(closed:GetNW2Int("OGPInv.ShowDistance"), 1000, "how far it is drawn: the setting of the server")
        local _, _, _, _, Inv, crate = with("plastic")
        local _, _, _, _, Inv2, bin = with("citybin")
        local store = Inv.Containers.Get(crate)
        local handler = Inv.GetHandler("ogp_inventory.prop")
        Inv.AddTo(store.holder, Inv.NewItem(handler, "brick", {}, { model = "models/brick.mdl", count = 1, weight = 1 }))
        T.eq(crate:GetNW2String("OGPInv.Shown"), "models/brick.mdl")
        Inv2.AddTo(Inv2.Containers.Get(bin).holder, Inv2.NewItem(Inv2.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 1, weight = 1 }))
        T.eq(bin:GetNW2String("OGPInv.Shown", ""), "", "it shows nothing")
        T.eq(Inv2.Containers.Types.Get("citybin").show, nil)
        local _, _, _, _, Inv3, big = custom("bigshow", { cells = 30, show = "heap" })
        local bigStore = Inv3.Containers.Get(big)
        local h3 = Inv3.GetHandler("ogp_inventory.prop")
        for i = 1, 20 do Inv3.AddTo(bigStore.holder, Inv3.NewItem(h3, "thing" .. i, {}, { model = "models/t" .. i .. ".mdl", count = 1, weight = 1 })) end
        local count = 0
        for _ in string.gmatch(big:GetNW2String("OGPInv.Shown"), "[^|]+") do count = count + 1 end
        T.eq(count, 12)
    end)

    T.test("where things go: on a table in rows inside its top, in a crate anyhow inside the opening, the same every time", function()
        local _, _, client = with("display")
        local Show = client.env.OGP.Inventory.Containers.Show
        local env = client.env
        local mins, maxs = env.Vector(-24, -16, 0), env.Vector(24, 16, 30)
        for count = 1, 12 do
            local places = Show.Layout("table", count, mins, maxs, nil, 1)
            T.eq(#places, count)
            for _, place in ipairs(places) do
                T.truthy(place.x >= mins.x and place.x <= maxs.x and place.y >= mins.y and place.y <= maxs.y, "inside the top")
                T.eq(place.z, 30, "on the top")
                T.truthy(place.fit > 0 and place.fit <= 30)
            end
        end
        local one, many = Show.Layout("table", 1, mins, maxs)[1], Show.Layout("table", 8, mins, maxs)
        T.truthy(math.abs(one.x) < 1 and math.abs(one.y) < 1, "a single thing in the middle")
        T.truthy(many[1].fit < one.fit, "smaller when there are many")
        local seen, n = {}, 0
        for _, place in ipairs(many) do seen[math.floor(place.x) .. "," .. math.floor(place.y)] = true end
        for _ in pairs(seen) do n = n + 1 end
        T.eq(n, 8, "each in a place of its own")

        local heap = Show.Layout("heap", 6, mins, maxs, 0.25, 7)
        local again = Show.Layout("heap", 6, mins, maxs, 0.25, 7)
        local other = Show.Layout("heap", 6, mins, maxs, 0.25, 8)
        local same, different = true, false
        for i, place in ipairs(heap) do
            T.truthy(place.x >= mins.x and place.x <= maxs.x and place.y >= mins.y and place.y <= maxs.y, "inside the opening")
            T.truthy(place.z >= 30 * 0.75 - 0.01 and place.z <= 30 + 5, "just below the top")
            if place.x ~= again[i].x or place.yaw ~= again[i].yaw then same = false end
            if place.x ~= other[i].x then different = true end
        end
        T.truthy(same, "the same heap every frame")
        T.truthy(different, "not the same for every crate")
        T.eq(#Show.Layout("heap", 0, mins, maxs), 0)
    end)

    -- a prop lying over the opening of `ent`
    local function over(server, ent, extra)
        local thing = server.env.ents.Create("prop_physics")
        thing:SetModel("models/props_c17/oildrum001.mdl")
        thing:SetPos(ent:GetPos() + server.env.Vector(0, 0, 20))
        thing:Spawn()
        for k, v in pairs(extra or {}) do thing[k] = v end
        return thing
    end

    T.test("only the City Trash Can and the Plastic Crate take what falls in them; no other container", function()
        local _, _, _, _, Inv = with("basic")
        local catching = {}
        for _, id in ipairs(Inv.Containers.Types.order) do
            if Inv.Containers.Types.Get(id).catch then catching[#catching + 1] = id end
        end
        table.sort(catching)
        T.eq(table.concat(catching, ","), "citybin,plastic")
        for _, id in ipairs({ "basic", "double", "box", "bigbox", "weapons", "ammo", "supply", "armory", "display", "dumpster", "trashbin" }) do
            local world, server, _, _, Inv2, ent = with(id)
            T.falsy(fall(ent, over(server, ent)), id .. " does not catch")
            T.eq((Inv2.Containers.Catch(ent, over(server, ent))), false, id .. " refuses")
        end
    end)

    T.test("a prop that falls in the plastic crate goes in it, and is gone from the world", function()
        local world, server, client, ply, Inv, ent = with("plastic")
        local thing = over(server, ent)
        fall(ent, thing)
        world:Flush()
        T.eq(#Inv.Containers.Items(ent), 1, "in the crate")
        T.eq(Inv.Containers.Items(ent)[1].class, "prop_physics")
        T.falsy(thing:IsValid(), "gone from the world")
        T.truthy(ent:GetNW2String("OGPInv.Shown") ~= "", "and shown in it")
        T.eq(ent.sounds[#ent.sounds], "physics/plastic/plastic_box_impact_soft2.wav")
    end)

    T.test("what a container does not take is left alone: beside it, held, frozen, too big, locked", function()
        local world, server, client, ply, Inv, ent = with("plastic")
        local function tried(thing)
            fall(ent, thing)
            world:Flush()
            return #Inv.Containers.Items(ent)
        end
        local beside = over(server, ent)
        beside:SetPos(ent:GetPos() + server.env.Vector(80, 0, 20))
        T.eq(tried(beside), 0, "beside it")
        local frozen = over(server, ent)
        frozen:GetPhysicsObject():EnableMotion(false)
        T.eq(tried(frozen), 0, "frozen")
        local big = over(server, ent, { maxs = server.env.Vector(40, 40, 60), mins = server.env.Vector(-40, -40, 0) })
        T.eq(tried(big), 0, "too big")
        local held = over(server, ent)
        held.IsPlayerHolding = function() return true end
        T.eq(tried(held), 0, "held with the physics gun")
        Inv.Containers.SetLocked(ent, true, ply)
        T.eq(tried(over(server, ent)), 0, "locked: nothing")
    end)

    T.test("the plastic crate takes a weapon that falls in it; a take-only container takes nothing; a crate does not take a crate", function()
        local world, server, _, ply, Inv, ent = with("plastic")
        local gun = server.env.ents.Create("weapon_pistol")
        gun:Spawn()
        gun:SetPos(ent:GetPos() + server.env.Vector(0, 0, 20))
        fall(ent, gun)
        world:Flush()
        T.eq(#Inv.Containers.Items(ent), 1, "the weapon is in")
        T.eq(Inv.Containers.Items(ent)[1].class, "weapon_pistol")

        local _, server2, _, _, Inv2, armory = custom("stock", { cells = 4, noInput = true, catch = true })
        local before = #Inv2.Containers.Items(armory)
        fall(armory, over(server2, armory))
        T.eq(#Inv2.Containers.Items(armory), before, "nothing can be put in")

        local _, server3, _, _, Inv3, crate = with("plastic")
        local box = server3.env.ents.Create("ogp_ct_box")
        box:SetModel("models/x.mdl")
        box:SetPos(crate:GetPos() + server3.env.Vector(0, 0, 20))
        box:Spawn()
        T.falsy((Inv3.Containers.Catch(crate, box)))
    end)

    T.test("anyone's prop goes in a container, keeps who owns it, and gets that owner back when it is put down (the one who puts it down if the owner is gone)", function()
        local world, server, _, ply, Inv, bin = with("citybin")
        bin.CPPIGetOwner = function() return ply end
        local owner = { IsValid = function() return true end, SteamID64 = function() return "76561190000000042" end }
        world.players[#world.players + 1] = owner
        local thing = over(server, bin)
        thing.CPPIGetOwner = function() return owner end
        fall(bin, thing)
        world:Flush()
        local item = Inv.Containers.Items(bin)[1]
        T.truthy(item, "in the bin")
        local stored = Inv.Containers.Get(bin).inv.items[1]
        T.eq(Inv.OwnerToRestore(stored, ply), owner, "its owner, while they are here")
        table.remove(world.players)
        T.eq(Inv.OwnerToRestore(stored, ply), ply, "the owner gone: the one who puts it down")
    end)

    T.test("a container with what it holds goes in an inventory, never in another container", function()
        local world, server, _, ply, Inv, box = with("box")
        local crate = server.env.ents.Create("ogp_ct_basic")
        crate:SetModel("models/x.mdl")
        crate:SetPos(ply:GetPos() + server.env.Vector(40, 0, 0))
        crate:Spawn()
        box:SetPos(ply:GetPos() + server.env.Vector(30, 0, 0))
        Inv.AddTo(Inv.Containers.Get(box).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 1, weight = 1 }))
        world.dupAllowed.ogp_ct_box = true
        local item = Inv.Take(ply, box)
        T.truthy(item, "the box in the inventory")
        T.truthy(item.container, "known as a container")
        T.truthy(Inv.Summary(item).container, "and the client is told")
        Inv.Containers.Open(ply, crate)
        local slot
        for _, it in ipairs(Inv.Items(ply)) do if it.container then slot = it.slot end end
        local ok, why = Inv.Containers.Move(ply, false, slot, true, nil, 1)
        T.falsy(ok)
        T.eq(why, "a container does not go in a container")
    end)

    T.test("the bin of the town takes what falls in it, and a wardrobe does not", function()
        local world, server, _, _, Inv, bin = with("citybin")
        fall(bin, over(server, bin))
        world:Flush()
        T.eq(#Inv.Containers.Items(bin), 1)
        local _, server2, _, _, Inv2, wardrobe = with("wardrobe")
        T.falsy(fall(wardrobe, over(server2, wardrobe)), "a wardrobe does not catch")
        T.eq((Inv2.Containers.Catch(wardrobe, over(server2, wardrobe))), false)
    end)

    T.test("the card says why the player cannot open a container instead of the key, and offers to carry only what can be carried", function()
        local world, server, client, ply, Inv, ent = with("lockers")
        local Card = client.env.OGP.Inventory.ContainerCard
        local me = client.env.LocalPlayer()
        me.group = "user"
        ent:GetPhysicsObject().GetMass = function() return 120 end -- a locker is heavy
        Inv.Containers.Get(ent)
        Inv.Containers.Publish(ent)
        local function hints() return table.concat(Card.CardSpec(ent).hints, " / ") end
        T.eq(hints(), "E: open", "nothing in the way; a heavy locker cannot be carried")
        ent:SetNW2Bool("OGPInv.Carry", true)
        T.eq(hints(), "E: open / Hold E: carry")
        local other = { IsValid = function() return true end }
        ent.CPPIGetOwner = function() return other end
        local ok, err = pcall(Inv.Containers.Publish, ent)
        T.truthy(ok, tostring(err))
        T.eq(Card.CardSpec(ent).hints[1], "Not yours", "the lockers of another player")
        ent.CPPIGetOwner = function() return me end
        Inv.Containers.Publish(ent)
        T.eq(Card.CardSpec(ent).hints[1], "E: open")
        Inv.Containers.SetLocked(ent, true, other)
        T.eq(Card.CardSpec(ent).hints[1], "Locked")
        Inv.Containers.SetLocked(ent, true, me)
        T.eq(Card.CardSpec(ent).hints[1], "E: open", "locked by the player")
    end)

    T.test("no container uses a model that the prop protection of DarkRP blocks by default", function()
        local _, _, _, _, Inv = with("basic")
        local blocked = {
            ["models/items/item_item_crate.mdl"] = true, ["models/props_junk/trashdumpster02.mdl"] = true,
            ["models/props_c17/consolebox01a.mdl"] = true, ["models/props_junk/gascan001a.mdl"] = true,
        }
        for _, id in ipairs(Inv.Containers.Types.order) do
            T.falsy(blocked[Inv.Containers.Types.Get(id).model], id .. " has a model that is blocked")
        end
    end)
end
