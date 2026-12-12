-- The inventory of a player in OGP Admin (when it is installed): a page in the sheet of a player, for who has ogp_inventory.view.

local Inventory = OGP.Inventory

Inventory.VIEW = "ogp_inventory.view"
OGP.Permissions.Register(Inventory.VIEW, { description = "See what the players carry, in the administration window", min = "admin" })

local function install()
    local Admin = OGP.Admin
    if not Admin or not Admin.AddQuery or not Admin.AddPlayerPage then return end
    Admin.AddQuery("inventory.of", { permission = Inventory.VIEW, run = function(_, a)
        local target
        for _, p in ipairs(player.GetAll()) do
            if IsValid(p) and p:SteamID64() == tostring(a.id) then target = p break end
        end
        if not target then return false, "the player is not here: their inventory is read when they connect" end
        local rows = {}
        for i, item in ipairs(Inventory.Items(target)) do
            rows[i] = { id = item.id, slot = item.slot, name = item.name, count = item.count, category = item.category, weight = item.weight }
        end
        table.sort(rows, function(x, y) return (x.slot or 0) < (y.slot or 0) end)
        return { rows = rows }
    end })
    Admin.AddPlayerPage("ogp_inventory", { title = "Inventory", query = "inventory.of", columns = {
        { id = "slot", title = "Slot", width = 1 }, { id = "name", title = "Item", width = 4 }, { id = "count", title = "Count", width = 1 },
        { id = "category", title = "Category", width = 2 }, { id = "weight", title = "Weight", width = 1 } } })
end

install()
hook.Add("OGP.Admin.Loaded", "OGP.Inventory.Admin", install)
