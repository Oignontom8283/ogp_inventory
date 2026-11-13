-- The display that comes with the addon: a window made with OGP UI (so it follows the theme). The bar at the top is a menu of tabs (see
-- cl_tabs.lua: "Inventory" is ours, any addon can add one); the inventory tab holds the panel of cl_panel.lua. An addon that brings another
-- display replaces all of it (see cl_display.lua). The window is 960 x 600 at 1080 pixels high, 1240 x 775 with a chest open (16:10 both
-- ways, and wide enough for the cells to keep their size).

local Inventory = OGP.Inventory
local Display = Inventory.Display
local Tabs = Inventory.Tabs

local function build()
    local ui = OGP.UI
    if not ui or not ui.Windows then return end -- without OGP UI there is no default display
    Inventory.DefinePanel(ui)
    local Theme, Draw = ui.Theme, ui.Draw
    local Skin = Inventory.Skin

    local function px(n) return math.max(1, math.floor(n * Inventory.Fit.ScreenScale() + 0.5)) end
    -- The corners of the window: a small, even curve, as on the windows of the system (8 px), the same for the frame and for what is drawn
    -- inside its 2 px edge (the bar, the red of the close button), which curves 2 px less.
    local function corner() return px(8) end
    local function innerCorner() return math.max(1, corner() - 2) end

    local panel
    local window, contents = nil, {} -- the panel of each tab, made the first time the tab is shown

    local function content(id)
        if not window or not IsValid(window:GetContent()) then return nil end
        local c = contents[id]
        if IsValid(c) then return c end
        local tab = Tabs.Get(id)
        if not tab then return nil end
        c = ui.Create("Panel", window:GetContent(), { Layout = { "fill", {} } })
        contents[id] = c
        local ok, err = pcall(tab.Build, c, window)
        if not ok then ErrorNoHalt("[OGP Inventory] the tab '" .. id .. "' failed to build: " .. tostring(err) .. "\n") end
        return c
    end

    -- Shows the panel of the active tab and hides the others, and tells the tabs when they are shown and left.
    local current
    local function showActive()
        if not window then return end
        local id = Tabs.Active()
        if not Tabs.Get(id) then id = Tabs.INVENTORY end
        for other, c in pairs(contents) do
            if other ~= id and IsValid(c) then c:SetVisible(false) end
        end
        local c = content(id)
        if not IsValid(c) then return end
        c:SetVisible(true)
        if current ~= id then
            local left = current and Tabs.Get(current)
            if left and left.OnHide and IsValid(contents[current]) then pcall(left.OnHide, contents[current]) end
            current = id
            local tab = Tabs.Get(id)
            if tab and tab.OnShow then pcall(tab.OnShow, c) end
        end
        window:GetContent():InvalidateLayout(true) -- the window gives the tab its size, and the tab gives it to what is in it
        c:InvalidateLayout(true)
    end

    -- The bar of the window: the tabs, with curved feet for the open one that join it to the window under it, and three dots in the middle of
    -- what is left, where the window is taken to move it.
    local tabRects = {}

    local function paintTitle(win, w, h)
        local P = Skin.Palette
        local list, active = Tabs.List(), Tabs.Active()
        tabRects = {}
        -- the bar is dark; the open tab has the tone of the window under it, and its feet curve out into it
        draw.RoundedBoxEx(innerCorner(), 2, 2, w - 4, h - 1, P.head, true, true, false, false)
        surface.SetDrawColor(P.barLine.r, P.barLine.g, P.barLine.b, 255)
        surface.DrawRect(2, h, w - 4, 1)
        local font = Skin.Font(px(13), 600)
        local x, top = px(18), px(4)
        local bottom = h + 1
        local radius, foot = px(10), px(9)
        for _, tab in ipairs(list) do
            local tw = Skin.Measure(font, tab.name) + px(34)
            local rect = { id = tab.id, x = x, y = top, w = tw, h = bottom - top }
            tabRects[#tabRects + 1] = rect
            if tab.id == active then
                local c = P.win
                draw.RoundedBoxEx(radius, rect.x, rect.y, rect.w, rect.h + 1, c, true, true, false, false)
                surface.SetDrawColor(P.tabLight.r, P.tabLight.g, P.tabLight.b, 255)
                surface.DrawRect(rect.x + radius, rect.y + 1, math.max(1, rect.w - 2 * radius), 1)
                if surface.DrawPoly then
                    draw.NoTexture()
                    surface.SetDrawColor(c.r, c.g, c.b, c.a)
                    -- a foot: the area between the baseline, the side of the tab and a curve that bows toward the corner
                    for _, side in ipairs({ -1, 1 }) do
                        local cx = side < 0 and rect.x or rect.x + rect.w
                        local ax, ay, bx, by = cx + side * foot, bottom + 1, cx, bottom + 1 - foot
                        local previous = { x = ax, y = ay }
                        for i = 1, 6 do
                            local t = i / 6
                            local qx = (1 - t) ^ 2 * ax + 2 * t * (1 - t) * cx + t ^ 2 * bx
                            local qy = (1 - t) ^ 2 * ay + 2 * t * (1 - t) * (bottom + 1) + t ^ 2 * by
                            local pts = { { x = cx, y = bottom + 1 }, previous, { x = qx, y = qy } }
                            if side > 0 then pts = { pts[1], pts[3], pts[2] } end -- the points go round the same way on both sides
                            surface.DrawPoly(pts)
                            previous = { x = qx, y = qy }
                        end
                    end
                end
            end
            Skin.Text(tab.name, font, rect.x + rect.w / 2, (top + h) / 2 + 1, tab.id == active and P.text or P.muted, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, true)
            x = x + tw + px(6)
        end
        -- three dots in the middle of the window, where it is taken to move it (unless a tab or the close button is there)
        local closeW = Theme.Number("closeWidth")
        if closeW <= 0 then closeW = h end
        local mid = math.floor(w / 2)
        if x + px(12) < mid - px(12) and mid + px(12) < w - closeW - px(10) then
            for i = -1, 1 do draw.RoundedBox(1, mid + i * px(8) - 1, math.floor(h / 2) - 1, px(3), px(3), P.dots) end
        end
    end

    -- The frame of the window: the mock-up's grey with a 2 px black edge, whatever the theme.
    local function paintFrame(win, w, h)
        draw.RoundedBox(corner(), 0, 2, w, h, Color(0, 0, 0, 90))
        Skin.Plate(0, 0, w, h, corner(), Skin.Palette.win, Skin.Palette.edge, 2)
    end

    -- A plain cross, as on the windows of the system: no button around it; under the mouse the place goes red and the cross white.
    local function paintClose(win, x, y, w, h, hovered, down)
        local P = Skin.Palette
        if hovered then
            -- inside the 2 px frame, row by row, and along the curve of the corner of the window when it comes near it (the bar under it is
            -- drawn so): a plain rectangle would be drawn over the frame and over the curve
            local radius, right = innerCorner(), win:GetWide() - 2
            surface.SetDrawColor(down and 148 or 196, down and 32 or 43, down and 22 or 28, 255)
            for row = math.max(y, 2), y + h - 1 do
                local limit = right
                if row - 2 < radius then
                    local dy = radius - (row - 2) - 0.5
                    limit = right - math.ceil(radius - math.sqrt(math.max(0, radius * radius - dy * dy)) - 0.01)
                end
                local to = math.min(x + w, limit)
                if to > x then surface.DrawRect(x, row, to - x, 1) end
            end
        end
        local c = hovered and P.text or P.muted
        local half = math.max(3, math.floor(math.min(w, h) * 0.18))
        local cx, cy = math.floor(x + w / 2), math.floor(y + h / 2)
        surface.SetDrawColor(c.r, c.g, c.b, 255)
        for o = 0, math.max(0, math.floor(px(1.5)) - 1) do -- a little thicker on a big screen
            surface.DrawLine(cx - half + o, cy - half, cx + half + o, cy + half)
            surface.DrawLine(cx + half + o, cy - half, cx - half + o, cy + half)
        end
    end

    local function tabAt(x, y)
        for _, rect in ipairs(tabRects) do
            if x >= rect.x and x < rect.x + rect.w and y >= rect.y and y < rect.y + rect.h then return rect.id end
        end
    end

    window = ui.Windows.Create("ogp_inventory.window", {
        title = "Inventory", width = px(960), height = px(600), minSize = { px(520), px(420) }, maxSize = { px(1500), px(960) },
        layout = "fill", layoutOptions = {}, padding = 0, persist = false,
        build = function() showActive() end,
        PaintTitle = paintTitle, PaintFrame = paintFrame, PaintClose = paintClose,
        OnTitlePress = function(win, x, y, code)
            if code ~= MOUSE_LEFT then return false end
            local id = tabAt(x, y)
            if id then Tabs.Select(id) return true end
            return false
        end,
        TitleCursor = function(win, x, y) if tabAt(x, y) then return "hand" end end,
        OnClose = function()
            if IsValid(panel) then panel:CancelDrag() end
            Inventory.Client.CloseContainer() -- closing the window closes the chest
        end,
    })

    -- The tab of the inventory itself.
    Tabs.Add(Tabs.INVENTORY, { name = "Inventory", order = 0, Build = function(c) panel = ui.Create("InventoryPanel", c) end })
    hook.Add("OGPInventory.TabSelected", "OGPInventory.View", showActive)
    hook.Add("OGPInventory.TabsChanged", "OGPInventory.View", function()
        for id, c in pairs(contents) do
            if not Tabs.Get(id) and IsValid(c) then c:Remove() contents[id] = nil end
        end
        showActive()
    end)

    -- With a chest open the window is wide enough for two grids; it takes its size back when the chest is closed.
    local function widen(on)
        local rect = window:GetRect()
        local w, h = on and px(1240) or px(960), on and px(775) or px(600)
        if rect.w == w and rect.h == h then return end
        window:SetLimits({ minW = px(520), minH = px(420), maxW = px(1500), maxH = px(960) })
        window:SetRect({ x = rect.x - math.floor((w - rect.w) / 2), y = rect.y - math.floor((h - rect.h) / 2), w = w, h = h })
    end
    hook.Add("OGPInventory.ContainerOpened", "OGPInventory.View", function()
        Tabs.Select(Tabs.INVENTORY)
        Display.Open()
        if window:IsOpen() then widen(true) end
    end)
    -- a chest is only opened with the window shut: the window that opened with it closes with it (too far, taken in hand, the use key)
    hook.Add("OGPInventory.ContainerClosed", "OGPInventory.View", function()
        if window:IsOpen() then
            widen(false)
            Display.Close()
        end
    end)

    -- the panel shows what the client believes, at once: each change redraws it (a closed window is drawn again when it opens)
    hook.Add("OGPInventory.Updated", "OGPInventory.View", function()
        if window:IsOpen() and IsValid(panel) then panel:Rebuild() end
    end)
    hook.Add("OnScreenSizeChanged", "OGPInventory.View", function()
        Inventory.Fit.ClearCache()
        if IsValid(panel) then panel:Rebuild() end
    end)

    Display.Register(Display.DEFAULT, {
        name = "Window",
        Open = function()
            if Display.IsHidden("inventory") then return end
            window:Open()
            widen(Inventory.Client.GetState().container ~= nil)
            showActive()
            if IsValid(panel) then panel:Rebuild() end
        end,
        Close = function()
            if IsValid(panel) then panel:CancelDrag() end
            window:Close()
        end,
        IsOpen = function() return window:IsOpen() end,
    })
    Inventory.Panel = function() return panel end
    Inventory.Window = function() return window end
end

hook.Add("OGP.Ready", "OGPInventory.View", build)
