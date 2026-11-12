-- The look of the window of the inventory: its colors, its fonts and the few shapes everything is drawn with. It is the look of the mock-up
-- (and of the storage windows of the Workshop it comes from): dark greys in two tones, 2 px black frames, white text with a shadow, a few
-- colors for what things are. It does not follow the theme of OGP UI: on a theme whose controls are light it would be a wrong grey. A server
-- that wants another look changes OGP.Inventory.Skin.Palette (and the font with Skin.Family).

local Inventory = OGP.Inventory
Inventory.Skin = Inventory.Skin or {}
local Skin = Inventory.Skin

-- Every color is the one the mock-up ends up with on the screen, solid. The game mixes see-through colors in linear light: a light veil comes
-- out much lighter and a dark one much less dark than in a drawing program, so nothing here is drawn see-through.
Skin.Palette = Skin.Palette or {
    win = Color(75, 75, 75),          -- the window, under everything
    edge = Color(15, 15, 15),         -- the frames
    head = Color(45, 45, 45),         -- the bar of the window, a panel, a chip, a key
    panel = Color(45, 45, 45),
    line = Color(25, 25, 25),         -- the line under the title of a panel
    barLine = Color(20, 20, 20),      -- the line under the bar of the window
    well = Color(30, 30, 30),         -- the hollow a panel's content sits in
    iconHollow = Color(29, 29, 29),   -- the hollow of the model of a card
    cardFoot = Color(32, 32, 32),     -- the foot of a card, where the keys are
    cell = Color(75, 75, 75),         -- a cell with something in it: its top band
    cellLow = Color(30, 30, 30),      -- the part under the band
    cellName = Color(12, 12, 12),     -- the band of the name
    cellEmpty = Color(45, 45, 45),
    rowEdge = Color(66, 66, 66),      -- a row of the hot bar or of the ammunition: its light edge
    rowFill = Color(80, 80, 80),
    rowLow = Color(64, 64, 64),       -- its lower half
    rowLight = Color(97, 97, 97),     -- the thin light along its top
    hollowEdge = Color(104, 104, 104),-- the hollow of its icon
    hollow = Color(73, 73, 73),
    hand = Color(92, 104, 80),        -- the tag "IN HAND"
    info = Color(60, 60, 60),         -- the blocks of information
    infoEdge = Color(41, 41, 41),
    thumb = Color(91, 91, 91),        -- the scrollbar
    tabLight = Color(93, 93, 93),     -- the thin light along the top of the open tab
    dots = Color(74, 74, 74),         -- the three dots of the bar
    text = Color(242, 242, 242),
    muted = Color(155, 155, 155),
    faint = Color(106, 106, 106),     -- the number of an empty cell
    shadow = Color(8, 8, 8),
    success = Color(127, 174, 82), warning = Color(217, 164, 65), danger = Color(204, 90, 64), accent = Color(93, 159, 212),
    gold = Color(216, 176, 78),
}
Skin.Family = Skin.Family or "Roboto"

local fonts = {}

-- A font at a size (pixels, already scaled) and a weight (400, 500, 600, 700): made once.
function Skin.Font(size, weight)
    size = math.max(6, math.floor(size + 0.5))
    weight = weight or 500
    local key = size .. "_" .. weight
    local name = fonts[key]
    if not name then
        name = "OGPInventory_" .. key
        surface.CreateFont(name, { font = Skin.Family, size = size, weight = weight, antialias = true, extended = true })
        fonts[key] = name
    end
    return name
end

function Skin.Measure(font, text)
    surface.SetFont(font)
    return surface.GetTextSize(text)
end

-- The text cut with "..." so that it is no wider than `room` in the font (never a letter cut in two).
function Skin.Fit(text, font, room)
    return Inventory.Fit.Text(text, nil, room, function(t) return (Skin.Measure(font, t)) end)
end

-- A text, with the shadow of one pixel the games give to the text over their cells.
function Skin.Text(text, font, x, y, color, xAlign, yAlign, shadow)
    if shadow then draw.SimpleText(text, font, x + 1, y + 1, Skin.Palette.shadow, xAlign, yAlign) end
    return draw.SimpleText(text, font, x, y, color, xAlign, yAlign)
end

-- A rounded plate: a frame of `bw` pixels in `border` (none: no frame), a fill inside it.
function Skin.Plate(x, y, w, h, radius, fill, border, bw)
    bw = bw or 1
    if border then
        draw.RoundedBox(radius, x, y, w, h, border)
        if fill then draw.RoundedBox(math.max(0, radius - bw), x + bw, y + bw, w - 2 * bw, h - 2 * bw, fill) end
    elseif fill then
        draw.RoundedBox(radius, x, y, w, h, fill)
    end
end

-- A line of color `thick` pixels high along the top of a rounded plate that starts at x, y and is w wide, following its two top corners (of
-- `radius`). Row by row: a rounded box that is lower than its corners would draw the corners below the line, over what is under it.
function Skin.Stripe(x, y, w, thick, radius, color)
    surface.SetDrawColor(color.r, color.g, color.b, color.a or 255)
    for row = 0, thick - 1 do
        local inset = 0
        if radius > 0 and row < radius then
            local dy = radius - row - 0.5
            inset = math.ceil(radius - math.sqrt(math.max(0, radius * radius - dy * dy)) - 0.01)
        end
        if w - 2 * inset > 0 then surface.DrawRect(x + inset, y + row, w - 2 * inset, 1) end
    end
end

-- A color at an alpha.
function Skin.Alpha(color, alpha) return Color(color.r, color.g, color.b, alpha) end

-- The icon of a model (what ModelImage shows) is an image the game makes once on each computer (materials/spawnicons/...). One that was never
-- made would leave the cell empty: it is asked for, and the icons of that model are shown again when the game has made it.
local asked, icons = {}, setmetatable({}, { __mode = "k" })
function Inventory.EnsureIcon(icon, model)
    if type(model) ~= "string" or model == "" then return end
    icons[icon] = string.lower(model)
    if asked[string.lower(model)] then return end
    asked[string.lower(model)] = true
    local path = "spawnicons/" .. string.gsub(string.lower(model), "%.mdl$", "") .. ".png"
    local material = Material and Material(path)
    if (not material or (material.IsError and material:IsError())) and icon.RebuildSpawnIcon then icon:RebuildSpawnIcon() end
end

hook.Add("SpawniconGenerated", "OGPInventory.Icons", function(model)
    model = string.lower(tostring(model or ""))
    for icon, wanted in pairs(icons) do
        if IsValid(icon) and wanted == model then icon:SetModel(icon.OGPModel and string.lower(icon.OGPModel) or model) end
    end
end)
