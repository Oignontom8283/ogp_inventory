return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)
    local Fakes = require("fakes")

    T.test("an object is picked up with all its data, and gives back as it was", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        local barrel = prop(env, { mass = 20, color = { r = 255, g = 0, b = 0 }, skin = 2 })
        barrel.mods = { colour = { Color = "red" } }
        local item = Inv.Take(ply, barrel)
        T.truthy(item)
        T.eq(item.name, "oildrum001")
        T.eq(item.weight, 20, "the weight of the game")
        T.eq(item.category, "props")
        T.falsy(barrel:IsValid(), "gone from the world")
        T.eq(#Inv.Items(ply), 1)
        T.eq(Inv.Items(ply)[1].data.Skin, 2)
        T.eq(Inv.Items(ply)[1].data.Pos, nil, "where it was is not kept")
        T.eq(Inv.Items(ply)[1].data.m_tOutputs, nil)
        T.eq(Inv.Items(ply)[1].data.PhysicsObjects[0].Frozen, nil)

        ply.traceHit = { pos = env.Vector(200, 100, 0) }
        local placed = Inv.Place(ply, Inv.Items(ply)[1].id, 1)
        T.truthy(placed)
        local back = placed[1]
        T.eq(back:GetModel(), "models/props_c17/oildrum001.mdl")
        T.eq(back.skin, 2)
        T.eq(back.color.r, 255)
        T.eq(back.mods.colour.Color, "red", "the modifications of the entity too")
        T.eq(back:GetPos().x, 200)
        T.eq(back:GetPos().z, 4, "standing on the ground it was aimed at")
        T.eq(#Inv.Items(ply), 0)
    end)

    T.test("two props with the same data stack, two with another color do not", function()
        local _, server, _, ply, Inv = setup()
        for _ = 1, 3 do T.truthy(Inv.Take(ply, prop(server.env))) end
        T.truthy(Inv.Take(ply, prop(server.env, { color = { r = 1, g = 2, b = 3 } })))
        T.eq(#Inv.Items(ply), 2)
        T.eq(Inv.Items(ply)[1].count, 3)
    end)

    T.test("what cannot be picked up is refused with a reason, and stays where it is", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        local function refused(ent, text)
            local item, why = Inv.Take(ply, ent)
            T.eq(item, false, text)
            T.contains(why, text)
            T.truthy(ent:IsValid(), "still there: " .. text)
        end

        local frozen = prop(env)
        frozen:GetPhysicsObject():EnableMotion(false)
        refused(frozen, "frozen")

        local map = prop(env)
        map.mapCreated = true
        refused(map, "map")

        refused(prop(env, { pos = env.Vector(900, 0, 0) }), "too far")

        local linked = prop(env)
        linked.constrained = true
        refused(linked, "linked")

        local held = prop(env)
        held.holder = ply
        refused(held, "holding")

        refused(prop(env, { mass = 500 }), "too heavy for the inventory")
        refused(env.ents.Create("npc_citizen"), "cannot be picked up")
        refused(env.ents.Create("func_door"), "cannot be picked up")
        refused(env.ents.Create("my_food"), "cannot be picked up") -- no handler knows it, and the game cannot copy it
        T.eq(#Inv.Items(ply), 0)

        T.eq((Inv.Take(ply, nil)), false)
        T.eq((Inv.Take(nil, prop(env))), false)
    end)

    T.test("the owner counts when the server knows it (FPP, DarkRP): you pick up what is yours", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        local mine, theirs, free = prop(env), prop(env), prop(env)
        local other = env.ents.Create("prop_physics")
        Fakes.cppi(mine, ply)
        Fakes.cppi(theirs, other)
        Fakes.cppi(free, env.NULL)
        T.truthy(Inv.Take(ply, mine))
        local item, why = Inv.Take(ply, theirs)
        T.eq(item, false)
        T.contains(why, "not yours")
        T.truthy(Inv.Take(ply, free), "nobody's: free")
        T.truthy(env.OGP.Permissions.Grant(ply, "ogp_core.touch_anything"))
        T.truthy(Inv.Take(ply, theirs), "with the permission to touch anything")
        T.truthy(env.OGP.Permissions.Unset(ply, "ogp_core.touch_anything"))
        Inv.Config.require_owner = false
        local again = prop(env)
        Fakes.cppi(again, other)
        T.truthy(Inv.Take(ply, again), "the server does not ask")
        Inv.Config.allow_constrained = true
        local linked = prop(env)
        linked.constrained = true
        T.truthy(Inv.Take(ply, linked), "the server allows linked objects")
    end)

    T.test("an addon can refuse an object with a hook, and is told when one is picked up", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        env.hook.Add("OGPInventory.CanTake", "test", function(_, ent)
            if ent:GetModel() == "models/secret.mdl" then return false, "it is a secret" end
        end)
        local secret = prop(env, { model = "models/secret.mdl" })
        local item, why = Inv.Take(ply, secret)
        T.eq(item, false)
        T.eq(why, "it is a secret")
        T.truthy(secret:IsValid())
        local taken
        env.hook.Add("OGPInventory.Taken", "test", function(_, it) taken = it end)
        T.truthy(Inv.Take(ply, prop(env)))
        T.eq(taken.class, "prop_physics")
    end)

    T.test("an object does not go in a full inventory, and stays in the world", function()
        local _, server, _, ply, Inv = setup()
        Inv.Config.slots = 1
        T.truthy(Inv.Take(ply, prop(server.env)))
        local other = prop(server.env, { model = "models/other.mdl" })
        local item, why = Inv.Take(ply, other)
        T.eq(item, false)
        T.contains(why, "full")
        T.truthy(other:IsValid())
    end)

    T.test("an entity of an addon is picked up if the game can copy it, and an addon brings the handler for the rest", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        local ball = env.ents.Create("sent_ball")
        ball:SetModel("models/ball.mdl")
        ball:Spawn()
        local item = Inv.Take(ply, ball)
        T.truthy(item)
        T.eq(Inv.GetHandler(item.handler).category, "entities")

        -- food: a handler from an addon, with a hunger value it keeps and an action
        local eaten
        Inv.RegisterHandler("my_addon.food", {
            priority = 10, category = "consumables", maxStack = 4,
            match = function(e) return e:GetClass() == "my_food" end,
            Store = function() return { hunger = 30 }, { name = "Bread", model = "models/bread.mdl", weight = 0.5 } end,
            Restore = function(_, _, pos)
                local e = env.ents.Create("my_food")
                e:SetPos(pos)
                e:Spawn()
                return e
            end,
            actions = { eat = { label = "Eat", Run = function(_, it, count) eaten = it.data.hunger * count return count end } },
        })
        for _ = 1, 6 do
            local bread = env.ents.Create("my_food")
            bread:Spawn()
            T.truthy(Inv.Take(ply, bread))
        end
        local stacks = {}
        for _, it in ipairs(Inv.Items(ply)) do
            if it.handler == "my_addon.food" then stacks[#stacks + 1] = it.count end
        end
        T.eq(table.concat(stacks, ","), "4,2", "the handler's limit of 4 to a slot")

        local food = Inv.Items(ply)[2]
        T.truthy(Inv.Use(ply, food.id, "eat", 3))
        T.eq(eaten, 90)
        T.eq(Inv.Find(ply, food.id).count, 1)
        local ok, why = Inv.Use(ply, food.id, "dance", 1)
        T.eq(ok, false)
        T.contains(why, "cannot be done")
    end)

    T.test("several of a stack are placed together, one above the other, and an item that has no way back is refused", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        for _ = 1, 4 do Inv.Take(ply, prop(env)) end
        ply.traceHit = { pos = env.Vector(100, 0, 10) }
        local placed = Inv.Place(ply, Inv.Items(ply)[1].id, 3)
        T.eq(#placed, 3)
        T.eq(placed[1]:GetPos().z, 14)
        T.eq(placed[2]:GetPos().z, 14 + 24)
        T.eq(Inv.Items(ply)[1].count, 1)
        T.eq((Inv.Place(ply, "nonsense", 1)), false)

        Inv.Add(ply, Inv.Ammo.NewItem("Pistol", 10))
        local ammo
        for _, it in ipairs(Inv.Items(ply)) do
            if it.category == "ammo" then ammo = it end
        end
        local result, why = Inv.Place(ply, ammo.id, 1)
        T.eq(result, false)
        T.contains(why, "cannot be put in the world")
    end)

    T.test("a placed object belongs to the player when the server knows owners", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        Inv.Take(ply, prop(env))
        local original = env.ents.Create
        env.ents.Create = function(class)
            local e = original(class)
            if e:IsValid() then Fakes.cppi(e, env.NULL) end
            return e
        end
        local placed = Inv.Place(ply, Inv.Items(ply)[1].id, 1)
        T.eq(placed[1]:CPPIGetOwner(), ply)
    end)

    T.test("the use of an action says why it cannot be done", function()
        local _, _, _, ply, Inv = setup()
        Inv.RegisterHandler("my_addon.gate", {
            match = function() return false end,
            actions = { open = { label = "Open", CanRun = function() return false, "it is locked" end, Run = function() return true end } },
        })
        Inv.Add(ply, Inv.NewItem(Inv.GetHandler("my_addon.gate"), "gate", {}, { model = "" }))
        local id = Inv.Items(ply)[1].id
        local ok, why = Inv.Use(ply, id, "open", 1)
        T.eq(ok, false)
        T.eq(why, "it is locked")
    end)
end
