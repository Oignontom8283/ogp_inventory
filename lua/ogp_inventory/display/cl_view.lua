-- The display that comes with the addon: a wide window made with OGP UI (so it follows the theme) that holds the panel of cl_panel.lua: the
-- grid of cells with the models, the shelf of the weapons carried, the ammunition, the details of an item. An addon that brings another
-- display replaces it (see cl_display.lua). The window grows with the screen (760 x 640 at 1080 pixels high).

local Inventory = OGP.Inventory
local Display = Inventory.Display

local function build()
    local ui = OGP.UI
    if not ui or not ui.Windows then return end -- without OGP UI there is no default display
    Inventory.DefinePanel(ui)

    local scale = Inventory.Fit.ScreenScale()
    local function px(n) return math.floor(n * scale + 0.5) end

    local panel
    local window = ui.Windows.Create("ogp_inventory.window", {
        title = "Inventory", width = px(820), height = px(640), minSize = { px(520), px(420) }, maxSize = { px(1280), px(960) },
        layout = "fill", layoutOptions = {},
        build = function(content) panel = ui.Create("InventoryPanel", content) end,
        OnClose = function()
            if IsValid(panel) then panel:CancelDrag() end
            Inventory.Client.CloseContainer() -- closing the window closes the chest
        end,
    })

    -- With a chest open the window is wide enough for two grids; it takes its size back when the chest is closed.
    local function widen(on)
        local rect = window:GetRect()
        local w = on and px(1180) or px(820)
        if rect.w == w then return end
        window:SetLimits({ minW = px(520), minH = px(420), maxW = on and px(1500) or px(1280), maxH = px(960) })
        window:SetRect({ x = rect.x - math.floor((w - rect.w) / 2), y = rect.y, w = w, h = rect.h })
    end
    hook.Add("OGPInventory.ContainerOpened", "OGPInventory.View", function()
        Display.Open()
        if window:IsOpen() then widen(true) end
    end)
    hook.Add("OGPInventory.ContainerClosed", "OGPInventory.View", function()
        if window:IsOpen() then widen(false) end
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
            if IsValid(panel) then panel:Rebuild() end
        end,
        Close = function()
            if IsValid(panel) then panel:CancelDrag() end
            window:Close()
        end,
        IsOpen = function() return window:IsOpen() end,
    })
    Inventory.Panel = function() return panel end
end

hook.Add("OGP.Ready", "OGPInventory.View", build)
