-- The display that comes with the addon: a window made with OGP UI (so it follows the theme), that shows the items of a category in a list
-- with the model of the one chosen and its actions, what is used of each limit, and what the player carries in the game (the ammunition and
-- the weapons) with a button to put it in the inventory. An addon that brings another display replaces it (see cl_display.lua).

local Inventory = OGP.Inventory
local Display = Inventory.Display
local Client = Inventory.Client

local function build()
    local ui = OGP.UI
    if not ui or not ui.Window then return end -- without OGP UI there is no default display

    local s = ui.State{
        filter = "all", chosen = "", rows = {}, options = { { id = "all", label = "All" } },
        usage = "", name = "", detail = "", model = "", refresh = 0,
    }

    local function chosenItem()
        local id = s.chosen:Get()
        if id == "" then return nil end
        for _, item in ipairs(Client.GetState().items) do
            if item.id == id then return item end
        end
        return nil
    end

    local function limitText(used, limit, format)
        local text = format and string.format(format, used) or tostring(used)
        if limit and limit > 0 then return text .. " / " .. (format and string.format(format, limit) or limit) end
        return text
    end

    -- What the window shows follows the description the server sends and the category chosen.
    local function refresh()
        local state = Client.GetState()
        local filter = s.filter:Get()

        local options, counts, known = { { id = "all", label = "All" } }, {}, { all = true }
        for _, item in ipairs(state.items) do counts[item.category] = (counts[item.category] or 0) + 1 end
        for _, category in ipairs(state.categories) do
            options[#options + 1] = { id = category.id, label = category.name .. " (" .. (counts[category.id] or 0) .. ")" }
            known[category.id] = true
        end
        if not known[filter] then filter = "all" end
        s.options:Set(options)
        s.filter:Set(filter)

        local rows = {}
        for _, item in ipairs(state.items) do
            if filter == "all" or item.category == filter then
                rows[#rows + 1] = { id = item.id, name = item.name, count = "x" .. item.count, weight = string.format("%.1f", item.weight * item.count) }
            end
        end
        s.rows:Set(rows)

        local item = chosenItem()
        if not item or (filter ~= "all" and item.category ~= filter) then s.chosen:Set("") item = nil end
        s.name:Set(item and item.name or "")
        s.model:Set(item and item.model or "")
        s.detail:Set(item and string.format("%d in the slot, %.1f each", item.count, item.weight) or "Choose an item")

        local u, l = state.usage, state.limits
        s.usage:Set("Slots " .. limitText(u.slots, l.slots) .. "    Weight " .. limitText(u.weight, l.weight, "%.1f"))
        s.refresh:Set(s.refresh:Get() + 1) -- the lists of buttons are made again
    end

    hook.Add("OGPInventory.Updated", "OGPInventory.View", refresh)
    s.filter:Subscribe("ogp_inventory.view", function() refresh() end)
    s.chosen:Subscribe("ogp_inventory.view", function() refresh() end)

    -- The buttons of the item chosen: each action, once, and for the whole slot when there is more than one.
    local function actionButtons()
        local item = chosenItem()
        if not item then return {} end
        local buttons = {}
        for _, action in ipairs(item.actions) do
            buttons[#buttons + 1] = ui.Button{ action.label, tone = action.id == "place" and "default" or "accent", grow = 1,
                on_click = function() Client.Use(item.id, action.id, 1) end }
            if item.count > 1 then
                buttons[#buttons + 1] = ui.Button{ action.label .. " x" .. item.count, grow = 1,
                    on_click = function() Client.Use(item.id, action.id, item.count) end }
            end
        end
        return buttons
    end

    -- What is carried in the game
    local function carried()
        local state = Client.GetState()
        local rows = {}
        for _, ammo in ipairs(state.ammo) do
            rows[#rows + 1] = ui.HBox{ gap = 6,
                ui.Label{ ammo.name .. "  x" .. ammo.count, grow = 1 },
                ui.Button{ "Store", size = { 70, 24 }, on_click = function() Client.UnequipAmmo(ammo.name, ammo.count) end },
            }
        end
        for _, weapon in ipairs(state.weapons) do
            rows[#rows + 1] = ui.HBox{ gap = 6,
                ui.Label{ weapon.name, grow = 1 },
                ui.Button{ "Store", size = { 70, 24 }, on_click = function() Client.StoreWeapon(weapon.class) end },
            }
        end
        if #rows == 0 then rows[1] = ui.Label{ "You carry nothing.", type = "caption" } end
        return rows
    end

    local window = ui.Window{ id = "ogp_inventory.window", title = "Inventory", size = { 640, 500 }, min = { 520, 400 }, max = { 1000, 800 },
        ui.VBox{ gap = 6,
            ui.HBox{ gap = 8,
                ui.Label{ s.usage, type = "caption", grow = 1 },
                ui.Select{ options = s.options, bind = s.filter, size = { 190, 26 } },
            },
            ui.HBox{ gap = 8, grow = 1,
                ui.Table{ rows = s.rows, bind = s.chosen, grow = 3,
                    columns = { { id = "name", title = "Name", width = 5 }, { id = "count", title = "Qty", width = 1 }, { id = "weight", title = "Weight", width = 1 } } },
                ui.VBox{ grow = 2, gap = 6,
                    ui.Model{ model = s.model, grow = 1 },
                    ui.Label{ s.name, type = "title" },
                    ui.Label{ s.detail, type = "caption" },
                    ui.List{ items = actionButtons, watch = { s.refresh } },
                },
            },
            ui.Separator{},
            ui.Label{ "Carried (the action bar)", type = "heading" },
            ui.Scroll{ size = { 100, 110 }, ui.List{ items = carried, watch = { s.refresh } } },
        },
    }

    Display.Register(Display.DEFAULT, {
        name = "Window",
        Open = function()
            if Display.IsHidden("inventory") then return end
            refresh()
            window:Open()
        end,
        Close = function() window:Close() end,
        IsOpen = function() return window:IsOpen() end,
    })
    refresh()
end

hook.Add("OGP.Ready", "OGPInventory.View", build)
