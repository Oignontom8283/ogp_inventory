-- Not a test: draws the window of the inventory in the fake game and writes what was drawn (boxes, texts, lines, icons) to a file, so that
-- local/scripts/render_draws.py can make a picture of it. It runs only when OGP_RENDER_OUT is set (a folder):
--   OGP_RENDER_OUT=C:/some/folder python local/scripts/run_tests.py ogp_inventory
-- The picture is what the code draws, with the fake's fonts (8 pixels a letter): it shows places, sizes, colors and shapes, not the look of
-- the real fonts or of the models.

return function(T, Mock, root, coreRoot)
    local out = os.getenv("OGP_RENDER_OUT")
    if not out or out == "" then return end

    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    local function encode(v, indent)
        local kind = type(v)
        if kind == "nil" then return "null" end
        if kind == "number" then
            if v ~= v or v == math.huge or v == -math.huge then return "0" end
            return string.format("%.4f", v)
        end
        if kind == "boolean" then return tostring(v) end
        if kind == "string" then
            return '"' .. (string.gsub(v, '[%c"\\]', function(c)
                if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" end
                return string.format("\\u%04x", string.byte(c))
            end)) .. '"'
        end
        if kind == "table" then
            if v.r and v.g and v.b and not v[1] then return string.format('{"r":%d,"g":%d,"b":%d,"a":%d}', v.r, v.g, v.b, v.a or 255) end
            local n, max = 0, 0
            for k in pairs(v) do n = n + 1; if type(k) == "number" and k > max then max = k end end
            local parts = {}
            if n == max then
                for i = 1, max do parts[i] = encode(v[i]) end
                return "[" .. table.concat(parts, ",") .. "]"
            end
            for k, x in pairs(v) do
                if type(x) ~= "function" and type(x) ~= "userdata" then parts[#parts + 1] = encode(tostring(k)) .. ":" .. encode(x) end
            end
            return "{" .. table.concat(parts, ",") .. "}"
        end
        return "null"
    end

    -- Paints a panel and everything in it, in the order the game does (the panel, its children, then what goes over), and notes the models.
    local function paintTree(env, client, panel, ox, oy)
        if not panel:IsValid() or not panel:IsVisible() then return end
        local x, y = panel:GetPos()
        local w, h = panel:GetSize()
        local m = env.Matrix()
        m:Translate({ x = x, y = y }) -- the matrices add up: only the place in the parent
        env.cam.PushModelMatrix(m)
        if panel.Paint then panel:Paint(w, h) end
        if panel.__modelName then client.drawn[#client.drawn + 1] = { "icon", ox + x, oy + y, w, h, panel.__modelName } end
        if panel.Entity then client.drawn[#client.drawn + 1] = { "bust", ox + x, oy + y, w, h } end
        for _, child in ipairs(panel:GetChildren()) do paintTree(env, client, child, ox + x, oy + y) end
        if panel.PaintOver then panel:PaintOver(w, h) end
        env.cam.PopModelMatrix()
    end

    local function dump(client, name, w, h)
        local fonts = {}
        for font, spec in pairs(client.fonts) do fonts[font] = { size = spec.size, weight = spec.weight, name = spec.font } end
        local file = assert(io.open(out .. "/" .. name .. ".json", "w"))
        file:write(encode({ name = name, w = w, h = h, fonts = fonts, draws = client.drawn }))
        file:close()
    end

    local function scenario(opts)
        local world, server, client, ply, Inv = setup({ ui = true })
        local env = client.env
        local handler = Inv.GetHandler("ogp_inventory.prop")
        local items = {
            { "healthkit", "models/items/healthkit.mdl", 25 }, { "healthkit", "models/items/healthkit.mdl", 12 }, { "armor", "models/items/battery.mdl", 1 },
            { "bread", "models/food/burger.mdl", 8 }, { "smg ammo", "models/items/boxmrounds.mdl", 125 }, { "crate", "models/props_junk/wood_crate001a.mdl", 3 },
            { "brick", "models/props_junk/cinderblock01a.mdl", 5 },
        }
        for _, item in ipairs(items) do Inv.Add(ply, Inv.NewItem(handler, item[1], {}, { model = item[2], count = item[3], weight = 1 })) end
        for _, class in ipairs({ "weapon_pistol", "weapon_smg1" }) do
            local weapon = server.env.ents.Create(class)
            weapon:Spawn()
            Inv.Take(ply, weapon)
        end
        ply:Give("weapon_pistol")
        ply:Give("weapon_smg1")
        ply.activeWeapon = ply:GetWeapon("weapon_pistol")
        ply.ammo = { SMG1 = 214, Pistol = 89 }
        Inv.SendState(ply)
        world:Flush()
        client:Press(env.KEY_I)
        client:Release(env.KEY_I)
        world:Flush()
        return world, server, client, ply, Inv
    end

    local function windowShot(client, name, extra)
        local env = client.env
        local window = env.OGP.Inventory.Window()
        env._vguiFlush()
        client:ClearDrawn()
        local w, h = window:GetSize()
        local m = env.Matrix()
        m:Translate({ x = 0, y = 0 })
        env.cam.PushModelMatrix(m)
        window:Paint(w, h)
        for _, child in ipairs(window:GetChildren()) do paintTree(env, client, child, 0, 0) end
        env.cam.PopModelMatrix()
        if extra then extra(window) end
        dump(client, name, w, h)
    end

    T.test("render: the inventory window", function()
        local _, _, client = scenario()
        client.env.OGP.Inventory.Panel():Rebuild()
        windowShot(client, "inventory")
    end)

    T.test("render: with a chest", function()
        local world, server, client, ply, Inv = scenario()
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(chest, { cells = 18, name = "Basic Container" })
        Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "healthkit", {}, { model = "models/items/healthkit.mdl", count = 25, weight = 1 }), 1)
        Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "crate", {}, { model = "models/props_junk/wood_crate001a.mdl", count = 2, weight = 1 }), 4)
        Inv.Containers.Open(ply, chest)
        world:Flush()
        client.env._vguiFlush()
        windowShot(client, "chest")
    end)

    T.test("render: half a stack carried by the mouse", function()
        local _, _, client = scenario()
        local env = client.env
        local panel = env.OGP.Inventory.Panel()
        panel:Rebuild()
        local rect = panel:_CellRect(1)
        local cx, cy = rect.x + rect.w / 2, rect.y + rect.h / 2
        client:MoveMouse(panel:LocalToScreen(cx, cy))
        panel:OnCursorMoved(cx, cy)
        panel:OnMousePressed(env.MOUSE_RIGHT)
        client:MoveMouse(panel:LocalToScreen(cx + 150, cy + 50))
        panel:OnCursorMoved(cx + 150, cy + 50)
        env._vguiFlush()
        windowShot(client, "drag", function(window)
            local wx, wy = window:GetPos()
            local m = env.Matrix()
            m:Translate({ x = -wx, y = -wy })
            env.cam.PushModelMatrix(m)
            paintTree(env, client, panel._ghost, -wx, -wy)
            env.cam.PopModelMatrix()
        end)
    end)

    T.test("render: the card of a chest in the world", function()
        local world, server, client, ply, Inv = setup({ ui = true })
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        chest.CPPIGetOwner = function() return ply end
        Inv.Containers.Make(chest, { cells = 12, name = "Basic Container", description = "A sturdy wooden crate. Anyone can open it unless it is locked." })
        for i = 1, 8 do
            Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick" .. i, {}, { model = "models/brick.mdl", count = 1, weight = 1 }), i)
        end
        ply.traceHit = { entity = chest }
        client:ClearDrawn()
        client.env.hook.Run("HUDPaint")
        dump(client, "worldcard", 1920, 1080)
    end)

    T.test("render: a tooltip", function()
        local world, _, client = scenario()
        local env = client.env
        local panel = env.OGP.Inventory.Panel()
        panel:Rebuild()
        local rect = panel:_CellRect(2)
        local sx, sy = panel:LocalToScreen(rect.x + rect.w / 2, rect.y + rect.h / 2)
        client:MoveMouse(sx, sy)
        panel:OnCursorMoved(rect.x + rect.w / 2, rect.y + rect.h / 2)
        world.time = world.time + 1
        panel:Think()
        env._vguiFlush()
        windowShot(client, "tooltip", function(window)
            local tip = panel._card
            if tip and tip:IsVisible() then
                local wx, wy = window:GetPos()
                local tx, ty = tip:GetPos()
                local m = env.Matrix()
                m:Translate({ x = -wx, y = -wy }) -- the card is placed on the screen: drawn where it is over the window
                env.cam.PushModelMatrix(m)
                paintTree(env, client, tip, -wx, -wy)
                env.cam.PopModelMatrix()
            end
        end)
    end)
end
