return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    T.test("the data of two items is compared whatever the order it was written in", function()
        local _, server, _, _, Inv = setup()
        local Vector = server.env.Vector
        local a = Inv.Signature("h", "c", "m", { x = 1, y = { a = 1, b = 2 }, list = { 1, 2, 3 } })
        local b = Inv.Signature("h", "c", "m", { list = { 1, 2, 3 }, y = { b = 2, a = 1 }, x = 1 })
        T.eq(a, b)
        T.truthy(a ~= Inv.Signature("h", "c", "m", { x = 2, y = { a = 1, b = 2 }, list = { 1, 2, 3 } }))
        T.truthy(a ~= Inv.Signature("h", "other", "m", { x = 1, y = { a = 1, b = 2 }, list = { 1, 2, 3 } }), "the class counts")
        T.truthy(Inv.Signature("h", "c", "m", { v = Vector(1, 2, 3) }) ~= Inv.Signature("h", "c", "m", { v = Vector(1, 2, 4) }), "vectors too")
    end)

    T.test("the categories are listed in order, an addon adds its own, and each has a line in the file", function()
        local world, server, _, _, Inv = setup()
        T.eq(table.concat(Inv.Categories(), ","), "props,entities,weapons,ammo,consumables,other")
        Inv.RegisterCategory("keys", { name = "Keys", order = 35, limit = 6 })
        T.eq(table.concat(Inv.Categories(), ","), "props,entities,weapons,keys,ammo,consumables,other")
        T.eq(Inv.GetCategory("keys").name, "Keys")
        T.eq(Inv.Limits.Effective("category.keys"), 6, "the limit the addon suggests is the default of the file")
        world:Flush() -- the file is written on the next tick
        T.truthy(string.find(server.files["ogp_inventory/config.txt"], "limit_keys", 1, true))
        Inv.RegisterCategory("keys", { name = "Keys again", order = 35 })
        T.eq(Inv.GetCategory("keys").name, "Keys again", "registered again: renamed")
        T.raises(function() Inv.RegisterCategory("Bad Id") end, "invalid id")
    end)

    T.test("a handler is found by priority, and the same id again replaces it", function()
        local _, server = setup()
        local env = server.env
        local barrel = prop(env)
        T.eq(env.OGP.Inventory.FindHandler(barrel).id, "ogp_inventory.prop")

        env.OGP.Inventory.RegisterHandler("my_addon.barrels", {
            priority = 50, category = "other",
            match = function(e) return e:GetModel() == "models/props_c17/oildrum001.mdl" end,
            Store = function() return {}, {} end,
        })
        T.eq(env.OGP.Inventory.FindHandler(barrel).id, "my_addon.barrels", "the highest priority first")
        env.OGP.Inventory.RegisterHandler("my_addon.barrels", { priority = -50, match = function() return true end })
        T.eq(env.OGP.Inventory.FindHandler(barrel).id, "ogp_inventory.prop", "replaced: lower now")
    end)

    T.test("a handler is checked when it is added", function()
        local _, _, _, _, Inv = setup()
        T.raises(function() Inv.RegisterHandler("", {}) end, "give an id")
        T.raises(function() Inv.RegisterHandler("x", nil) end, "give a definition")
        T.raises(function() Inv.RegisterHandler("x", { match = "no" }) end, "must be a function")
        T.raises(function() Inv.RegisterHandler("x", { actions = { eat = { label = "Eat" } } }) end, "needs a label and a Run")
        T.raises(function() Inv.RegisterHandler("x", { actions = 5 }) end, "must be a table")
    end)

    T.test("the world, players, NPCs, vehicles and the classes of the list are never picked up", function()
        local _, server, _, ply, Inv = setup()
        local env = server.env
        T.truthy(Inv.IsDenied(env.NULL))
        T.truthy(Inv.IsDenied(ply))
        T.truthy(Inv.IsDenied(env.ents.Create("npc_citizen")))
        T.truthy(Inv.IsDenied(env.ents.Create("func_door")))
        T.truthy(Inv.IsDenied(env.ents.Create("prop_vehicle_jeep")))
        T.truthy(Inv.IsDenied(env.ents.Create("prop_ragdoll")))
        T.falsy(Inv.IsDenied(prop(env)))
        Inv.Deny("^sent_ball$")
        T.truthy(Inv.IsDenied(env.ents.Create("sent_ball")), "an addon adds its own")
        T.raises(function() Inv.Deny(5) end, "Lua pattern")
    end)

    T.test("an item has a name, a category that exists, a weight, and its stack signature", function()
        local _, server, _, _, Inv = setup()
        local handler = Inv.GetHandler("ogp_inventory.prop")
        local item = Inv.NewItem(handler, "prop_physics", { Skin = 1 }, { model = "models/props_c17/oildrum001.mdl", weight = 12, count = 3 })
        T.eq(item.name, "oildrum001", "from the model when nothing better is known")
        T.eq(item.category, "props")
        T.eq(item.count, 3)
        T.eq(item.weight, 12)
        T.truthy(item.sig:find("prop_physics", 1, true))
        local odd = Inv.NewItem(handler, "prop_physics", {}, { category = "nonsense", weight = -4, count = 0 })
        T.eq(odd.category, "other", "a category that does not exist becomes Other")
        T.eq(odd.weight, 0)
        T.eq(odd.count, 1)
    end)
end
