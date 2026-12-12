return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    -- a stack as the grid sees it
    local function stack(slot, name, count, max, category, key)
        return { id = name .. slot, slot = slot, name = name, count = count, max = max or 10, stack = key or name, category = category or "props" }
    end

    local function layout(items)
        local sorted = {}
        for _, it in ipairs(items) do sorted[#sorted + 1] = it end
        table.sort(sorted, function(a, b) return a.slot < b.slot end)
        local list = {}
        for _, it in ipairs(sorted) do list[#list + 1] = it.slot .. ":" .. it.name .. "x" .. it.count end
        return table.concat(list, " ")
    end

    -- The rules, alone ---------------------------------------------------------------------------------------------------------------------------

    T.test("a stack goes to an empty cell, whole or in part", function()
        local _, _, _, _, Inv = setup()
        local G = Inv.Grid
        local items = { stack(1, "crate", 6) }
        T.truthy(G.Move(items, 1, 4))
        T.eq(layout(items), "4:cratex6")
        local n = 0
        T.truthy(G.Move(items, 4, 2, 2, { newId = function() n = n + 1 return "new" .. n end }))
        T.eq(layout(items), "2:cratex2 4:cratex4")
        T.eq(items[2].id, "new1", "a new stack has its own number")
        T.truthy(G.Move(items, 2, 2), "to the same cell: nothing")
    end)

    T.test("the same kind of item joins as far as the slot has room, the rest stays", function()
        local _, _, _, _, Inv = setup()
        local G = Inv.Grid
        local items = { stack(1, "crate", 6, 10), stack(2, "crate", 7, 10) }
        T.truthy(G.Move(items, 1, 2))
        T.eq(layout(items), "1:cratex3 2:cratex10")
        local ok, why = G.Move(items, 1, 2)
        T.eq(ok, false)
        T.contains(why, "full")
        T.truthy(G.Move(items, 2, 1, 4), "a part of a stack joins too")
        T.eq(layout(items), "1:cratex7 2:cratex6")
        T.truthy(G.Move(items, 1, 2, 1))
        T.truthy(G.Move(items, 2, 1))
        T.eq(layout(items), "1:cratex10 2:cratex3", "what does not fit stays")
    end)

    T.test("another kind of item swaps places, but only as a whole stack", function()
        local _, _, _, _, Inv = setup()
        local G = Inv.Grid
        local items = { stack(1, "crate", 4), stack(2, "barrel", 1) }
        T.truthy(G.Move(items, 1, 2))
        T.eq(layout(items), "1:barrelx1 2:cratex4")
        local ok, why = G.Move(items, 2, 1, 2)
        T.eq(ok, false)
        T.contains(why, "taken")
        T.eq(layout(items), "1:barrelx1 2:cratex4", "nothing changed")
    end)

    T.test("a move out of the grid, from an empty cell, or to nowhere is refused", function()
        local _, _, _, _, Inv = setup()
        local G = Inv.Grid
        local items = { stack(1, "crate", 4) }
        T.eq((G.Move(items, 2, 3)), false)
        T.eq((G.Move(items, 1, 99, nil, { cells = 30 })), false)
        T.eq((G.Move(items, 1, 0)), false)
        T.eq((G.Move(items, 1.5, 2)), false)
        T.eq((G.Move(items, "a", 2)), false)
        T.eq(layout(items), "1:cratex4")
    end)

    T.test("the cells are those of the limit, and more if an item is further; the first free one is found", function()
        local _, _, _, _, Inv = setup()
        local G = Inv.Grid
        local items = { stack(1, "a", 1), stack(2, "b", 1), stack(5, "c", 1) }
        T.eq(G.Cells(items, 4), 5)
        T.eq(G.Cells(items, 30), 30)
        T.eq(G.FirstFree(items, 30), 3)
        T.eq(G.FirstFree(items, 2), nil, "all taken")
    end)

    T.test("sorting groups by category, then by name, joins what can be joined and fills the first cells", function()
        local _, _, _, _, Inv = setup()
        local G = Inv.Grid
        local items = {
            stack(9, "zeta", 1, 10, "other"), stack(5, "crate", 4, 10, "props"), stack(20, "pistol", 1, 1, "weapons", "p1"),
            stack(3, "crate", 8, 10, "props"), stack(7, "barrel", 1, 10, "props"),
        }
        G.Sort(items, { "props", "weapons", "other" })
        T.eq(layout(items), "1:barrelx1 2:cratex10 3:cratex2 4:pistolx1 5:zetax1")
    end)

    -- On the server ----------------------------------------------------------------------------------------------------------------------------------

    local function add(Inv, ply, name, count)
        local handler = Inv.GetHandler("ogp_inventory.prop")
        return Inv.Add(ply, Inv.NewItem(handler, name, {}, { model = "models/" .. name .. ".mdl", count = count or 1, weight = 1 }))
    end

    T.test("new items take the first free cells, and a player moves them with the rules of the grid", function()
        local _, _, _, ply, Inv = setup()
        add(Inv, ply, "crate", 3)
        add(Inv, ply, "barrel")
        add(Inv, ply, "bucket")
        T.eq(layout(Inv.Items(ply)), "1:cratex3 2:barrelx1 3:bucketx1")

        T.truthy(Inv.Move(ply, 3, 10))
        T.truthy(Inv.Move(ply, 1, 11, 1), "split")
        T.eq(layout(Inv.Items(ply)), "1:cratex2 2:barrelx1 10:bucketx1 11:cratex1")
        T.truthy(Inv.Move(ply, 11, 1), "joins back")
        T.truthy(Inv.Move(ply, 2, 10), "swap")
        T.eq(layout(Inv.Items(ply)), "1:cratex3 2:bucketx1 10:barrelx1")
        local ok, why = Inv.Move(ply, 1, 500)
        T.eq(ok, false)
        T.contains(why, "not a cell")
        add(Inv, ply, "pail")
        T.eq(Inv.At(ply, 3).name, "pail", "the first cell that is free")
    end)

    T.test("the number of cells follows the limit of slots, and an item further than a lowered limit is not lost", function()
        local _, _, _, ply, Inv = setup()
        add(Inv, ply, "crate")
        T.eq(Inv.Cells(ply), 30)
        Inv.Move(ply, 1, 25)
        Inv.Config.slots = 10
        T.eq(Inv.Cells(ply), 25, "the cell it is in still exists")
        add(Inv, ply, "barrel")
        T.eq(Inv.At(ply, 1).name, "barrel", "new things go in the cells of the limit")
        Inv.Limits.Set("my_addon", "slots", 4)
        T.eq(Inv.Cells(ply), 25)
    end)

    T.test("a stack split into the world keeps its real data: the new stack is a copy", function()
        local _, server, _, ply, Inv = setup()
        for _ = 1, 4 do Inv.Take(ply, prop(server.env, { skin = 2 })) end
        T.truthy(Inv.Move(ply, 1, 5, 3))
        T.eq(Inv.At(ply, 5).count, 3)
        T.eq(Inv.At(ply, 5).data.Skin, 2)
        Inv.At(ply, 5).data.Skin = 9
        T.eq(Inv.At(ply, 1).data.Skin, 2, "not the same table")
    end)

    T.test("sorting puts the inventory in order by category in the first cells", function()
        local _, server, _, ply, Inv = setup()
        add(Inv, ply, "zzz")
        Inv.Add(ply, Inv.Ammo.NewItem("Pistol", 10))
        add(Inv, ply, "aaa")
        Inv.Move(ply, 1, 20)
        Inv.Sort(ply)
        local names = {}
        for slot = 1, 3 do names[#names + 1] = Inv.At(ply, slot).name end
        T.eq(table.concat(names, ","), "aaa,zzz,Pistol ammunition", "props, then ammunition")
    end)

    T.test("an inventory kept by an older version (no cells) is put in cells, and two items in the same cell are separated", function()
        local _, server, _, ply, Inv = setup({ deferClient = true })
        Inv.Config.keep_inventory = "database"
        local function raw(id, slot)
            return { id = id, handler = "ogp_inventory.prop", class = "a" .. id, name = "A" .. id, model = "", category = "props", weight = 1, count = 1, data = {}, slot = slot }
        end
        server.env.OGP.DB.QueryNow("REPLACE INTO ogp_inventory_player (inventory, data, updated) VALUES (?, ?, 1)",
            { ply.steamid64, server.env.util.TableToJSON({ format = 1, nextId = 4, items = { raw("1", 3), raw("2", 3), raw("3", nil) } }) })
        local slots = {}
        for _, it in ipairs(Inv.Items(ply)) do slots[#slots + 1] = it.slot end
        table.sort(slots)
        T.eq(table.concat(slots, ","), "1,2,3", "three items, three different cells")
    end)
end
