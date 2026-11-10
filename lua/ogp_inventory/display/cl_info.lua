-- What the tooltip says about something the mouse is over (an item, a weapon, a kind of ammunition). Any addon can add what it knows about
-- anything, its own or not:
--
--   OGP.Inventory.Info.Add("my_food", function(subject, info)
--       if subject.class == "my_food" then
--           info:AddStat("Hunger", "+20", "success")                 -- a line of figures: name left, value right (a name once)
--           info:AddHint("Double click: eat")                         -- what the keys do, at the foot
--           info:AddTag("Hunger +20", "success")                 -- tags of every provider are put together (the same text once)
--           info:SetDescription("Fresh bread.")                   -- title, subtitle, description, model: the first provider that sets one wins
--           info:AddExtra(function(content) OGP.UI.Create("Progress", content, { Value = 0.2 }) end)   -- any component, put together too
--       end
--   end)
--
-- `subject`: { kind = "item" | "weapon" | "ammo", name, model, class, category, count, max, item/weapon/ammo (what the display has) }.
-- Providers are asked from the highest priority to the lowest (default 0); the ones that come with the addon have the lowest, so an addon that
-- adds information is always above them, and among addons the first one added comes first.

local Inventory = OGP.Inventory
Inventory.Info = Inventory.Info or {}
local Info = Inventory.Info

local providers = {}  -- { id, fn, priority, order }
local order = 0
local version = 0     -- changes when a provider is added or removed: a tooltip that is shown is made again

function Info.Version() return version end

function Info.Add(id, fn, priority)
    if type(id) ~= "string" or id == "" or type(fn) ~= "function" then error("OGP.Inventory.Info.Add: give an id and a function", 2) end
    Info.Remove(id)
    order = order + 1
    providers[#providers + 1] = { id = id, fn = fn, priority = tonumber(priority) or 0, order = order }
    table.sort(providers, function(a, b)
        if a.priority ~= b.priority then return a.priority > b.priority end
        return a.order < b.order
    end)
    version = version + 1
end

function Info.Remove(id)
    for i, provider in ipairs(providers) do
        if provider.id == id then
            table.remove(providers, i)
            version = version + 1
            return true
        end
    end
    return false
end

function Info.List()
    local list = {}
    for i, provider in ipairs(providers) do list[i] = provider.id end
    return list
end

-- The builder a provider is given ------------------------------------------------------------------------------------------------------------------

local Builder = {}
Builder.__index = Builder

local function text(value)
    if value == nil then return nil end
    value = tostring(value)
    return value ~= "" and value or nil
end

function Builder:SetTitle(value) if self.spec.title == nil then self.spec.title = text(value) end end
function Builder:SetSubtitle(value) if self.spec.subtitle == nil then self.spec.subtitle = text(value) end end
function Builder:SetDescription(value) if self.spec.description == nil then self.spec.description = text(value) end end
function Builder:SetAccent(role) if self.spec.accent == nil and type(role) == "string" then self.spec.accent = role end end
function Builder:SetModel(value) if self.spec.model == nil and type(value) == "string" and value ~= "" then self.spec.model = value end end

-- A tag: a word, and how it looks (default, accent, success, warning, danger). The same word is shown once.
function Builder:AddTag(word, style)
    word = text(word)
    if not word or self.seen[word] then return end
    self.seen[word] = true
    self.spec.tags[#self.spec.tags + 1] = { word, style or "default" }
end

-- A line of figures: a name, its value, and how it looks. The same name is shown once (the first provider's).
function Builder:AddStat(label, value, style)
    label = text(label)
    if not label or self.seenStat[label] then return end
    self.seenStat[label] = true
    self.spec.stats[#self.spec.stats + 1] = { label, tostring(value == nil and "" or value), style or "default" }
end

-- What a key does with this ("Double click: eat"), small, at the foot. The same text once.
function Builder:AddHint(hint)
    hint = text(hint)
    if not hint or self.seenHint[hint] then return end
    self.seenHint[hint] = true
    self.spec.hints[#self.spec.hints + 1] = hint
end

-- Any component under the rest: `fn(content)` creates it in `content` (OGP.UI.Create("Progress", content, {...})).
function Builder:AddExtra(fn)
    if type(fn) == "function" then self.extras[#self.extras + 1] = fn end
end

local warned = {}

-- The tooltip's description of a subject, from every provider.
function Info.Build(subject)
    local builder = setmetatable({ spec = { tags = {}, stats = {}, hints = {} }, seen = {}, seenStat = {}, seenHint = {}, extras = {} }, Builder)
    for _, provider in ipairs(providers) do
        local ok, err = pcall(provider.fn, subject, builder)
        if not ok and not warned[provider.id] then
            warned[provider.id] = true
            ErrorNoHalt("[OGP Inventory] the information of '" .. provider.id .. "' failed: " .. tostring(err) .. "\n")
        end
    end
    local spec = builder.spec
    if #builder.extras > 0 then
        local extras = builder.extras
        spec.extra = function(content)
            for _, fn in ipairs(extras) do
                local ok, err = pcall(fn, content)
                if not ok then ErrorNoHalt("[OGP Inventory] an extra of a tooltip failed: " .. tostring(err) .. "\n") end
            end
        end
    end
    if #spec.tags == 0 then spec.tags = nil end
    if #spec.stats == 0 then spec.stats = nil end
    if #spec.hints == 0 then spec.hints = nil end
    return spec
end

-- What comes with the addon: the lowest priority, so anything an addon says is above it -------------------------------------------------------------

local function categoryName(id)
    for _, category in ipairs(Inventory.Client.GetState().categories) do
        if category.id == id then return category.name end
    end
    return id
end

local CATEGORY_ROLE = { weapons = "danger", ammo = "warning", consumables = "success", props = "accent" }

Info.Add("ogp_inventory", function(subject, info)
    info:SetTitle(subject.name)
    info:SetModel(subject.model)
    info:SetAccent(CATEGORY_ROLE[subject.category] or "accent")
    local chest = Inventory.Client.GetState().container ~= nil
    if subject.kind == "item" then
        info:SetSubtitle(categoryName(subject.category))
        local item = subject.item or {}
        if type(item.info) == "table" then
            info:SetDescription(item.info.description)
            for _, tag in ipairs(item.info.tags or {}) do
                if type(tag) == "table" then info:AddTag(tag[1], tag[2]) else info:AddTag(tag) end
            end
        end
        info:AddStat("Quantity", subject.count)
        if (subject.max or 1) > 1 then info:AddStat("Stack", math.min(subject.max, 99999)) end
        if subject.chest then
            info:AddHint("Double click: take")
        else
            for _, action in ipairs(item.actions or {}) do info:AddHint("Right click: " .. action.label) end
            if chest then info:AddHint("Double click: put in the chest") end
        end
        info:AddHint("Drag: move  -  Ctrl: one  -  Right drag: half")
    elseif subject.kind == "weapon" then
        info:SetSubtitle("Weapon")
        info:SetDescription(subject.class)
        local weapon = subject.weapon or {}
        local slot = tonumber(weapon.slot)
        if slot and slot == slot and slot >= 0 and slot <= 99 then info:AddStat("Key", math.floor(slot) + 1, "accent") end
        if subject.active then info:AddTag("In hand", "success") end
        info:AddHint("Click: take in hand")
        info:AddHint("Drag to the inventory: put away")
    elseif subject.kind == "ammo" then
        info:SetSubtitle("Ammunition")
        info:AddStat("Carried", subject.count)
        info:AddHint("Drag to the inventory: put away")
    end
end, -1000)

-- The line at the top of the window ------------------------------------------------------------------------------------------------------------------
-- Words about the player, in a strip over the panels (their money, their job...). Any addon adds its own; nothing is shown when nobody says
-- anything:
--   OGP.Inventory.Status.Add("my_addon", function() return "Hunger 80 %" end)

Inventory.Status = Inventory.Status or {}
local Status = Inventory.Status
local statusProviders = {}

function Status.Add(id, fn)
    if type(id) ~= "string" or id == "" or type(fn) ~= "function" then error("OGP.Inventory.Status.Add: give an id and a function", 2) end
    Status.Remove(id)
    statusProviders[#statusProviders + 1] = { id = id, fn = fn }
end

function Status.Remove(id)
    for i, provider in ipairs(statusProviders) do
        if provider.id == id then table.remove(statusProviders, i) return true end
    end
    return false
end

-- What the providers say, one after the other.
function Status.Text()
    local words = {}
    for _, provider in ipairs(statusProviders) do
        local ok, text = pcall(provider.fn)
        if ok and type(text) == "string" and text ~= "" then words[#words + 1] = text end
    end
    return table.concat(words, "     ")
end

-- DarkRP's money, when the game mode has it.
Status.Add("ogp_inventory.money", function()
    local ply = LocalPlayer and LocalPlayer()
    if not ply or not IsValid(ply) or not ply.getDarkRPVar then return nil end
    local money = ply:getDarkRPVar("money")
    if type(money) ~= "number" then return nil end
    if DarkRP and DarkRP.formatMoney then return DarkRP.formatMoney(money) end
    return "$" .. money
end)
