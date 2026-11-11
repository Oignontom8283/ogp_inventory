-- The card of an item: what the mouse is over, told beside its cell, drawn like the card of the mock-up (a line of the color of what it is
-- along the top, a head with the model and the name, a line about it, figures, tags, and at the foot the keys and what they do). Its content
-- is what the providers of Info say (cl_info.lua); it is drawn with the inventory's own look (cl_skin.lua), not with the theme.
--
--   local card = OGP.UI.Create("InventoryCard")
--   card:Show(owner, spec, anchor)   -- anchor: a rectangle of the screen; the card goes on its right, or on its left when there is no room
--   card:Hide()

local Inventory = OGP.Inventory
local Fit = Inventory.Fit

local DELAY = 0.12 -- seconds before the card shows, so that it does not flicker while the mouse crosses the cells

function Inventory.DefineCard(ui)
    if ui.Components.Exists("InventoryCard") then return end
    local Skin = Inventory.Skin

    local function px(n) return math.max(1, math.floor(n * Fit.ScreenScale() + 0.5)) end

    -- "Right click: Place" is a key and what it does (R-CLICK, place: the words of the keys at the foot of the window); anything else is only
    -- words.
    local KEYS = { ["right click"] = "R-CLICK", ["double click"] = "DBL-CLICK", ["shift click"] = "SHIFT", ["click"] = "CLICK", ["right drag"] = "R-DRAG", ["drag"] = "DRAG" }
    local function splitHint(hint)
        local key, label = string.match(hint, "^(.-):%s*(.+)$")
        if key and key ~= "" and #key <= 24 then
            local lower = string.lower(label)
            if string.sub(label, 2) == string.sub(lower, 2) then label = lower end -- "Place" -> "place", "TNT" stays
            return KEYS[string.lower(key)] or string.upper(key), label
        end
        return nil, hint
    end

    ui.Components.Register("InventoryCard", {
        base = "Base",

        Init = function(self)
            self:SetMouseInputEnabled(false)
            self:SetKeyboardInputEnabled(false)
            if self.SetDrawOnTop then self:SetDrawOnTop(true) end
            self:SetVisible(false)
        end,

        -- Sets what the card says and works out where each part goes; its size follows.
        _Layout = function(self, spec)
            local P = Skin.Palette
            local w = px(244)
            local L = { w = w, pad = px(12) }
            L.titleFont, L.subFont = Skin.Font(px(15.5), 700), Skin.Font(px(11), 600)
            L.bodyFont, L.statFont, L.valueFont = Skin.Font(px(11.5), 500), Skin.Font(px(11.5), 500), Skin.Font(px(12), 700)
            L.tagFont, L.keyFont, L.hintFont = Skin.Font(px(9), 700), Skin.Font(px(10), 600), Skin.Font(px(11), 500)
            local measure = function(font) return function(t) return (Skin.Measure(font, t)) end end
            local y = px(58)
            L.head = y
            L.lines = {}
            if spec.description and spec.description ~= "" then
                L.lines = Fit.Wrap(spec.description, nil, w - 2 * L.pad, 6, measure(L.bodyFont))
                y = y + px(10) + #L.lines * px(16)
            end
            L.descEnd = y
            L.stats = {}
            if spec.stats and #spec.stats > 0 then
                y = y + px(6)
                for _, stat in ipairs(spec.stats) do
                    L.stats[#L.stats + 1] = { label = tostring(stat[1] or ""), value = tostring(stat[2] or ""), style = stat[3], y = y }
                    y = y + px(20)
                end
            end
            L.tags = {}
            if spec.tags and #spec.tags > 0 then
                y = y + px(8)
                local x = L.pad
                for _, tag in ipairs(spec.tags) do
                    local word = string.upper(tostring(type(tag) == "table" and (tag[1] or tag.text) or tag))
                    local tw = Skin.Measure(L.tagFont, word) + px(14)
                    if x + tw > w - L.pad and x > L.pad then
                        x = L.pad
                        y = y + px(20)
                    end
                    L.tags[#L.tags + 1] = { word = word, style = type(tag) == "table" and (tag[2] or tag.style) or "default", x = x, y = y, w = math.min(tw, w - 2 * L.pad), h = px(16) }
                    x = x + tw + px(6)
                end
                y = y + px(16)
            end
            if self._extraH and self._extraH > 0 then
                y = y + px(8)
                L.extra = y
                y = y + self._extraH
            end
            y = y + px(10)
            -- the foot: the keys one after the other on a line of 28, a new line when there is no room
            L.hints = {}
            if spec.hints and #spec.hints > 0 then
                L.foot = y
                local x, line = L.pad, 0
                for _, hint in ipairs(spec.hints) do
                    local key, label = splitHint(hint)
                    local kw = key and (math.max(px(18), Skin.Measure(L.keyFont, key) + px(12)) + px(7)) or 0
                    local width = kw + Skin.Measure(L.hintFont, label)
                    if x > L.pad and x + width > w - L.pad then
                        x, line = L.pad, line + 1
                    end
                    L.hints[#L.hints + 1] = { key = key, label = label, x = x, kw = kw, y = y + line * px(24) + px(5) }
                    x = x + width + px(12)
                end
                y = y + (line + 1) * px(24) + px(4)
            end
            L.h = y
            return L
        end,

        -- Shows the card of `owner` with what `spec` says, beside `anchor`. The same key again does nothing (the card stays where it is).
        Show = function(self, owner, spec, anchor)
            if self._owner == owner and spec.key ~= nil and self._key == spec.key then return end
            self._owner, self._key, self._spec = owner, spec.key, spec
            -- what addons put under the figures: any component, in a panel of the card's width
            self._extraH = 0
            if IsValid(self._extra) then self._extra:Remove() end
            self._extra = nil
            if type(spec.extra) == "function" then
                self._extra = ui.Create("Panel", self, { Layout = { "stack", { gap = px(4) } } })
                local ok, err = pcall(spec.extra, self._extra)
                if not ok then ErrorNoHalt("[OGP Inventory] the extra of a card failed: " .. tostring(err) .. "\n") end
                local _, eh = self._extra:GetPreferredSize()
                self._extraH = math.min(px(200), math.max(0, eh or 0))
            end
            self._layout = self:_Layout(spec)
            if IsValid(self._extra) then
                self._extra:SetPos(self._layout.pad, self._layout.extra or 0)
                self._extra:SetSize(self._layout.w - 2 * self._layout.pad, self._extraH)
                self._extra:InvalidateLayout(true)
            end
            self:SetSize(self._layout.w, self._layout.h)
            -- the model, in its hollow in the head
            local model = type(spec.model) == "string" and spec.model ~= "" and string.lower(spec.model) ~= "models/error.mdl" and string.lower(spec.model) or nil
            if model then
                if not IsValid(self._icon) then
                    self._icon = vgui.Create("ModelImage", self)
                    self._icon:SetMouseInputEnabled(false)
                end
                local s = px(36)
                self._icon:SetPos(px(12), px(14))
                self._icon:SetSize(s, s)
                if self._icon.OGPModel ~= model then
                    self._icon:SetModel(model)
                    self._icon.OGPModel = model
                    if Inventory.EnsureIcon then Inventory.EnsureIcon(self._icon, model) end
                end
                self._icon:SetVisible(true)
            elseif IsValid(self._icon) then
                self._icon:SetVisible(false)
            end
            self:Place(anchor)
            self._showAt = SysTime() + DELAY
            self:SetVisible(false)
        end,

        -- Beside `anchor` (a rectangle of the screen), on its right, or on its left when there is no room; always on the screen. A card
        -- that follows something that moves (a container in the world) is placed again at each frame.
        Place = function(self, anchor)
            local w, h = self:GetSize()
            local sw, sh = ScrW(), ScrH()
            local x, y = sw - w, 0
            if anchor then
                x, y = anchor.x + anchor.w + px(10), anchor.y - px(4)
                if x + w > sw then x = anchor.x - w - px(10) end
            end
            self:SetPos(math.floor(math.max(0, math.min(x, sw - w))), math.floor(math.max(0, math.min(y, sh - h))))
        end,

        Hide = function(self)
            self._owner, self._key, self._spec, self._showAt = nil, nil, nil, nil
            self:SetVisible(false)
        end,

        IsShown = function(self) return self._spec ~= nil and self:IsVisible() end,
        GetSpec = function(self) return self._spec end,

        -- Called by the panel that owns the card at each frame (a panel that is hidden does not think: the card cannot show itself).
        Tick = function(self)
            if self._showAt and SysTime() >= self._showAt then
                self._showAt = nil
                self:SetVisible(true)
                self:MoveToFront()
            end
            local owner = self._owner
            if owner and (not IsValid(owner) or not owner:IsVisible()) then self:Hide() end
        end,

        Paint = function(self, w, h)
            local spec, L = self._spec, self._layout
            if not spec or not L then return end
            local P = Skin.Palette
            local accent = P[spec.accent or "accent"] or P.accent
            -- the plate, the head, the line of color along the top
            Skin.Plate(0, 0, w, h, px(8), P.panel, P.edge, 2)
            draw.RoundedBoxEx(px(6), 2, 2, w - 4, px(3), accent, true, true, false, false)
            surface.SetDrawColor(P.line.r, P.line.g, P.line.b, 255)
            surface.DrawRect(2, L.head - 1, w - 4, 1)
            Skin.Plate(px(10), px(12), px(40), px(40), px(5), P.iconHollow, P.edge, 1)
            local textX = px(60)
            local room = w - textX - L.pad
            Skin.Text(Skin.Fit(spec.title or "", L.titleFont, room), L.titleFont, textX, px(28), P.text, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
            if spec.subtitle then
                Skin.Text(Skin.Fit(spec.subtitle, L.subFont, room), L.subFont, textX, px(46), accent, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
            end
            if not (IsValid(self._icon) and self._icon:IsVisible()) and spec.title then
                local letter = string.upper(Fit.Head(Fit.Clean(spec.title ~= "" and spec.title or "?"), 1))
                Skin.Text(letter ~= "" and letter or "?", Skin.Font(px(20), 700), px(30), px(32), P.muted, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
            end
            -- the description
            for i, line in ipairs(L.lines) do
                Skin.Text(line, L.bodyFont, L.pad, L.head + px(10) + (i - 1) * px(16) + px(6), P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
            end
            -- the figures: the name on the left, the value on the right, a fine line under
            for _, stat in ipairs(L.stats) do
                local cy = stat.y + px(10)
                local valueColor = (stat.style and stat.style ~= "default" and P[stat.style]) or P.text
                local vw = Skin.Measure(L.valueFont, stat.value)
                Skin.Text(stat.value, L.valueFont, w - L.pad, cy, valueColor, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER, true)
                Skin.Text(Skin.Fit(stat.label, L.statFont, w - 2 * L.pad - vw - px(10)), L.statFont, L.pad, cy, P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
                surface.SetDrawColor(P.infoEdge.r + 19, P.infoEdge.g + 19, P.infoEdge.b + 19, 255)
                surface.DrawRect(L.pad, stat.y + px(20) - 1, w - 2 * L.pad, 1)
            end
            -- the tags: a small plate, a mark of their color, the word in their color
            for _, tag in ipairs(L.tags) do
                local c = P[tag.style] or P.muted
                draw.RoundedBox(px(3), tag.x, tag.y, tag.w, tag.h, P.head)
                surface.SetDrawColor(c.r, c.g, c.b, 255)
                surface.DrawRect(tag.x, tag.y, 2, tag.h)
                Skin.Text(Skin.Fit(tag.word, L.tagFont, tag.w - px(6)), L.tagFont, tag.x + tag.w / 2 + 1, tag.y + tag.h / 2, c, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
            end
            -- the foot: the keys and what they do
            if L.foot then
                draw.RoundedBoxEx(px(6), 2, L.foot, w - 4, h - L.foot - 2, P.cardFoot, false, false, true, true)
                for _, hint in ipairs(L.hints) do
                    local x, capH = hint.x, px(18)
                    local cy = hint.y + capH / 2
                    if hint.key then
                        local kw = hint.kw - px(7)
                        Skin.Plate(x, hint.y, kw, capH, px(4), P.head, P.edge, 1)
                        Skin.Text(hint.key, L.keyFont, x + kw / 2, cy, P.text, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                        x = x + hint.kw
                    end
                    Skin.Text(Skin.Fit(hint.label, L.hintFont, w - x - L.pad), L.hintFont, x, cy, P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
                end
            end
        end,
    })
end
