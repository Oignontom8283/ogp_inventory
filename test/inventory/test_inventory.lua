return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup = setupFor(Mock, root, coreRoot)

    -- an item of the handler of props, with a weight and a count
    local function item(Inv, class, weight, count, data, category)
        local handler = Inv.GetHandler("ogp_inventory.prop")
        return Inv.NewItem(handler, class, data or {}, { model = "models/" .. class .. ".mdl", weight = weight or 1, count = count or 1, category = category })
    end

    T.test("the same item stacks, and a different one takes its own slot", function()
        local _, _, _, ply, Inv = setup()
        T.truthy(Inv.Add(ply, item(Inv, "crate", 2, 3)))
        T.truthy(Inv.Add(ply, item(Inv, "crate", 2, 4)))
        T.eq(#Inv.Items(ply), 1)
        T.eq(Inv.Items(ply)[1].count, 7)
        T.truthy(Inv.Add(ply, item(Inv, "crate", 2, 1, { Skin = 1 })))
        T.eq(#Inv.Items(ply), 2, "other data: another slot")
        T.truthy(Inv.Add(ply, item(Inv, "barrel", 2, 1)))
        T.eq(#Inv.Items(ply), 3)
        T.eq(Inv.Usage(ply).slots, 3)
        T.eq(Inv.Usage(ply).weight, 2 * 8 + 2)
    end)

    T.test("a slot holds at most the stack limit, the rest goes in a new slot", function()
        local _, server, _, ply, Inv = setup()
        Inv.Config.max_stack = 10
        T.truthy(Inv.Add(ply, item(Inv, "crate", 1, 25)))
        local counts = {}
        for _, it in ipairs(Inv.Items(ply)) do counts[#counts + 1] = it.count end
        T.eq(table.concat(counts, ","), "10,10,5")
        T.truthy(Inv.Add(ply, item(Inv, "crate", 1, 3)))
        counts = {}
        for _, it in ipairs(Inv.Items(ply)) do counts[#counts + 1] = it.count end
        T.eq(table.concat(counts, ","), "10,10,8", "the one with room is filled first")
    end)

    T.test("the inventory refuses what goes over the slots, the category, the weight, or the weight of one thing, and nothing changes then", function()
        local _, _, _, ply, Inv = setup()
        local C = Inv.Config

        C.slots = 3
        for i = 1, 3 do T.truthy(Inv.Add(ply, item(Inv, "thing" .. i))) end
        local ok, why = Inv.Add(ply, item(Inv, "thing4"))
        T.eq(ok, false)
        T.contains(why, "full")
        T.truthy(Inv.Add(ply, item(Inv, "thing1")), "a stack that exists still takes more")
        T.eq(#Inv.Items(ply), 3)

        C.slots = 30
        C.limit_props = 4
        ok, why = Inv.Add(ply, item(Inv, "thing5"))
        T.truthy(ok, "the fourth slot of props")
        ok, why = Inv.Add(ply, item(Inv, "thing6"))
        T.eq(ok, false)
        T.contains(why, "props")
        T.truthy(Inv.Add(ply, item(Inv, "other_thing", 1, 1, nil, "other")), "another category is free")

        C.limit_props = 0
        C.max_weight = 20
        local weight = Inv.Usage(ply).weight
        ok, why = Inv.Add(ply, item(Inv, "heavy", 30 - weight + 1, 1))
        T.eq(ok, false)
        T.contains(why, "too heavy to carry")
        T.eq(Inv.Usage(ply).weight, weight, "nothing was added")
        ok, why = Inv.Add(ply, item(Inv, "heavy", 200, 1))
        T.contains(why, "too heavy for the inventory")

        C.max_item_weight = 0
        C.max_weight = 0
        T.truthy(Inv.Add(ply, item(Inv, "heavy", 5000, 1)), "no limit at all")
    end)

    T.test("a limit an addon lowered applies, and a locked one does not", function()
        local _, _, _, ply, Inv = setup()
        Inv.Limits.Set("my_addon", "slots", 2)
        T.truthy(Inv.Add(ply, item(Inv, "a")))
        T.truthy(Inv.Add(ply, item(Inv, "b")))
        T.eq((Inv.Add(ply, item(Inv, "c"))), false, "two slots, as the addon asks")
        Inv.Config.locked_limits = "slots"
        T.truthy(Inv.Add(ply, item(Inv, "c")), "locked: the server's 30")
    end)

    T.test("some of an item is taken out, or all of it", function()
        local _, _, _, ply, Inv = setup()
        Inv.Add(ply, item(Inv, "crate", 2, 5))
        local id = Inv.Items(ply)[1].id
        local taken = Inv.Remove(ply, id, 2)
        T.eq(taken.count, 2)
        T.eq(Inv.Items(ply)[1].count, 3)
        taken = Inv.Remove(ply, id, 99)
        T.eq(taken.count, 3, "no more than there is")
        T.eq(#Inv.Items(ply), 0)
        T.eq((Inv.Remove(ply, id, 1)), false)
        T.eq((Inv.Remove(ply, "nonsense")), false)
    end)

    T.test("the inventory is kept in the database per player and comes back when they join again", function()
        local world, server, client, ply, Inv = setup()
        Inv.Config.keep_inventory = "database"
        Inv.Add(ply, item(Inv, "crate", 2, 5, { Skin = 3 }))
        Inv.Add(ply, item(Inv, "barrel", 7, 1))
        world:Flush() -- it is written a moment later
        local rows = server.env.OGP.DB.QueryNow("SELECT * FROM ogp_inventory_player WHERE inventory = ?", { ply.steamid64 })
        T.eq(#rows, 1, "a row for this player")
        T.eq(server.files["ogp_inventory/players/" .. ply.steamid64 .. ".json"], nil, "no file any more")

        -- the server starts again with the same database
        local world2 = Mock.NewWorld(coreRoot)
        world2.sqlite = world.sqlite
        world2:AddAddon(root, "ogp_inventory")
        local server2 = world2:NewServer()
        server2.files, server2.dirs = server.files, server.dirs
        require("fakes").server(world2, server2.env)
        server2:Boot()
        server2.env.OGP.Inventory.Config.keep_inventory = "database"
        local again = world2:NewClient("alice")
        require("fakes").player(again.localPlayer, server2.env, world2)
        again:Boot()
        local items = server2.env.OGP.Inventory.Items(again.localPlayer)
        T.eq(#items, 2)
        T.eq(items[1].count, 5)
        T.eq(items[1].data.Skin, 3, "with its data")
        T.eq(items[1].id, "1")
        server2.env.OGP.Inventory.Add(again.localPlayer, item(server2.env.OGP.Inventory, "new"))
        T.eq(server2.env.OGP.Inventory.Items(again.localPlayer)[3].id, "3", "the numbers go on")
    end)

    T.test("a damaged line of the inventory is left out and a category that is gone becomes Other", function()
        local world, server, _, ply, Inv = setup({ deferClient = true })
        Inv.Config.keep_inventory = "database"
        local data = server.env.util.TableToJSON({
            format = 1, nextId = 5,
            items = {
                { id = "1", handler = "ogp_inventory.prop", class = "a", name = "A", model = "", category = "vanished", weight = 1, count = 2, data = {} },
                { id = "2", handler = "ogp_inventory.prop", class = "b", name = "B", model = "", category = "props", weight = 1, count = 0, data = {} },
                "garbage",
            },
        })
        server.env.OGP.DB.QueryNow("REPLACE INTO ogp_inventory_player (inventory, data, updated) VALUES (?, ?, 1)", { ply.steamid64, data })
        T.eq(#Inv.Items(ply), 1)
        T.eq(Inv.Items(ply)[1].category, "other")
    end)

    T.test("a player who leaves has their inventory written and forgotten", function()
        local world, server, client, ply, Inv = setup()
        Inv.Config.keep_inventory = "database"
        Inv.Add(ply, item(Inv, "crate", 1, 1))
        server.env.hook.Run("PlayerDisconnected", ply)
        T.eq(#server.env.OGP.DB.QueryNow("SELECT * FROM ogp_inventory_player WHERE inventory = ?", { ply.steamid64 }), 1, "written at once")
    end)

    T.test("walking over a weapon does not pick it up any more, but a weapon that is given still arrives", function()
        local _, server, _, ply = setup()
        local weapon = server.env.ents.Create("weapon_pistol")
        T.eq(server.env.hook.Run("PlayerCanPickupWeapon", ply, weapon), false)
        ply.OGPGiving = 1 -- Player:Give works (the spawn menu, a loadout)
        T.eq(server.env.hook.Run("PlayerCanPickupWeapon", ply, weapon), nil, "no objection")
    end)

    T.test("by default an inventory lives in memory only: a player who leaves and comes back finds it empty", function()
        local world, server, client, ply, Inv = setup()
        T.eq(Inv.Config.keep_inventory, "never")
        Inv.Add(ply, item(Inv, "crate", 1, 3))
        world:Flush()
        server.env.hook.Run("PlayerDisconnected", ply)
        T.eq(#server.env.OGP.DB.QueryNow("SELECT * FROM ogp_inventory_player"), 0, "nothing kept")
        T.eq(#Inv.Items(ply), 0, "gone")
    end)

    T.test("kept for the session: the same inventory when the player comes back, until the server stops", function()
        local world, server, client, ply, Inv = setup()
        Inv.Config.keep_inventory = "session"
        Inv.Add(ply, item(Inv, "crate", 1, 3))
        server.env.hook.Run("PlayerDisconnected", ply)
        T.eq(#server.env.OGP.DB.QueryNow("SELECT * FROM ogp_inventory_player"), 0, "nothing in the database")
        T.eq(#Inv.Items(ply), 1, "found again")
        T.eq(Inv.Items(ply)[1].count, 3)
    end)

    T.test("an inventory per job: changing job puts it away and takes out the other; or it is emptied, if the server says so", function()
        local world, server, client, ply, Inv = setup()
        Inv.Config.keep_inventory = "session"
        Inv.Config.inventory_per_job = true
        ply.team = 1
        function ply:Team() return self.team end
        Inv.Add(ply, item(Inv, "crate", 1, 3))
        ply.team = 2
        server.env.hook.Run("OnPlayerChangedTeam", ply, 1, 2)
        T.eq(#Inv.Items(ply), 0, "the inventory of the new job")
        Inv.Add(ply, item(Inv, "barrel", 1, 1))
        ply.team = 1
        server.env.hook.Run("OnPlayerChangedTeam", ply, 2, 1)
        T.eq(#Inv.Items(ply), 1)
        T.eq(Inv.Items(ply)[1].class, "crate", "the first job's again")

        Inv.Config.inventory_per_job = false
        Inv.Config.clear_on_job_change = true
        server.env.hook.Run("OnPlayerChangedTeam", ply, 1, 2)
        T.eq(#Inv.Items(ply), 0, "emptied")
    end)

    T.test("with OGP Admin, the sheet of a player has a page for their inventory, for who has ogp_inventory.view", function()
        local world, server, client, ply, Inv = setup()
        local env = server.env
        local queries, pages = {}, {}
        env.OGP.Admin = { AddQuery = function(name, def) queries[name] = def end, AddPlayerPage = function(id, def) pages[id] = def end }
        env.hook.Run("OGP.Admin.Loaded")
        T.eq(pages.ogp_inventory.query, "inventory.of")
        T.eq(queries["inventory.of"].permission, "ogp_inventory.view")
        Inv.Add(ply, item(Inv, "crate", 12, 2))
        local answer = queries["inventory.of"].run(nil, { id = ply:SteamID64() })
        T.eq(#answer.rows, 1)
        T.eq(answer.rows[1].name, "crate")
        local refused, why = queries["inventory.of"].run(nil, { id = "76561198000000000" })
        T.eq(refused, false)
        T.truthy(why)
    end)
end
