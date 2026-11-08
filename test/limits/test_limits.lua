return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup = setupFor(Mock, root, coreRoot)

    local function limits()
        local _, server = setup()
        return server.env.OGP.Inventory.Limits, server.env.OGP.Inventory.Config, server
    end

    T.test("every limit has a value in the file of the server, and 0 means no limit", function()
        local L, C = limits()
        T.eq(L.Effective("slots"), 30)
        T.eq(L.Effective("stack"), 64)
        T.eq(L.Effective("item_weight"), 100)
        T.eq(L.Effective("weight"), math.huge, "no limit of total weight by default")
        C.max_weight = 50
        T.eq(L.Effective("weight"), 50)
        C.slots = 12
        T.eq(L.Effective("slots"), 12)
        T.eq(L.Effective("category.props"), math.huge, "every category has a line too")
        C.limit_props = 4
        T.eq(L.Effective("category.props"), 4)
    end)

    T.test("an addon can lower a limit for what it brings, never raise it", function()
        local L, C = limits()
        L.Set("my_addon", "slots", 10)
        T.eq(L.Effective("slots"), 10, "lower than the server's: it counts")
        L.Set("my_addon", "slots", 80)
        T.eq(L.Effective("slots"), 30, "higher than the server's: the server's counts")
        L.Set("my_addon", "slots", 10)
        L.Set("other_addon", "slots", 5)
        T.eq(L.Effective("slots"), 5, "several addons: the lowest")
        L.Clear("other_addon", "slots")
        T.eq(L.Effective("slots"), 10)
        L.Clear("my_addon", "slots")
        T.eq(L.Effective("slots"), 30)

        L.Set("my_addon", "weight", 20)
        T.eq(L.Effective("weight"), 20, "where the server has no limit, the addon's is the one")
        C.max_weight = 50
        T.eq(L.Effective("weight"), 20)
    end)

    T.test("a limit the server locked is not negotiable", function()
        local L, C = limits()
        L.Set("my_addon", "slots", 10)
        L.Set("my_addon", "category.ammo", 2)
        C.locked_limits = "slots, Category.ammo"
        T.truthy(L.IsLocked("slots"))
        T.eq(L.Effective("slots"), 30, "whatever the addons ask")
        T.eq(L.Effective("category.ammo"), math.huge, "locked, with no limit: no limit")
        C.locked_limits = ""
        T.eq(L.Effective("slots"), 10, "unlocked: the addon's comes back")
    end)

    T.test("how many fit in a slot: the server's, lowered by the handler and by the class, unless locked", function()
        local L, C = limits()
        local handler = { maxStack = 16 }
        T.eq(L.StackFor(handler, "x"), 16)
        L.SetClassStack("my_addon", "x", 4)
        T.eq(L.StackFor(handler, "x"), 4)
        T.eq(L.StackFor(handler, "y"), 16)
        T.eq(L.StackFor(nil, "z"), 64)
        C.locked_limits = "stack"
        T.eq(L.StackFor(handler, "x"), 64, "locked: only the server's")
    end)

    T.test("a bad limit is refused", function()
        local L = limits()
        T.raises(function() L.Set("my_addon", "nothing", 5) end, "is not a limit")
        T.raises(function() L.Set("my_addon", "slots", 0) end, "above 0")
        T.raises(function() L.Set("my_addon", "slots", "ten") end, "above 0")
        T.raises(function() L.Set("", "slots", 5) end, "which addon")
        T.raises(function() L.SetClassStack("my_addon", "x", -1) end, "above 0")
    end)

    T.test("the display gets the limits as numbers, 0 for none", function()
        local L, C = limits()
        C.max_weight = 0
        L.Set("my_addon", "category.props", 3)
        local snapshot = L.Snapshot({ "props", "ammo" })
        T.eq(snapshot.slots, 30)
        T.eq(snapshot.weight, 0)
        T.eq(snapshot.categories.props, 3)
        T.eq(snapshot.categories.ammo, 0)
    end)

    T.test("the file of the server holds every setting, with a line for each category", function()
        local _, _, server = limits()
        local text = server.files["ogp_inventory/config.txt"] or ""
        for _, key in ipairs({ "slots", "max_weight", "max_stack", "max_item_weight", "locked_limits", "pickup_distance", "limit_props", "limit_ammo", "limit_consumables" }) do
            T.truthy(string.find(text, key, 1, true), key .. " is in the file")
        end
    end)
end
