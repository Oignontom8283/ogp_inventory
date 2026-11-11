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

-- The name to show: a weapon's own name (the one the game shows, read from the weapons the player carries, or from the weapon's script) when
-- the name is its class, and the words of the game's language files for a name like "#gmod_tool".
function Inventory.NiceName(name, class)
    local known = class and Inventory.Client.KnownNames and Inventory.Client.KnownNames[class]
    if known and (name == nil or name == "" or name == class) then name = known end
    if name == class and class and weapons and weapons.Get then
        local swep = weapons.Get(class)
        if swep and type(swep.PrintName) == "string" and swep.PrintName ~= "" then name = swep.PrintName end
    end
    if type(name) == "string" and string.sub(name, 1, 1) == "#" and language and language.GetPhrase then
        local phrase = language.GetPhrase(name)
        if phrase == name then phrase = language.GetPhrase(string.sub(name, 2)) end
        if type(phrase) == "string" and phrase ~= "" and phrase ~= string.sub(name, 2) then name = phrase end
    end
    return name
end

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
            info:AddHint("Shift click: take")
        else
            for _, action in ipairs(item.actions or {}) do info:AddHint("Right click: " .. action.label) end
            if chest then info:AddHint("Shift click: put in the chest")
            elseif subject.category == "weapons" or subject.category == "ammo" then info:AddHint("Shift click: equip") end
        end
    elseif subject.kind == "weapon" then
        info:SetSubtitle("Weapon")
        info:SetDescription(subject.class)
        local weapon = subject.weapon or {}
        local slot = tonumber(weapon.slot)
        if slot and slot == slot and slot >= 0 and slot <= 99 then info:AddStat("Key", math.floor(slot) + 1, "accent") end
        if subject.active then info:AddTag("In hand", "success") end
        info:AddHint("Click: take in hand")
        info:AddHint("Shift click: put away")
    elseif subject.kind == "ammo" then
        info:SetSubtitle("Ammunition")
        info:AddStat("Carried", subject.count)
        info:AddHint("Shift click: put away")
    end
end, -1000)

-- The blocks of information over the panels ----------------------------------------------------------------------------------------------------------
-- The block over what is the player's (a head, a name, a line, a few chips) and the one over a chest. What is in them comes from providers,
-- and any addon can add to them (a chip with the hunger, a line with the rank...):
--
--   OGP.Inventory.Header.Add("my_addon", function(kind, subject, header)
--       if kind == "player" then header:AddChip("Hunger 80 %", "success") end         -- chips of every provider are put together
--   end)
--
-- `kind`: "player" or "container" (the chest that is open: `subject` is its description, see Client.GetState().container). The title, the line
-- under it, the model and the bust are set by the first provider that sets one (the ones that come with the addon are the last).
-- A chip: its words, the color role of the words (success, warning, danger, accent; nothing: the usual), and "coin" for a small coin.

Inventory.Header = Inventory.Header or {}
local Header = Inventory.Header
local headerProviders, headerOrder = {}, 0

function Header.Add(id, fn, priority)
    if type(id) ~= "string" or id == "" or type(fn) ~= "function" then error("OGP.Inventory.Header.Add: give an id and a function", 2) end
    Header.Remove(id)
    headerOrder = headerOrder + 1
    headerProviders[#headerProviders + 1] = { id = id, fn = fn, priority = tonumber(priority) or 0, order = headerOrder }
    table.sort(headerProviders, function(a, b)
        if a.priority ~= b.priority then return a.priority > b.priority end
        return a.order < b.order
    end)
end

function Header.Remove(id)
    for i, provider in ipairs(headerProviders) do
        if provider.id == id then table.remove(headerProviders, i) return true end
    end
    return false
end

local HeaderBuilder = {}
HeaderBuilder.__index = HeaderBuilder
function HeaderBuilder:SetTitle(value) if self.data.title == "" then self.data.title = text(value) or "" end end
function HeaderBuilder:SetSubtitle(value) if self.data.subtitle == "" then self.data.subtitle = text(value) or "" end end
function HeaderBuilder:SetModel(value) if self.data.model == nil and type(value) == "string" and value ~= "" then self.data.model = value end end
function HeaderBuilder:SetBust(ply) if self.data.bust == nil and ply ~= nil then self.data.bust = ply end end
function HeaderBuilder:AddChip(word, color, icon)
    word = text(word)
    if not word or self.seen[word] then return end
    self.seen[word] = true
    self.data.chips[#self.data.chips + 1] = { text = word, color = color, icon = icon }
end

local headerWarned = {}

-- What the block says: { title, subtitle, model, bust, chips = { { text, color, icon } } }.
function Header.Build(kind, subject)
    local builder = setmetatable({ data = { title = "", subtitle = "", chips = {} }, seen = {} }, HeaderBuilder)
    for _, provider in ipairs(headerProviders) do
        local ok, err = pcall(provider.fn, kind, subject, builder)
        if not ok and not headerWarned[provider.id] then
            headerWarned[provider.id] = true
            ErrorNoHalt("[OGP Inventory] the header of '" .. provider.id .. "' failed: " .. tostring(err) .. "\n")
        end
    end
    return builder.data
end

-- What comes with the addon: the name of the player and their job (DarkRP's), their money, the cells used; for a chest its name, what it is,
-- whether it is locked, how full it is.
Header.Add("ogp_inventory", function(kind, subject, header)
    local state = Inventory.Client.GetState()
    if kind == "player" then
        local ply = LocalPlayer and LocalPlayer()
        if ply and IsValid(ply) then
            header:SetTitle(ply:Nick())
            local job = ply.getDarkRPVar and ply:getDarkRPVar("job")
            if type(job) == "string" then header:SetSubtitle(job) end
            header:SetBust(ply)
            local money = ply.getDarkRPVar and ply:getDarkRPVar("money")
            if type(money) == "number" then
                header:AddChip((DarkRP and DarkRP.formatMoney) and DarkRP.formatMoney(money) or ("$" .. money), nil, "coin")
            end
        end
        header:SetTitle("Inventory")
        header:AddChip("Slots " .. state.usage.slots .. (state.limits.slots > 0 and ("/" .. state.limits.slots) or ""))
    elseif kind == "container" then
        header:SetTitle(subject.name)
        header:SetSubtitle(subject.subtitle)
        header:SetModel(subject.model)
        if subject.locked ~= nil then header:AddChip(subject.locked and "Locked" or "Unlocked", subject.locked and "danger" or "success") end
        header:AddChip("Storage " .. #subject.items .. "/" .. subject.cells)
    end
end, -1000)
