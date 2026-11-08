-- The keys of the inventory. They are registered with OGP Core, so a player chooses the buttons in the same place as for every other addon
-- (and a server has nothing to configure). The default buttons are used until the player picks others.
--   pickup   picks up the object the player looks at (within reach) and puts it in the inventory
--   open     opens and closes the display of the inventory (the default one, or the one an addon brings)

local Inventory = OGP.Inventory

if SERVER then
    OGP.Keys.Register("ogp_inventory.pickup", {
        name = "Pick up an object", description = "Puts the object you look at in your inventory", category = "Inventory", default = KEY_G,
        OnPress = function(ply)
            local from = ply:EyePos()
            local trace = util.TraceLine({ start = from, endpos = from + ply:GetAimVector() * Inventory.Config.pickup_distance, filter = ply })
            local item, why = Inventory.Take(ply, trace.Entity)
            Inventory.Reply(ply, item ~= false, item and ("Picked up " .. item.name) or why)
        end,
    })
else
    OGP.Keys.Register("ogp_inventory.open", {
        name = "Open the inventory", description = "Shows or hides your inventory", category = "Inventory", default = KEY_I,
        OnPress = function() Inventory.Display.Toggle() end,
    })
end
