-- Making things fit. A display must never let a model or a text stick out of its cell, whatever the size of the window, the resolution, the
-- size of the font of the theme or the length of a name: every size here is worked out from the room there is, and every text is cut to the room
-- it has. The functions that only count (Columns, Abbreviate) know nothing about the game, so they are easy to try with any numbers.

local Inventory = OGP.Inventory
Inventory.Fit = Inventory.Fit or {}
local Fit = Inventory.Fit

-- How big the screen is compared with 1080 pixels high: a 4K screen draws everything twice as big, a 720p screen smaller (never under 3/4).
function Fit.ScreenScale()
    local height = ScrH and ScrH() or 1080
    return math.max(0.75, math.min(3, height / 1080))
end

-- Cells ------------------------------------------------------------------------------------------------------------------------------------

-- How many columns a grid of `cells` cells has: the number that leaves no ragged last row (or the least), as close as possible to a grid a
-- little wider than tall, between 4 and 10 columns, and never more than `maxColumns` (the room there is).
function Fit.Columns(cells, maxColumns)
    local function whole(n) n = tonumber(n) or 1 if n ~= n or n == math.huge then return 1 end return math.max(1, math.floor(n)) end
    cells, maxColumns = whole(cells), whole(maxColumns)
    local high = math.min(10, maxColumns, cells)
    local low = math.min(4, high)
    local target = math.sqrt(cells * 1.4)
    local best, bestScore = low, math.huge
    for columns = low, high do
        local waste = math.ceil(cells / columns) * columns - cells
        local score = waste * 1.5 + math.abs(columns - target)
        if score < bestScore then best, bestScore = columns, score end
    end
    return best
end

-- Numbers and texts ---------------------------------------------------------------------------------------------------------------------------

-- A number in little room: 999, 1234, 12.3k, 4.5M.
function Fit.Abbreviate(n)
    n = tonumber(n) or 0
    if n ~= n then return "0" end
    if n >= 1e9 then return ">999M" end
    if n <= -1e9 then return "<-999M" end
    n = math.floor(n)
    if n < 10000 then return tostring(n) end
    if n < 1000000 then
        local k = n / 1000
        local text = k < 100 and string.format("%.1fk", k) or string.format("%dk", math.floor(k))
        return (string.gsub(text, "%.0k", "k"))
    end
    local m = n / 1000000
    local text = m < 100 and string.format("%.1fM", m) or string.format("%dM", math.floor(m))
    return (string.gsub(text, "%.0M", "M"))
end

-- Texts that were already worked out (the same name in the same room again each frame): cleared when the theme, the size of the window or
-- the language changes.
local cache, cached = {}, 0
function Fit.ClearCache() cache, cached = {}, 0 end

-- A text that can be drawn on one line: no line breaks, tabs or other control characters (the game does not break lines when it draws).
function Fit.Clean(text)
    return (string.gsub(tostring(text or ""), "[%c]", " "))
end

-- The first `n` bytes of a text, less if that would cut a letter in two (UTF-8: the bytes 0x80 to 0xBF go with the one before).
local function head(text, n)
    while n > 0 and n < #text do
        local byte = string.byte(text, n + 1)
        if byte >= 0x80 and byte < 0xC0 then n = n - 1 else break end
    end
    return string.sub(text, 1, n)
end
Fit.Head = head

-- The text, cut with "..." so that it is no wider than `maxWidth` in the font (a font token of OGP UI). `measure(text)` gives the width
-- of a text; by default the font is measured with the game's functions. Never cuts a letter in two.
function Fit.Text(text, font, maxWidth, measure)
    text = Fit.Clean(text)
    local key
    if not measure then
        key = tostring(font) .. "|" .. maxWidth .. "|" .. text
        local known = cache[key]
        if known then return known end
        measure = function(t)
            local w = OGP.UI.Draw.TextSize(t, font)
            return w
        end
    end
    local function remember(result)
        if key then
            if cached > 2000 then Fit.ClearCache() end
            cache[key], cached = result, cached + 1
        end
        return result
    end
    if maxWidth <= 0 then return "" end
    if measure(text) <= maxWidth then return remember(text) end
    local dots = "..."
    if measure(dots) > maxWidth then return remember("") end
    local low, high = 0, #text
    while low < high do -- the longest start that fits with the dots
        local mid = math.ceil((low + high) / 2)
        if measure(head(text, mid) .. dots) <= maxWidth then low = mid else high = mid - 1 end
    end
    return remember(head(text, low) .. dots)
end

-- The text on at most `maxLines` lines of `maxWidth`: cut at spaces where it can, the last line cut with "...". Returns a list of lines.
function Fit.Wrap(text, font, maxWidth, maxLines, measure)
    text = Fit.Clean(text)
    measure = measure or function(t) return (OGP.UI.Draw.TextSize(t, font)) end
    local lines, current = {}, ""
    for word in string.gmatch(text, "%S+") do
        local candidate = current == "" and word or (current .. " " .. word)
        if measure(candidate) <= maxWidth then
            current = candidate
        else
            if current ~= "" then lines[#lines + 1] = current end
            current = word
        end
    end
    if current ~= "" then lines[#lines + 1] = current end
    if #lines == 0 then return { "" } end
    -- a word wider than the line, or too many lines: cut
    local result = {}
    for i = 1, math.min(#lines, maxLines) do result[i] = lines[i] end
    if #lines > maxLines then result[maxLines] = Fit.Text(lines[maxLines] .. " " .. table.concat(lines, " ", maxLines + 1), font, maxWidth, measure) end
    for i, line in ipairs(result) do result[i] = Fit.Text(line, font, maxWidth, measure) end
    return result
end

-- A size of font for something that has `height` pixels: about a quarter of the height of a cell, between a minimum and a maximum.
function Fit.FontSize(height, fraction, min, max)
    return math.max(min, math.min(max, math.floor(height * fraction)))
end
