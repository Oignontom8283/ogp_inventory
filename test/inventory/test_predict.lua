return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    local function layout(state)
        local sorted = {}
        for _, it in ipairs(state.items) do sorted[#sorted + 1] = it end
        table.sort(sorted, function(a, b) return a.slot < b.slot end)
        local list = {}
        for _, it in ipairs(sorted) do list[#list + 1] = it.slot .. ":" .. it.name .. "x" .. it.count end
        return table.concat(list, " ")
    end

    -- a player with a stack of 5 crates in cell 1 and a barrel in cell 2
    local function filled()
        local world, server, client, ply, Inv = setup()
        local handler = Inv.GetHandler("ogp_inventory.prop")
        Inv.Add(ply, Inv.NewItem(handler, "crate", {}, { model = "models/crate.mdl", count = 5, weight = 1 }))
        Inv.Add(ply, Inv.NewItem(handler, "barrel", {}, { model = "models/barrel.mdl", count = 1, weight = 1 }))
        world:Flush()
        return world, server, client, ply, Inv, client.env.OGP.Inventory.Client
    end

    T.test("a move is shown at once, before the server has been asked anything, and the server then agrees", function()
        local world, _, client, ply, Inv, C = filled()
        T.eq(layout(C.GetState()), "1:cratex5 2:barrelx1")
        local told = 0
        client.env.hook.Add("OGPInventory.Updated", "test", function() told = told + 1 end)

        C.Move(1, 8, 2)
        T.eq(layout(C.GetState()), "1:cratex3 2:barrelx1 8:cratex2", "done at once")
        T.truthy(told >= 1, "and the display is told")
        T.eq(layout({ items = Inv.Items(ply) }), "1:cratex5 2:barrelx1", "the server has not heard yet")

        world:Flush()
        T.eq(layout({ items = Inv.Items(ply) }), "1:cratex3 2:barrelx1 8:cratex2", "it did the same")
        T.eq(layout(C.GetState()), "1:cratex3 2:barrelx1 8:cratex2")
        T.eq(C.GetState().ack, 1)
    end)

    T.test("a move the server refuses goes back by itself, with the reason", function()
        local world, _, client, ply, Inv, C = filled()
        C.Move(2, 5) -- the barrel to cell 5 on the client
        T.eq(layout(C.GetState()), "1:cratex5 5:barrelx1")
        Inv.Remove(ply, Inv.At(ply, 2).id) -- meanwhile the barrel is gone on the server (picked up by another way)
        world:Flush()
        T.eq(layout(C.GetState()), "1:cratex5", "the server's truth")
        T.contains(client.notifications[#client.notifications].text, "nothing in that cell")
    end)

    T.test("moves that wait are shown again on top of what the server says, and the settled ones are forgotten", function()
        local _, _, _, _, _, C = filled()
        -- the server's description, as it was before any of our moves, with the number of the last request it dealt with
        local function description(ack, items)
            local state = C.GetState()
            return { items = items, cells = state.cells, categories = state.categories, limits = state.limits, usage = state.usage, ack = ack, ammo = {}, weapons = {} }
        end
        local function item(slot, name, count)
            return { id = name .. slot, slot = slot, name = name, count = count, max = 64, stack = name, category = "props", weight = 1, actions = {} }
        end
        C.Move(1, 8, 2)        -- request 1
        C.Move(8, 9, 1)        -- request 2
        T.eq(layout(C.GetState()), "1:cratex3 2:barrelx1 8:cratex1 9:cratex1")

        -- the server has dealt with request 1 only
        C.Receive(description(1, { item(1, "crate", 3), item(2, "barrel", 1), item(8, "crate", 2) }))
        T.eq(layout(C.GetState()), "1:cratex3 2:barrelx1 8:cratex1 9:cratex1", "request 2 is shown on top")

        -- and now both
        C.Receive(description(2, { item(1, "crate", 3), item(2, "barrel", 1), item(8, "crate", 1), item(9, "crate", 1) }))
        T.eq(layout(C.GetState()), "1:cratex3 2:barrelx1 8:cratex1 9:cratex1")
        -- a description that does not know our move (it was lost): the view follows the server
        C.Receive(description(2, { item(1, "crate", 5) }))
        T.eq(layout(C.GetState()), "1:cratex5")
    end)

    T.test("a request nobody answers stops being shown after a while", function()
        local world, _, client, _, _, C = filled()
        local flush = world.Flush
        world.Flush = function() end -- the server hears nothing
        C.Move(1, 8, 5)
        T.eq(layout(C.GetState()), "2:barrelx1 8:cratex5")
        client.env.SysTime = function() return world.time + 10 end
        client.env.hook.Run("Think")
        T.eq(layout(C.GetState()), "1:cratex5 2:barrelx1", "back to what the server said")
        world.Flush = flush
    end)

    T.test("a stack split on the client has a number of its own until the server gives the real one", function()
        local world, _, _, ply, Inv, C = filled()
        C.Move(1, 3, 2)
        local made
        for _, it in ipairs(C.GetState().items) do if it.slot == 3 then made = it end end
        T.truthy(string.sub(made.id, 1, 1) == "~", "a temporary number")
        world:Flush()
        for _, it in ipairs(C.GetState().items) do if it.slot == 3 then made = it end end
        T.eq(made.id, Inv.At(ply, 3).id, "the real one")
    end)

    T.test("sorting is shown at once and is what the server does", function()
        local world, server, client, ply, Inv, C = filled()
        Inv.Add(ply, Inv.Ammo.NewItem("Pistol", 10))
        Inv.Move(ply, 1, 20)
        world:Flush()
        C.Sort()
        local shown = layout(C.GetState())
        world:Flush()
        T.eq(layout({ items = Inv.Items(ply) }), shown, "the same order on both sides")
        T.eq(layout(C.GetState()), shown)
    end)

    T.test("a weapon put on the bar leaves its cell at once, and one taken off lands in the cell aimed at", function()
        local world, server, _, ply, Inv, C = setup()
        local w = server.env.ents.Create("weapon_pistol")
        w:Spawn()
        w.slot, w.clip1 = 1, 12
        Inv.Take(ply, w)
        world:Flush()
        C = ply.realm.env.OGP.Inventory.Client
        T.eq(layout(C.GetState()), "1:weapon_pistolx1")

        C.UseSlot(1, "equip", 1)
        T.eq(#C.GetState().items, 0, "off the grid at once")
        T.eq(C.GetState().weapons[1].class, "weapon_pistol", "and on the bar")
        T.eq(C.GetState().weapons[1].slot, 1, "in the column of the weapon")
        world:Flush()
        T.truthy(ply:HasWeapon("weapon_pistol"))
        T.eq(#C.GetState().items, 0)

        C.StoreWeapon("weapon_pistol", 7)
        T.eq(#C.GetState().weapons, 0, "off the bar at once")
        T.eq(layout(C.GetState()), "7:weapon_pistolx1", "in the cell aimed at")
        world:Flush()
        T.eq(Inv.At(ply, 7).class, "weapon_pistol", "the server put it there too")
    end)

    T.test("ammunition equipped or put away is shown at once on both sides", function()
        local world, _, _, ply, Inv, C = setup()
        ply.ammo = { Pistol = 40 }
        C = ply.realm.env.OGP.Inventory.Client
        C.Ask()
        world:Flush()
        T.eq(C.GetState().ammo[1].count, 40)

        C.UnequipAmmo("Pistol", 30, 4)
        T.eq(C.GetState().ammo[1].count, 10, "taken from the reserve at once")
        T.eq(layout(C.GetState()), "4:Pistol ammunitionx30", "and in the cell aimed at")
        world:Flush()
        T.eq(Inv.At(ply, 4).count, 30)
        T.eq(ply:GetAmmoCount("Pistol"), 10)

        C.UseSlot(4, "equip", 30)
        T.eq(#C.GetState().items, 0)
        T.eq(C.GetState().ammo[1].count, 40, "back in the reserve at once")
        world:Flush()
        T.eq(ply:GetAmmoCount("Pistol"), 40)
    end)

    T.test("placing in the world takes it from the cell at once", function()
        local world, server, _, ply, Inv = setup()
        for _ = 1, 5 do Inv.Take(ply, prop(server.env)) end
        world:Flush()
        local C = ply.realm.env.OGP.Inventory.Client
        ply.traceHit = { pos = server.env.Vector(100, 0, 0) }
        C.UseSlot(1, "place", 2)
        T.eq(layout(C.GetState()), "1:oildrum001x3")
        world:Flush()
        T.eq(Inv.At(ply, 1).count, 3)
    end)

    T.test("the cells of the client follow the limit of the server", function()
        local world, _, _, ply, Inv, C = filled()
        T.eq(C.GetState().cells, 30)
        Inv.Config.slots = 12
        Inv.Sort(ply)
        world:Flush()
        T.eq(C.GetState().cells, 12)
    end)
end
