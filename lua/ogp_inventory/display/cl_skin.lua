-- The look of the window of the inventory: its colors, its fonts and the few shapes everything is drawn with. It is the look of the mock-up
-- (and of the storage windows of the Workshop it comes from): dark greys in two tones, 2 px black frames, white text with a shadow, a few
-- colors for what things are. It does not follow the theme of OGP UI: on a theme whose controls are light it would be a wrong grey. A server
-- that wants another look changes OGP.Inventory.Skin.Palette (and the font with Skin.Family).

local Inventory = OGP.Inventory
Inventory.Skin = Inventory.Skin or {}
local Skin = Inventory.Skin

Skin.Palette = Skin.Palette or {
    win = Color(75, 75, 75),          -- the window, under everything
    edge = Color(15, 15, 15),         -- the frames
    head = Color(45, 45, 45),         -- the bar of the window, a panel, a chip, a key
    panel = Color(45, 45, 45),
    well = Color(30, 30, 30),         -- the hollow a panel's content sits in
    cell = Color(75, 75, 75),         -- a cell with something in it
    cellEmpty = Color(45, 45, 45),
    info = Color(60, 60, 60),         -- the blocks of information: lighter than a panel, a plate that does nothing
    text = Color(242, 242, 242),
    muted = Color(155, 155, 155),
    faint = Color(155, 155, 155, 140),
    shadow = Color(0, 0, 0, 217),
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

-- A color at an alpha.
function Skin.Alpha(color, alpha) return Color(color.r, color.g, color.b, alpha) end
