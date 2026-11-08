return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup = setupFor(Mock, root, coreRoot)

    local function fit()
        local _, _, client = setup({ ui = true })
        return client.env.OGP.Inventory.Fit, client
    end

    -- the width of a text as the fake game measures it: 8 pixels a letter
    local function measure(text) return #text * 8 end

    T.test("a grid has the columns that leave no ragged last row, between 4 and 10, and never more than the room allows", function()
        local F = fit()
        T.eq(F.Columns(30, 20), 6)
        T.eq(F.Columns(40, 20), 8)
        T.eq(F.Columns(20, 20), 5)
        T.eq(F.Columns(120, 20), 10, "never more than 10")
        T.eq(F.Columns(400, 20), 10)
        T.eq(F.Columns(30, 4), 4, "the room limits it")
        T.eq(F.Columns(30, 1), 1, "down to one column")
        T.eq(F.Columns(1, 20), 1, "one cell, one column")
        T.eq(F.Columns(2, 20), 2)
        for cells = 1, 300 do
            for room = 1, 14 do
                local columns = F.Columns(cells, room)
                T.truthy(columns >= 1 and columns <= room and columns <= math.max(1, cells), "within the room: " .. cells .. " cells, room " .. room .. " -> " .. columns)
            end
        end
        T.eq(F.Columns(0 / 0, 0 / 0), 1, "numbers that are not numbers")
        T.eq(F.Columns(nil, nil), 1)
    end)

    T.test("big numbers are made short", function()
        local F = fit()
        T.eq(F.Abbreviate(5), "5")
        T.eq(F.Abbreviate(9999), "9999")
        T.eq(F.Abbreviate(12345), "12.3k")
        T.eq(F.Abbreviate(100000), "100k")
        T.eq(F.Abbreviate(2500000), "2.5M")
        T.eq(F.Abbreviate(20000), "20k")
        T.eq(F.Abbreviate(-3), "-3")
        T.eq(F.Abbreviate("nonsense"), "0")
    end)

    T.test("a text is cut with dots so that it is never wider than the room, and a text that fits is not touched", function()
        local F = fit()
        T.eq(F.Text("Crowbar", "fontSmall", 100, measure), "Crowbar")
        for room = 0, 200, 3 do
            for _, text in ipairs({ "", "a", "Combine Heavy Pulse Rifle", string.rep("W", 80), "Éléphant énorme" }) do
                local cut = F.Text(text, "fontSmall", room, measure)
                T.truthy(measure(cut) <= room, "fits " .. room .. ": '" .. cut .. "'")
                if measure(text) <= room then T.eq(cut, text) end
            end
        end
        T.eq(F.Text("Combine Heavy Pulse Rifle", "fontSmall", 80, measure), "Combine...")
    end)

    T.test("a name is wrapped on at most the lines asked, each no wider than the room, the last one cut", function()
        local F = fit()
        for room = 16, 300, 11 do
            for lines = 1, 3 do
                local result = F.Wrap("Combine Heavy Pulse Rifle of the Resistance Forces", "fontSmall", room, lines, measure)
                T.truthy(#result >= 1 and #result <= lines, "lines at " .. room)
                for _, line in ipairs(result) do T.truthy(measure(line) <= room, "a line fits at " .. room .. ": " .. line) end
            end
        end
        T.eq(table.concat(F.Wrap("Short", "fontSmall", 200, 2, measure), "|"), "Short")
        T.eq(table.concat(F.Wrap("", "fontSmall", 200, 2, measure), "|"), "")
        T.eq(#F.Wrap("one two three four five six", "fontSmall", 96, 2, measure), 2)
    end)

    T.test("the size of a font follows the size of the cell between two limits", function()
        local F = fit()
        T.eq(F.FontSize(56, 0.26, 9, 18), 14)
        T.eq(F.FontSize(10, 0.26, 9, 18), 9)
        T.eq(F.FontSize(400, 0.26, 9, 18), 18)
    end)

    T.test("a text is never cut in the middle of a letter, and has no line break in it", function()
        local F = fit()
        local function valid(text)
            local i = 1
            while i <= #text do
                local b = string.byte(text, i)
                local n = b < 0x80 and 1 or (b >= 0xF0 and 4 or (b >= 0xE0 and 3 or (b >= 0xC0 and 2 or 0)))
                if n == 0 then return false end
                for k = 1, n - 1 do
                    local c = string.byte(text, i + k)
                    if not c or c < 0x80 or c >= 0xC0 then return false end
                end
                i = i + n
            end
            return true
        end
        local function bytes(...) return string.char(...) end
        local texts = {
            bytes(208, 159, 209, 128, 208, 184, 208, 178, 208, 181, 209, 130) .. ", " .. bytes(208, 188, 208, 184, 209, 128) .. " and all the good people",
            bytes(230, 151, 165, 230, 156, 172, 232, 170, 158, 227, 129, 174, 233, 149, 183, 227, 129, 132, 229, 144, 141, 229, 137, 141),
            bytes(195, 137) .. "l" .. bytes(195, 169) .. "phant " .. bytes(195, 169) .. "norme " .. bytes(195, 160) .. " c" .. bytes(195, 180) .. "t" .. bytes(195, 169),
            "boom " .. bytes(240, 159, 146, 165, 240, 159, 146, 165, 240, 159, 146, 165) .. " boom",
            "tab" .. string.char(9) .. "here" .. string.char(10) .. "and" .. string.char(13) .. "break",
        }
        for _, text in ipairs(texts) do
            for room = 0, 200, 3 do
                local cut = F.Text(text, "fontSmall", room, measure)
                T.truthy(valid(cut), "valid UTF-8 at " .. room .. ": " .. cut)
                T.truthy(measure(cut) <= room)
                T.falsy(cut:find("[%c]"), "no control character")
            end
        end
        T.eq(F.Clean("a" .. string.char(10) .. "b" .. string.char(9) .. "c"), "a b c")
    end)

    T.test("numbers that are not numbers, or are enormous, give something short", function()
        local F = fit()
        T.eq(F.Abbreviate(0 / 0), "0")
        T.eq(F.Abbreviate(math.huge), ">999M")
        T.eq(F.Abbreviate(-math.huge), "<-999M")
        T.eq(F.Abbreviate(2 ^ 31), ">999M")
        T.eq(F.Abbreviate(2 ^ 53), ">999M")
        T.truthy(#F.Abbreviate(999999999) <= 6, "never longer than a badge can show: " .. F.Abbreviate(999999999))
        T.eq(F.Abbreviate(nil), "0")
        T.eq(F.Abbreviate(1e20), ">999M")
    end)

    T.test("the screen scale follows the height of the screen, between three quarters and three times", function()
        local F, client = fit()
        for height, expected in pairs({ [720] = 0.75, [1080] = 1, [1440] = 1.3333333333333, [2160] = 2, [10000] = 3, [100] = 0.75 }) do
            client.env.ScrH = function() return height end
            T.truthy(math.abs(F.ScreenScale() - expected) < 1e-6, "scale at " .. height)
        end
    end)
end
