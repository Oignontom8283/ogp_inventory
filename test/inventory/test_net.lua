return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    local function state(client) return client.env.OGP.Inventory.Client.GetState() end

    T.test("the client is told what is in the inventory, with the limits, and never the data of the items", function()
        local world, server, client, ply, Inv = setup()
        Inv.Take(ply, prop(server.env, { mass = 12, color = { r = 9, g = 9, b = 9 } }))
        ply.ammo = { Pistol = 30 }
        ply:Give("weapon_pistol")
        Inv.Limits.Set("my_addon", "category.props", 5)
        world:Flush()

        local s = state(client)
        T.eq(#s.items, 1)
        T.eq(s.items[1].name, "oildrum001")
        T.eq(s.items[1].count, 1)
        T.eq(s.items[1].weight, 12)
        T.eq(s.items[1].category, "props")
        T.eq(s.items[1].model, "models/props_c17/oildrum001.mdl")
        T.eq(s.items[1].data, nil, "the data stays on the server")
        T.eq(s.items[1].sig, nil)
        T.eq(s.items[1].actions[1].id, "place")
        T.eq(s.limits.slots, 30)
        T.eq(s.limits.weight, 0)
        T.eq(s.usage.slots, 1)
        T.eq(s.usage.weight, 12)
        T.eq(s.categories[1].id, "props")
        T.eq(s.categories[1].name, "Props")
        T.eq(s.limits.categories.props, 5, "the limit that applies, not the one of the file")
    end)

    T.test("the description is sent once for any number of changes, and the display is told", function()
        local world, server, client, ply, Inv = setup()
        local told = 0
        client.env.hook.Add("OGPInventory.Updated", "test", function() told = told + 1 end)
        for _ = 1, 5 do Inv.Take(ply, prop(server.env)) end
        world:Flush()
        T.eq(told, 1)
        T.eq(state(client).items[1].count, 5)
    end)

    T.test("the ammunition and the weapons carried are in it, and the client can ask again", function()
        local world, _, client, ply = setup()
        ply.ammo = { SMG1 = 90 }
        ply:Give("weapon_smg1")
        client.env.OGP.Inventory.Client.Ask()
        world:Flush()
        local s = state(client)
        T.eq(s.ammo[1].name, "SMG1")
        T.eq(s.ammo[1].count, 90)
        T.eq(s.ammo[1].model, "models/items/boxmrounds.mdl")
        T.eq(s.weapons[1].class, "weapon_smg1")
    end)

    T.test("the client asks to pick up, use, take ammunition out and take a weapon out; the server does it", function()
        local world, server, client, ply, Inv = setup()
        local C = client.env.OGP.Inventory.Client
        local barrel = prop(server.env)
        C.Take(barrel)
        world:Flush()
        T.eq(#Inv.Items(ply), 1)
        T.contains(client.notifications[#client.notifications].text, "Picked up oildrum001")

        ply.traceHit = { pos = server.env.Vector(100, 0, 0) }
        C.UseSlot(Inv.Items(ply)[1].slot, "place", 1)
        world:Flush()
        T.eq(#Inv.Items(ply), 0)

        ply.ammo = { Pistol = 40 }
        C.UnequipAmmo("Pistol", 25)
        world:Flush()
        T.eq(ply:GetAmmoCount("Pistol"), 15)
        T.eq(state(client).items[1].count, 25)
        C.UseSlot(Inv.Items(ply)[1].slot, "equip", 25)
        world:Flush()
        T.eq(ply:GetAmmoCount("Pistol"), 40)

        ply:Give("weapon_pistol")
        C.StoreWeapon("weapon_pistol")
        world:Flush()
        T.falsy(ply:HasWeapon("weapon_pistol"))
        T.eq(state(client).weapons[1], nil, "and the client sees it is not carried any more")
        T.eq(state(client).items[1].name, "weapon_pistol")
    end)

    T.test("a request that cannot be done is answered with the reason", function()
        local world, server, client, ply, Inv = setup()
        local C = client.env.OGP.Inventory.Client
        local frozen = prop(server.env)
        frozen:GetPhysicsObject():EnableMotion(false)
        C.Take(frozen)
        world:Flush()
        T.contains(client.notifications[#client.notifications].text, "frozen")
        T.eq(client.notifications[#client.notifications].kind, client.env.NOTIFY_ERROR)

        C.UseSlot(7, "place", 1)
        world:Flush()
        T.contains(client.notifications[#client.notifications].text, "nothing in that cell")
        C.UnequipAmmo("Pistol", 5)
        world:Flush()
        T.contains(client.notifications[#client.notifications].text, "none of that")
        C.StoreWeapon("weapon_pistol")
        world:Flush()
        T.contains(client.notifications[#client.notifications].text, "do not carry")
    end)

    T.test("a player cannot flood the server with requests", function()
        local world, server, client, ply = setup()
        local C = client.env.OGP.Inventory.Client
        local frozen = prop(server.env)
        frozen:GetPhysicsObject():EnableMotion(false)
        for _ = 1, 120 do C.Take(frozen) end
        world:Flush()
        T.truthy(#client.notifications <= 81, "only a burst is served: " .. #client.notifications)
        T.truthy(#client.notifications >= 60)
    end)

    T.test("one player cannot touch the inventory of another", function()
        local world, server, alice, ply, Inv = setup()
        local bob = world:NewClient("bob")
        require("fakes").player(bob.localPlayer, server.env, world)
        require("fakes").compress(bob.env)
        bob:Boot()
        Inv.Take(ply, prop(server.env))
        local slot = Inv.Items(ply)[1].slot
        bob.env.OGP.Inventory.Client.UseSlot(slot, "place", 1)
        world:Flush()
        T.eq(#Inv.Items(ply), 1, "bob asked for alice's cell: it is not there for him")
        T.contains(bob.notifications[#bob.notifications].text, "nothing in that cell")
        T.eq(#bob.env.OGP.Inventory.Client.GetState().items, 0)
    end)

    T.test("a player who joins is sent their inventory at once", function()
        local world, server, client, ply, Inv = setup({ deferClient = true })
        Inv.Add(ply, Inv.Ammo.NewItem("SMG1", 10))
        client:Boot()
        world:Flush()
        T.eq(#state(client).items, 1)
    end)

    T.test("the keys: one picks up what the player looks at, one opens the display", function()
        local world, server, client, ply, Inv = setup()
        local Keys = client.env.OGP.Keys
        T.eq(Keys.GetBinding("ogp_inventory.pickup"), client.env.KEY_G)
        T.eq(Keys.GetBinding("ogp_inventory.open"), client.env.KEY_I)
        T.eq(Keys.Get("ogp_inventory.pickup").category, "Inventory")

        local barrel = prop(server.env)
        ply.traceHit = { pos = barrel:GetPos(), entity = barrel }
        client:Press(client.env.KEY_G)
        T.eq(#Inv.Items(ply), 1)
        T.falsy(barrel:IsValid())
        client:Release(client.env.KEY_G)

        local toggled = 0
        client.env.OGP.Inventory.Display.Register("test.view", {
            Open = function() toggled = toggled + 1 end, Close = function() end, IsOpen = function() return false end,
        })
        client.env.OGP.Inventory.Display.SetActive("test.view")
        client:Press(client.env.KEY_I)
        T.eq(toggled, 1)
        client:Release(client.env.KEY_I)

        ply.traceHit = { pos = server.env.Vector(0, 0, 0) }
        client:Press(client.env.KEY_G)
        T.contains(client.notifications[#client.notifications].text, "nothing there")
    end)
end
